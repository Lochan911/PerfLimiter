// com.perflimiter.helper — root LaunchDaemon. Talks to PerfLimiter.app / plctl over XPC.
import Foundation
import IOKit
import IOKit.pwr_mgt
import Darwin
import SystemConfiguration
import PerfLimiterShared

setvbuf(stdout, nil, _IOLBF, 0)
let argv = CommandLine.arguments
if argv.count >= 3, argv[1] == "--watchdog", let p = Int32(argv[2]) {
    Watchdog.runChild(parent: p)
}
if argv.count >= 2, argv[1] == "--recover" {
    // Used by the uninstaller: resume anything paused, then undo every journaled change that is
    // still ours (ownership-checked, verified). Exit status 3 = something could not be restored.
    Journal.recover(reason: "--recover")
    let core = ControlCoordinator(adapters: [GPUCapAdapter(), PowerModeAdapter(.ac), PowerModeAdapter(.battery)] + HelperAdapters.fans(),
                                  store: FileJournalStore(path: PL.journalPath), log: { Log.write("recover: \($0)") })
    core.start()
    let r = core.turnOff(reason: "--recover", to: .disabled)
    if let d = FileManager.default.contents(atPath: PL.statePath),
       let st = try? JSONDecoder().decode(PersistedState.self, from: d) {
        if st.gpuApplied { GPUCap.remove() }                 // helper 1.x leftovers
        if st.lpmApplied, PowerMode.isLow { PowerMode.set(st.savedPowerMode ?? PowerMode.Values(ac: 0, battery: 0)) }
    }
    for i in r.pending { print("restore pending: \(i.key) — \(i.outcome)") }
    exit(core.ownedCount == 0 ? 0 : 3)
}
if argv.count >= 2, argv[1] == "--selftest-core" {
    // Developer self-test of the REAL adapters. As root it applies a 50 % GPU cap for two seconds
    // and gives it back; without root every write is refused by macOS, and the test checks that
    // this is reported as a failure and leaves nothing behind. Journal goes to a temp file.
    let path = NSTemporaryDirectory() + "perflimiter-selftest-\(getpid()).json"
    let gpu = GPUCapAdapter(), ac = PowerModeAdapter(.ac), batt = PowerModeAdapter(.battery)
    let core = ControlCoordinator(adapters: [gpu, ac, batt], store: FileJournalStore(path: path), log: { print("  core: \($0)") })
    core.start()
    func snap(_ label: String) {
        let g = (try? gpu.readBack())?.value.description ?? "unreadable"
        let v = PowerMode.read()
        print("\(label.padding(toLength: 26, withPad: " ", startingAt: 0)) GPU target: \(g)   energy mode ac=\(v.ac.map(String.init) ?? "-") battery=\(v.battery.map(String.init) ?? "-")")
    }
    print("running as \(getuid() == 0 ? "root" : "an ordinary user (writes will be refused by macOS)")")
    snap("before")
    let before = (try? gpu.readBack())?.value, modeBefore = PowerMode.read()
    let t = core.beginSession()!
    let watts = ChipInfo.current.estimatedGPUPeakWatts * 0.5
    let g = core.apply(Keys.gpu, .number((watts * 1000).rounded()), token: t)
    let m = argv.contains("--lpm") ? core.apply(Keys.lpmAC, .number(1), token: t) : ApplyOutcome.skipped("not requested (--lpm)")
    print("apply GPU cap \(Int(watts)) W → \(g)\napply Low Power (ac) → \(m)")
    snap("while managing")
    let hold = argv.firstIndex(of: "--hold").flatMap { $0 + 1 < argv.count ? Double(argv[$0 + 1]) : nil } ?? 2
    var slept = 0.0
    while slept < hold { Thread.sleep(forTimeInterval: 1); slept += 1; _ = core.observe() }   // keep-alive, as the helper does
    let r = core.turnOff(reason: "selftest")
    for i in r.items { print("restore \(i.key): \(i.outcome)") }
    snap("after Off")
    try? FileManager.default.removeItem(atPath: path)
    let same = (try? gpu.readBack())?.value == before && PowerMode.read() == modeBefore
    let ok = same && r.clean && core.ownedCount == 0
    print(ok ? "PASS: state after Off equals state before; nothing left owned." : "FAIL")
    exit(ok ? 0 : 1)
}
if argv.count >= 4, argv[1] == "--selftest-duty", let lvl = Int(argv[2]), let secs = Double(argv[3]) {
    // Developer self-test: runs only the CPU budget loop, as the current user, then releases.
    // Unprivileged it can only pause the caller's own processes. Journal goes to the scratch dir.
    let c = DutyCycler()
    c.configure(level: lvl, confineToEfficiencyCores: argv.contains("--ecores"), extraExcluded: [])
    for i in 0..<Int(secs) {
        Thread.sleep(forTimeInterval: 1)
        let s = c.snapshot()
        print(String(format: "t=%2ds total=%5.2f cores budget=%5.2f f=%.2f  %@", i + 1, c.lastTotalUsage,
                     Double(lvl) / 100 * Double(ProcessInfo.processInfo.activeProcessorCount), s.fraction, s.names.joined(separator: ",")))
    }
    c.stop()
    print("released")
    exit(0)
}
guard getuid() == 0 else {
    FileHandle.standardError.write(Data("com.perflimiter.helper must run as root (it is started by launchd).\n".utf8))
    exit(1)
}

