// plctl — command-line client for the PerfLimiter helper.
//   plctl status                 show requested + applied limits
//   plctl set [--cpu N] [--gpu N] [--link] [--no-lpm] [--no-duty]   apply limits (N = 0…100, step 10)
//   plctl off                    let macOS manage (removes everything, verifies, reports)
//   plctl retry                  try unfinished restores again
//   plctl selftest               run the restore tests on pretend hardware (changes nothing)
//       set --minutes N          how long the helper may keep managing without the app (default 60)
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
    if let fields = s.fields {
        print("State:     \(s.coreMode ?? "?")\(s.leaseSeconds.map { String(format: "  (authorization: %.0f s left)", $0) } ?? "")")
        for f in fields {
            func t(_ v: ControlValue?) -> String { v.map { "\($0)" } ?? "—" }
            print("  \(f.title.padding(toLength: 30, withPad: " ", startingAt: 0)) \(f.state.rawValue.padding(toLength: 15, withPad: " ", startingAt: 0)) original \(t(f.original))  requested \(t(f.requested))  applied \(t(f.applied))  [\(f.capability.rawValue): \(f.method)]")
            if !f.note.isEmpty { print("      \(f.note)") }
        }
    }
    if let r = s.rejected { print("Rejected:  \(r)") }
    if !s.lastEvent.isEmpty { print("Last event: \(s.lastEvent)") }
}

