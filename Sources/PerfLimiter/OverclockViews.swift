// OverclockViews.swift — the "Sustained performance" switch, what it says before it starts, and the logic.
//
// It was called "Overclock" up to 2.4.2. The code, the stored setting and `plctl overclock` keep that
// name, so nothing people saved or scripted changes. It asks macOS for its High Power Mode (where this Mac has one), makes sure Low Power
// Mode and PerfLimiter's own limits are out of the way, and can run the fans at full speed. It
// does not raise Apple's top clocks: on Apple Silicon nothing in macOS can. The helper restores
// the energy modes and the fans on Off, Quit, a crash or an expired authorization.
import SwiftUI
import PerfLimiterShared

/// What Overclock can do on this particular Mac.
struct OverclockProfile {
    var highPower: Bool
    var fanMax: [Int]                 // each fan's own top speed
    var cpuGHz: Double, gpuGHz: Double
    var gpuMemoryMB: Int?             // the higher GPU memory limit, where it is worth offering
    var totalMemoryGB: Double

    /// Something here can make a difference beyond switching Low Power Mode off.
    var useful: Bool { highPower || !fanMax.isEmpty || gpuMemoryMB != nil }
    var fanText: String { (fanMax.max() ?? 0).formatted() + " RPM" }
}

extension AppModel {
    var overclockOn: Bool { config.wantsOverclock }
    var overclockAvailable: Bool { helperReachable && helperStatus?.overclockAvailable == true }
    var overclockProfile: OverclockProfile {
        let c = ChipClocks.maxMHz
        return OverclockProfile(highPower: helperStatus?.highPowerSupported == true, fanMax: fans.map { Int($0.maxRPM.rounded(.down)) },
                                cpuGHz: max(c.performance, c.efficiency) / 1000, gpuGHz: c.gpu / 1000,
                                gpuMemoryMB: gpuMemoryCustom || (helperStatus?.gpuMemoryLimitMB ?? 0) > 0 ? nil : helperStatus?.gpuMemoryOfferMB, totalMemoryGB: chip.memoryGB)
    }

    /// The switch was moved. On only opens the warning; nothing changes before "Turn on".
    func overclockSwitched(_ on: Bool) {
        if on { overclockAsking = true } else { overclockAsking = false; if overclockOn { stopOverclock() } }
    }

    /// The person read the warning and chose "Turn on".
    func startOverclock(fullFans: Bool, moreGPUMemory: Bool = true) {
        overclockAsking = false
        guard overclockAvailable, !overclockOn else { return }
        applyWork?.cancel(); applyWork = nil
        // Overclock and limits contradict each other: the newest choice wins, so limits and Optimize end here.
        if optimizeOn { endOptimize() }
        if config.enabled { config.enabled = false; restoreUserControls(reason: "Sustained performance") }
        restoreManualSlidersIfNeeded()
        fansBeforeOverclock = (config.fanRPM, config.fanRPMs)
        config.automatic = nil
        config.overclock = true
        // A GPU memory size chosen by hand stays; the comfortable maximum is only the default.
        gpuMemoryBeforeOverclock = config.gpuMemoryMB
        if moreGPUMemory, let more = overclockProfile.gpuMemoryMB { config.gpuMemoryMB = more; gpuMemoryChangedAt = Date() }
        let top = overclockProfile.fanMax
        if fullFans, !top.isEmpty {
            config.clearFanRequest()
            if Set(top).count == 1 || !fanPerFanAvailable { config.fanRPM = top.min() } else { config.fanRPMs = top }
        }
        logEvent(.mode, "Sustained performance turned on" + (fullFans && !top.isEmpty ? " with the fans at full speed." : "."))
        applying = true
        helper.beginSession(minutes: 2) { [weak self] gen in
            guard let self else { return }
            guard gen != 0, self.overclockOn else {
                self.applying = false
                if gen == 0 { self.forgetOverclock() }
                self.refreshStatus(); return
            }
            self.config.session = gen
            self.applyNow()
        }
    }

    func stopOverclock() {
        forgetOverclock()
        logEvent(.mode, "Sustained performance turned off — energy mode and fans are back as they were.")
        if heldAlone, config.session != nil { applyWork?.cancel(); applyWork = nil; applyNow() } else { releaseNow() }
    }

    /// Takes Overclock out of the request and puts the person's own fan choice back.
    func forgetOverclock() {
        guard overclockOn else { return }
        config.overclock = nil; config.gpuMemoryMB = gpuMemoryBeforeOverclock; gpuMemoryBeforeOverclock = nil
        config.fanRPM = fansBeforeOverclock.one; config.fanRPMs = fansBeforeOverclock.each
        fansBeforeOverclock = (nil, nil)
    }

