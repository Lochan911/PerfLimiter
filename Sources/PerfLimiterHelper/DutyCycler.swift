// DutyCycler.swift — enforces a CPU-usage budget by pausing (SIGSTOP) and resuming (SIGCONT)
// heavy user processes in 100 ms windows, the way cputhrottle does, and optionally confines
// them to the efficiency cores (Darwin background priority).
//
// Honest notes:
//  • This limits how much CPU *time* the throttled apps get. It does not lower clock speed.
//  • Only processes owned by logged-in users (uid ≥ 501) whose binary lives outside the system
//    folders are touched. System daemons and agents, the window server and a short list of UI
//    processes are never paused.
//  • Every paused PID is written to a journal first, so a watchdog process (and the next
//    helper launch) can resume it if the helper dies.
import Foundation
import Darwin
import PerfLimiterShared

struct JournalEntry: Codable, Equatable {
    var pid: Int32
    var startSec: UInt64
    var startUsec: UInt64
    var name: String
    var bgSet: Bool
}

enum Journal {
    static let path = getuid() == 0 ? PL.stateDir + "/throttled.json" : NSTemporaryDirectory() + "perflimiter-throttled.json"
    static func write(_ entries: [JournalEntry]) {
        let data = (try? JSONEncoder().encode(entries)) ?? Data("[]".utf8)
        try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }
    static func read() -> [JournalEntry] {
        guard let d = FileManager.default.contents(atPath: path) else { return [] }
        return (try? JSONDecoder().decode([JournalEntry].self, from: d)) ?? []
    }
    /// Resumes every journaled process that is still the same process. Safe to call any time.
    static func recover(reason: String) {
        let entries = read()
        guard !entries.isEmpty else { return }
        for e in entries where Procs.matches(e.pid, startSec: e.startSec, startUsec: e.startUsec) {
            kill(e.pid, SIGCONT)
            if e.bgSet { Procs.setDarwinBackground(e.pid, false) }
        }
        write([])
        Log.write("Journal recovery (\(reason)): resumed \(entries.count) process(es): \(entries.map(\.name).joined(separator: ", "))")
    }
}

final class DutyCycler {
    struct Target {
        var pid: pid_t
        var startSec: UInt64
        var startUsec: UInt64
        var name: String
        var bgSet: Bool
        var demand: Double     // cores it would use if never paused
        var quietTicks: Int
    }

    static let defaultExcluded: Set<String> = [
        "WindowServer", "loginwindow", "Dock", "Finder", "SystemUIServer", "ControlCenter",
        "NotificationCenter", "PerfLimiter", "plctl", "coreaudiod", "kernel_task", "launchd",
        "Activity Monitor", "Terminal", "iTerm2", "screencaptureui", "universalaccessd",
        "WindowManager", "Spotlight", "TextInputMenuAgent", "com.perflimiter.helper",
    ]

    private let lock = NSLock()
    private var thread: Thread?
    private var active = false
    private var budgetCores: Double = .infinity
    private var confine = false
    private var excluded = DutyCycler.defaultExcluded
    private var targets: [pid_t: Target] = [:]
    private var fraction: Double = 1
    private var paused = false            // during sleep
    private var lastSample: [pid_t: (ns: UInt64, start: UInt64)] = [:]
    private var lastWall: UInt64 = 0
    private let ncpu = Double(ProcessInfo.processInfo.activeProcessorCount)
    private let period: Double = 0.1
    private(set) var lastTotalUsage: Double = 0

    /// Names of processes currently being throttled and the run fraction (for status).
    func snapshot() -> (names: [String], fraction: Double, confined: Bool) {
        lock.lock(); defer { lock.unlock() }
        return (targets.values.map(\.name).sorted(), fraction, confine)
    }

    func configure(level: Int, confineToEfficiencyCores: Bool, extraExcluded: [String]) {
        lock.lock()
        budgetCores = Double(level) / 100 * ncpu
        let confineChanged = confine != confineToEfficiencyCores
        confine = confineToEfficiencyCores
        excluded = DutyCycler.defaultExcluded.union(extraExcluded)
        active = true
        lock.unlock()
        if confineChanged { applyConfinementToAll() }
        if thread == nil {
            let t = Thread { [weak self] in self?.loop() }
            t.name = "duty-cycler"
            t.qualityOfService = .userInteractive
            thread = t
            t.start()
        }
    }

