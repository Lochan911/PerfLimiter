// SettingsView.swift — the settings window.
import SwiftUI
import PerfLimiterShared

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Group {
            if model.settingsVisible || model.alwaysDraw { tabs } else { Color.clear }
        }
        .frame(width: 820, height: 560)
        .tint(Palette.link)
        .background(LighthouseGround())
        .background(WindowVisibilityReader { v in if model.settingsVisible != v { model.settingsVisible = v } })
    }

    private var tabs: some View {
        TabView(selection: $model.settingsTab) {
            GeneralTab().disabled(model.checking).tabItem { Label("General", systemImage: "gearshape") }.tag("general")
            LimitsTab().disabled(model.checking).tabItem { Label("Limits", systemImage: "slider.horizontal.3") }.tag("limits")
            AITab(page: model.aiPage).disabled(model.checking).tabItem { Label("AI models", systemImage: "memorychip") }.tag("ai")
            OptimizeTab().disabled(model.checking).tabItem { Label("Optimize", systemImage: "wand.and.stars") }.tag("optimize")
            BatteryTab().tabItem { Label("Battery", systemImage: "battery.75percent") }.tag("battery")
            HistoryTab().tabItem { Label("History", systemImage: "chart.xyaxis.line") }.tag("history")
            HardwareTab().tabItem { Label("Hardware", systemImage: "fan") }.tag("hardware")
            MonitorTab().tabItem { Label("Monitor", systemImage: "waveform.path.ecg") }.tag("monitor")
            CheckTab(check: model.deviceCheck).tabItem { Label("Check", systemImage: "checkmark.seal") }.tag("check")
            HelperTab().tabItem { Label("Helper", systemImage: "lock.shield") }.tag("helper")
            AboutTab().tabItem { Label("How it works", systemImage: "info.circle") }.tag("about")
            SupportView(donation: model.donation).tabItem { Label("Support", systemImage: "mug.fill") }.tag("support")
        }
        .scrollContentBackground(.hidden)   // the pages stand on the shared ground
        .animation(.easeInOut(duration: 0.2), value: model.settingsTab)
        .environmentObject(model)
    }
}

private struct GeneralTab: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Form {
            HelperNotice()
            Section {
                Toggle("Open PerfLimiter at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                Picker("Menu bar shows", selection: $model.menuBarStyle) {
                    Text("Icon only").tag("icon")
                    Text("CPU %").tag("cpu")
                    Text("CPU % and GPU %").tag("cpugpu")
                }
                Toggle("Show “Buy me a beer” in the menu-bar window", isOn: $model.showSupportButton)
                Text("While limits are on, the menu bar always shows the active levels. Closing this window keeps PerfLimiter running; Quit & restore gives the Mac back to macOS.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Resume limits after a normal restart", isOn: Binding(get: { model.config.resumeAfterRestart == true }, set: { v in model.update { $0.resumeAfterRestart = v } }))
                    .disabled(!model.helperReachable)
                if !model.helperReachable { Text("This one is kept by the helper, so it can only be changed while the helper runs.").font(.caption).foregroundStyle(.secondary) }
                Text("Off by default. Turning PerfLimiter off, quitting it, a crash, or a setting that could not be restored always blocks resuming. Quitting the app restores everything it changed; paused apps are resumed even if the helper itself dies.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Safety") }
            Section {
                Toggle("Dim the built-in display while PerfLimiter is on", isOn: $model.brightnessCeilingOn)
                if model.brightnessCeilingOn {
                    LabeledContent("At most \(Int(model.brightnessCeiling)) %") {
                        Slider(value: $model.brightnessCeiling, in: 10...100, step: 5).frame(width: 180)
                            .accessibilityLabel("Brightness ceiling").accessibilityValue("\(Int(model.brightnessCeiling)) percent")
                    }
                }
                Text("A ceiling only lowers brightness, never raises it. Change brightness yourself and PerfLimiter lets go of it; turning PerfLimiter off puts back the brightness you had — unless you changed it in between. Experimental: uses the same undocumented system path as the brightness keys.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Display") }
            ChangesSection()
        }
        .formStyle(.grouped)
    }
}

