// AppLab.swift: developer test of the real scheduler, without root, on test programs only.
//
//   com.perflimiter.helper --lab-apps <seconds> <pid>=<cores> [<pid>=<cores> ...] [mac=<percent>] [at=<s>:<pid>=<cores|off>]
//
// It accepts only programs whose bundle identifier starts with "com.perflimiter.lab." and runs as
// the ordinary user, so it cannot touch anything else. One line of JSON per second.
import Foundation
import PerfLimiterShared

enum AppLab {
    static func run(_ args: [String]) -> Never {
        guard getuid() != 0 else { print("The lab does not run as root."); exit(1) }
        guard let secs = args.first.flatMap(Double.init), secs > 0, secs <= 600 else { print("usage: --lab-apps <seconds> <pid>=<cores> ..."); exit(1) }
        signal(SIGPIPE, SIG_IGN); HoldFile.recover(reason: "lab start")
        var jobs: [Int32: ProcessLimiter.App] = [:], later: [(at: Double, pid: Int32, cores: Double?)] = [], mac: Int?
        func pair(_ s: String) -> (Int32, Double?)? { let p = s.split(separator: "="); return p.count == 2 ? Int32(p[0]).map { ($0, Double(p[1])) } : nil }
        func set(_ pid: Int32, _ cores: Double?) {
            guard let cores else { jobs[pid] = nil; return }
            if jobs[pid] != nil { jobs[pid]!.cap = cores; return }
            guard let id = ProcessTable.identity(of: pid), let b = AppGrouping.bundlePath(ofMainExecutable: ProcessTable.path(pid)),
                  let name = NSDictionary(contentsOfFile: b + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String, name.hasPrefix("com.perflimiter.lab.") else { print("\(pid) is not a lab program"); exit(2) }
            guard case .success(let (main, path)) = Engine.resolve(AppTarget(main: id, bundleID: name), uid: getuid(), excluded: []) else { print("\(pid) was refused"); exit(2) }
            jobs[pid] = ProcessLimiter.App(id: UUID(), main: main, uid: getuid(), bundlePath: path, cap: cores)
        }
        for a in args.dropFirst() {
            if a.hasPrefix("mac=") { mac = Int(a.dropFirst(4)) }
            else if a.hasPrefix("at="), let c = a.firstIndex(of: ":"), let t = Double(a[a.index(a.startIndex, offsetBy: 3)..<c]), let p = pair(String(a[a.index(after: c)...])) { later.append((t, p.0, p.1)) }
            else if let p = pair(a) { set(p.0, p.1) }
        }
        let l = ProcessLimiter()
        for s in [SIGINT, SIGTERM] { signal(s) { _ in _exit(3) } }                       // the watchdog cleans up
        l.setApps(Array(jobs.values), excluded: []); if let mac { l.configure(level: mac, confineToEfficiencyCores: false, extraExcluded: []) }
        let start = ProcessTable.now(); var next = 1.0
        while true {
            let t = Double(ProcessTable.now() - start) / 1e9; if t >= secs { break }
            for c in later where c.at <= t { set(c.pid, c.cores); l.setApps(Array(jobs.values), excluded: []) }
            later.removeAll { $0.at <= t }
            if t >= next {
                next += 1
                let rows = jobs.sorted { $0.key < $1.key }.map { pid, j -> String in
                    let r = l.report(j.id) ?? .init()
                    return String(format: "{\"pid\":%d,\"cap\":%.3f,\"use\":%.3f,\"seconds\":%.1f,\"target\":%.3f,\"fraction\":%.3f,\"members\":%d,\"holding\":%@}", pid, j.cap, r.use, r.seconds, r.target ?? -1, r.fraction, r.members, r.holding ? "true" : "false")
                }
                print("{\"t\":\(String(format: "%.1f", t)),\"watchdog\":\(l.watchdog.processID),\"failure\":\"\(l.failure ?? "")\",\"apps\":[\(rows.joined(separator: ","))]}"); fflush(stdout)
            }
            usleep(20_000)
        }
        let stuck = l.releaseEverything(); print("{\"released\":true,\"stuck\":\(stuck)}"); exit(stuck == 0 ? 0 : 1)
    }
}

// MARK: - memory alert
//
//   com.perflimiter.helper --lab-memory <pid> <MB> <hold s> <seconds>
//
// The app's own way of reading and judging memory (process table, grouping, meter, alert state), once
// a second on one lab app. It only reads. Prints "<t> <MB> <quiet|rising|warned|falling> [WARN]".
enum AppLabMemory {
    static func run(_ a: [String]) -> Never {
        guard getuid() != 0, a.count == 4, let pid = Int32(a[0]), let mb = UInt64(a[1]), let hold = Double(a[2]), let secs = Double(a[3]), let id = ProcessTable.identity(of: pid),
              let b = AppGrouping.bundlePath(ofMainExecutable: ProcessTable.path(pid)), (NSDictionary(contentsOfFile: b + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String)?.hasPrefix("com.perflimiter.lab.") == true else { print("usage: --lab-memory <pid of a lab app> <MB> <hold> <seconds>"); exit(1) }
        let table = ProcessTable(), app = AppInstance(main: id, uid: getuid(), bundlePath: b), rule = MemoryAlertRule(threshold: .bytes(mb * 1_000_000), hold: hold), ram = ProcessInfo.processInfo.physicalMemory
        var meter = UseMeter(), state = MemoryAlertState(); let start = ProcessTable.now()
        while Double(ProcessTable.now() - start) / 1e9 < secs {
            let g = AppGrouping.assign(table.read(uid: getuid()), to: [app]).members, t = ProcessTable.now(), u = meter.add(g, at: t)[id]
            let warn = state.add(u?.footprint.map { MemoryReading(bytes: $0) }, rule: rule, installed: ram, now: Double(t) / 1e9)
            print(String(format: "%.1f %.0f %@%@", Double(t - start) / 1e9, Double(u?.footprint ?? 0) / 1e6, String(describing: state.phase).components(separatedBy: "(")[0], warn ? " WARN" : "")); fflush(stdout); sleep(1)
        }
        exit(0)
    }
}

// MARK: - the whole way: client, connection, session, engine, scheduler
//
//   com.perflimiter.helper --lab-xpc <pid of LabA> <pid of LabB>
//
// The real Session and Engine in one ordinary process, over a private connection nobody else can
// reach. Without root nothing but the caller's own processes can be changed, and only lab apps are named.
enum AppLabXPC {
    final class Door: NSObject, NSXPCListenerDelegate {
        var n: UInt64 = 0
        func listener(_ l: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
            n += 1; let s = Session(); s.connection = c; s.owner = RuleOwner(connection: n, uid: c.effectiveUserIdentifier)
            c.exportedInterface = NSXPCInterface(with: PerfLimiterHelperProtocol.self); c.exportedObject = s
            c.invalidationHandler = { [s] in s.closed = true; Engine.shared.appsOwnerGone(s.owner) }; c.resume(); return true
        }
    }
    final class Client {
        let c: NSXPCConnection
        init(_ e: NSXPCListenerEndpoint) { c = NSXPCConnection(listenerEndpoint: e); c.remoteObjectInterface = NSXPCInterface(with: PerfLimiterHelperProtocol.self); c.resume() }
        var p: PerfLimiterHelperProtocol { c.synchronousRemoteObjectProxyWithErrorHandler { print("FAIL connection: \($0)") } as! PerfLimiterHelperProtocol }
        func begin() -> (UInt64, String) { var r: (UInt64, String) = (0, "no answer"); p.beginAppRules(automatic: false) { r = ($0, $1) }; return r }
        func set(_ s: UInt64, _ rev: UInt64, _ rules: [AppRule], _ no: [String] = []) -> AppRulesStatus { var r = AppRulesStatus(); p.setAppRules(request: try! JSONEncoder().encode(AppRulesRequest(session: s, revision: rev, rules: rules, excluded: no))) { r = try! JSONDecoder().decode(AppRulesStatus.self, from: $0) }; return r }
        func status() -> AppRulesStatus { var r = AppRulesStatus(); p.appRules { r = try! JSONDecoder().decode(AppRulesStatus.self, from: $0) }; return r }
        func beat() { p.heartbeat { _ in } }
    }
    nonisolated(unsafe) static var failed = false
    static func check(_ ok: Bool, _ what: String) { if !ok { failed = true }; print((ok ? "  ok   " : "  FAIL ") + what); fflush(stdout) }

