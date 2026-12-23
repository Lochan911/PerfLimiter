// GPUMemoryControl.swift — GPU memory as its own control: Auto (macOS) or Custom (a size in GB).
//
// It works like the fans: held with or without "Limit performance", given back on Auto, Quit or a
// crash. The helper keeps the size inside this Mac's range and reads it back.
import SwiftUI
import PerfLimiterShared

extension AppModel {
    var gpuMemoryRange: GPUMemoryRange? { helperStatus?.gpuMemoryRange }
    var gpuMemoryCustom: Bool { config.gpuMemoryMB != nil }
    private static let lastKey = "gpuMemory.lastMB"
    static let atLaunchKey = "gpuMemory.atLaunch"

    func setGPUMemoryCustom(_ on: Bool) {
        guard on != gpuMemoryCustom, let r = gpuMemoryRange else { return }
        let last = UserDefaults.standard.integer(forKey: Self.lastKey)
        setGPUMemory(on ? (last > 0 ? r.clamp(last) : r.recommendedMB) : nil)
    }
    /// A size in MB, or nil for macOS's own.
    func setGPUMemory(_ requested: Int?) {
        guard helperReachable, let r = gpuMemoryRange else { return }
        let mb = requested.map { r.clamp(Int((Double($0) / 1024).rounded()) * 1024) }
        guard mb != config.gpuMemoryMB else { return }
        let was = gpuMemoryCustom
        config.gpuMemoryMB = mb
        gpuMemoryBeforeOverclock = mb                   // the newest choice also survives the end of Overclock
        gpuMemoryChangedAt = Date()
        if let mb { UserDefaults.standard.set(mb, forKey: Self.lastKey) }
        sendHeld(alreadyHeld: was || fanCustom)
        gpuMemoryNote?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.logEvent(.mode, mb.map { "GPU memory limit set to \($0 / 1024) GB." } ?? "GPU memory limit given back to macOS.") }
        }
        gpuMemoryNote = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }
    /// "Set it again when PerfLimiter opens", only when that was switched on. macOS forgets the size at a restart.
    func restoreGPUMemoryAtLaunch() {
        let last = UserDefaults.standard.integer(forKey: Self.lastKey)
        guard !HelperClient.readOnly, FanCheck.logPath == nil, UserDefaults.standard.bool(forKey: Self.atLaunchKey), last > 0, !gpuMemoryCustom else { return }
        setGPUMemory(last)
    }

    /// What is really set, from what the helper read back.
    var gpuMemoryLine: (text: String, warn: Bool) {
        guard let r = gpuMemoryRange else { return ("Not available on this Mac.", false) }
        let own = String(format: "%.0f", Double(r.defaultMB) / 1024)
        guard let mb = config.gpuMemoryMB else {
            if let set = helperStatus?.gpuMemoryLimitMB, set > 0, !applying { return ("Set to \(set / 1024) GB outside PerfLimiter.", false) }
            return ("macOS decides: up to \(own) of \(r.totalMB / 1024) GB.", false)
        }
        let field = helperStatus?.fields?.first { $0.key.field == "gpu.memory" }
        if field?.state == .userOverride { return ("Something else changed the limit, so PerfLimiter let go of it.", true) }
        guard field?.state == .applied, helperStatus?.gpuMemoryLimitMB == mb else { return applying || applyWork != nil ? ("Applying…", false) : ("Not set: macOS did not take this size.", true) }
        let left = String(format: "%.0f", r.leftGB(mb))
        if mb > r.recommendedMB { return ("Set. Only \(left) GB stay for macOS and apps if a model fills it.", true) }
        if mb < r.defaultMB { return ("Set. Less than macOS's own \(own) GB: big models may not load.", false) }
        return ("Set. \(left) GB stay for macOS and apps.", false)
    }
}

/// Auto | Custom.
struct GPUMemoryPicker: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Picker("GPU memory", selection: Binding(get: { model.gpuMemoryCustom }, set: { model.setGPUMemoryCustom($0) })) {
            Text("Auto").tag(false)
            Text("Custom").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .disabled(!model.helperReachable || model.gpuMemoryRange == nil)
        .help("Auto: macOS decides how much memory the GPU may use. Custom: you do, for example for a big AI model.")
    }
}

