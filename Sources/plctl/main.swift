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
// Asking for help never changes anything, whatever command it is added to.
let cmd = args.contains("--help") || args.contains("-h") ? "help" : args.first ?? "status"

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
    if sem.wait(timeout: .now() + 45) == .timedOut { print("Helper did not answer."); exit(3) }
    return out!
}

func show(_ s: HelperStatus) {
    let c = s.config
    print("Limits:    \(s.applied ? "ON" : c.wantsOverclock ? "OFF — Sustained performance is on" : c.wantsFixedFans || c.gpuMemoryMB != nil ? "OFF — held: \([c.wantsFixedFans ? "fans" : nil, c.gpuMemoryMB.map { "GPU memory \($0 / 1024) GB" }].compactMap { $0 }.joined(separator: ", "))" : "OFF — macOS manages")\(s.safeMode ? "  (safe mode)" : "")")
    print("Requested: CPU \(c.effectiveCPU)%  GPU \(c.effectiveGPU)%\(c.linked ? "  (linked)" : "")  GPU 100% = \(Int(c.gpuReferenceWatts)) W")
    if let n = s.appBudgetCount, n > 0 { print("Apps:      \(n) app budget\(n == 1 ? "" : "s") set in PerfLimiter (plctl off ends \(n == 1 ? "it" : "them") too)") }
    print("GPU cap:   \(s.gpuCapW.map { String(format: "%.1f W", $0) } ?? "none")   Low Power Mode: \(ProcessInfo.processInfo.isLowPowerModeEnabled ? "on" : s.lowPowerMode ? "off now, set for the other power source" : "off")")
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

/// 3000 = one fixed speed in RPM for every fan, 3000,2400 = one speed per fan (in the order
/// `plctl fans` lists them), auto = macOS manages the fans.
func setFans(_ c: inout LimitConfig, from text: String) {
    c.clearFanRequest()
    if text == "auto" { return }
    let parts = text.split(separator: ",").map { Int($0.trimmingCharacters(in: .whitespaces)) }
    guard !parts.isEmpty, !parts.contains(nil) else { print("The fans need a speed in RPM, a list such as 3000,2400, or auto."); exit(1) }
    if parts.count == 1 { c.fanRPM = parts[0] } else { c.fanRPMs = parts.compactMap { $0 } }
}
func applyFanFlag(_ c: inout LimitConfig) {
    guard let i = args.firstIndex(of: "--fan"), i + 1 < args.count else { return }
    setFans(&c, from: args[i + 1])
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
    c.enabled = true; c.overclock = nil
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
    show(HelperStatus.from(wait { helper().apply(config: c.json(), reply: $0) })!)
case "fan":
    // The fans by themselves: a fixed speed (or auto) without touching the CPU and GPU limits.
    guard args.count >= 2 else { print("usage: plctl fan RPM | RPM,RPM | auto  [--minutes M]"); exit(1) }
    var c = HelperStatus.from(wait { helper().status(reply: $0) })!.config
    setFans(&c, from: args[1])
    c.overclock = nil
    guard c.wantsManaging else {
        // Nothing left to hold: give everything back.
        show(HelperStatus.from(wait { helper().releaseAll(reply: $0) })!); break
    }
    let gen: UInt64 = wait { helper().beginSession(minutes: value("--minutes") ?? 60, reply: $0) }
    guard gen != 0 else { print("The helper refused to start managing (see: plctl status)."); exit(4) }
    c.session = gen
    c.automatic = nil
    show(HelperStatus.from(wait { helper().apply(config: c.json(), reply: $0) })!)
case "gpu-memory":
    // How much of the shared memory the GPU may use. `now` prints only what a new program gets.
    let what = args.count > 1 ? args[1] : "info"
    if what == "now" { print(GPUMemory.budgetMB); break }
    let before = HelperStatus.from(wait { helper().status(reply: $0) })!
    guard let r = before.gpuMemoryRange else { print("Not available: this helper is too old, or this macOS has no such setting."); exit(5) }
    if what == "info" {
        print("macOS allows:  \(r.defaultMB) of \(r.totalMB) MB\nset now:       \(before.gpuMemoryLimitMB.map { $0 == 0 ? "nothing (macOS decides)" : "\($0) MB" } ?? "?")")
        print("a new program gets \(GPUMemory.budgetMB) MB; in use by the GPU: \(GPUMemory.inUseMB.map { "\($0) MB" } ?? "?")")
        print("possible:      \(r.minMB / 1024) to \(r.maxMB / 1024) GB, comfortable up to \(r.recommendedMB / 1024) GB")
        break
    }
    var c = before.config
    if what == "auto" { c.gpuMemoryMB = nil }
    else if let gb = Int(what), r.clamp(gb * 1024) == gb * 1024 { c.gpuMemoryMB = gb * 1024 }
    else { print("usage: plctl gpu-memory <GB, \(r.minMB / 1024) to \(r.maxMB / 1024)> [--minutes M] | auto | info | now"); exit(1) }
    if c.gpuMemoryMB != nil {
        let gen: UInt64 = wait { helper().beginSession(minutes: value("--minutes") ?? 60, reply: $0) }
        guard gen != 0 else { print("The helper refused to start managing (see: plctl status)."); exit(4) }
        c.session = gen
    }
    show(HelperStatus.from(wait { helper().apply(config: c.json(), reply: $0) })!)
    if c.gpuMemoryMB != nil { print("Programs started from now on get \(what) GB. Quit and reopen an AI app that is already running.") }
case "burn":
    // Every core busy for a few seconds: the load the app's hardware check measures the CPU limit with.
    let end = Date().addingTimeInterval(Double(min(max(args.count > 1 ? Int(args[1]) ?? 5 : 5, 1), 30)))
    let g = DispatchGroup()
    for _ in 0..<ProcessInfo.processInfo.activeProcessorCount {
        g.enter()
        Thread { var x = 1.0; while Date() < end { for _ in 0..<200_000 { x = (x * 1.0000001).squareRoot() + 0.5 } }; if x < 0 { print(x) }; g.leave() }.start()
    }
    g.wait()
case "overclock", "performance":
    // "Sustained performance": High Power Mode where macOS offers it. Apple's own clock and power limits stay.
    // `overclock` is the earlier name. It keeps its earlier defaults (fans and GPU memory included), so
    // scripts go on doing the same; with `performance` the two extras are asked for by name.
    let old = args[0] == "overclock", extraFans = old ? !args.contains("--no-fans") : args.contains("--fans"), extraMemory = old ? !args.contains("--no-gpu-memory") : args.contains("--gpu-memory")
    let what = args.count > 1 ? args[1] : "info"
    let fanMax = Fans.driver.all.map { Int($0.maxRPM.rounded(.down)) }, clocks = ChipClocks.maxMHz
    if what == "info" {
        print("\(ChipInfo.current.name) (\(ChipInfo.current.modelID))")
        print("High Power Mode: \(PowerModes.highPowerSupported ? "offered by macOS" : "not offered on this Mac")")
        print("Full fan speed:  \(fanMax.isEmpty ? "no controllable fan" : fanMax.map(String.init).joined(separator: " / ") + " RPM")")
        let total = Int(ProcessInfo.processInfo.physicalMemory / 1_048_576)
        print("GPU memory:      \(GPUMemory.budgetMB) of \(total) MB now, " + (GPUMemory.range.map { "can be set from \($0.minMB) to \($0.maxMB) MB (comfortable: up to \($0.recommendedMB))" } ?? "cannot be changed on this Mac"))
        print(String(format: "Apple's top clocks: performance cores %.0f MHz, efficiency cores %.0f MHz, GPU %.0f MHz. No software can go above these.",
                     clocks.performance, clocks.efficiency, clocks.gpu))
        break
    }
    guard what == "on" || what == "off" else { print("usage: plctl performance on [--fans] [--gpu-memory] [--minutes M] | off | info\n       plctl overclock on [--no-fans] [--no-gpu-memory] [--minutes M]   (earlier name, extras included)"); exit(1) }
    if what == "off" { show(HelperStatus.from(wait { helper().releaseAll(reply: $0) })!); break }
    let before = HelperStatus.from(wait { helper().status(reply: $0) })!
    guard before.overclockAvailable == true else { print("The installed helper is too old for this. Update it in PerfLimiter."); exit(5) }
    print("Sustained performance: for long, heavy work. More heat and power\(extraFans && !fanMax.isEmpty ? ", and loud fans" : ""). Apple's top clocks stay as they are. Stop with: plctl performance off")
    var c = before.config
    c.enabled = false; c.overclock = true; c.clearFanRequest(); c.automatic = nil
    if extraFans, !fanMax.isEmpty { c.fanRPMs = fanMax }
    if extraMemory, c.gpuMemoryMB == nil, before.gpuMemoryLimitMB == 0 { c.gpuMemoryMB = before.gpuMemoryOfferMB }
    let gen: UInt64 = wait { helper().beginSession(minutes: value("--minutes") ?? 60, reply: $0) }
    guard gen != 0 else { print("The helper refused to start managing (see: plctl status)."); exit(4) }
    c.session = gen
    show(HelperStatus.from(wait { helper().apply(config: c.json(), reply: $0) })!)
case "fans":
    // Read-only: what the fans are doing now.
    let all = Fans.driver.all
    if all.isEmpty { print("This Mac reports no controllable fans.") }
    for f in all {
        print(String(format: "Fan %d: %@  now %.0f RPM  target %.0f RPM  range %.0f–%.0f RPM", f.index + 1,
                     f.isManual ? "fixed speed" : "managed by macOS", f.actualRPM, f.targetRPM, f.minRPM, f.maxRPM))
    }
case "fan-lab":
    // Diagnostic, needs root: finds out how this Mac's fan controller reacts. About one minute.
    // It always ends by handing the fans back to macOS.
    guard geteuid() == 0 else { print("fan-lab must run as root: sudo plctl fan-lab"); exit(1) }
    setvbuf(stdout, nil, _IOLBF, 0)
    let smc = SMC.shared
    // The same temperature rules as the app: no test without a temperature, none on a warm chip.
    let labProbe = TemperatureProbe()
    let labSensors = { FanSensors(celsius: labProbe.maxCelsius(), pressure: ProcessInfo.processInfo.thermalState.rawValue >= 2 ? .serious : .nominal) }
    if let why = Fans.safety.engageRefusal(labSensors()) { print("Not started: \(why)"); exit(1) }
    /// True (after handing the fans back) when the test must stop for temperature reasons.
    func tooWarm() -> Bool {
        let s = labSensors()
        guard s.celsius == nil || s.celsius! >= Fans.safety.handBackAtCelsius || s.pressure >= .serious else { return false }
        print("Stopping: \(s.celsius.map { "chip at \(Int($0)) °C" } ?? "temperature unreadable") — handing the fans back.")
        _ = smc.writeNumberCode("Ftst", 0)
        return true
    }
    let n = smc.fanCount
    let t0 = Date()
    func ts() -> String { String(format: "%5.1fs", Date().timeIntervalSince(t0)) }
    func g(_ k: String) -> String { smc.float(k).map { String(format: "%.0f", $0) } ?? "-" }
    func state() -> String { "Ftst=\(g("Ftst")) " + (0..<n).map { "F\($0): Md=\(g("F\($0)Md")) Tg=\(g("F\($0)Tg")) Ac=\(g("F\($0)Ac"))" }.joined(separator: "  ") }
    func w(_ k: String, _ v: Double) -> String { smc.writeNumberCode(k, v) }
    func restore() {
        for i in 0..<n { print("\(ts()) restore F\(i)Md=3 → \(w("F\(i)Md", 3))") }
        print("\(ts()) restore Ftst=0 → \(w("Ftst", 0))")
        for _ in 0..<10 { Thread.sleep(forTimeInterval: 0.5); print("\(ts()) \(state())") ; if (0..<n).allSatisfy({ smc.float("F\($0)Md") != 1 }) { break } }
    }
    signal(SIGINT) { _ in _ = SMC.shared.writeNumberCode("Ftst", 0); exit(2) }
    print("\(ts()) start      \(state())")
    print("\(ts()) A: mode 1 without unlock: " + (0..<n).map { "F\($0)Md=1 → \(w("F\($0)Md", 1))" }.joined(separator: ", "))
    print("\(ts())            \(state())")
    print("\(ts()) B: Ftst=1 → \(w("Ftst", 1)); then ask for mode 1 on every fan four times a second, up to 20 s")
    var got = Set<Int>()
    var last = ""
    for _ in 0..<80 {
        var line = ""
        for i in 0..<n where smc.float("F\(i)Md") != 1 { line += "F\(i)Md=1 → \(w("F\(i)Md", 1))  " }
        for i in 0..<n where smc.float("F\(i)Md") == 1 && !got.contains(i) { got.insert(i); print("\(ts())   fan \(i + 1) is in forced mode") }
        if line != last { print("\(ts())   \(line)[\(state())]"); last = line }
        if got.count == n { break }
        Thread.sleep(forTimeInterval: 0.25)
    }
    if got.isEmpty { print("\(ts()) no fan accepted forced mode"); restore(); exit(0) }
    print("\(ts()) C: target 2500 on forced fans: " + got.sorted().map { "F\($0)Tg → \(w("F\($0)Tg", 2500))" }.joined(separator: ", "))
    print("\(ts()) D: hold for 20 s without writing anything")
    var reclaimedAt: Double?
    for _ in 0..<20 {
        Thread.sleep(forTimeInterval: 1)
        print("\(ts())   \(state())")
        if tooWarm() { exit(1) }
        if reclaimedAt == nil, got.contains(where: { smc.float("F\($0)Md") != 1 }) { reclaimedAt = Date().timeIntervalSince(t0); print("\(ts())   ^ the system took a fan back") }
    }
    if reclaimedAt != nil {
        print("\(ts()) E: keep-alive: every second set Ftst=1, mode 1 and target 3000 again, for 20 s")
        for _ in 0..<20 {
            var line = "Ftst=\(g("Ftst"))"
            if smc.float("Ftst") != 1 { line += " Ftst=1 → \(w("Ftst", 1))" }
            for i in 0..<n {
                if smc.float("F\(i)Md") != 1 { line += " F\(i)Md=1 → \(w("F\(i)Md", 1))" }
                if smc.float("F\(i)Md") == 1, smc.float("F\(i)Tg") != 3000 { line += " F\(i)Tg → \(w("F\(i)Tg", 3000))" }
            }
            print("\(ts())   \(line)  [\(state())]")
            if tooWarm() { exit(1) }
            Thread.sleep(forTimeInterval: 1)
        }
    } else {
        print("\(ts()) E: it held. Changing the target to 3500 and watching 8 s")
        for i in got.sorted() { print("\(ts())   F\(i)Tg → \(w("F\(i)Tg", 3500))") }
        for _ in 0..<8 { Thread.sleep(forTimeInterval: 1); print("\(ts())   \(state())"); if tooWarm() { exit(1) } }
    }
    print("\(ts()) F: hand back")
    restore()
    print("\(ts()) end        \(state())")
case "fan-probe":
    // Read-only: which fan keys this Mac's SMC has, and their current values.
    let smc = SMC.shared
    print("Fans reported: \(smc.fanCount)")
    for i in 0..<smc.fanCount { print("Fan \(i + 1) name from the controller: \(Fans.controllerName(i) ?? "none reported")") }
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
    print("""
    plctl — command-line control for PerfLimiter (talks to the same helper as the app)

    Read only:
      status              what is applied now, control by control
      chip                this Mac's chip and what can be limited on it
      fans                fan speeds, range and who controls them
      battery             charge, capacity, cycles, condition
      display             built-in display brightness and whether it can be set
      watch [s]           one line of readings per second
      pm                  one CPU power reading from powermetrics
      selftest            checks the restore logic on pretend hardware; touches nothing on this Mac

    Changes something (everything is given back by `plctl off`, after --minutes, and when the helper stops;
    the fans also before the Mac sleeps):
      set [--cpu N] [--gpu N] [--link|--unlink] [--fan RPM|RPM,RPM|auto] [--minutes M]
                          CPU % is approximate (apps are paused and resumed); GPU % is a real power target.
                          Default --minutes 60.
      fan RPM|RPM,RPM|auto [--minutes M]
                          the fans by themselves, with the CPU and GPU limits left as they are:
                          one speed for every fan, or one per fan in the order `plctl fans` lists
                          them; auto gives them back to macOS.
      gpu-memory GB|auto|info [--minutes M]
                          how much memory the GPU may use; info only shows what is possible.
      performance on|off|info   (overclock is the earlier name)
                          High Power Mode, full fans and more GPU memory; info only shows what this Mac offers.
      off                 stop managing and give everything back to macOS
      retry               try again to put back a setting that could not be restored

    Helper:
      restart | shutdown  restart the helper, or stop it after giving everything back

    What each control really does, and where it was tested: docs/capabilities.md
    """)
}
exit(0)
