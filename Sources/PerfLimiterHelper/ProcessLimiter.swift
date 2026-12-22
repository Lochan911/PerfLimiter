// ProcessLimiter.swift: the one scheduler for every process PerfLimiter slows down.
//
// It serves the Mac-wide CPU limit and any number of app budgets together. Twice a second it
// looks at all processes and makes one plan (PerfLimiterCore/AppBudgetPlanner.swift); ten times a
// second it lets the planned processes run and pauses each for the rest of the period.
//
// Honest notes:
//  • This limits CPU *time*, by pausing (SIGSTOP) and resuming (SIGCONT). It does not lower the
//    clock speed and reserves no core. macOS has no interface that caps another app's CPU.
//  • Only processes of logged-in users (uid ≥ 501) whose program lies outside the system folders
//    are touched, never the window server or the short list in `Protected`.
//  • Pausing goes through HoldKeeper: record first, own pauses only, same process only. A second
//    process, the watchdog, resumes everything if the helper dies or stops answering.
import Foundation
import Darwin
import PerfLimiterShared

// MARK: real processes

final class SignalActuator: ProcessActuator {
    func look(_ id: ProcessIdentity) -> ProcessLook { ProcessTable.look(id) }
    func pause(_ pid: Int32) -> Bool { pid > 1 && kill(pid, SIGSTOP) == 0 }
    func resume(_ pid: Int32) -> Bool { pid > 1 && kill(pid, SIGCONT) == 0 }
    func setBackground(_ pid: Int32, _ on: Bool) -> Bool { setpriority(PRIO_DARWIN_PROCESS, id_t(pid), on ? PRIO_DARWIN_BG : 0) == 0 }
    func isBackground(_ pid: Int32) -> Bool { errno = 0; let r = getpriority(PRIO_DARWIN_PROCESS, id_t(pid)); return errno == 0 && r != 0 }
}

/// The record on disk: numbers only, readable by its owner only, replaced in one step.
/// The field names are those of earlier helpers, so either version can recover the other's.
final class HoldFile: HoldLedger {
    private struct Line: Codable { var pid: Int32, startSec: UInt64, startUsec: UInt64, name: String, bgSet: Bool }
    static let standardPath = getuid() == 0 ? PL.stateDir + "/throttled.json" : NSTemporaryDirectory() + "perflimiter-throttled.json"
    let path: String
    init(path: String = HoldFile.standardPath) { self.path = path }

    func write(_ entries: [HoldEntry]) -> Bool {
        guard let data = try? JSONEncoder().encode(entries.map { Line(pid: $0.id.pid, startSec: $0.id.startSec, startUsec: $0.id.startUsec, name: "", bgSet: $0.background) }) else { return false }
        let temp = path + ".new"; unlink(temp)
        let fd = open(temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600); guard fd >= 0 else { return false }
        let ok = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) } == data.count && fsync(fd) == 0
        close(fd)
        guard ok, rename(temp, path) == 0 else { unlink(temp); return false }
        return true
    }
    func read() -> [HoldEntry]? {
        guard let d = FileManager.default.contents(atPath: path) else { return access(path, F_OK) == 0 ? nil : [] }
        return (try? JSONDecoder().decode([Line].self, from: d))?.map { HoldEntry(id: ProcessIdentity(pid: $0.pid, startSec: $0.startSec, startUsec: $0.startUsec), background: $0.bgSet) }
    }
    /// Resumes whatever an earlier helper left paused. Safe to call when nothing is.
    static func recover(reason: String, clear: Bool = true) {
        let r = HoldKeeper.recover(actuator: SignalActuator(), ledger: HoldFile(), clear: clear)
        if !r.readable { Log.write("Recovery (\(reason)): the record cannot be read; it is kept.") }
        else if r.resumed + r.stuck > 0 { Log.write("Recovery (\(reason)): resumed \(r.resumed) process(es)" + (r.stuck > 0 ? ", \(r.stuck) still stopped" : "")) }
    }
}

// MARK: watchdog