    /// Resume everything and forget all targets. Leaves the thread idle.
    func stop() {
        lock.lock()
        active = false
        let all = Array(targets.values)
        targets.removeAll()
        fraction = 1
        lock.unlock()
        for t in all { restore(t) }
        Journal.write([])
    }

    /// Called before system sleep: resume everyone and hold.
    func pauseForSleep(_ p: Bool) {
        lock.lock(); paused = p; let all = Array(targets.values); lock.unlock()
        if p { for t in all { kill(t.pid, SIGCONT) } }
    }

    // MARK: loop

    private func loop() {
        var tick = 0
        while true {
            lock.lock()
            let isActive = active && !paused
            lock.unlock()
            if !isActive { Thread.sleep(forTimeInterval: 0.25); tick = 0; continue }
            if tick % 5 == 0 { evaluate() }
            tick += 1
            lock.lock()
            let f = fraction
            let pids = targets.values.map(\.pid)
            lock.unlock()
            if pids.isEmpty || f >= 0.995 {
                for p in pids { kill(p, SIGCONT) }
                Thread.sleep(forTimeInterval: period)
                continue
            }
            for p in pids { kill(p, SIGCONT) }
            Thread.sleep(forTimeInterval: period * f)
            // SIGSTOP only while holding the lock: stop() takes the same lock before it resumes
            // everyone, so a released process can never be left paused.
            lock.lock()
            if active && !paused { for p in pids where targets[p] != nil { kill(p, SIGSTOP) } }
            lock.unlock()
            Thread.sleep(forTimeInterval: period * (1 - f))
        }
    }

    private func evaluate() {
        let now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        let dtWall = lastWall == 0 ? 0 : Double(now - lastWall)
        lastWall = now
        let myPid = getpid()
        var usage: [pid_t: Double] = [:]
        var infos: [pid_t: ProcInfo] = [:]
        var total = 0.0
        var seen: [pid_t: (ns: UInt64, start: UInt64)] = [:]
        for pid in Procs.allPIDs() {
            guard let i = Procs.info(pid) else { continue }
            let startKey = i.startSec &* 1_000_000 &+ i.startUsec
            seen[pid] = (i.cpuNanos, startKey)
            if dtWall > 0, let prev = lastSample[pid], prev.start == startKey, i.cpuNanos >= prev.ns {
                let u = Double(i.cpuNanos - prev.ns) / dtWall
                usage[pid] = u
                total += u
            }
            infos[pid] = i
        }
        lastSample = seen
        guard dtWall > 0 else { return }

        lock.lock()
        let budget = budgetCores
        let excl = excluded
        let wantConfine = confine
        var tg = targets
        let fPrev = max(fraction, 0.03)
        lock.unlock()

        // Update demand for current targets; drop exited / no-longer-heavy ones.
        var removed: [Target] = []
        for (pid, var t) in tg {
            guard let i = infos[pid], i.startSec == t.startSec, i.startUsec == t.startUsec else {
                tg.removeValue(forKey: pid); continue
            }
            let u = usage[pid] ?? 0
            t.demand = min(u / fPrev, ncpu)
            t.quietTicks = t.demand < 0.08 ? t.quietTicks + 1 : 0
            if t.quietTicks >= 6 { removed.append(t); tg.removeValue(forKey: pid) } else { tg[pid] = t }
        }
        // Add new heavy eligible processes.
        for (pid, u) in usage where tg[pid] == nil && u >= 0.15 {
            guard let i = infos[pid], i.uid >= 501, pid != myPid, !excl.contains(i.name), !Procs.isSystemBinary(pid) else { continue }
            var t = Target(pid: pid, startSec: i.startSec, startUsec: i.startUsec, name: i.name,
                           bgSet: false, demand: u, quietTicks: 0)
            if wantConfine, !Procs.isDarwinBackground(pid) { t.bgSet = Procs.setDarwinBackground(pid, true) }
            tg[pid] = t
        }

        let throttledUse = tg.values.reduce(0) { $0 + (usage[$1.pid] ?? 0) }
        let other = max(total - throttledUse, 0)
        let demand = tg.values.reduce(0) { $0 + $1.demand }
        var f = 1.0
        let setChanged = Set(tg.keys) != Set(targets.keys)
        if demand > 0 {
            let allowed = max(budget - other, 0)
            if setChanged || fPrev >= 0.995 || throttledUse < 0.05 {
                // Feed-forward from estimated demand.
                f = allowed / demand
            } else {
                // Feedback: scale the run fraction by how far measured usage is from the allowance.
                // (Pausing is not instant, so throttled apps use a bit more than f × demand.)
                f = fPrev * allowed / throttledUse
            }
            f = min(max(f, 0.02), 1)
        }
        // Light smoothing keeps the loop stable without being sluggish.
        let newF = fraction >= 0.995 ? f : 0.6 * f + 0.4 * fraction

        lock.lock()
        if !active {
            // stop() ran while we were evaluating: undo anything we touched and commit nothing.
            lock.unlock()
            for t in tg.values { restore(t) }
            return
        }
        let changed = Set(tg.keys) != Set(targets.keys)
        targets = tg
        fraction = newF
        lastTotalUsage = total
        lock.unlock()

        for t in removed { restore(t) }
        if changed || !removed.isEmpty {
            Journal.write(tg.values.map { JournalEntry(pid: $0.pid, startSec: $0.startSec, startUsec: $0.startUsec, name: $0.name, bgSet: $0.bgSet) })
        }
    }