/// Why controls are switched off, in place, with the way to change that. Nothing here asks for a password.
struct HelperNotice: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let access = model.helperAccess
        if access != .ready, !(access.canWait && model.helperUpdateLater) {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Label(access.title, systemImage: "lock.shield").font(.callout.weight(.semibold))
                    Text(access.reason).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Open Helper settings") { model.settingsTab = "helper" }
                        if access.canWait { Button("Not now") { model.helperUpdateLater = true } }
                    }.controlSize(.small)
                }
            }
        }
    }
}

/// Control by control: what it was, what was asked, what is really applied, and how.
struct ChangesSection: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Section {
            Text(model.managerLine).font(.callout.weight(.medium))
            ForEach((model.helperStatus?.fields ?? []) + model.userFields, id: \.key) { f in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(f.title)
                        Text(f.capability.rawValue).font(.caption2).padding(.horizontal, 5).padding(.vertical, 1)
                            .background(.quaternary, in: Capsule())
                        Spacer()
                        Text(label(f.state)).font(.caption).foregroundStyle(f.state == .restorePending ? .orange : .secondary)
                    }
                    Text("Original \(text(f.original, f))  ·  Requested \(text(f.requested, f))  ·  Applied \(text(f.applied, f))")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Text(f.note.isEmpty ? f.method : f.note).font(.caption2).foregroundStyle(.tertiary)
                    if f.state == .restorePending {
                        HStack {
                            Button("Retry") { model.retryRestore() }
                            Button("Leave it as it is") { model.giveUpRestore(f.key) }
                        }.controlSize(.small)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        } header: { Text("What PerfLimiter has changed") }
    }
    private func label(_ s: FieldState) -> String {
        switch s {
        case .managedByMacOS: return "Managed by macOS"
        case .applied: return "Applied and verified"
        case .userOverride: return "You changed it — left alone"
        case .restorePending: return "Restore pending"
        }
    }
    private func text(_ v: ControlValue?, _ f: FieldStatus) -> String {
        guard let v else { return "—" }
        if f.key.field == "gpu.cap", let n = v.number { return String(format: "%.1f W", n / 1000) }
        if f.key.field == "power.mode", let n = v.number { return ["Automatic", "Low Power", "High Power"][min(max(Int(n), 0), 2)] }
        return v.description
    }
}