    /// What is really in place, from what the helper read back.
    var overclockStateLine: String {
        guard overclockOn else {
            return overclockProfile.highPower ? "High Power Mode for long, heavy work" : "Low Power Mode off, for long, heavy work"
        }
        let fields = helperStatus?.fields ?? []
        let fan = fields.filter { $0.key.field == "fan.speed" }
        var parts: [String] = []
        if applying { parts.append("Applying… the fans take about 10 seconds") }
        else {
            parts.append(helperStatus?.highPowerMode == true ? "High Power Mode on"
                         : overclockProfile.highPower ? "High Power Mode was not taken" : helperStatus?.lowPowerMode == true ? "Low Power Mode is still on" : "Low Power Mode off")
            if !overclockProfile.fanMax.isEmpty {
                parts.append(!fan.isEmpty && fan.allSatisfy { $0.state == .applied } ? "fans held at \(Int(sample.fanRPM.max() ?? 0).formatted()) RPM" : "fans run by macOS")
            }
        }
        if let m = fields.first(where: { $0.key.field == "gpu.memory" && $0.state == .applied })?.applied?.number {
            parts.append(String(format: "GPU may use %.0f GB", m / 1024))
        }
        if sample.pClusterMHz > 0 { parts.append(String(format: "CPU at %.2f of %.2f GHz", sample.pClusterMHz / 1000, overclockProfile.cpuGHz)) }
        return parts.joined(separator: " · ")
    }
}

/// The switch in the panel, and the warning that opens under it.
struct OverclockRow: View {
    @EnvironmentObject var model: AppModel
    // Both are extras: off until the person chooses them. A choice made earlier stays.
    @AppStorage("overclock.fullFans") private var fullFans = false
    @AppStorage("overclock.gpuMemory") private var moreGPUMemory = false

    var body: some View {
        let p = model.overclockProfile
        VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: Binding(get: { model.overclockOn || model.overclockAsking }, set: { model.overclockSwitched($0) })) {
                    HStack(spacing: 8) {
                        Image(systemName: "flame.fill").foregroundStyle(model.overclockOn ? Color.red : .orange).frame(width: 16)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Sustained performance").font(.system(size: 12.5, weight: .semibold))
                            Text(model.overclockStateLine).font(.system(size: 10.5)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .toggleStyle(.switch).tint(.red)
                if model.overclockAsking { warning(p).transition(.opacity) }
        }
    }

    private func warning(_ p: OverclockProfile) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("Read this before you turn it on", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .bold)).foregroundStyle(.red)
            WarningLine("thermometer.high", "Long, heavy work makes your Mac hot. The case can get uncomfortable to touch: keep it on a hard surface, not on your lap or a bed.")
            WarningLine("bolt.fill", EnergyModeText.before(highPower: p.highPower, lowNow: ProcessInfo.processInfo.isLowPowerModeEnabled,
                                                           lowAnywhere: model.helperStatus?.lowPowerMode == true, onAC: model.battery.onAC))
            if !p.fanMax.isEmpty, fullFans {
                WarningLine("fanblades.fill", "At full speed the fans hold \(p.fanText) the whole time. That is loud, and it wears them more than normal use.")
            } else if p.fanMax.isEmpty {
                WarningLine("fanblades.fill", "This Mac has no fan. It will still slow itself down when it gets hot, and this switch cannot prevent that.")
            }
            if model.battery.facts.hasBattery {
                WarningLine("battery.25percent", model.battery.onAC ? "It uses more power. Stay on the power adapter." : "You are on battery. It will drain much faster: plug in first.")
            }
            WarningLine("gauge.with.dots.needle.100percent", String(format: "Clocks and voltage stay under Apple’s control: the %@ tops out at %.2f GHz (GPU %.2f GHz). Short tasks don’t get faster. %@",
                                                            model.chip.name, p.cpuGHz, p.gpuGHz,
                                                            p.highPower ? "On the M4 Max we measured, with the fans at full speed, the GPU was 2 % faster over four minutes, the CPU the same and the chip 11 °C cooler."
                                                                : p.useful ? "Here only the extras below can help, and only under long, heavy load."
                                                                : "On this Mac it can only make sure Low Power Mode is off."))
            WarningLine("arrow.uturn.backward", (model.isLimiting || model.optimizeOn ? "Your limits are on now and end here. " : "Limits and Optimize stay off meanwhile. ") + "Off or Quit gives everything back, and macOS can still slow the chip down to protect it.")
            if !p.fanMax.isEmpty {
                Toggle("Also run the fans at full speed", isOn: $fullFans).toggleStyle(.checkbox).font(.system(size: 11.5))
            }
            if let mb = p.gpuMemoryMB {
                Toggle(String(format: "Also let the GPU use up to %.0f of %.0f GB: helps big AI models you open after this", Double(mb) / 1024, p.totalMemoryGB), isOn: $moreGPUMemory)
                    .toggleStyle(.checkbox).font(.system(size: 11.5))
                    .help("Raises macOS's own limit until this ends. If a model really fills it, other apps can run short of memory. Memory speed itself is fixed by Apple.")
            }
            HStack {
                Button("Cancel") { model.overclockAsking = false }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Turn it on") { model.startOverclock(fullFans: fullFans, moreGPUMemory: moreGPUMemory) }
                    .buttonStyle(.borderedProminent).tint(.red)
            }
            .controlSize(.small).padding(.top, 2)
        }
        .padding(.top, 2)
    }
}