struct GPUMemorySlider: View {
    @EnvironmentObject var model: AppModel
    var range: GPUMemoryRange
    var body: some View {
        Slider(value: Binding(get: { Double(model.config.gpuMemoryMB ?? range.recommendedMB) / 1024 }, set: { model.setGPUMemory(Int($0.rounded()) * 1024) }),
               in: Double(range.minMB) / 1024...Double(range.maxMB) / 1024)
            .tint(Palette.gpu)
            .accessibilityLabel("GPU memory").accessibilityValue("\((model.config.gpuMemoryMB ?? 0) / 1024) gigabytes")
    }
}

/// The row in the menu-bar panel, under the fans.
struct GPUMemoryPanelRow: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let line = model.gpuMemoryLine
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: "memorychip.fill").foregroundStyle(Palette.gpu).frame(width: 16)
                Text("GPU memory").font(.system(size: 12, weight: .medium))
                Spacer()
                GPUMemoryPicker().controlSize(.small)
            }
            if model.gpuMemoryCustom, let r = model.gpuMemoryRange {
                HStack(spacing: 6) {
                    GPUMemorySlider(range: r).controlSize(.small)
                    Text("\((model.config.gpuMemoryMB ?? 0) / 1024) GB")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(Palette.gpu).frame(width: 70, alignment: .trailing)
                }
            }
            HStack(alignment: .firstTextBaseline) {
                Text(line.text).font(.system(size: 10)).foregroundStyle(line.warn ? Color.orange : .secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                if let used = GPUMemory.inUseMB {
                    Text(String(format: "In use %.1f GB", Double(used) / 1024)).font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                }
            }
        }
        .opacity(model.helperReachable ? 1 : 0.55)
    }
}

/// What the AI page remembers while the app runs.
final class AIPage: ObservableObject {
    @Published var file: (name: String, gb: Double)?
    @Published var programs: [AIPrograms.Found] = []
    /// The model’s own numbers, for people who know them.
    @Published var exact = false
    @Published var layers = 32
    @Published var kvHeads = 8
    @Published var headWidth = 128
}

