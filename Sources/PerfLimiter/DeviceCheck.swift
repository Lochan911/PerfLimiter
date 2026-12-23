// DeviceCheck.swift — "Check this Mac": switches every control on for a moment and measures whether
// something really happened, then gives everything back.
//
// A control counts as working only when its EFFECT was seen: less GPU power, less CPU use, fans
// that turn, a new program that gets more memory. A setting that merely reads back is not enough.
import SwiftUI
import PerfLimiterShared

@MainActor
final class DeviceCheck: ObservableObject {
    enum Outcome: String { case waiting = "…", running = "running", works = "works", partly = "unclear", fails = "does not work", missing = "not on this Mac" }
    struct Item: Identifiable { let id: String; let title: String; var outcome = Outcome.waiting; var detail = "" }

    @Published private(set) var items: [Item] = []
    @Published private(set) var running = false
    @Published private(set) var message = ""
    @Published private(set) var finishedAt: Date?
    @Published var copied = false
    private var stopAsked = false
    func stop() { stopAsked = true }

    private func set(_ id: String, _ o: Outcome, _ d: String = "") {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].outcome = o; items[i].detail = d
    }
    private func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    /// A helper call that cannot hang: nil when no answer came in time.
    private func ask<T>(_ seconds: Double = 40, _ call: (@escaping (T?) -> Void) -> Void) async -> T? {
        await withCheckedContinuation { c in
            var open = true
            func finish(_ v: T?) { if open { open = false; c.resume(returning: v) } }
            call { v in DispatchQueue.main.async { finish(v) } }
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { finish(nil) }
        }
    }
    /// The mean of a reading over some seconds, one value per second.
    private func mean(_ m: AppModel, seconds: Int, skip: Int, _ value: (TelemetrySample) -> Double) async -> Double {
        var v = [Double]()
        for i in 0..<seconds { await pause(1); if i >= skip { v.append(value(m.sample)) } }
        return v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count)
    }
    private static func tool(_ args: [String]) -> Process {
        let p = Process()
        p.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/plctl"); p.arguments = args
        p.standardError = FileHandle.nullDevice
        return p
    }
    /// What a program that starts now is allowed to use on the GPU, in MB.
    private static func newProgramGPUMemory() async -> Int? {
        await Task.detached { () -> Int? in
            let p = await tool(["gpu-memory", "now"]), out = Pipe(); p.standardOutput = out
            guard (try? p.run()) != nil else { return nil }
            let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
            return Int(String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }.value
    }

    /// Why it cannot start now, or nil.
    func blocked(_ m: AppModel) -> String? {
        if !m.helperReachable { return "Install the helper first (Settings → Helper)." }
        if m.helperOutdated || m.helperStatus?.gpuMemoryLimitMB == nil && GPUMemory.limitMB != nil { return "Update the helper first (Settings → Helper)." }
        if m.config.enabled || m.overclockOn || m.heldAlone || m.optimizeOn || m.extraBrightness.on { return "Switch everything off first: limits, Optimize, Sustained performance, Extra brightness, and Fans and GPU memory to Auto." }
        if m.apps.budgetCount > 0 { return "Release all app budgets first (Apps window): they would change the measurements. PerfLimiter does not do that behind your back." }
        if m.calibrating || m.applying { return "PerfLimiter is still busy with something else." }
        return nil
    }

    func run(_ m: AppModel) async {
        guard !running else { return }
        if let why = blocked(m) { message = why; return }
        // A busy Mac would spoil the measurements, and the checks would disturb the work.
        if m.sample.cpuUsage > 0.4 || m.sample.gpuUsage > 0.4 { message = "This Mac is busy right now. Let the work finish, then try again."; return }
        running = true; stopAsked = false; finishedAt = nil; message = ""; m.checking = true
        items = [("sensors", "Sensors"), ("gpu", "GPU limit"), ("cpu", "CPU limit"), ("low", "Low Power Mode"), ("high", "High Power Mode (Sustained performance)"), ("fans", "Fan speed"),
                 ("memory", "GPU memory"), ("light", "Extra brightness"), ("back", "Everything given back")].map { Item(id: $0.0, title: $0.1) }
        let mine = m.config
        let before = (mode: m.helperStatus.map { [$0.lowPowerMode, $0.highPowerMode == true] }, memory: GPUMemory.limitMB, own: await Self.newProgramGPUMemory())
        let gen: UInt64 = await ask { reply in m.helper.beginSession(minutes: 5) { reply($0) } } ?? 0
        var base = LimitConfig(); base.enabled = true; base.session = gen; base.lowPowerModeAtOrBelow = nil; base.gpuReferenceWatts = mine.gpuReferenceWatts
        base.excludedApps = mine.excludedApps
        func send(_ change: (inout LimitConfig) -> Void) async -> HelperStatus? {
            var c = base; change(&c)
            let s: HelperStatus? = await ask { reply in m.helper.apply(c) { reply($0) } }
            if let s { m.helperStatus = s }
            return s
        }
        func field(_ s: HelperStatus?, _ name: String) -> Bool { s?.fields?.contains { $0.key.field == name && $0.state == .applied } == true }

        if gen == 0 { message = "The helper did not start a session. See Settings → Helper." }
        else {
            sensors(m)
            if !stopAsked { await gpu(m, send, field) }
            if !stopAsked { await cpu(m, send) }
            if !stopAsked { await modes(m, send, field) }
            if !stopAsked { await fansAndMemory(m, before.own, send) }
            if !stopAsked { await light(m) }
        }
        // Always, also after Stop: everything back, then the person's own settings are stored again.
        set("back", .running)
        m.extraBrightness.stop()
        let _: HelperStatus? = await ask { reply in m.helper.releaseAll { reply($0) } }
        var keep = mine; keep.enabled = false; keep.session = nil
        let _: HelperStatus? = await ask { reply in m.helper.apply(keep) { reply($0) } }
        await pause(6)
        let now: HelperStatus? = await ask { reply in m.helper.status { reply($0) } }
        if let now { m.helperStatus = now }
        m.config = keep; m.refreshFans()
        var wrong = [String]()
        if now == nil { wrong.append("the helper did not answer") }
        if let b = before.mode, let n = now, b != [n.lowPowerMode, n.highPowerMode == true] { wrong.append("energy mode") }
        if before.memory != GPUMemory.limitMB { wrong.append("GPU memory") }
        if m.fans.contains(where: \.isManual) { wrong.append("fans") }
        if now?.gpuCapW != nil { wrong.append("GPU limit") }
        if now?.restorePending.isEmpty == false { wrong.append("a restore is pending") }
        set("back", wrong.isEmpty ? .works : .fails, wrong.isEmpty ? "Energy mode, GPU, fans and memory are as they were." : "Not back yet: " + wrong.joined(separator: ", ") + ". Quit & restore tries again.")
        for i in items where i.outcome == .waiting { set(i.id, .partly, "Skipped.") }
        m.checking = false; running = false; finishedAt = Date()
        m.logEvent(.mode, "Checked this Mac: " + summary)
    }

    private func sensors(_ m: AppModel) {
        let s = m.sample
        var missing = [String]()
        if s.socTempC <= 0 { missing.append("temperature") }
        if s.pClusterMHz <= 0 { missing.append("CPU clock") }
        if ChipClocks.maxMHz.gpu <= 0 { missing.append("GPU clock") }
        if s.socPowerW <= 0, s.cpuPowerW <= 0 { missing.append("CPU power") }
        set("sensors", missing.isEmpty ? .works : .partly, missing.isEmpty ? String(format: "%.0f °C, CPU %.2f GHz of %.2f, chip %.1f W", s.socTempC, s.pClusterMHz / 1000, ChipClocks.maxMHz.performance / 1000, s.socPowerW)
            : "Not readable: " + missing.joined(separator: ", ") + ".")
    }

    private func gpu(_ m: AppModel, _ send: ((inout LimitConfig) -> Void) async -> HelperStatus?, _ field: (HelperStatus?, String) -> Bool) async {
        guard m.chip.hasGPUPowerCap else { set("gpu", .missing, "This Mac's GPU driver has no power target."); return }
        set("gpu", .running, "Full GPU load for 4 seconds, then the same with a limit…")
        let burner = GPUBurner(); burner.start(); defer { burner.stop() }
        let free = await mean(m, seconds: 5, skip: 2) { $0.gpuPowerW }
        guard free > 3 else { set("gpu", .partly, "The GPU load could not be measured."); return }
        let s = await send { $0.gpuReferenceWatts = free; $0.gpuLevel = 40 }
        let capped = await mean(m, seconds: 5, skip: 2) { $0.gpuPowerW }
        let text = String(format: "%.0f W without a limit, %.0f W at 40 %%", free, capped)
        set("gpu", field(s, "gpu.power") || s?.gpuCapW != nil ? (capped < free * 0.7 ? .works : .fails) : .fails, text)
        _ = await send { _ in }
    }

    private func cpu(_ m: AppModel, _ send: ((inout LimitConfig) -> Void) async -> HelperStatus?) async {
        set("cpu", .running, "Every core busy, first free, then limited to 40 %…")
        // The limit never pauses PerfLimiter's own programs or those of macOS, so neither can be the load.
        // A copy under another name, outside the app, is treated like any app a person installed.
        // It ends by itself after 12 seconds, whatever happens here.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("perflimiter-check-\(UUID().uuidString)")
        let copy = folder.appendingPathComponent("TestLoad"), load = Process()
        defer {
            if load.isRunning { kill(load.processIdentifier, SIGKILL) }      // also ends it while it is paused
            try? FileManager.default.removeItem(at: folder)
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(contentsOf: Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/plctl")).write(to: copy)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: copy.path)
            load.executableURL = copy; load.arguments = ["burn", "12"]
            load.standardOutput = FileHandle.nullDevice; load.standardError = FileHandle.nullDevice
            try load.run()
        } catch { set("cpu", .partly, "The test load did not start."); return }
        let free = await mean(m, seconds: 4, skip: 1) { $0.cpuUsage }
        _ = await send { $0.cpuLevel = 40 }
        let limited = await mean(m, seconds: 6, skip: 2) { $0.cpuUsage }
        set("cpu", free < 0.7 ? .partly : limited < 0.6 ? .works : .fails, String(format: "%.0f %% busy without a limit, %.0f %% when limited to 40 %%", free * 100, limited * 100) + (free < 0.7 ? "" : ". Programs of macOS itself are never slowed."))
        _ = await send { _ in }
    }

    private func modes(_ m: AppModel, _ send: ((inout LimitConfig) -> Void) async -> HelperStatus?, _ field: (HelperStatus?, String) -> Bool) async {
        set("low", .running)
        var s = await send { $0.lowPowerModeAtOrBelow = 100 }
        await pause(1.5)
        // Asked from macOS itself, not from PerfLimiter's own record.
        let on = ProcessInfo.processInfo.isLowPowerModeEnabled
        set("low", on ? .works : s?.lowPowerMode == true ? .partly : .fails, on ? "macOS confirms that Low Power Mode is on." : s?.lowPowerMode == true ? "Set, but macOS does not report it as on." : "macOS did not switch it on.")
        guard m.helperStatus?.highPowerSupported == true else { set("high", .missing, "macOS offers no High Power Mode here. Sustained performance then only switches Low Power Mode off."); _ = await send { _ in }; return }
        set("high", .running)
        s = await send { $0.enabled = false; $0.overclock = true }
        await pause(1)
        let high = s?.highPowerMode == true && !ProcessInfo.processInfo.isLowPowerModeEnabled
        set("high", high ? .works : .fails, high ? "macOS took High Power Mode." : "macOS did not take it.")
    }

    private func fansAndMemory(_ m: AppModel, _ own: Int?, _ send: ((inout LimitConfig) -> Void) async -> HelperStatus?) async {
        let range = m.gpuMemoryRange, size = range.map { $0.maxMB > $0.defaultMB + 512 ? $0.maxMB : $0.defaultMB / 1024 * 1024 - 1024 }
        let speeds = m.fans.map { Int(($0.minRPM + $0.maxRPM) / 2) }
        if speeds.isEmpty { set("fans", .missing, m.chip.fanCount == 0 ? "This Mac has no fan." : "The fan controller of this Mac is not one PerfLimiter knows.") } else { set("fans", .running, "To the middle of the range; this takes up to 25 seconds…") }
        if size == nil { set("memory", .missing, "This macOS has no such setting.") } else { set("memory", .running) }
        let s = await send { $0.enabled = false; $0.gpuMemoryMB = size; $0.fanRPMs = speeds.isEmpty ? nil : speeds }
        if let size {
            let got = await Self.newProgramGPUMemory()
            let ok = got.map { abs($0 - size) <= 64 } ?? false
            set("memory", ok ? .works : .fails, ok ? "A new program got \(size) MB instead of \(own ?? 0)." : "Asked for \(size) MB, a new program got \(got.map(String.init) ?? "no answer").")
        }
        guard !speeds.isEmpty else { return }
        var now = [Double]()
        for _ in 0..<25 where !stopAsked {
            m.refreshFans(); now = m.fans.map(\.actualRPM)
            if zip(now, speeds).allSatisfy({ abs($0 - Double($1)) < Double($1) * 0.1 }) { break }
            await pause(1)
        }
        let ok = !now.isEmpty && zip(now, speeds).allSatisfy { abs($0 - Double($1)) < Double($1) * 0.1 }
        let text = "Asked for \(speeds.map(String.init).joined(separator: " / ")), turning at \(now.map { String(Int($0)) }.joined(separator: " / ")) RPM."
        set("fans", ok ? .works : .fails, ok || s?.lastEvent.isEmpty != false ? text : text + " " + (s?.lastEvent ?? ""))
    }

    private func light(_ m: AppModel) async {
        guard ExtraBrightness.supported else { set("light", .missing, "Only the built-in XDR screens of the MacBook Pro have brightness to spare."); return }
        set("light", .running, "The screen gets brighter for a moment…")
        m.extraBrightness.start(); await pause(4)
        let f = m.extraBrightness.factor, top = ExtraBrightness.tableTop ?? 1
        m.extraBrightness.stop()
        set("light", f > 1.05 && top > 1.05 ? .works : .fails, f > 1.05 ? String(format: "macOS allowed %.0f %% of the normal signal.", f * 100) : (m.extraBrightness.note ?? "macOS allowed nothing extra."))
    }

    // MARK: result

    var summary: String {
        let works = items.filter { $0.outcome == .works }.count, bad = items.filter { $0.outcome == .fails }, none = items.filter { $0.outcome == .missing }.count
        return "\(works) work" + (none > 0 ? ", \(none) not on this Mac" : "") + (bad.isEmpty ? "" : ", not working: " + bad.map(\.title).joined(separator: ", ")) + "."
    }
    /// Chip, model and results. No name, serial number or other personal detail.
    func report(_ m: AppModel) -> String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return (["PerfLimiter \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") · \(m.chip.name) (\(m.chip.modelID)) · \(m.chip.performanceCores)+\(m.chip.efficiencyCores) CPU, \(m.chip.gpuCores) GPU cores · \(Int(m.chip.memoryGB)) GB · macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)", ""]
            + items.map { "- \($0.title): **\($0.outcome.rawValue)**. \($0.detail)" }).joined(separator: "\n")
    }
}

