// PopoverView.swift — the menu-bar window.
import SwiftUI
import PerfLimiterShared

struct PopoverView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Group {
            if model.panelVisible || model.alwaysDraw {
                if model.panelHeight + 42 > room && !model.alwaysDraw {
                    // A small screen: the middle scrolls, Settings and Quit & restore stay in reach.
                    VStack(spacing: 0) { ScrollView(.vertical) { measured }; Divider(); bottom.padding(.horizontal, 14).padding(.vertical, 10) }.frame(width: 360, height: room)
                } else { VStack(spacing: 0) { measured; Divider().padding(.horizontal, 14); bottom.padding(.horizontal, 14).padding(.vertical, 12) } }
            } else {
                Color.clear.frame(width: 360, height: min(model.panelHeight + 42, room))
            }
        }
        .tint(Palette.link)
        .background(LighthouseGround())
        .background(GeometryReader { g in Color.clear.onAppear { model.panelDrawn = g.size }.onChange(of: g.size) { _, s in model.panelDrawn = s } })
        .background(PanelFit { r in if abs(model.panelRoom - r) > 0.5 { model.panelRoom = r } })
        .background(WindowVisibilityReader { v in if model.panelVisible != v { model.panelVisible = v } })
    }

    private var room: CGFloat { model.panelRoom }

    /// The height isn't published, because it changes with every step of an animation. Only when the
    /// panel must start or stop scrolling is it drawn again at once, not with the next reading.
    private func measured(_ h: CGFloat) {
        let scrolled = model.panelHeight + 42 > room
        model.panelHeight = h
        if (h + 42 > room) != scrolled { DispatchQueue.main.async { model.objectWillChange.send() } }
    }

    private var measured: some View {
        content.background(GeometryReader { g in
            Color.clear
                .onAppear { measured(g.size.height) }
                .onChange(of: g.size.height) { _, h in measured(h) }
        })
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            AppsSection(apps: model.apps)
            Divider()
            if !model.helperInstalled || model.helperOutdated && !(model.helperUpdateLater && model.helperAccess.canWait) {
                installCard.transition(.move(edge: .top).combined(with: .opacity))
            }
            if let t = model.reminderText { ReminderBanner(text: t) }
            if model.checking { Label("Checking this Mac… (Settings → Check)", systemImage: "checkmark.seal").font(.system(size: 11)).foregroundStyle(.secondary) }
            Group {
                controls
                boosts
            }
            .disabled(model.checking)
            // The warning takes the graphs' place, so the panel still fits a small screen.
            if !model.overclockAsking && !model.extraBrightness.asking { graphs }
            footerStats
            systemStrip
            details
        }
        .padding(14)
        .frame(width: 360)
        .animation(.spring(duration: 0.35, bounce: 0.15), value: model.config)
        .animation(.spring(duration: 0.4, bounce: 0.1), value: model.helperInstalled)
        .animation(.spring(duration: 0.4, bounce: 0.1), value: model.helperOutdated)
        .animation(.easeInOut(duration: 0.25), value: model.showDetails)
        .animation(.easeInOut(duration: 0.25), value: model.overclockAsking)
        .animation(.easeInOut(duration: 0.25), value: model.extraBrightness.asking)
    }

    private var bottom: some View {
            HStack {
                Button { model.settingsTab = "general"; NSApp.activate(ignoringOtherApps: true); openSettings() } label: {
                    Label("Settings…", systemImage: "gearshape")
                }
                if model.showSupportButton {
                    Button { model.donation.page = .home; model.settingsTab = "support"; NSApp.activate(ignoringOtherApps: true); openSettings() } label: {
                        Label("Buy me a beer", systemImage: "mug.fill")
                    }
                    .help("PerfLimiter is free. Tips are welcome, never required. You can hide this in Settings.")
                }
                Spacer()
                Button("Quit & restore") { NSApp.terminate(nil) }
                    .help("Restores everything PerfLimiter changed, then quits.")
            }
            .buttonStyle(.borderless)
            .font(.system(size: 12))
    }

    /// Overclock and Extra brightness, each only where this Mac can do it.
    @ViewBuilder private var boosts: some View {
        let overclock = model.overclockAvailable || model.overclockOn, bright = ExtraBrightness.supported
        if overclock || bright {
            Card {
                VStack(alignment: .leading, spacing: 9) {
                    if overclock { OverclockRow() }
                    if overclock && bright { Divider() }
                    if bright { ExtraBrightnessRow(boost: model.extraBrightness) }
                }
            }
        }
    }

    // MARK: header

    private var header: some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(LinearGradient(colors: [Palette.gpu, Palette.accent], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 26, height: 26)
                Image(systemName: "gauge.with.dots.needle.33percent").foregroundStyle(.white).font(.system(size: 13, weight: .semibold))
            }
            AppsAwareHeader(apps: model.apps, line: model.managerLine, limiting: model.isLimiting && model.helperReachable,
                            overclock: model.overclockOn && model.helperReachable, macLimited: model.isLimiting)
        }
    }

    private var installCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                Label(model.helperOutdated ? "Helper update available" : "Install the helper to set limits",
                      systemImage: "lock.shield").font(.system(size: 12, weight: .semibold))
                Text("A small background service runs with administrator (root) rights, because macOS only lets root set GPU power, Low Power Mode and fan speed. macOS asks for your administrator password once. It changes nothing until you switch limits on, and gives everything back when you switch them off or quit. Monitoring works without it.")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(model.helperOutdated ? "Update Helper…" : "Install Helper…") { model.installHelper() }
                        .controlSize(.small).buttonStyle(.borderedProminent).tint(Palette.accent).disabled(model.installing)
                    if model.helperAccess.canWait { Button("Not now") { model.helperUpdateLater = true }.controlSize(.small).disabled(model.installing) }
                    if model.installing { ProgressView().controlSize(.small) }
                    Text(model.installMessage).font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: controls

    private var controls: some View {
        let ready = model.helperReachable
        let on = model.config.enabled
        return Card {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: Binding(get: { on }, set: { model.setEnabled($0) })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Limit performance").font(.system(size: 12.5, weight: .semibold))
                        Text(on ? "Turn off to hand control back to macOS" : "Off — macOS manages CPU, GPU and power")
                            .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch).tint(Palette.limited).disabled(!ready)

                Toggle(isOn: Binding(get: { model.config.linked }, set: { model.setLinked($0) })) {
                    Text("Link CPU and GPU").font(.system(size: 11.5))
                }
                .toggleStyle(.checkbox).disabled(!ready)

                if model.config.linked {
                    LevelSlider(title: "All compute", symbol: "link", color: Palette.limited, value: model.config.cpuLevel,
                                subtitle: cpuSubtitle + " · " + gpuSubtitle, enabled: ready, onChange: model.setCPU)
                        .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.97, anchor: .top)), removal: .opacity))
                } else {
                    Group {
                        LevelSlider(title: "CPU", symbol: "cpu", color: Palette.cpu, value: model.config.cpuLevel,
                                    subtitle: cpuSubtitle, enabled: ready, onChange: model.setCPU)
                        if model.chip.hasGPUPowerCap {
                            LevelSlider(title: "GPU", symbol: "square.stack.3d.up.fill", color: Palette.gpu, value: model.config.gpuLevel,
                                        subtitle: gpuSubtitle, enabled: ready, onChange: model.setGPU)
                        } else {
                            readOnlyRow("square.stack.3d.up.fill", Palette.gpu, "GPU", "No power cap on this Mac",
                                        "This Mac's GPU driver (\(model.chip.gpuDriver)) has no power-target control, so the GPU is shown read-only.")
                        }
                    }
                    .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.97, anchor: .top)), removal: .opacity))
                }
                if model.config.cpuLevel <= 20 {
                    Label(model.config.enabled ? "At this CPU level the whole Mac feels very slow. Raise it, or switch Limit performance off."
                                               : "A CPU level this low makes the whole Mac feel very slow once limits are on.",
                          systemImage: "tortoise.fill")
                        .font(.system(size: 10.5)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                if model.chip.fanCount > 0, !model.fans.isEmpty {
                    Divider().opacity(0.5)
                    FanPanelRow()
                }
                if model.gpuMemoryRange != nil {
                    Divider().opacity(0.5)
                    GPUMemoryPanelRow()
                }
                if model.chip.hasNeuralEngine {
                    readOnlyRow("brain", Palette.ane, "Neural Engine", "≈ \(Int((model.sample.aneActivity * 100).rounded()))% · \(model.sample.anePowerW.watts) · no limit possible",
                                "macOS offers no way to limit the Neural Engine. Its activity is estimated from its power. Its graph is in Settings → Monitor.")
                }
            }
        }
    }

    private func readOnlyRow(_ symbol: String, _ color: Color, _ title: String, _ note: String, _ help: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(color).frame(width: 16)
            Text(title).font(.system(size: 12, weight: .medium))
            Spacer()
            Text(note).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .help(help)
    }

    private var cpuSubtitle: String {
        let c = model.config
        if c.cpuLevel >= 100 { return "CPU: no limit" }
        var parts = ["≤ \(String(format: "%.1f", Double(c.cpuLevel) / 100 * Double(max(model.sample.totalCores, 1)))) cores busy"]
        if let t = c.lowPowerModeAtOrBelow, c.cpuLevel <= t { parts.append("Low Power Mode") }
        if c.cpuLevel <= c.efficiencyCoresAtOrBelow { parts.append("E-cores") }
        return parts.joined(separator: " · ")
    }
    private var gpuSubtitle: String {
        let c = model.config
        let lvl = c.effectiveGPU
        if lvl >= 100 { return "GPU: no limit" }
        let w = max(c.gpuFloorWatts, c.gpuReferenceWatts * Double(lvl) / 100)
        return "GPU capped at \(w.watts)"
    }

    // MARK: graphs

    private var graphs: some View {
        let s = model.sample
        return VStack(spacing: 8) {
            MetricCard(title: "CPU", symbol: "cpu", color: Palette.cpu, usage: s.cpuUsage, history: model.cpuHistory.values,
                       power: s.cpuPowerW > 0 ? (s.cpuPowerEstimated ? "≈ " : "") + s.cpuPowerW.watts : "—",
                       footnote: "\(model.chip.fastCoreLetter) \(s.pClusterMHz.mhz) · \(model.chip.slowCoreLetter) \(s.eClusterMHz.mhz) · \(s.totalCores) cores")
            MetricCard(title: "GPU", symbol: "square.stack.3d.up.fill", color: Palette.gpu, usage: s.gpuUsage,
                       history: model.gpuHistory.values,
                       power: s.gpuCapW.map { "\(s.gpuPowerW.watts) / cap \($0.watts)" } ?? s.gpuPowerW.watts,
                       footnote: "\(s.gpuMHz.mhz)")
        }
    }

    private var footerStats: some View {
        let s = model.sample
        return HStack(spacing: 14) {
            stat("thermometer.medium", Palette.temp, s.socTempC > 0 ? String(format: "%.0f°C", s.socTempC) : "—", "SoC")
            // Power the chip is using. Not a bolt: a bolt reads as "charging".
            stat("cpu.fill", .yellow, (s.socPowerW > 0 ? s.socPowerW : s.cpuPowerW + s.gpuPowerW + s.anePowerW).watts, "Chip use")
                .help("Power the chip is using right now (CPU, GPU and Neural Engine together). This is power used, not charging.")
            // Power the whole Mac is using. Not a plug: a plug reads as "plugged in" on battery.
            if s.systemPowerW > 0 {
                stat("laptopcomputer", .secondary, s.systemPowerW.watts, "Mac use")
                    .help("Power the whole Mac is using right now, \(s.onAC ? "from the power adapter" : "from the battery"). This is power used, not charging.")
            }
            Spacer(minLength: 0)
        }
    }
    private func stat(_ symbol: String, _ color: Color, _ value: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).foregroundStyle(color).font(.system(size: 10))
            Text(value).font(.system(size: 11, weight: .semibold).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.75)
            if !label.isEmpty { Text(label).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).fixedSize() }
        }
    }

    /// Memory, fans and battery — shown only where this Mac has them.
    private var systemStrip: some View {
        let s = model.sample
        let pressureColor: Color = s.memPressure >= 4 ? .red : s.memPressure >= 2 ? .orange : Palette.free
        return HStack(spacing: 10) {
            if s.memTotalGB > 0 {
                HStack(spacing: 4) {
                    Circle().fill(pressureColor).frame(width: 6, height: 6).help("Memory pressure: \(s.memPressure >= 4 ? "critical" : s.memPressure >= 2 ? "warning" : "normal")")
                    stat("memorychip.fill", .secondary, String(format: "%.0f/%.0f GB · ", s.memUsedGB, s.memTotalGB) + s.dramPowerW.watts, "RAM")
                        .help("Memory in use, and the power the memory is using right now.")
                }
            }
            if let rpm = s.fanRPM.max() {
                stat("fanblades.fill", .secondary, rpm < 1 ? "off" : String(format: "%.0f rpm", rpm), rpm < 1 ? "Fan" : "")
            }
            if s.batteryPercent >= 0 {
                stat(s.batteryCharging ? "battery.100percent.bolt" : "battery.75percent", .secondary,
                     String(format: "%.0f%%", s.batteryPercent * 100), s.batteryCharging ? "charging" : s.onAC ? "plugged in" : "")
                    .help(s.batteryCharging ? "Battery level; charging." : s.onAC ? "Battery level; on the power adapter, not charging." : "Battery level; running on the battery.")
            }
            Spacer(minLength: 0)
        }
    }

    private var details: some View {
        DisclosureGroup(isExpanded: $model.showDetails) {
            VStack(alignment: .leading, spacing: 7) {
                if let st = model.helperStatus {
                    ForEach(st.mechanisms) { MechanismRow(m: $0) }
                    if !st.lastEvent.isEmpty {
                        Text(st.lastEvent).font(.system(size: 10)).foregroundStyle(.secondary).padding(.top, 2)
                    }
                    if !st.restorePending.isEmpty {
                        Button("Retry restore") { model.retryRestore() }.controlSize(.small)
                    }
                } else {
                    Text("Helper not connected.").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .padding(.top, 6)
        } label: {
            Text("What's being applied").font(.system(size: 11.5, weight: .medium))
        }
    }
}

struct StatusPill: View {
    var limiting: Bool
    var overclock = false
    private var color: Color { overclock ? .red : limiting ? Palette.limited : Palette.free }
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(overclock ? "Sustained" : limiting ? "Limited" : "Auto").font(.system(size: 10.5, weight: .semibold))
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.15)))
        .animation(.easeInOut(duration: 0.3), value: limiting)
    }
}