    static func run(_ a: [String]) -> Never {
        guard getuid() != 0, a.count == 2, let pa = Int32(a[0]), let pb = Int32(a[1]) else { print("usage: --lab-xpc <pid> <pid>"); exit(1) }
        signal(SIGPIPE, SIG_IGN)
        func target(_ pid: Int32) -> AppTarget? {
            guard let id = ProcessTable.identity(of: pid), let b = AppGrouping.bundlePath(ofMainExecutable: ProcessTable.path(pid)), let name = NSDictionary(contentsOfFile: b + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String else { return nil }
            return AppTarget(main: id, bundleID: name)
        }
        guard let A = target(pa), let B = target(pb), A.bundleID.hasPrefix("com.perflimiter.lab."), B.bundleID.hasPrefix("com.perflimiter.lab.") else { print("not lab apps"); exit(2) }
        func budget(_ c: Double) -> CPUBudget { try! CPUBudget.make(c, .cores, logicalCPUs: ProcessInfo.processInfo.activeProcessorCount).get() }
        func rule(_ t: AppTarget, _ c: Double, _ s: Double? = nil) -> AppRule { AppRule(target: t, budget: budget(c), seconds: s) }
        let door = Door(), listener = NSXPCListener.anonymous(); listener.delegate = door; listener.resume()
        DispatchQueue.global().async {
            func wait(_ s: Double, _ c: Client) { let end = Engine.uptime() + s; while Engine.uptime() < end { c.beat(); Thread.sleep(forTimeInterval: min(1, max(0.01, end - Engine.uptime()))) } }
            func use(_ s: AppRulesStatus, _ r: AppRule) -> Double { s.rules.first { $0.id == r.id }?.useCores ?? -1 }
            func state(_ s: AppRulesStatus, _ r: AppRule) -> AppRuleState? { s.rules.first { $0.id == r.id }?.state }
            func near(_ x: Double, _ w: Double) -> Bool { abs(x - w) <= max(0.1, w * 0.1) }
            let c1 = Client(listener.endpoint), c2 = Client(listener.endpoint)
            // refusals
            let (s1, why) = c1.begin(); check(s1 != 0, "a session for the person at the Mac \(why)")
            check(c2.begin().0 != 0, "another connection may take over while nothing is set"); let s2 = c1.begin().0; check(s2 != 0 && s2 != s1, "and the first one gets a new number back")
            check(c1.set(s1, 1, [rule(A, 1)]).problem != nil, "a request with the old number is refused")
            if let finder = ProcessTable().read(uid: getuid()).first(where: { $0.path.hasSuffix("/Finder.app/Contents/MacOS/Finder") }) {
                let r = rule(AppTarget(main: finder.id, bundleID: "com.apple.finder"), 1), st = c1.set(s2, 1, [r]); check(state(st, r) == .refused, "Finder is refused by the helper itself")
            }
            var wrong = A; wrong.bundleID = "com.example.other"; let r1 = rule(wrong, 1); check(state(c1.set(s2, 2, [r1]), r1) == .refused, "a wrong bundle identifier is refused")
            var old = A; old.main.startUsec ^= 1; let r2 = rule(old, 1); check(state(c1.set(s2, 3, [r2]), r2) == .appQuit, "a process number with another start time is refused")
            check(Engine.shared.limiter.isIdle, "nothing was slowed down by any of that")
            // two apps
            let a = rule(A, 0.5), b = rule(B, 1); check(c1.set(s2, 4, [a, b]).rules.allSatisfy { $0.state.isLive }, "two budgets accepted")
            check(c2.begin().0 == 0, "a second program cannot take over"); check(c2.status().rules.isEmpty, "and is not told which apps have a budget"); check(c1.set(s2, 3, []).problem != nil && !Engine.shared.limiter.isIdle, "an older request changes nothing")
            wait(7, c1); var st = c1.status(); check(near(use(st, a), 0.5) && near(use(st, b), 1), String(format: "measured %.2f and %.2f cores for 0.5 and 1", use(st, a), use(st, b)))
            check(!FileManager.default.contents(atPath: HoldFile.standardPath).map { String(decoding: $0, as: UTF8.self) }!.contains("Lab"), "the record on disk holds no app names")
            // the Mac-wide limit comes and goes (90 %: far above what is in use, so it slows nothing here)
            Engine.shared.limiter.configure(level: 90, confineToEfficiencyCores: false, extraExcluded: []); wait(3, c1); Engine.shared.limiter.stop(); wait(5, c1); st = c1.status()
            check(near(use(st, a), 0.5) && near(use(st, b), 1), String(format: "Mac limit on and off again: still %.2f and %.2f", use(st, a), use(st, b)))
            // never slow down
            check(state(c1.set(s2, 5, [a, b], ["LabA"]), a) == .refused, "an app put on the never list loses its budget at once"); check(state(c1.status(), b)?.isLive == true, "the other app keeps its own")
            // time limit
            let e = rule(A, 0.5, 3); _ = c1.set(s2, 6, [e, b]); wait(2, c1); check(state(c1.status(), e)?.isLive == true, "a 3 s budget is live after 2 s"); wait(2.6, c1); check(state(c1.status(), e) == .expired, "and over after 4.6 s")
            // the app quits
            kill(pb, SIGTERM); wait(2, c1); check(state(c1.status(), b) == .appQuit, "a budget ends when its app quits"); check(Engine.shared.limiter.isIdle, "nothing left to manage")
            // everything off
            let f = rule(A, 0.5); _ = c1.set(s2, 7, [f]); wait(2, c1); c2.p.releaseAll { _ in }; check(Engine.shared.limiter.isIdle && c1.status().session == 0, "“off” from elsewhere ends app budgets too"); check(c1.set(s2, 8, [f]).problem != nil, "a request sent before it is refused after it")
            // the engine is busy, as it is while a fan is being set
            Engine.shared.st.safeMode = true; var no: UInt64 = 9; c1.p.beginAppRules(automatic: true) { n, _ in no = n }; check(no == 0 && Engine.shared.st.safeMode, "after repeated crashes nothing starts by itself")
            let s0 = c1.begin().0; check(s0 != 0 && !Engine.shared.st.safeMode, "a person can still start a budget"); let h = rule(A, 0.5); _ = c1.set(s0, 1, [h]); wait(3, c1)
            Engine.shared.q.async { Thread.sleep(forTimeInterval: 4) }; usleep(50_000); let v = Engine.uptime()
            DispatchQueue.global().async { _ = c1.set(s0, 2, []) }; while !Engine.shared.limiter.isIdle, Engine.uptime() - v < 6 { usleep(1000) }
            check(Engine.uptime() - v < 0.5, String(format: "released after %.0f ms while the engine was busy for 4 s", (Engine.uptime() - v) * 1000)); let w = Engine.uptime(); c1.beat(); check(Engine.uptime() - w < 0.5, "and checking in did not wait"); wait(4.5, c1)
            // an older list that is still waiting must not bring back an app released after it
            Engine.shared.q.async { Thread.sleep(forTimeInterval: 1.5) }; usleep(50_000); DispatchQueue.global().async { _ = c1.set(s0, 3, [h]) }; usleep(100_000)
            DispatchQueue.global().async { _ = c1.set(s0, 4, []) }; usleep(100_000); Engine.shared.q.async { Thread.sleep(forTimeInterval: 1.5) }
            var back = false; let z = Engine.uptime(); while Engine.uptime() - z < 3.6 { if !Engine.shared.limiter.isIdle { back = true }; usleep(2000) }; check(!back && c1.status().revision == 4, "an older list, taken late, does not limit a released app again")
            // a second program checks in right after the owner, each time
            _ = c1.set(s0, 5, [h]); let y = Engine.uptime(); while Engine.uptime() - y < 17 { c1.beat(); c2.beat(); usleep(1_000_000) }; check(state(c1.status(), h)?.isLive == true, "another program's sign of life does not hide the owner's"); _ = c1.set(s0, 6, []); wait(0.2, c1)
            // the client disappears
            let s3 = c1.begin().0; _ = c1.set(s3, 1, [rule(A, 0.5)]); wait(2, c1); let t = Engine.uptime(); c1.c.invalidate(); while !Engine.shared.limiter.isIdle, Engine.uptime() - t < 5 { usleep(1000) }
            check(Engine.shared.limiter.isIdle, String(format: "client gone: released after %.0f ms", (Engine.uptime() - t) * 1000))
            // the client is silent
            let s4 = c2.begin().0; _ = c2.set(s4, 1, [rule(A, 0.5)]); let u = Engine.uptime(); while !Engine.shared.limiter.isIdle, Engine.uptime() - u < 20 { usleep(20_000) }
            check(Engine.shared.limiter.isIdle, String(format: "client silent: released after %.1f s", Engine.uptime() - u))
            print(failed ? "FAIL" : "PASS"); exit(failed ? 1 : 0)
        }
        dispatchMain()
    }
}