/// A second process that resumes everything on the record when the helper is gone, or when it has
/// not answered for two seconds while apps are being slowed down. Started as
/// `com.perflimiter.helper --watchdog <pid>` with one end of a socket pair as descriptor 3.
final class Watchdog {
    private var pid: pid_t = 0, fd: Int32 = -1, lastAnswer: UInt64 = 0
    private let lock = NSLock()
    static let patience: Int32 = 2000

    static func runChild(parent: pid_t) -> Never {
        for s in [SIGTERM, SIGHUP, SIGINT] { signal(s, SIG_IGN) }
        var armed = false, byte: UInt8 = 82; _ = write(3, &byte, 1)                                      // ready
        while true {
            var p = pollfd(fd: 3, events: Int16(POLLIN), revents: 0)
            let n = poll(&p, 1, armed ? patience : -1)
            if n < 0 { if errno == EINTR { continue }; HoldFile.recover(reason: "watchdog: poll failed"); exit(1) }
            if n == 0 { HoldFile.recover(reason: "watchdog: the helper does not answer", clear: false); continue }
            var buf = [UInt8](repeating: 0, count: 64); let got = read(3, &buf, buf.count)
            if got < 0, errno == EINTR { continue }
            if got <= 0 { HoldFile.recover(reason: "watchdog: helper \(parent) is gone"); exit(0) }
            armed = buf[got - 1] == 65; byte = 75; _ = write(3, &byte, 1)                                 // A = armed; answer K
        }
    }

    /// Starts it if needed and waits up to a second for its first answer.
    private func ensureLocked() -> Bool {
        if pid > 0 { var st: Int32 = 0; if waitpid(pid, &st, WNOHANG) == 0 { return true }; close(fd); pid = 0; fd = -1 }
        var pair: [Int32] = [0, 0]; guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { return false }
        for f in pair { _ = fcntl(f, F_SETFD, FD_CLOEXEC) }
        var on: Int32 = 1; setsockopt(pair[0], SOL_SOCKET, SO_NOSIGPIPE, &on, 4); _ = fcntl(pair[0], F_SETFL, O_NONBLOCK)
        var attr: posix_spawnattr_t?, acts: posix_spawn_file_actions_t?
        posix_spawnattr_init(&attr); posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)); posix_spawnattr_setpgroup(&attr, 0)
        posix_spawn_file_actions_init(&acts)
        for f: Int32 in 0...2 { posix_spawn_file_actions_addinherit_np(&acts, f) }
        posix_spawn_file_actions_adddup2(&acts, pair[1], 3)
        let me = Bundle.main.executablePath ?? CommandLine.arguments[0]
        let words: [String] = [me, "--watchdog", String(getpid())]
        var args: [UnsafeMutablePointer<CChar>?] = words.map { strdup($0) }; args.append(nil)
        let r = posix_spawn(&pid, me, &acts, &attr, &args, environ)
        posix_spawnattr_destroy(&attr); posix_spawn_file_actions_destroy(&acts); args.forEach { free($0) }; close(pair[1])
        guard r == 0 else { close(pair[0]); pid = 0; Log.write("The watchdog could not be started (\(r))."); return false }
        fd = pair[0]; lastAnswer = 0
        var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        return poll(&p, 1, 1000) == 1 && hear()
    }
    private func hear() -> Bool {
        var buf = [UInt8](repeating: 0, count: 256); var any = false
        while recv(fd, &buf, buf.count, 0) > 0 { any = true }
        if any { lastAnswer = ProcessTable.now() }
        return any
    }
    /// Tells the watchdog the helper is alive. True when the watchdog itself has answered lately.
    @discardableResult func beat(armed: Bool) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard ensureLocked() else { return false }
        _ = hear(); var b: UInt8 = armed ? 65 : 68
        guard send(fd, &b, 1, 0) == 1 else { return false }
        return lastAnswer > 0 && ProcessTable.now() - lastAnswer < 1_500_000_000
    }
    /// Before the first pause: make sure it answers now.
    func confirm() -> Bool {
        _ = beat(armed: false)
        lock.lock(); defer { lock.unlock() }
        guard fd >= 0 else { return false }
        var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        return poll(&p, 1, 500) == 1 && hear()
    }
    var processID: pid_t { lock.lock(); defer { lock.unlock() }; return pid }
}