Log.write("Helper \(PL.helperVersion) starting")
Engine.shared.start()

// MARK: XPC

final class Session: NSObject, PerfLimiterHelperProtocol {
    weak var connection: NSXPCConnection?
    var isApp = false
    var saidGoodbye = false

    func status(reply: @escaping (Data) -> Void) { reply(Engine.shared.status().json()) }
    func apply(config: Data, reply: @escaping (Data) -> Void) {
        guard let c = LimitConfig.from(config) else { reply(Engine.shared.status().json()); return }
        reply(Engine.shared.apply(c).json())
    }
    func releaseAll(reply: @escaping (Data) -> Void) { reply(Engine.shared.releaseAll(reason: "requested").json()) }
    func beginSession(minutes: Int, reply: @escaping (UInt64) -> Void) { reply(Engine.shared.begin(minutes: minutes)) }
    func retryRestore(reply: @escaping (Data) -> Void) { reply(Engine.shared.retryRestore().json()) }
    func giveUpRestore(field: String, scope: String, reply: @escaping (Data) -> Void) {
        // Only keys of controls this helper owns are accepted; nothing is derived from the strings.
        let key = FieldKey(field, scope: scope)
        guard Keys.all.contains(key) else { reply(Engine.shared.status().json()); return }
        reply(Engine.shared.giveUp(key).json())
    }
    func heartbeat(reply: @escaping (Bool) -> Void) {
        if !isApp { isApp = true; Engine.shared.appConnected() }
        Engine.shared.heartbeat()
        reply(true)
    }
    func appWillQuit(reply: @escaping (Bool) -> Void) { saidGoodbye = true; reply(true) }
    func powermetricsSnapshot(reply: @escaping (String) -> Void) {
        DispatchQueue.global().async {
            reply(run("/usr/bin/powermetrics", ["-i", "1000", "-n", "1", "--samplers", "cpu_power,gpu_power,ane_power"]))
        }
    }
    func telemetry(reply: @escaping (Data) -> Void) {
        TelemetryService.q.async {
            TelemetryService.monitor.cpuCounterTrusted = CPUPowerStream.shared.counterSettled
            var sample = TelemetryService.monitor.sample()
            sample.gpuCapW = Engine.shared.heldGPUCapW
            if let w = CPUPowerStream.shared.current(counterW: sample.cpuPowerEstimated ? 0 : sample.cpuPowerW) {
                sample.cpuPowerW = w; sample.cpuPowerEstimated = false
            }
            reply((try? JSONEncoder().encode(sample)) ?? Data())
        }
    }
    func shutdown(reply: @escaping (Bool) -> Void) {
        Engine.shared.shutdown(persistDisabled: true)
        CPUPowerStream.shared.stop()
        reply(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { exit(0) }
    }
    func restart(reply: @escaping (Bool) -> Void) {
        Engine.shared.shutdown(persistDisabled: false)
        CPUPowerStream.shared.stop()
        reply(true)
        // KeepAlive makes launchd start us again; start() reapplies the saved limits.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { exit(0) }
    }
}

enum TelemetryService {
    static let q = DispatchQueue(label: "telemetry")
    static let monitor = TelemetryMonitor()
}

/// Who may talk to the helper at all: root, the person logged in at this Mac, or an
/// administrator. Another ordinary account (a guest, a background login) may not change the
/// limits of the person using the Mac.
func mayControl(uid: uid_t) -> Bool {
    if uid == 0 { return true }
    var consoleUID: uid_t = 0
    if let name = SCDynamicStoreCopyConsoleUser(nil, &consoleUID, nil) as String?, name != "loginwindow", consoleUID == uid { return true }
    guard let pw = getpwuid(uid), let admin = getgrnam("admin") else { return false }
    var groups = [Int32](repeating: 0, count: 128)
    var n = Int32(groups.count)
    _ = getgrouplist(pw.pointee.pw_name, Int32(bitPattern: pw.pointee.pw_gid), &groups, &n)
    return groups.prefix(Int(max(n, 0))).contains(Int32(bitPattern: admin.pointee.gr_gid))
}

final class ListenerDelegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        guard mayControl(uid: c.effectiveUserIdentifier) else {
            Log.write("Refused a connection from uid \(c.effectiveUserIdentifier): not the logged-in user or an administrator.")
            return false
        }
        // Only our own signed binaries may connect (ad-hoc signatures carry the identifier).
        c.setCodeSigningRequirement("identifier \"\(PL.appBundleID)\" or identifier \"\(PL.ctlIdentifier)\"")
        let s = Session()
        s.connection = c
        c.exportedInterface = NSXPCInterface(with: PerfLimiterHelperProtocol.self)
        c.exportedObject = s
        c.invalidationHandler = { [s] in
            if s.isApp { Engine.shared.appDisconnected(clean: s.saidGoodbye) }
        }
        c.resume()
        return true
    }
}