/// --fan 3000 = fixed speed in RPM, --fan auto = macOS manages the fans.
func applyFanFlag(_ c: inout LimitConfig) {
    guard let i = args.firstIndex(of: "--fan"), i + 1 < args.count else { return }
    c.fanRPM = args[i + 1] == "auto" ? nil : Int(args[i + 1])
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
    // An explicit command opens a new management session; the helper ignores anything older.
    let gen: UInt64 = wait { helper().beginSession(minutes: value("--minutes") ?? 60, reply: $0) }
    guard gen != 0 else { print("The helper refused to start managing (see: plctl status)."); exit(4) }
    c.session = gen
    if let v = value("--cpu") { c.cpuLevel = v }
    if let v = value("--gpu") { c.gpuLevel = v }
    if let v = value("--gpu-ref") { c.gpuReferenceWatts = Double(v) }
    if args.contains("--link") { c.linked = true; if let v = value("--cpu") ?? value("--gpu") { c.cpuLevel = v } }
    if args.contains("--unlink") { c.linked = false }
    // --automatic: send the request the way Optimize does (it may not take back a hand-changed control).
    c.automatic = args.contains("--automatic") ? true : nil
    if args.contains("--no-lpm") { c.lowPowerModeAtOrBelow = nil }
    applyFanFlag(&c)
    if let v = value("--lpm-at") { c.lowPowerModeAtOrBelow = v }
    if args.contains("--no-duty") { c.dutyCycleEnabled = false }
    if args.contains("--duty") { c.dutyCycleEnabled = true }
    show(HelperStatus.from(wait { helper().apply(config: c.json(), reply: $0) })!)
case "off":
    show(HelperStatus.from(wait { helper().releaseAll(reply: $0) })!)
case "prefs":
    // Store slider positions without switching anything on (what the app does while it is off).
    var c = HelperStatus.from(wait { helper().status(reply: $0) })!.config
    guard !c.enabled else { print("Limits are on; use: plctl set"); exit(6) }
    if let v = value("--cpu") { c.cpuLevel = v }
    if let v = value("--gpu") { c.gpuLevel = v }
    if args.contains("--unlink") { c.linked = false }
    applyFanFlag(&c)
    show(HelperStatus.from(wait { helper().apply(config: c.json(), reply: $0) })!)
case "fans":
    // Read-only: what the fans are doing now.
    let all = Fans.driver.all
    if all.isEmpty { print("This Mac reports no controllable fans.") }
    for f in all {
        print(String(format: "Fan %d: %@  now %.0f RPM  target %.0f RPM  range %.0f–%.0f RPM", f.index + 1,
                     f.isManual ? "fixed speed" : "managed by macOS", f.actualRPM, f.targetRPM, f.minRPM, f.maxRPM))
    }
case "fan-probe":
    // Read-only: which fan keys this Mac's SMC has, and their current values.
    let smc = SMC.shared
    print("Fans reported: \(smc.fanCount)")
    var keys = ["FNum", "Ftst", "FS! "]
    for i in 0..<max(smc.fanCount, 1) { for suffix in ["Ac", "Mn", "Mx", "Tg", "Md", "md", "Sf", "St", "Dc"] { keys.append("F\(i)\(suffix)") } }
    for k in keys {
        if let r = smc.read(k) {
            let hex = r.bytes.map { String(format: "%02x", $0) }.joined()
            print("  \(k)  type '\(r.type)'  bytes \(hex)  value \(smc.float(k).map { String(format: "%.1f", $0) } ?? "—")")
        } else { print("  \(k)  (not present)") }
    }

case "battery":
    // Read-only battery page for the terminal. Charge, capacity, cycles and condition are four separate facts.
    var b = BatteryReader.read()
    if b.facts.hasBattery, let official = BatteryReader.officialHealth() {
        b.facts.condition = official.condition
        if let c = official.maxCapacityPercent { b.facts.maxCapacityPercent = c; b.capacitySource = "macOS System Information" }
    }
    let f = b.facts
    guard f.hasBattery else { print(BatteryAdvisor.advise(f).headline); break }
    func pct(_ v: Double?) -> String { v.map { "\(Int($0.rounded())) %" } ?? "not reported" }
    print("Model:            \(f.modelIdentifier)\(ModelReferenceTable.bundled.lookup(f.modelIdentifier).map { " — \($0.label)" } ?? " — not in the bundled table")")
    print("Charge now:       \(pct(f.chargePercent))")
    print("Maximum capacity: \(pct(f.maxCapacityPercent)) of new  (\(b.capacitySource))")
    print("Cycle count:      \(f.cycleCount.map(String.init) ?? "not reported")")
    print("Condition (macOS): \(f.condition == .normal ? "Normal" : f.condition == .serviceRecommended ? "Service Recommended" : "not reported")")
    print("Power source:     \(b.onAC ? "power adapter\(b.adapterWatts.map { " (rated \($0) W — a rating, not the draw)" } ?? "")" : "battery")\(b.isCharging ? ", charging" : b.onAC ? ", not charging" : "")")
    print("Battery power:    \(b.batteryWatts.map { abs($0) < 0.05 ? "0 W (idle)" : String(format: "%.1f W %@", abs($0), $0 > 0 ? "into the battery" : "out of the battery") } ?? "not reported")")
    print("Time estimate:    \(b.minutesRemaining.map { "\($0 / 60) h \($0 % 60) min \(b.onAC ? "to full" : "remaining")" } ?? (b.onAC ? "none (on adapter)" : "calculating or unknown"))")
    let a = BatteryAdvisor.advise(f)
    print("\n\(a.headline)\n\(a.detail)")
    if let c = a.cycleLine { print(c) }
    if a.showServiceLink { print("Apple service: \(BatteryAdvice.serviceURL)") }
    if let ref = b.cycleReferenceFromBattery, let t = ModelReferenceTable.bundled.lookup(f.modelIdentifier), ref != t.cycleReference {
        print("Note: the battery itself reports a design cycle count of \(ref), which differs from Apple's table (\(t.cycleReference)).")
    }
case "retry":
    show(HelperStatus.from(wait { helper().retryRestore(reply: $0) })!)
case "selftest":
    // The restore invariant on pretend hardware. Touches nothing on this Mac.
    let hw = FakeAdapter("display.brightness", scope: "fake", hardware: .number(72), title: "Brightness", unit: "%")
    hw.ceilingOnly = true
    let core = ControlCoordinator(adapters: [hw], store: MemoryJournalStore(), clock: VirtualClock())
    core.start()
    let t = core.beginSession()!
    _ = core.apply(hw.descriptor.key, .number(55), token: t)
    hw.hardware = .number(68)
    core.observe()
    let r = core.turnOff(reason: "selftest")
    let ok = hw.hardware == .number(68) && r.clean && core.ownedCount == 0
    print(ok ? "selftest passed: 72 → 55 → you set 68 → Off kept 68, nothing left owned." : "selftest FAILED")
    exit(ok ? 0 : 1)
case "display":
    // Read-only: what the brightness control can see on this Mac.
    let ad = BuiltinBrightnessAdapter()
    print("Built-in display brightness: \((try? ad.read())?.value.description ?? "unreadable") %  ·  control: \(ad.probe().rawValue)  ·  \(ad.descriptor.method)")
case "brightness-check":
    // REAL display test of "your manual change wins" (brief T04), scaled to the current level.
    // It dims the built-in display by 10 points for a few seconds, twice, and puts it back.
    let ad = BuiltinBrightnessAdapter()
    guard ad.probe().isWritable, let d = DisplayBrightness.builtin, let b0 = (try? ad.read())?.value.number, b0 >= 25 else {
        print("Not run: built-in display brightness is not controllable here, or it is below 25 %."); exit(5)
    }
    let path = NSTemporaryDirectory() + "perflimiter-brightness-check-\(getpid()).json"
    let core = ControlCoordinator(adapters: [ad], store: FileJournalStore(path: path))
    core.start()
    func now() -> String { String(format: "%.1f %%", DisplayBrightness.percent(d) ?? -1) }
    var ok = true
    print("original                         \(now())")
    // Case 1: ceiling, then a manual change, then Off → the manual value must stay.
    var t = core.beginSession()!
    print("ceiling \(Int(b0 - 10)) %  → \(core.apply(BuiltinBrightnessAdapter.key, .number(b0 - 10), token: t))   read back \(now())")
    Thread.sleep(forTimeInterval: 1.5)
    DisplayBrightness.set(d, percent: b0 - 4)             // stands in for the person's hand on the brightness key
    Thread.sleep(forTimeInterval: 0.5)
    for e in core.observe() { print("observe: \(e.text)") }
    var r = core.turnOff(reason: "check")
    let kept = DisplayBrightness.percent(d) ?? -1
    print("manual change to \(Int(b0 - 4)) %, then Off → \(r.items.map { "\($0.outcome)" })   now \(now())")
    ok = ok && abs(kept - (b0 - 4)) <= 1 && r.clean && core.ownedCount == 0
    DisplayBrightness.set(d, percent: b0)                 // the test's own manual change is undone by the test
    Thread.sleep(forTimeInterval: 0.5)
    // Case 2: no manual change → the original comes back.
    t = core.beginSession()!
    print("ceiling \(Int(b0 - 10)) %  → \(core.apply(BuiltinBrightnessAdapter.key, .number(b0 - 10), token: t))   read back \(now())")
    Thread.sleep(forTimeInterval: 1.5)
    r = core.turnOff(reason: "check")
    let back = DisplayBrightness.percent(d) ?? -1
    print("Off with no manual change → \(r.items.map { "\($0.outcome)" })   now \(now())")
    ok = ok && abs(back - b0) <= 1 && r.clean && core.ownedCount == 0
    try? FileManager.default.removeItem(atPath: path)
    print(ok ? "PASS: manual change kept; original restored; nothing left owned." : "FAIL")
    exit(ok ? 0 : 1)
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
    print("usage: plctl status | set [--cpu N] [--gpu N] [--link] [--fan RPM|auto] | off | fans | watch [s] [--helper] | pm | chip | restart | shutdown")
}
exit(0)
