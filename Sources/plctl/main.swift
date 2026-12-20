// plctl — command-line client for the PerfLimiter helper.
//   plctl status                 show requested + applied limits
//   plctl set [--cpu N] [--gpu N] [--link] [--no-lpm] [--no-duty]   apply limits (N = 0…100, step 10)
//   plctl off                    let macOS manage (removes everything)
//   plctl watch [seconds] [--helper]  live telemetry (--helper: sampled by the root helper, includes CPU watts)
//   plctl pm                     one powermetrics sample, taken by the root helper
//   plctl chip                   what this Mac has and which controls exist
//   plctl restart                restart the helper the way a reboot does (limits are reapplied)
//   plctl shutdown               release everything and stop the helper (used by the uninstaller)
import Foundation
import PerfLimiterShared

setvbuf(stdout, nil, _IOLBF, 0)
let args = Array(CommandLine.arguments.dropFirst())
let cmd = args.first ?? "status"

func helper() -> PerfLimiterHelperProtocol {
    let c = NSXPCConnection(machServiceName: PL.machService, options: .privileged)
    c.remoteObjectInterface = NSXPCInterface(with: PerfLimiterHelperProtocol.self)
    c.resume()
    return c.remoteObjectProxyWithErrorHandler { e in
        print("Cannot reach the helper (\(e.localizedDescription)). Is it installed? Open PerfLimiter and click Install Helper.")
        exit(2)
    } as! PerfLimiterHelperProtocol
}

func wait<T>(_ body: (@escaping (T) -> Void) -> Void) -> T {
    let sem = DispatchSemaphore(value: 0)
    var out: T?
    body { out = $0; sem.signal() }
    if sem.wait(timeout: .now() + 15) == .timedOut { print("Helper did not answer."); exit(3) }
    return out!
}

func show(_ s: HelperStatus) {
    let c = s.config
    print("Limits:    \(s.applied ? "ON" : "OFF — macOS manages")\(s.safeMode ? "  (safe mode)" : "")")
    print("Requested: CPU \(c.effectiveCPU)%  GPU \(c.effectiveGPU)%\(c.linked ? "  (linked)" : "")  GPU 100% = \(Int(c.gpuReferenceWatts)) W")
    print("GPU cap:   \(s.gpuCapW.map { String(format: "%.1f W", $0) } ?? "none")   Low Power Mode: \(s.lowPowerMode ? "on" : "off")")
    if !s.throttledProcesses.isEmpty { print("Throttled: \(s.throttledProcesses.joined(separator: ", "))") }
    for m in s.mechanisms {
        let tag = m.kind == .real ? "real" : m.kind == .approximate ? "approx" : "n/a"
        print(String(format: "  [%@] %-6@ %-30@ %@", m.active ? "x" : " ", tag, m.title, m.detail))
    }
    if !s.lastEvent.isEmpty { print("Last event: \(s.lastEvent)") }
}

func value(_ flag: String) -> Int? {
    guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
    return Int(args[i + 1])
}

switch cmd {
case "status":
    show(HelperStatus.from(wait { helper().status(reply: $0) })!)
case "set":
    var c = HelperStatus.from(wait { helper().status(reply: $0) })!.config
    c.enabled = true
    if let v = value("--cpu") { c.cpuLevel = v }
    if let v = value("--gpu") { c.gpuLevel = v }
    if let v = value("--gpu-ref") { c.gpuReferenceWatts = Double(v) }
    if args.contains("--link") { c.linked = true; if let v = value("--cpu") ?? value("--gpu") { c.cpuLevel = v } }
    if args.contains("--unlink") { c.linked = false }
    if args.contains("--no-lpm") { c.lowPowerModeAtOrBelow = nil }
    if let v = value("--lpm-at") { c.lowPowerModeAtOrBelow = v }
    if args.contains("--no-duty") { c.dutyCycleEnabled = false }
    if args.contains("--duty") { c.dutyCycleEnabled = true }
    show(HelperStatus.from(wait { helper().apply(config: c.json(), reply: $0) })!)
case "off":
    show(HelperStatus.from(wait { helper().releaseAll(reply: $0) })!)
case "pm":
    print(wait { helper().powermetricsSnapshot(reply: $0) })
case "shutdown":
    _ = wait { helper().shutdown(reply: $0) }
    print("Helper released everything and stopped.")
case "restart":
    _ = wait { helper().restart(reply: $0) }
    print("Helper restarting (same path as after a reboot)…")
case "chip":
    let c = ChipInfo.current
    print("\(c.name) (\(c.modelID)) · \(c.performanceCores)P + \(c.efficiencyCores)E cores · \(c.gpuCores)-core GPU (\(c.gpuDriver)) · \(Int(c.memoryGB.rounded())) GB")
    print("GPU power cap: \(c.hasGPUPowerCap ? "available" : "not available (read-only)") · Neural Engine: \(c.hasNeuralEngine ? "present (read-only)" : "none") · SMC power: \(c.hasSMCPower ? "yes" : "no") · fans: \(c.fanCount)")
    print("Low Power Mode: \(FileManager.default.isExecutableFile(atPath: "/usr/bin/pmset") ? "pmset present" : "no pmset") · GPU 100 % estimate: \(Int(c.estimatedGPUPeakWatts)) W")
case "watch":
    let secs = Double(args.count > 1 ? args[1] : "10") ?? 10
    let m = TelemetryMonitor()
    let viaHelper = args.contains("--helper")
    let h = viaHelper ? helper() : nil
    let start = Date()
    print("  time   CPU%  cores  CPU W   GPU%  GPU W  cap W   ANE W  P-MHz  GPU-MHz  SoC°C  chipW   sysW")
    while Date().timeIntervalSince(start) < secs {
        Thread.sleep(forTimeInterval: 1)
        var s = m.sample()
        if let h, let d = Optional(wait { h.telemetry(reply: $0) }),
           let r = try? JSONDecoder().decode(TelemetrySample.self, from: d) { s = r }
        print(String(format: "%5.0fs  %5.1f  %5.1f  %5.1f  %5.1f  %5.1f  %5@  %5.2f  %5.0f  %7.0f  %5.1f  %5.1f  %5.1f",
                     Date().timeIntervalSince(start), s.cpuUsage * 100, s.cpuUsage * Double(s.totalCores), s.cpuPowerW,
                     s.gpuUsage * 100, s.gpuPowerW, s.gpuCapW.map { String(format: "%.1f", $0) } ?? "none",
                     s.anePowerW, s.pClusterMHz, s.gpuMHz, s.socTempC, s.socPowerW, s.systemPowerW))
    }
default:
    print("usage: plctl status | set [--cpu N] [--gpu N] [--link] | off | watch [s] [--helper] | pm | chip | restart | shutdown")
}
exit(0)
