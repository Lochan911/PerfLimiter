// BatteryOptimizeViews.swift — the Battery page (read-only) and the Optimize page.
import SwiftUI
import PerfLimiterShared

struct BatteryTab: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let b = model.battery, f = b.facts
        let advice = BatteryAdvisor.advise(f)
        Form {
            if !f.hasBattery {
                Section { Text(advice.headline); Text(advice.detail).font(.caption).foregroundStyle(.secondary) }
            } else {
                if b.simulated {
                    Section { Label("TEST MODE — the charge level and power source below are simulated.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                }
                Section {
                    row("Charge now", pct(f.chargePercent), "How full the battery is at this moment.")
                    row("Maximum capacity", pct(f.maxCapacityPercent).map { $0 + " of new" }, "How much charge it can hold compared with new. Source: \(b.capacitySource.isEmpty ? "not reported" : b.capacitySource).")
                    row("Cycle count", f.cycleCount.map(String.init), advice.cycleLine ?? "One cycle is use that adds up to a full battery. It is not a percentage of battery life.")
                    row("Condition (macOS)", f.condition == .normal ? "Normal" : f.condition == .serviceRecommended ? "Service Recommended" : nil,
                        "macOS's own verdict. It always takes precedence over any figure above.")
                } header: { Text("Battery — four separate facts") }
                Section {
                    row("Power source", b.onAC ? "Power adapter" + (b.adapterWatts.map { " · rated \($0) W" } ?? "") : "Battery",
                        b.onAC ? (b.isCharging ? "Charging." : "Not charging right now — normal when a charge limit holds the level or the battery is full.") + " The rating is the adapter's maximum, not what it is delivering." : "Running on battery.")
                    row("Battery power", b.batteryWatts.map { abs($0) < 0.05 ? "0 W" : String(format: "%.1f W %@", abs($0), $0 > 0 ? "in" : "out") }, "Power flowing into (charging) or out of (discharging) the battery.")
                    row("Time estimate", b.minutesRemaining.map { "\($0 / 60) h \($0 % 60) min " + (b.onAC ? "to full" : "remaining") }, "From macOS. Shown only when macOS provides one.")
                    Text("Read \(b.takenAt.formatted(date: .omitted, time: .standard))").font(.caption2).foregroundStyle(.tertiary)
                } header: { Text("Right now") }
                Section {
                    Text(advice.headline).font(.callout.weight(.medium))
                    if !advice.detail.isEmpty { Text(advice.detail).font(.caption).foregroundStyle(.secondary) }
                    HStack {
                        Button("Open Battery Settings") { model.openBatterySettings() }
                        if advice.showServiceLink, let u = URL(string: BatteryAdvice.serviceURL) { Link("Apple service", destination: u) }
                        if let u = URL(string: BatteryAdvice.cycleLookupURL) { Link("Apple's cycle counts", destination: u) }
                    }.controlSize(.small)
                    let os = ProcessInfo.processInfo.operatingSystemVersion
                    Text(AppleChargeLimit.text(major: os.majorVersion, minor: os.minorVersion)).font(.caption).fixedSize(horizontal: false, vertical: true)
                    if let u = URL(string: AppleChargeLimit.helpURL) { Link("Apple’s explanation of the charge limit", destination: u).font(.caption) }
                    Text("PerfLimiter only reads the battery. It does not guess replacement dates, cost or remaining life.")
                        .font(.caption).foregroundStyle(.secondary)
                } header: { Text("What this means") }
                ChargeReminderSection()
                Section {
                    let days = model.history.batteryDays
                    if let note = model.batteryNote { Text(note).font(.caption) }
                    Text(days.isEmpty ? "No daily readings recorded yet."
                         : "\(days.count) daily reading\(days.count == 1 ? "" : "s") recorded since \(days.first!.day). A trend is shown once there are enough days; until then PerfLimiter makes no projection.")
                        .font(.caption).foregroundStyle(.secondary)
                } header: { Text("Health trend") }
            }
        }
        .formStyle(.grouped)
    }
    private func pct(_ v: Double?) -> String? { v.map { "\(Int($0.rounded())) %" } }
    private func row(_ title: String, _ value: String?, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack { Text(title); Spacer(); Text(value ?? "Not reported").monospacedDigit().foregroundStyle(value == nil ? .secondary : .primary) }
            Text(note).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct OptimizeTab: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let cfg = PolicyConfig()
        Form {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(statusTitle).font(.callout.weight(.medium))
                        Text(statusDetail).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if model.optimizeOn {
                        Button("Turn off & restore") { model.setEnabled(false) }
                    } else {
                        Button("Start Optimize") { model.startOptimize() }
                            .disabled(model.optimizeAllowed.isEmpty || !model.helperReachable || model.config.enabled)
                    }
                }
                if model.optimizeOn {
                    HStack {
                        if model.optimizePause == nil {
                            Text("Pause:").font(.caption)
                            Button("15 minutes") { model.pauseOptimize(.fifteenMinutes) }
                            Button("Until unplugged") { model.pauseOptimize(.untilUnplugged) }.disabled(!model.battery.onAC)
                            Button("Until I resume") { model.pauseOptimize(.untilResumed) }
                        } else {
                            Button("Resume now") { model.resumeOptimize() }
                        }
                    }.controlSize(.small)
                } else if model.config.enabled {
                    Text("Manual limits are on. Turn them off first; Optimize and Manual do not run together.").font(.caption).foregroundStyle(.secondary)
                } else if model.optimizeAllowed.isEmpty {
                    Text("Tick at least one control below. Nothing is ticked on a fresh install.").font(.caption).foregroundStyle(.secondary)
                }
            } header: { Text("Optimize") }

            Section {
                ForEach(OptimizeControl.allCases, id: \.self) { c in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Toggle(AppModel.name(c), isOn: Binding(get: { model.optimizeAllowed.contains(c) }, set: { model.setOptimizeAllowed(c, $0) }))
                            if model.optimizeDropped.contains(c) {
                                Button("Resume") { model.resumeControl(c) }.controlSize(.small)
                            }
                        }
                        Text(model.optimizeDropped.contains(c) ? "You changed this yourself — Optimize has let go of it." : explain(c))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: { Text("What Optimize may change") }

            Section {
                let p = model.optimizePreview
                Text(p.why).font(.callout)
                let changes = p.actions.filter { $0.value != nil }
                if changes.isEmpty {
                    Text("Nothing would be changed right now.").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(changes, id: \.control) { a in
                        Text("• \(AppModel.name(a.control)) → \(valueText(a)) — \(a.tradeoff)").font(.caption)
                    }
                }
                Text("On battery: at \(Int(cfg.balancedAt)) % and below, GPU \(cfg.gpuBalanced) % when busy and brightness at most \(Int(cfg.brightnessBalanced)) %. At \(Int(cfg.saverAt)) %: GPU \(cfg.gpuSaver) %, brightness \(Int(cfg.brightnessSaver)) %, Low Power Mode. At \(Int(cfg.reserveAt)) %: GPU \(cfg.gpuReserve) %, brightness \(Int(cfg.brightnessReserve)) %. On the power adapter everything is released. Only ticked controls are used. These are PerfLimiter's starting values, not Apple recommendations or promised savings.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Preview — what would happen now") }

            Section {
                if model.optimizeLog.isEmpty { Text("Nothing yet.").font(.caption).foregroundStyle(.secondary) }
                ForEach(Array(model.optimizeLog.suffix(8).reversed().enumerated()), id: \.offset) { _, e in
                    HStack(alignment: .top) {
                        Text(e.time.formatted(date: .omitted, time: .shortened)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Text(e.text).font(.caption)
                    }
                }
            } header: { Text("Why now?") }
        }
        .formStyle(.grouped)
    }
    private var statusTitle: String {
        if !model.optimizeOn { return "Optimize is off" }
        if let p = model.optimizePause { return p }
        return "Optimize is on — " + (model.optimizeDecision?.band.rawValue.capitalized ?? "starting")
    }
    private var statusDetail: String {
        if model.battery.simulated { return "TEST MODE — simulated battery level. " + (model.optimizeDecision?.why ?? "") }
        if !model.optimizeOn { return "It starts only when you press Start, and never by itself." }
        return model.optimizeDecision?.why ?? ""
    }
    private func explain(_ c: OptimizeControl) -> String {
        switch c {
        case .gpuCap: return "Experimental. Limits GPU power for every app. Graphics and local AI run slower while it applies."
        case .brightness: return "Experimental. Only ever dims the built-in display; change brightness yourself and it lets go."
        case .lowPowerMode: return "macOS Low Power Mode, from 20 % battery. Slows the whole Mac and may lower the display refresh rate."
        }
    }
    private func valueText(_ a: ProposedAction) -> String {
        guard let v = a.value else { return "released" }
        switch a.control {
        case .gpuCap: return "\(Int(v)) %"
        case .brightness: return "at most \(Int(v)) %"
        case .lowPowerMode: return "on"
        }
    }
}