/// Settings → AI models: the memory for the GPU, what fits in it, and which AI apps must be reopened.
struct AITab: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(AppModel.atLaunchKey) private var atLaunch = false
    @AppStorage("ai.billions") private var billions = 32.0
    @AppStorage("ai.bits") private var bits = 4
    @AppStorage("ai.tokens") private var tokens = 8192
    @ObservedObject var page: AIPage
    private var file: (name: String, gb: Double)? { page.file }

    var body: some View {
        Form {
            memory
            fit
            running
        }
        .formStyle(.grouped)
        .task { while !Task.isCancelled { let p = AIPrograms.running(); if p != page.programs { page.programs = p }; try? await Task.sleep(nanoseconds: 3_000_000_000) } }
    }

    @ViewBuilder private var memory: some View {
        Section {
            if let r = model.gpuMemoryRange {
                LabeledContent("Memory the GPU may use") { GPUMemoryPicker() }
                bar(r)
                if model.gpuMemoryCustom {
                    HStack {
                        GPUMemorySlider(range: r).labelsHidden()
                        Text("\((model.config.gpuMemoryMB ?? 0) / 1024) GB").monospacedDigit().frame(width: 60, alignment: .trailing)
                    }
                }
                HStack {
                    Button("macOS default (\(r.defaultMB / 1024) GB)") { model.setGPUMemory(nil) }
                    if r.recommendedMB > r.defaultMB { Button("Comfortable (\(r.recommendedMB / 1024) GB)") { model.setGPUMemory(r.recommendedMB) } }
                    if r.maxMB > r.recommendedMB { Button("Maximum (\(r.maxMB / 1024) GB)") { model.setGPUMemory(r.maxMB) } }
                }
                .controlSize(.small).disabled(!model.helperReachable)
                let line = model.gpuMemoryLine
                Text(line.text).font(.caption).foregroundStyle(line.warn ? Color.orange : .secondary)
                Toggle("Set my size again whenever PerfLimiter opens", isOn: $atLaunch)
                Text("This is a ceiling, not a reservation: other apps keep the memory until a model really uses it. A model that does not fit on the GPU loads only partly or not at all, and gets slow. Quit, a crash or Auto gives macOS's own value back. It does not make the memory faster; Apple fixes that.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text(model.helperReachable ? "This needs the newest helper (Settings → Helper → Update), or this macOS has no such setting." : "This needs the helper: Settings → Helper.")
                    .foregroundStyle(.secondary)
            }
        } header: { Text("GPU memory") }
    }

    private func bar(_ r: GPUMemoryRange) -> some View {
        let limit = model.config.gpuMemoryMB ?? r.defaultMB, used = min(GPUMemory.inUseMB ?? 0, limit)
        return VStack(alignment: .leading, spacing: 4) {
            GeometryReader { g in
                let w = g.size.width / Double(r.totalMB)
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(Palette.gpu.opacity(0.35)).frame(width: w * Double(limit))
                    Capsule().fill(Palette.gpu).frame(width: max(6, w * Double(used)))
                    Rectangle().fill(.primary.opacity(0.5)).frame(width: 1.5).offset(x: w * Double(r.defaultMB))
                }
            }
            .frame(height: 12)
            Text(String(format: "%.1f GB in use by the GPU · up to %d GB allowed · %d GB in this Mac · the line marks macOS's own limit", Double(GPUMemory.inUseMB ?? 0) / 1024, limit / 1024, r.totalMB / 1024))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: what fits

    private var weights: Double { file?.gb ?? ModelFit.weightsGB(billions: billions, bits: bits) }
    /// For a chosen file the size in parameters is only needed for the conversation memory: assume 4 to 5 bits.
    private var context: Double {
        page.exact ? ModelFit.contextGB(layers: page.layers, kvHeads: page.kvHeads, headWidth: page.headWidth, tokens: tokens) : ModelFit.contextGB(billions: file.map { $0.gb * 1.8 } ?? billions, tokens: tokens)
    }
    private var need: ClosedRange<Double> { ModelFit.span(weightsGB: weights, measured: file != nil, contextGB: context, exactContext: page.exact) }

    @ViewBuilder private var fit: some View {
        Section {
            if let f = file {
                LabeledContent(f.name) { Text(String(format: "%.1f GB on disk", f.gb)).monospacedDigit() }
            } else {
                LabeledContent("Model size") {
                    HStack {
                        Slider(value: Binding(get: { log2(max(billions, 1)) }, set: { billions = pow(2, $0).rounded() }), in: 0...9).frame(width: 220)
                        Text("\(Int(billions)) billion").monospacedDigit().frame(width: 90, alignment: .trailing)
                    }
                }
                Picker("Precision", selection: $bits) { ForEach([4, 5, 6, 8, 16], id: \.self) { Text("\($0)-bit").tag($0) } }.pickerStyle(.segmented)
            }
            Picker("Conversation length", selection: $tokens) {
                ForEach([4096, 8192, 32768, 65536, 131072], id: \.self) { Text("\($0 / 1024)k").tag($0) }
            }.pickerStyle(.segmented)
            DisclosureGroup("I know the numbers of my model", isExpanded: $page.exact) {
                Stepper("Layers: \(page.layers)", value: $page.layers, in: 1...200)
                Stepper("Key-value heads: \(page.kvHeads)", value: $page.kvHeads, in: 1...128)
                Stepper("Width of one head: \(page.headWidth)", value: $page.headWidth, in: 16...512, step: 16)
                Text("From the model’s own description (num_hidden_layers, num_key_value_heads, head_dim). Counted with 16 bits for one conversation. Close this to go back to the estimate.").font(.caption).foregroundStyle(.secondary)
            }
            answer
            LabeledContent("Made of") {
                Text(String(format: "model %.1f · conversation %.1f · working space about 1 GB", weights, context)).monospacedDigit()
            }.font(.callout)
            HStack {
                Button(file == nil ? "Use a model file or folder…" : "Choose another…") { choose() }
                if file != nil { Button("Back to the slider") { page.file = nil } }
            }.controlSize(.small)
            Text("An estimate, not a promise. Models with a sliding window or a shared cache need less, those that read pictures need more. Other apps and macOS share the same memory. A chosen file is only measured, never opened.")
                .font(.caption).foregroundStyle(.secondary)
        } header: { Text("Does my model fit?") }
    }

    @ViewBuilder private var answer: some View {
        if let r = GPUMemory.range {               // only an answer: it needs no helper
            let limit = Double(model.config.gpuMemoryMB ?? r.defaultMB) / 1024, wanted = Int(need.upperBound.rounded(.up)) * 1024
            let size = String(format: "about %.0f to %.0f GB", need.lowerBound, need.upperBound), verdict = ModelFit.verdict(need, limitGB: limit)
            VStack(alignment: .leading, spacing: 6) {
                switch verdict {
                case .likely:
                    Label("Likely fits. It needs \(size), and the GPU may use \(Int(limit)).", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case .tight:
                    Label("Tight. It needs \(size), and the GPU may use \(Int(limit)).", systemImage: "exclamationmark.circle.fill").foregroundStyle(.orange)
                case .tooBig:
                    Label("Likely too big for now. It needs \(size), and the GPU may use \(Int(limit)).", systemImage: "xmark.circle.fill").foregroundStyle(.red)
                }
                if verdict != .likely {
                    Text("Try first: a shorter conversation, a lower precision or a smaller model." + (file == nil && !page.exact ? " At this precision about \(ModelFit.largestBillions(limitGB: limit, bits: bits, tokens: tokens)) billion would fit." : ""))
                        .font(.caption).foregroundStyle(.secondary)
                    if wanted <= r.maxMB {
                        HStack {
                            Text("Or give the GPU more of the memory. macOS and other apps then have less.").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Allow \(max(wanted, r.minMB) / 1024) GB") { model.setGPUMemory(wanted) }.controlSize(.small).disabled(!model.helperReachable)
                        }
                    }
                }
                if model.sample.memPressure > 1 {
                    Label("The memory of this Mac is already under pressure, so even a model that fits can be slow.", systemImage: "memorychip").font(.caption).foregroundStyle(.orange)
                }
            }
        }
    }

    private func choose() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = true; p.prompt = "Measure"
        p.message = "Choose a .gguf file or the folder of an MLX model"
        guard p.runModal() == .OK, let u = p.url else { return }
        var bytes: Int64 = 0
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isDirectoryKey]
        if (try? u.resourceValues(forKeys: keys))?.isDirectory == true {
            for case let f as URL in FileManager.default.enumerator(at: u, includingPropertiesForKeys: Array(keys)) ?? .init() where ["safetensors", "gguf", "bin", "npz"].contains(f.pathExtension.lowercased()) {
                bytes += Int64((try? f.resolvingSymlinksInPath().resourceValues(forKeys: keys))?.fileSize ?? 0)
            }
        } else { bytes = Int64((try? u.resolvingSymlinksInPath().resourceValues(forKeys: keys))?.fileSize ?? 0) }
        if bytes > 0 { page.file = (u.lastPathComponent, Double(bytes) / 1_073_741_824) }
    }

    // MARK: running programs

    @ViewBuilder private var running: some View {
        Section {
            if page.programs.isEmpty { Text("No AI app that PerfLimiter knows is running.").foregroundStyle(.secondary) }
            ForEach(page.programs) { p in
                let old = model.gpuMemoryChangedAt.map { p.started < $0 } ?? false
                LabeledContent(p.name) {
                    Text(old ? "Started before the change: quit and reopen it" : "Running").foregroundStyle(old ? Color.orange : .secondary)
                }
            }
            Text("A program reads the limit when it starts. PerfLimiter never quits your apps. Programs that run inside Python cannot be recognised here.").font(.caption).foregroundStyle(.secondary)
        } header: { Text("AI apps") }
    }
}