let delegate = ListenerDelegate()
let listener = NSXPCListener(machServiceName: PL.machService)
listener.delegate = delegate
listener.resume()

// MARK: Sleep / wake

var rootPort: io_connect_t = 0
var notifier: io_object_t = 0
var notifyPort: IONotificationPortRef?
rootPort = IORegisterForSystemPower(nil, &notifyPort, { _, _, messageType, messageArgument in
    switch messageType {
    case 0xE000_0270:
        IOAllowPowerChange(rootPort, Int(bitPattern: messageArgument))
    case 0xE000_0280:
        Engine.shared.willSleep()
        IOAllowPowerChange(rootPort, Int(bitPattern: messageArgument))
    case 0xE000_0300:
        Log.write("System woke — re-applying")
        Engine.shared.didWake()
    default: break
    }
}, &notifier)
if let np = notifyPort {
    CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(np).takeUnretainedValue(), .defaultMode)
}

// MARK: Signals — always leave the Mac unthrottled on the way out.

var _signalSources: [DispatchSourceSignal] = []

for sig in [SIGTERM, SIGINT, SIGHUP] {
    signal(sig, SIG_IGN)
    let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    src.setEventHandler {
        Log.write("Signal \(sig) — releasing live limits and exiting")
        Engine.shared.shutdown(persistDisabled: false)
        CPUPowerStream.shared.stop()
        exit(0)
    }
    src.resume()
    _signalSources.append(src)
}
RunLoop.main.run()
