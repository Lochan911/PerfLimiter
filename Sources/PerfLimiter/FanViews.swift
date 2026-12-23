// FanViews.swift — the fan control: Auto (macOS) or Custom (a fixed speed), in the menu-bar
// panel next to the CPU and GPU limits and on the Limits page of Settings. One speed for every
// fan by default; one speed per fan under "More settings".
//
// The fans are their own control: Custom holds the speed with or without "Limit performance".
// The helper decides whether a fixed speed may start (chip temperature, thermal
// pressure) and hands the fans back by itself; these views only ask and show what was read back.
import SwiftUI
import PerfLimiterShared

private func rpmText(_ v: Double) -> String { v < 1 ? "off" : "\(Int(v.rounded()).formatted()) rpm" }

/// Auto | Custom.
private struct FanModePicker: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Picker("Fan speed", selection: Binding(get: { model.fanCustom }, set: { model.setFanCustom($0) })) {
            Text("Auto").tag(false)
            Text("Custom").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .disabled(!model.helperReachable || model.fanCommonRange == nil)
        .help("Auto: macOS runs the fans. Custom: PerfLimiter holds the speed you set, with or without Limit performance.")
    }
}

/// One slider in RPM, in steps of 50, that sends the speed as it moves.
private struct FanSlider: View {
    var value: Int
    var range: ClosedRange<Double>
    var tint: Color = .teal
    var onChange: (Int) -> Void
    var body: some View {
        Slider(value: Binding(get: { min(range.upperBound, max(range.lowerBound, Double(value))) },
                              set: { onChange(Int(($0 / 50).rounded() * 50)) }), in: range)
            .tint(tint)
            .accessibilityValue("\(value) RPM")
    }
}