private struct LimitsTab: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Form {
            HelperNotice()
            Group {
            Section {
                LabeledContent("GPU 100 % equals") {
                    HStack {
                        TextField("", value: Binding(get: { model.config.gpuReferenceWatts }, set: { v in model.update { $0.gpuReferenceWatts = v } }),
                                  format: .number.precision(.fractionLength(0)))
                            .frame(width: 60).multilineTextAlignment(.trailing)
                        Text("W")
                        Button(model.calibrating ? "Measuring…" : "Calibrate") { model.calibrateGPU() }
                            .disabled(model.calibrating || !model.helperReachable)
                    }
                }
                if !model.calibrationMessage.isEmpty {
                    Text(model.calibrationMessage).font(.caption).foregroundStyle(.secondary)
                }
                LabeledContent("GPU 0 % floor") {
                    HStack {
                        TextField("", value: Binding(get: { model.config.gpuFloorWatts }, set: { v in model.update { $0.gpuFloorWatts = v } }),
                                  format: .number.precision(.fractionLength(1)))
                            .frame(width: 60).multilineTextAlignment(.trailing)
                        Text("W")
                    }
                }
                Text("The GPU limit is a firmware power target: at 50 % with 70 W as 100 %, the GPU is held at 35 W. Calibrate runs a 6-second full GPU load to measure your Mac's real maximum.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("GPU") }

            Section {
                Picker("Low Power Mode at CPU", selection: Binding(get: { model.config.lowPowerModeAtOrBelow ?? -1 },
                                                                    set: { v in model.update { $0.lowPowerModeAtOrBelow = v < 0 ? nil : v } })) {
                    Text("Never").tag(-1)
                    ForEach([90, 80, 70, 60, 50, 40, 30, 20, 10, 0], id: \.self) { Text("≤ \($0) %").tag($0) }
                }
                Toggle("Pause and resume heavy apps to hold the CPU budget", isOn: Binding(get: { model.config.dutyCycleEnabled }, set: { v in model.update { $0.dutyCycleEnabled = v } }))
                Picker("Move throttled apps to efficiency cores at CPU", selection: Binding(get: { model.config.efficiencyCoresAtOrBelow },
                                                                                             set: { v in model.update { $0.efficiencyCoresAtOrBelow = v } })) {
                    Text("Never").tag(-1)
                    ForEach([90, 70, 50, 30, 20, 10, 0], id: \.self) { Text("≤ \($0) %").tag($0) }
                }
                LabeledContent("Never pause") {
                    TextField("App names, comma separated", text: Binding(
                        get: { model.config.excludedApps.joined(separator: ", ") },
                        set: { v in model.update { $0.excludedApps = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } } }))
                }
                Text("Apple Silicon has no CPU clock or power cap that third-party apps can set. The CPU level is enforced as a CPU-time budget: apps using more than their share are paused for a fraction of every 100 ms. System processes and the window server are never paused.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("CPU") }

            FanSettingsSection()
            }
            .disabled(!model.helperReachable)
        }
        .formStyle(.grouped)
    }
}

private struct MonitorTab: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let s = model.sample
        ScrollView {
            VStack(spacing: 10) {
                chipCard
                chart("CPU usage", Palette.cpu, model.cpuHistory.values, 1, String(format: "%.0f %%", s.cpuUsage * 100))
                chart("GPU usage", Palette.gpu, model.gpuHistory.values, 1, String(format: "%.0f %%", s.gpuUsage * 100))
                chart(s.cpuPowerEstimated ? "CPU power (≈ chip − GPU − ANE)" : "CPU power", Palette.cpu, model.cpuPowerHistory.values, nil, s.cpuPowerW.watts)
                chart("GPU power", Palette.gpu, model.gpuPowerHistory.values, nil, s.gpuPowerW.watts, guide: s.gpuCapW)
                chart("Neural Engine activity (estimate)", Palette.ane, model.aneHistory.values, 1, s.anePowerW.watts)
                chart("SoC temperature", Palette.temp, model.tempHistory.values, nil, String(format: "%.1f °C", s.socTempC))
                if s.memTotalGB > 0 {
                    chart("Memory used" + (s.swapUsedGB > 0.05 ? String(format: " · swap %.1f GB", s.swapUsedGB) : ""), .teal,
                          model.memHistory.values, 1, String(format: "%.1f / %.0f GB", s.memUsedGB, s.memTotalGB))
                }
                if s.systemPowerW > 0 {
                    chart("Whole Mac power (SMC)", .yellow, model.systemPowerHistory.values, nil, s.systemPowerW.watts)
                }
                if !s.fanRPM.isEmpty {
                    Card {
                        HStack {
                            Text("Fans").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                            Spacer()
                            Text(s.fanRPM.map { $0 < 1 ? "off" : String(format: "%.0f rpm", $0) }.joined(separator: " · "))
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        }
                    }
                }
                if s.totalCores > 0 {
                    Card {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Per core").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                            HStack(alignment: .bottom, spacing: 3) {
                                ForEach(Array(s.perCoreUsage.enumerated()), id: \.offset) { _, u in
                                    RoundedRectangle(cornerRadius: 2).fill(Palette.cpu.opacity(0.25 + 0.75 * u))
                                        .frame(height: max(3, 40 * u))
                                }
                            }
                            .frame(height: 40, alignment: .bottom)
                        }
                    }
                }
            }
            .padding()
        }
    }
    private var chipCard: some View {
        let c = model.chip
        return Card {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Image(systemName: "cpu.fill").foregroundStyle(Palette.cpu)
                    Text(c.name).font(.system(size: 13, weight: .semibold))
                    Text(c.modelID).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%.0f GB", c.memoryGB)).font(.caption).foregroundStyle(.secondary)
                }
                Text("\(c.performanceCores) performance + \(c.efficiencyCores) efficiency cores · \(c.gpuCores)-core GPU (\(c.gpuDriver.isEmpty ? "unknown driver" : c.gpuDriver))")
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Badge(text: c.hasGPUPowerCap ? "GPU CAP" : "GPU READ-ONLY", color: c.hasGPUPowerCap ? Palette.free : .gray)
                    Badge(text: c.hasNeuralEngine ? "ANE READ-ONLY" : "NO ANE", color: .gray)
                    Badge(text: c.hasSMCPower ? "SMC POWER" : "NO SMC POWER", color: c.hasSMCPower ? Palette.free : .gray)
                    if c.fanCount > 0 { Badge(text: "\(c.fanCount) FAN\(c.fanCount > 1 ? "S" : "")", color: .gray) }
                }
            }
        }
    }

    private func chart(_ title: String, _ color: Color, _ v: [Double], _ max: Double?, _ now: String, guide: Double? = nil) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    Spacer()
                    // No number-roll animation: it re-rendered the page many times a second (profiled).
                    Text(now).font(.system(size: 12, weight: .semibold).monospacedDigit())
                }
                Sparkline(values: v, color: color, maxValue: max ?? Swift.max((v.max() ?? 1) * 1.15, guide ?? 0, 1), guide: guide).frame(height: 46)
            }
        }
    }
}

