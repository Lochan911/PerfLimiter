// OverclockViews.swift — the Overclock switch, the warning that comes before it, and the logic.
//
// Overclock asks macOS for its High Power Mode (where this Mac has one), makes sure Low Power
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

    /// Something here can make a difference beyond switching Low Power Mode off.
    var useful: Bool { highPower || !fanMax.isEmpty }
    var fanText: String { (fanMax.max() ?? 0).formatted() + " RPM" }
}

extension AppModel {
    var overclockOn: Bool { config.wantsOverclock }
    var overclockAvailable: Bool { helperReachable && helperStatus?.overclockAvailable == true }
    var overclockProfile: OverclockProfile {
        let c = ChipClocks.maxMHz
        return OverclockProfile(highPower: helperStatus?.highPowerSupported == true, fanMax: fans.map { Int($0.maxRPM.rounded(.down)) },
                                cpuGHz: max(c.performance, c.efficiency) / 1000, gpuGHz: c.gpu / 1000)
    }

    /// The switch was moved. On only opens the warning; nothing changes before "Turn on".
    func overclockSwitched(_ on: Bool) {
        if on { overclockAsking = true } else { overclockAsking = false; if overclockOn { stopOverclock() } }
    }

    /// The person read the warning and chose "Turn on".
    func startOverclock(fullFans: Bool) {
        overclockAsking = false
        guard overclockAvailable, !overclockOn else { return }
        applyWork?.cancel(); applyWork = nil
        // Overclock and limits contradict each other: the newest choice wins, so limits and Optimize end here.
        if optimizeOn { endOptimize() }
        if config.enabled { config.enabled = false; restoreUserControls(reason: "Overclock") }
        restoreManualSlidersIfNeeded()
        fansBeforeOverclock = (config.fanRPM, config.fanRPMs)
        config.automatic = nil
        config.overclock = true
        let top = overclockProfile.fanMax
        if fullFans, !top.isEmpty {
            config.clearFanRequest()
            if Set(top).count == 1 || !fanPerFanAvailable { config.fanRPM = top.min() } else { config.fanRPMs = top }
        }
        logEvent(.mode, "Overclock turned on" + (fullFans && !top.isEmpty ? " with the fans at full speed." : "."))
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
        logEvent(.mode, "Overclock turned off — energy mode and fans are back as they were.")
        if fanCustom, config.session != nil { applyWork?.cancel(); applyWork = nil; applyNow() } else { releaseNow() }
    }

    /// Takes Overclock out of the request and puts the person's own fan choice back.
    func forgetOverclock() {
        guard overclockOn else { return }
        config.overclock = nil
        config.fanRPM = fansBeforeOverclock.one; config.fanRPMs = fansBeforeOverclock.each
        fansBeforeOverclock = (nil, nil)
    }

    /// What is really in place, from what the helper read back.
    var overclockStateLine: String {
        guard overclockOn else {
            return overclockProfile.highPower ? "High Power Mode and full fans. Hot, loud, hungry." : "Everything this Mac allows. Hot and hungry."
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
        if sample.pClusterMHz > 0 { parts.append(String(format: "CPU at %.2f of %.2f GHz", sample.pClusterMHz / 1000, overclockProfile.cpuGHz)) }
        return parts.joined(separator: " · ")
    }
}

/// The switch in the panel, and the warning that opens under it.
struct OverclockCard: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("overclock.fullFans") private var fullFans = true

    var body: some View {
        let p = model.overclockProfile
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: Binding(get: { model.overclockOn || model.overclockAsking }, set: { model.overclockSwitched($0) })) {
                    HStack(spacing: 8) {
                        Image(systemName: "flame.fill").foregroundStyle(model.overclockOn ? Color.red : .orange).frame(width: 16)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Overclock").font(.system(size: 12.5, weight: .semibold))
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
    }

    private func warning(_ p: OverclockProfile) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("Read this before you turn it on", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .bold)).foregroundStyle(.red)
            line("thermometer.high", "Your Mac will run hot. The case can get uncomfortable to touch: keep it on a hard surface, not on your lap or a bed.")
            if !p.fanMax.isEmpty {
                line("fanblades.fill", "At full speed the fans hold \(p.fanText) the whole time. That is loud, and it wears them more than normal use.")
            } else {
                line("fanblades.fill", "This Mac has no fan. It will still slow itself down when it gets hot, and Overclock cannot prevent that.")
            }
            if model.battery.facts.hasBattery {
                line("battery.25percent", model.battery.onAC ? "It uses much more power. Stay on the power adapter." : "You are on battery. It will drain much faster: plug in first.")
            }
            line("gauge.with.dots.needle.100percent", String(format: "It is not a true overclock. Apple locks the top speed of the %@ at %.2f GHz (GPU %.2f GHz) and no app can go past it. %@",
                                                            model.chip.name, p.cpuGHz, p.gpuGHz,
                                                            p.highPower ? "What you gain is holding a high speed for longer under heavy load. Short or light work will not feel faster."
                                                                : p.useful ? "This Mac has no High Power Mode, so the only gain is better cooling under long, heavy load."
                                                                : "On this Mac it can only make sure Low Power Mode is off."))
            line("arrow.uturn.backward", "Limits and Optimize switch off. Turning Overclock off or quitting gives everything back, and macOS can still slow the chip down to protect it.")
            if !p.fanMax.isEmpty {
                Toggle("Run the fans at full speed", isOn: $fullFans).toggleStyle(.checkbox).font(.system(size: 11.5))
            }
            HStack {
                Button("Cancel") { model.overclockAsking = false }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("I understand, turn it on") { model.startOverclock(fullFans: fullFans) }
                    .buttonStyle(.borderedProminent).tint(.red)
            }
            .controlSize(.small).padding(.top, 2)
        }
        .padding(.top, 2)
    }
    private func line(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol).font(.system(size: 10.5)).foregroundStyle(.orange).frame(width: 16)
            Text(text).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
        }
    }
}
