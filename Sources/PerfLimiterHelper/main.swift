// com.perflimiter.helper — root LaunchDaemon. Talks to PerfLimiter.app / plctl over XPC.
import Foundation
import IOKit
import IOKit.pwr_mgt
import Darwin
import PerfLimiterShared

setvbuf(stdout, nil, _IOLBF, 0)
let argv = CommandLine.arguments
if argv.count >= 3, argv[1] == "--watchdog", let p = Int32(argv[2]) {
    Watchdog.runChild(parent: p)
}
if argv.count >= 2, argv[1] == "--recover" {
    // Used by the uninstaller: resume anything paused, remove our GPU cap, restore Low Power Mode.
    Journal.recover(reason: "--recover")
    if let d = FileManager.default.contents(atPath: PL.statePath),
       let st = try? JSONDecoder().decode(PersistedState.self, from: d) {
        if st.gpuApplied { GPUCap.remove() }
        if st.lpmApplied { PowerMode.set(st.savedPowerMode ?? PowerMode.Values(ac: 0, battery: 0)) }
    }
    exit(0)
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
    func heartbeat(reply: @escaping (Bool) -> Void) {
        if !isApp { isApp = true; Engine.shared.appConnected() }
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
            var sample = TelemetryService.monitor.sample()
            sample.gpuCapW = Engine.shared.heldGPUCapW
            if let w = CPUPowerStream.shared.current() { sample.cpuPowerW = w; sample.cpuPowerEstimated = false }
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

final class ListenerDelegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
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