struct CheckTab: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var check: DeviceCheck

    var body: some View {
        Form {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Does everything really work on this Mac?").font(.headline)
                        Text("\(model.chip.name) · \(model.chip.modelID) · \(Int(model.chip.memoryGB)) GB").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if check.running { ProgressView().controlSize(.small); Button("Stop") { check.stop() } }
                    else { Button(check.finishedAt == nil ? "Check now" : "Check again") { check.copied = false; Task { await check.run(model) } }.buttonStyle(.borderedProminent).tint(Palette.accent) }
                }
                Text("About one minute. Every control is switched on for a moment and its effect is measured: the GPU and CPU work hard, the fans get louder and the screen gets brighter. Then everything goes back to how it was. Save your work and stop heavy jobs first; busy apps are slowed for a few seconds.")
                    .font(.caption).foregroundStyle(.secondary)
                if !check.message.isEmpty { Text(check.message).font(.callout).foregroundStyle(.orange) }
            }
            if !check.items.isEmpty {
                Section {
                    ForEach(check.items) { i in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            icon(i.outcome).frame(width: 18)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(i.title)
                                if !i.detail.isEmpty { Text(i.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                            }
                            Spacer()
                            Text(i.outcome.rawValue).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                } footer: { if check.finishedAt != nil { Text(check.summary) } }
            }
            if check.finishedAt != nil {
                Section {
                    HStack {
                        Button(check.copied ? "Copied" : "Copy result") { NSPasteboard.general.clearContents(); check.copied = NSPasteboard.general.setString(check.report(model), forType: .string) }
                        Button("Share it on GitHub…") { share() }
                    }
                    Text("PerfLimiter was developed on one MacBook Pro. Your result shows others with the same Mac what works. It contains the chip, the model, macOS and the lines above, nothing personal. The button opens GitHub in your browser with the text filled in; you decide whether to send it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
    @ViewBuilder private func icon(_ o: DeviceCheck.Outcome) -> some View {
        switch o {
        case .works: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .fails: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        case .partly: Image(systemName: "questionmark.circle.fill").foregroundStyle(.orange)
        case .missing: Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
        case .running: ProgressView().controlSize(.mini)
        case .waiting: Image(systemName: "circle").foregroundStyle(.tertiary)
        }
    }
    private func share() {
        var c = URLComponents(string: "https://github.com/OpenIteration/PerfLimiter/issues/new")!
        // The repository takes issues only through its forms, so the text goes into that form's field.
        c.queryItems = [.init(name: "template", value: "mac_results.yml"), .init(name: "title", value: "Check result: \(model.chip.name) (\(model.chip.modelID))"), .init(name: "check", value: check.report(model))]
        if let u = c.url { NSWorkspace.shared.open(u) }
    }
}