// MARK: scheduler

final class ProcessLimiter {
    struct App: Equatable { var id: UUID; var main: ProcessIdentity; var uid: UInt32; var bundlePath: String; var cap: Double }
    struct Report { var use = 0.0, seconds = 0.0, target: Double?, limitedByMac = false, outOfReach = false, holding = false, fraction = 1.0, members = 0, protected = 0, gone = false, measured = false }

    let watchdog = Watchdog()
    private let keeper: HoldKeeper
    private let lock = NSLock()                      // configuration, schedule and every commit
    private let wake = DispatchSemaphore(value: 0)
    private var thread: Thread?
    // configuration
    private var macCores: Double?, confine = false, apps: [App] = [], excluded = Protected.names, macExcluded = Protected.names
    private var generation: UInt64 = 0, asleep = false
    // result of the last plan
    private struct Slot { var key: String; var fraction: Double; var ids: [ProcessIdentity] }
    private var schedule: [Slot] = [], reports: [UUID: Report] = [:], macNames: [String] = [], macFraction = 1.0, planAt: UInt64 = 0
    private(set) var lastTotalUsage = 0.0
    // used only on the scheduler thread
    private let table = ProcessTable()
    private var meter = UseMeter(longestGapSeconds: 3), planner = AppBudgetPlanner(), meterAt: UInt64 = 0
    private var busy = BusySet(), windows: [UUID: [(dt: Double, use: Double)]] = [:]
    private let ncpu = Double(ProcessInfo.processInfo.activeProcessorCount)
    static let period = 0.1, restKey = "mac"

    init(ledger: HoldLedger = HoldFile()) { let w = watchdog; keeper = HoldKeeper(actuator: SignalActuator(), ledger: ledger, guarded: { w.beat(armed: true) || w.confirm() }) }

    // MARK: configuration (any thread)

    /// The Mac-wide CPU limit. It does not touch the app budgets.
    func configure(level: Int, confineToEfficiencyCores: Bool, extraExcluded: [String]) {
        change { macCores = Double(level) / 100 * ncpu; confine = confineToEfficiencyCores; macExcluded = Protected.names.union(extraExcluded) }
    }
    /// Ends the Mac-wide limit only.
    func stop() { change { macCores = nil; confine = false; schedule.removeAll { $0.key == Self.restKey }; macNames = []; macFraction = 1 } }

    /// The complete list of app budgets. Whoever left it runs freely before this returns.
    func setApps(_ list: [App], excluded extra: [String]) {
        change {
            let stay = Set(list.map(\.id.uuidString))
            for s in schedule where s.key != Self.restKey && !stay.contains(s.key) { s.ids.forEach(keeper.resume) }
            schedule.removeAll { $0.key != Self.restKey && !stay.contains($0.key) }
            reports = reports.filter { stay.contains($0.key.uuidString) }
            apps = list; excluded = Protected.names.union(extra)
        }
    }
    /// Takes budgets away at once, without waiting for the engine's queue. Returns true when any was live.
    @discardableResult func keepOnly(_ ids: Set<UUID>) -> Bool {
        lock.lock(); let less = apps.contains { !ids.contains($0.id) }; lock.unlock()
        guard less else { return false }
        change {
            let stay = Set(ids.map(\.uuidString))
            for s in schedule where s.key != Self.restKey && !stay.contains(s.key) { s.ids.forEach(keeper.resume) }
            schedule.removeAll { $0.key != Self.restKey && !stay.contains($0.key) }
            reports = reports.filter { ids.contains($0.key) }; apps.removeAll { !ids.contains($0.id) }
        }
        return true
    }
    /// Off, Quit, stop: nothing stays slowed down. Returns how many processes could not be resumed.
    @discardableResult func releaseEverything() -> Int {
        lock.lock(); defer { lock.unlock() }
        generation += 1; macCores = nil; confine = false; apps = []; schedule = []; reports = [:]; macNames = []; macFraction = 1
        return releaseLocked()
    }
    func pauseForSleep(_ p: Bool) { lock.lock(); asleep = p; keeper.suspend(p); generation += 1; if p { watchdog.beat(armed: false) }; lock.unlock(); if !p { wake.signal() } }