/// The fan row in the menu-bar panel, under the CPU and GPU sliders.
struct FanPanelRow: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let live = model.sample.fanRPM
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: "fanblades.fill").foregroundStyle(.teal).frame(width: 16)
                Text(model.fans.count == 1 ? "Fan" : "Fans").font(.system(size: 12, weight: .medium))
                Spacer()
                FanModePicker().controlSize(.small)
            }
            if model.fanCustom, let range = model.fanCommonRange {
                if model.fanPerFan {
                    ForEach(model.fansInDisplayOrder, id: \.index) { f in
                        HStack(spacing: 6) {
                            Text(model.fanName(f.index)).font(.system(size: 10.5)).frame(width: 58, alignment: .leading)
                            FanSlider(value: model.fanRequested(f.index) ?? 0, range: f.minRPM.rounded(.up)...f.maxRPM.rounded(.down)) {
                                model.setFanSpeed(f.index, $0)
                            }
                            .controlSize(.small)
                            Text("\((model.fanRequested(f.index) ?? 0).formatted())")
                                .font(.system(size: 11, weight: .semibold).monospacedDigit()).frame(width: 40, alignment: .trailing)
                        }
                    }
                } else {
                    HStack(spacing: 6) {
                        FanSlider(value: model.config.fanRPM ?? 0, range: range) { model.setFanRPM($0) }.controlSize(.small)
                        Text("\((model.config.fanRPM ?? 0).formatted()) RPM")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(.teal)
                            .frame(width: 70, alignment: .trailing)
                    }
                }
            }
            HStack(alignment: .firstTextBaseline) {
                Text(model.fanStateLine)
                    .font(.system(size: 10)).foregroundStyle(model.fanStateNeedsAttention ? Color.orange : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                if !live.isEmpty {
                    Text("Now " + live.map(rpmText).joined(separator: " · "))
                        .font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .opacity(model.helperReachable ? 1 : 0.55)
    }
}

/// The Fans section of Settings → Limits, with the per-fan controls under "More settings".
struct FanSettingsSection: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let fans = model.fans
        Section {
            if fans.isEmpty {
                Text("macOS looks after the temperature of this Mac by itself: it reports no fan that PerfLimiter could control.").foregroundStyle(.secondary)
            } else {
                LabeledContent("Fan speed") { FanModePicker() }
                if model.fanCustom, !model.fanPerFan, let range = model.fanCommonRange {
                    HStack {
                        FanSlider(value: model.config.fanRPM ?? 0, range: range) { model.setFanRPM($0) }
                        Text("\((model.config.fanRPM ?? 0).formatted()) RPM").monospacedDigit().frame(width: 90, alignment: .trailing)
                    }
                    HStack {
                        Button("Lowest (\(Int(range.lowerBound).formatted()))") { model.setFanRPM(Int(range.lowerBound)) }
                        Button("Middle") { model.setFanRPM(Int((range.lowerBound + range.upperBound) / 2)) }
                        Button("Full (\(Int(range.upperBound).formatted()))") { model.setFanRPM(Int(range.upperBound)) }
                    }.controlSize(.small)
                }
                ForEach(model.fansInDisplayOrder, id: \.index) { f in
                    LabeledContent(model.fanName(f.index)) {
                        Text(f.isManual ? "fixed at \(Int(f.targetRPM).formatted()) RPM · now \(rpmText(f.actualRPM))"
                                        : "managed by macOS · now \(rpmText(f.actualRPM))")
                            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                Text(model.fanStateLine).font(.caption).foregroundStyle(model.fanStateNeedsAttention ? Color.orange : Color.secondary)
                DisclosureGroup("More settings", isExpanded: $model.fanMoreShown) { more }
                Text("Custom works by itself: it does not need “Limit performance”, and it stays when you switch the limits off. Choose Auto to give the fans back. macOS normally runs the fans itself. While a fixed speed is held macOS no longer adjusts them, so a low speed makes the Mac run hotter and slower under load. A fixed speed starts only while the chip is below \(Int(Fans.safety.engageBelowCelsius)) °C and its temperature can be read. PerfLimiter keeps the speed inside each fan's own range and hands the fans back to macOS at \(Int(Fans.guardCelsius)) °C, under thermal pressure, before sleep, and on Quit or a crash; after any of those the fans stay on Auto until you choose Custom again. Switching to Custom takes about 10 seconds: macOS needs that long to let go of the fans. After that the slider changes the speed within a second or two. Tested on a MacBook Pro with M4 Max; on other Macs PerfLimiter checks that each fan really took the speed and gives the fans back if not.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } header: { Text("Fans") }
    }

    @ViewBuilder private var more: some View {
        let naming = model.fanNaming
        if model.fans.count < 2 {
            Text("This Mac has one fan, so there is nothing to set separately.").font(.caption).foregroundStyle(.secondary)
        } else {
            Toggle("Set each fan separately", isOn: Binding(get: { model.fanPerFan }, set: { model.setFanPerFan($0) }))
                .disabled(!model.fanCustom || !model.fanPerFanAvailable)
            if !model.fanPerFanAvailable {
                Text(model.helperReachable ? "The installed helper holds one speed for all fans. Update the helper to set each fan separately."
                                           : "Needs the helper.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if !model.fanCustom {
                Text("Choose Custom above first.").font(.caption).foregroundStyle(.secondary)
            }
            if model.fanPerFan {
                ForEach(model.fansInDisplayOrder, id: \.index) { f in
                    LabeledContent(model.fanName(f.index)) {
                        HStack {
                            FanSlider(value: model.fanRequested(f.index) ?? 0, range: f.minRPM.rounded(.up)...f.maxRPM.rounded(.down)) {
                                model.setFanSpeed(f.index, $0)
                            }
                            Text("\((model.fanRequested(f.index) ?? 0).formatted()) RPM").monospacedDigit().frame(width: 90, alignment: .trailing)
                        }
                    }
                }
            }
            Text("Both fans are always held together: on this kind of Mac one fan cannot be given back to macOS while the other stays fixed. Each can have its own speed. The fans are not called “CPU fan” and “GPU fan” because on Apple Silicon both cool the same chip.")
                .font(.caption).foregroundStyle(.secondary)
            if !naming.confirmed {
                Toggle("Swap left and right", isOn: $model.fanSidesSwapped)
                Text("This Mac does not say which fan is on which side. The names follow the usual MacBook Pro order (the first fan is the left one) and have not been checked on this Mac. If moving the “\(naming.names.first ?? "Left fan")” slider changes the fan on the other side, switch this on.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