    private func applyConfinementToAll() {
        lock.lock()
        var tg = targets
        let want = confine
        lock.unlock()
        for (pid, var t) in tg {
            if want && !t.bgSet && !Procs.isDarwinBackground(pid) { t.bgSet = Procs.setDarwinBackground(pid, true) }
            if !want && t.bgSet { Procs.setDarwinBackground(pid, false); t.bgSet = false }
            tg[pid] = t
        }
        lock.lock(); for (k, v) in tg where targets[k] != nil { targets[k] = v }; lock.unlock()
        Journal.write(tg.values.map { JournalEntry(pid: $0.pid, startSec: $0.startSec, startUsec: $0.startUsec, name: $0.name, bgSet: $0.bgSet) })
    }

    private func restore(_ t: Target) {
        guard Procs.matches(t.pid, startSec: t.startSec, startUsec: t.startUsec) else { return }
        kill(t.pid, SIGCONT)
        if t.bgSet { Procs.setDarwinBackground(t.pid, false) }
    }
}

/// A separate process that resumes journaled processes the moment the helper exits for any
/// reason (including SIGKILL or a crash). Started as `com.perflimiter.helper --watchdog <pid>`.
enum Watchdog {
    static func runChild(parent: pid_t) -> Never {
        signal(SIGTERM, SIG_IGN)
        signal(SIGHUP, SIG_IGN)
        let kq = kqueue()
        var ev = kevent(ident: UInt(parent), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_ONESHOT),
                        fflags: NOTE_EXIT, data: 0, udata: nil)
        if kevent(kq, &ev, 1, nil, 0, nil) < 0 {
            // Parent already gone.
            Journal.recover(reason: "watchdog: parent already exited"); exit(0)
        }
        var out = kevent()
        _ = kevent(kq, nil, 0, &out, 1, nil)
        Journal.recover(reason: "watchdog: helper \(parent) exited")
        exit(0)
    }

    static func spawn() -> pid_t {
        var pid: pid_t = 0
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attr, 0)
        let me = CommandLine.arguments[0]
        let args = [me, "--watchdog", String(getpid())]
        var cargs = args.map { strdup($0) } + [nil]
        let r = posix_spawn(&pid, me, nil, &attr, &cargs, environ)
        posix_spawnattr_destroy(&attr)
        for p in cargs { free(p) }
        if r != 0 { Log.write("watchdog spawn failed: \(r)"); return 0 }
        return pid
    }
}