private struct HelperTab: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Form {
            Section {
                LabeledContent("Status") {
                    HStack(spacing: 6) {
                        Circle().fill(model.helperReachable ? Palette.free : (model.helperInstalled ? Palette.limited : .gray)).frame(width: 8, height: 8)
                        Text(model.helperReachable ? "Running (v\(model.helperStatus?.version ?? "?"))\(model.helperOutdated ? ", update available" : "")" : model.helperAccess == .unreadable ? "Running, but it doesn’t fit this app" : model.helperInstalled ? "Installed, not responding" : "Not installed")
                    }
                }
                LabeledContent("Location") { Text(PL.helperPath).font(.caption).textSelection(.enabled) }
                HStack {
                    Button(model.helperInstalled ? (model.helperOutdated ? "Update Helper…" : "Reinstall Helper…") : "Install Helper…") { model.installHelper() }
                    Button("Uninstall…", role: .destructive) { model.uninstallHelper() }.disabled(!model.helperInstalled)
                    if model.installing { ProgressView().controlSize(.small) }
                }
                .disabled(model.installing)
                if !model.installMessage.isEmpty { Text(model.installMessage).font(.caption).foregroundStyle(.secondary) }
            } header: { Text("Privileged helper") } footer: {
                Text("The helper is a LaunchDaemon. It reapplies your limits after sleep and restart, resumes any paused app if it stops for any reason, and releases everything when it is uninstalled.")
            }
            Section {
                Button(model.loadingPM ? "Sampling…" : "Take a powermetrics sample") {
                    model.loadingPM = true
                    model.helper.powermetrics { out in
                        model.pm = out.split(separator: "\n").filter {
                            $0.contains("Power") || $0.contains("frequency") || $0.contains("active residency")
                        }.joined(separator: "\n")
                        model.loadingPM = false
                    }
                }
                .disabled(!model.helperReachable || model.loadingPM)
                if !model.pm.isEmpty { Text(model.pm).font(.system(size: 10, design: .monospaced)).textSelection(.enabled) }
            } header: { Text("Diagnostics") }
        }
        .formStyle(.grouped)
    }
}