    private var active: Bool { (macCores != nil || !apps.isEmpty) && !asleep }
    private func change(_ body: () -> Void) {
        lock.lock(); generation += 1; body()
        let any = macCores != nil || !apps.isEmpty
        if !any { schedule = []; releaseLocked() }
        let start = any && thread == nil
        if start { let t = Thread { [weak self] in self?.loop() }; t.name = "process-limiter"; t.qualityOfService = .userInteractive; thread = t; t.start() }
        lock.unlock()
        wake.signal()
    }
    @discardableResult private func releaseLocked() -> Int { let stuck = keeper.releaseAll().count; watchdog.beat(armed: stuck > 0); if stuck > 0 { Log.write("\(stuck) process(es) could not be resumed; they stay on the record.") }; return stuck }

    // MARK: results

    var failure: String? { keeper.failure }
    var isIdle: Bool { lock.lock(); defer { lock.unlock() }; return macCores == nil && apps.isEmpty }
    func report(_ id: UUID) -> Report? { lock.lock(); defer { lock.unlock() }; return reports[id] }
    func snapshot() -> (names: [String], fraction: Double, confined: Bool) { lock.lock(); defer { lock.unlock() }; return (macNames, macFraction, confine) }

    // MARK: loop

    private func loop() {
        var tick = 0
        while true {
            lock.lock(); let on = active; lock.unlock()
            guard on else { meter.reset(); meterAt = 0; planner.forgetAll(); busy.clear(); windows = [:]; tick = 0; _ = wake.wait(timeout: .now() + 30); continue }
            let changed = wake.wait(timeout: .now()) == .success
            if tick % 5 == 0 || changed { evaluate(); if changed { tick = 0 } }
            tick += 1
            let t0 = ProcessTable.now()
            lock.lock()
            // A plan nobody renewed is not followed.
            if ProcessTable.now() &- planAt > 1_500_000_000 { schedule = [] }
            let slots = schedule.filter { $0.fraction < 0.995 }.sorted { $0.fraction < $1.fraction }, gen = generation
            lock.unlock()
            keeper.resumeAll()
            for s in slots {
                sleep(until: t0, plus: Self.period * s.fraction)
                lock.lock()
                // Pausing happens under the same lock that release takes: a released app cannot be paused late.
                if gen == generation, active { s.ids.forEach { keeper.pause($0) } }
                lock.unlock()
            }
            sleep(until: t0, plus: Self.period)
        }
    }
    private func sleep(until t0: UInt64, plus seconds: Double) {
        let passed = Double(ProcessTable.now() - t0) / 1e9; if passed < seconds { Thread.sleep(forTimeInterval: seconds - passed) }
    }