private struct AboutTab: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    Tolly()
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Tolly keeps the lamp").font(.headline)
                        Text("He is the face of these projects and only a picture here: PerfLimiter has no AI in it.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text("What is real, what is approximate").font(.title3.weight(.semibold))
                row("GPU", "REAL", Palette.free, "A firmware power target on the GPU (AGX “SetMaxGPUAbsolutePower”). The GPU changes its clock to stay at the target. Measured on this Mac: 20 W cap → 20.0 W, 5 W → 5.0 W.")
                row("CPU – Low Power Mode", "REAL", Palette.free, "macOS's own Low Power Mode (pmset powermode 1) lowers CPU and GPU clocks system-wide. It is a single step, so it's used for lower levels.")
                row("CPU – efficiency cores", "REAL", Palette.free, "At low levels the throttled apps get Darwin background priority, which keeps them on the efficiency cores only.")
                row("CPU – budget", "APPROX", Palette.limited, "Apple Silicon has no settable CPU clock or power cap. The level is enforced as a CPU-time budget by pausing and resuming heavy apps in 100 ms slices. Total CPU usage follows the slider; the effect on apps is stutter rather than a slower clock.")
                row("Fan speed", "REAL", Palette.free, "Auto (macOS) or Custom: one fixed speed for all fans, or one per fan, inside the range this Mac reports, read back from the fan controller. It works with or without the CPU and GPU limits. Auto until you choose Custom. macOS takes the fans back on Quit, sleep, a hot chip, or when the temperature cannot be read. Tested on a MacBook Pro with M4 Max.")
                row("Sustained performance", "REAL", Palette.free, "Called Overclock in earlier versions. Asks macOS for High Power Mode where this Mac has it, switches Low Power Mode and PerfLimiter's limits off, and can hold the fans at full speed if you choose that. It helps a Mac keep its speed under long, heavy load. It does not raise the chip's top clocks: Apple's signed firmware sets those and no app can change them. macOS can still slow the chip down to protect it.")
                row("GPU memory (an extra of Sustained performance)", "REAL", Palette.free, "If you choose it, the GPU may use more of the shared memory than macOS allows by default, which helps very large AI models. It is a limit, not a speed: Apple fixes how fast the memory runs. It uses an undocumented kernel setting and goes back to macOS's value when Sustained performance ends.")
                row("Extra brightness", "REAL", Palette.free, "On XDR screens, ordinary windows can use part of the brightness macOS keeps for HDR video. macOS still controls the panel and can take it back. It ends by itself when the Mac is too hot, sleeps, changes displays or has 20 % battery or less.")
                row("Display brightness ceiling", "EXPERIMENTAL", Palette.limited, "Built-in display only. It only lowers brightness; change brightness yourself and PerfLimiter lets go.")
                row("Battery", "READ-ONLY", .gray, "Health facts are read and the charge reminder is a notification. PerfLimiter does not stop charging or set a charge limit.")
                row("Neural Engine", "N/A", .gray, "macOS exposes no control for the Neural Engine. PerfLimiter shows its power and an activity estimate only.")
                Text("“Applied and verified” in Limits means PerfLimiter read the value back from the Mac after setting it. “≈” marks an estimate. “—” means this Mac does not report the value.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text("Tested and not possible: CPU core offlining (cpuctl, refused by the kernel), the CLPC power-target API (needs an Apple-only entitlement).")
                    .font(.caption).foregroundStyle(.secondary)
                Divider().padding(.vertical, 4)
                Text("PerfLimiter \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") · MIT License")
                    .font(.callout.weight(.medium))
                Text("PerfLimiter is free and open source. If it makes your Mac experience better, consider supporting its development.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Link("Website", destination: URL(string: "https://openiteration.github.io/PerfLimiter/")!)
                    Link("Source code", destination: URL(string: "https://github.com/OpenIteration/PerfLimiter")!)
                    Button("Buy me a beer") { model.donation.page = .home; model.settingsTab = "support" }
                }
                .controlSize(.small)
            }
            .padding(20)
        }
    }
    private func row(_ t: String, _ badge: String, _ c: Color, _ d: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack { Text(t).font(.headline); Badge(text: badge, color: c) }
            Text(d).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