    private func evaluate() {
        lock.lock()
        let gen = generation, mac = macCores, wantConfine = confine, list = apps, never = excluded, macNever = macExcluded
        lock.unlock()
        let records = table.read(), now = ProcessTable.now()
        let dt = meterAt > 0 ? Double(now - meterAt) / 1e9 : 0
        if meterAt > 0, dt < 0.15 { return }                                                   // too short to measure
        meterAt = now
        let instances = list.map { AppInstance(main: $0.main, uid: $0.uid, bundlePath: $0.bundlePath) }
        // Other running copies of the same app keep their own parts.
        let roots = Set(list.map(\.bundlePath)), mine = Set(list.map(\.main))
        let siblings = records.filter { r in !mine.contains(r.id) && AppGrouping.bundlePath(ofMainExecutable: r.path).map(roots.contains) == true && !records.contains { $0.id.pid == r.parent && $0.path == r.path } }
            .map { AppInstance(main: $0.id, uid: $0.uid, bundlePath: AppGrouping.bundlePath(ofMainExecutable: $0.path)!) }
        let assigned = AppGrouping.assign(records, to: instances + siblings).members
        let all = ProcessIdentity(pid: 0, startSec: 0, startUsec: 0)
        let measured = meter.add([all: records], at: now)[all]!
        let use = measured.perProcess, total = use.values.reduce(0, +)
        guard dt > 0, measured.cores != nil else { return }

        let me = getpid(), dog = watchdog.processID, foreign = keeper.foreignNow
        func eligible(_ r: ProcessRecord, _ names: Set<String>) -> Bool {
            r.uid >= 501 && r.id.pid != me && r.id.pid != dog && !names.contains(r.name) && !ProcessTable.isSystemPath(r.path) && !foreign.contains(r.id)
        }
        var groups: [BudgetGroup] = [], taken: Set<ProcessIdentity> = [], next: [UUID: Report] = [:]
        for a in list {
            let parts = assigned[a.main] ?? []; var rep = Report()
            rep.gone = !parts.contains { $0.id == a.main }
            let members = parts.map { BudgetMember(id: $0.id, use: use[$0.id] ?? 0, controllable: eligible($0, never)) }
            rep.members = members.count; rep.protected = members.filter { !$0.controllable }.count
            taken.formUnion(parts.map(\.id)); next[a.id] = rep
            if !rep.gone { groups.append(BudgetGroup(key: a.id.uuidString, cap: a.cap, members: members)) }
        }
        if mac != nil {
            // The Mac-wide limit slows down the busy ones among all other apps, as it always has.
            busy.update(Dictionary(records.filter { !taken.contains($0.id) && eligible($0, macNever) }.map { ($0.id, use[$0.id] ?? 0) }, uniquingKeysWith: { a, _ in a }), fraction: macFraction)
            groups.append(BudgetGroup(key: Self.restKey, cap: nil, members: busy.sorted.map { BudgetMember(id: $0, use: use[$0] ?? 0, controllable: true) }))
        } else { busy.clear() }
        // An app with its own budget keeps its normal priority; the rest is confined while it is busy.
        let confined = mac != nil && wantConfine ? busy.ids : []
        let grouped = groups.reduce(0) { $0 + $1.members.reduce(0) { $0 + $1.use } }
        let plans = planner.plan(groups, macBudget: mac, outside: max(total - grouped, 0), dt: dt)

        var slots: [Slot] = [], want: Set<ProcessIdentity> = [], names: [String] = [], fraction = 1.0
        for p in plans {
            if !p.controlled.isEmpty { slots.append(Slot(key: p.key, fraction: p.fraction, ids: p.controlled)); want.formUnion(p.controlled) }
            if p.key == Self.restKey { let ids = confined.isEmpty ? Set(p.controlled) : confined; names = records.filter { ids.contains($0.id) }.map(\.name).sorted(); fraction = p.fraction; continue }
            guard let id = UUID(uuidString: p.key) else { continue }
            var w = windows[id] ?? []; w.append((dt, p.use)); while w.count > 1, w.dropFirst().reduce(0, { $0 + $1.dt }) >= 10 { w.removeFirst() }; windows[id] = w
            let span = w.reduce(0) { $0 + $1.dt }
            next[id]!.use = span > 0 ? w.reduce(0) { $0 + $1.dt * $1.use } / span : 0; next[id]!.seconds = span; next[id]!.measured = true
            next[id]!.target = p.target; next[id]!.limitedByMac = p.limitedByMac; next[id]!.outOfReach = p.outOfReach; next[id]!.fraction = p.fraction; next[id]!.holding = p.fraction < 0.995 && !p.controlled.isEmpty
        }
        windows = windows.filter { next[$0.key] != nil }

        // Look once more at the program behind each newcomer: it may have replaced itself since.
        var wanted = want.union(confined); let known = keeper.admittedNow
        for id in wanted where !known.contains(id) && ProcessTable.isSystemPath(ProcessTable.path(id.pid)) { wanted.remove(id); table.forget(id) }

        lock.lock(); defer { lock.unlock() }
        guard gen == generation, active else { return }                                       // decided for a situation that is over
        let allowed = keeper.admit(wanted, background: confined)
        schedule = slots.map { Slot(key: $0.key, fraction: $0.fraction, ids: $0.ids.filter(allowed.contains)) }.filter { !$0.ids.isEmpty }
        planAt = now; reports = next; macNames = allowed.isEmpty ? [] : names; macFraction = fraction; lastTotalUsage = total
        watchdog.beat(armed: !allowed.isEmpty)
    }
}
