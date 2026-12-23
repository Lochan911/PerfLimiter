// GPUMemory.swift — how much of the shared memory macOS lets the GPU use.
//
// `iogpu.wired_limit_mb` is an undocumented kernel setting: 0 = macOS decides (37.4 of 48 GB on the
// measured M4 Max). It is a ceiling, not a reservation: nothing is taken from other apps until a
// program really uses it. A higher ceiling lets large AI models stay completely on the GPU. It does not
// make memory faster: Apple fixes the memory clock. macOS forgets it at every restart.
import Foundation
import Metal

/// What can be chosen on one Mac, in MB.
public struct GPUMemoryRange: Codable, Equatable, Sendable {
    public var minMB: Int, maxMB: Int
    /// What macOS allows by itself.
    public var defaultMB: Int
    /// The most that still leaves a comfortable amount for macOS and apps.
    public var recommendedMB: Int
    public var totalMB: Int
    public func clamp(_ mb: Int) -> Int { min(maxMB, max(minMB, mb)) }
    /// Memory left for macOS and every app if the GPU really uses `mb`.
    public func leftGB(_ mb: Int) -> Double { Double(totalMB - mb) / 1024 }

    /// nil when the Mac's figures make no sense. Always left free: 4 GB, or 10 % where that is more.
    public init?(totalMB: Int, defaultMB: Int) {
        guard totalMB >= 4096, defaultMB > 0, defaultMB < totalMB else { return nil }
        func down(_ v: Int) -> Int { v / 1024 * 1024 }
        self.totalMB = totalMB; self.defaultMB = defaultMB
        minMB = max(2048, down(totalMB / 4))
        maxMB = max(down(defaultMB), down(totalMB - max(4096, totalMB / 10)))
        recommendedMB = max(down(defaultMB), GPUMemory.offerMB(totalMB: totalMB, budgetMB: defaultMB).map(down) ?? 0)
        guard maxMB > minMB else { return nil }
    }
}

public enum GPUMemory {
    static let name = "iogpu.wired_limit_mb"
    /// The current setting in MB (0 = macOS decides), nil when this macOS does not have it.
    public static var limitMB: Int? { sysctlInt(name) }
    public static func set(_ mb: Int) -> Bool {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0 else { return false }
        if size == 8 { var v = Int64(mb); return sysctlbyname(name, nil, nil, &v, 8) == 0 }
        var v = Int32(mb); return sysctlbyname(name, nil, nil, &v, 4) == 0
    }
    public static var totalMB: Int { Int(ProcessInfo.processInfo.physicalMemory / 1_048_576) }
    /// What the GPU may use right now, in MB, as Metal reports it. A program keeps the value from when it started.
    public static var budgetMB: Int { Int((MTLCreateSystemDefaultDevice()?.recommendedMaxWorkingSetSize ?? 0) / 1_048_576) }
    /// GPU memory in use by all programs together, in MB, as the GPU driver reports it.
    public static var inUseMB: Int? {
        let s = AGX.service(); guard s != 0 else { return nil }
        defer { IOObjectRelease(s) }
        let stats = IORegistryEntryCreateCFProperty(s, "PerformanceStatistics" as CFString, nil, 0)?.takeRetainedValue() as? [String: Any]
        return (stats?["In use system memory"] as? NSNumber).map { Int($0.int64Value / 1_048_576) }
    }

    /// The comfortable maximum: all memory except 8 GB, or 15 % where that is more. nil where that is
    /// not clearly more than macOS already allows (Macs with little memory).
    public static func offerMB(totalMB: Int, budgetMB: Int) -> Int? {
        let target = totalMB - max(8192, totalMB * 15 / 100)
        return budgetMB > 0 && target >= budgetMB + 1024 ? target : nil
    }
    /// The choices on this Mac, worked out once. If somebody already set a limit, Metal reports that
    /// instead of macOS's own value, which is then estimated (two thirds up to 36 GB, else three quarters).
    public static let range: GPUMemoryRange? = {
        guard let now = limitMB else { return nil }
        let own = now == 0 ? budgetMB : totalMB <= 36_864 ? totalMB * 2 / 3 : totalMB * 3 / 4
        return GPUMemoryRange(totalMB: totalMB, defaultMB: own)
    }()
}

/// Rough size of a language model in memory. Estimates only: the real need depends on the model.
public enum ModelFit {
    /// Usual size of the quantised files, in bits per parameter, for a nominal 4, 5, 6, 8 or 16 bits.
    static func realBits(_ bits: Int) -> Double { switch bits { case ...3: 3.5; case 4: 4.8; case 5: 5.7; case 6: 6.6; case 8: 8.5; default: Double(bits) } }
    public static func weightsGB(billions: Double, bits: Int) -> Double { billions * 1e9 * realBits(bits) / 8 / 1_073_741_824 }
    /// The conversation memory: about 0.13 MB per token for an 8-billion model, growing slower than the model.
    public static func contextGB(billions: Double, tokens: Int) -> Double { 0.128 * pow(max(billions, 0.5) / 8, 0.45) * Double(tokens) / 1024 }
    /// The conversation memory of a usual (dense) model, from its own numbers: one key and one value for every
    /// layer, head and token. Sliding windows and shared caches need less; pictures and several chats need more.
    public static func contextGB(layers: Int, kvHeads: Int, headWidth: Int, tokens: Int, bytes: Double = 2, chats: Int = 1) -> Double {
        2 * Double(layers) * Double(kvHeads) * Double(headWidth) * Double(tokens) * bytes * Double(chats) / 1_073_741_824
    }
    public enum Verdict: Sendable, Equatable { case likely, tight, tooBig }
    /// What the model may need, from … to …: a measured file is certain, a guessed one isn't, and the conversation least of all.
    public static func span(weightsGB w: Double, measured: Bool, contextGB c: Double, exactContext: Bool) -> ClosedRange<Double> {
        (w * (measured ? 1 : 0.9) + c * (exactContext ? 1 : 0.6) + 0.5)...(w * (measured ? 1.03 : 1.1) + c * (exactContext ? 1.05 : 1.6) + 1.5)
    }
    public static func verdict(_ need: ClosedRange<Double>, limitGB: Double) -> Verdict { need.upperBound <= limitGB ? .likely : need.lowerBound <= limitGB ? .tight : .tooBig }

    /// Weights, conversation and 1 GB of working space.
    public static func needGB(weightsGB: Double, billions: Double, tokens: Int) -> Double { weightsGB + contextGB(billions: billions, tokens: tokens) + 1 }
    public static func largestBillions(limitGB: Double, bits: Int, tokens: Int) -> Int {
        var best = 0
        for b in 1...2000 {
            let n = span(weightsGB: weightsGB(billions: Double(b), bits: bits), measured: false, contextGB: contextGB(billions: Double(b), tokens: tokens), exactContext: false)
            if verdict(n, limitGB: limitGB) == .likely { best = b }          // what is suggested must not turn out to be tight
        }
        return best
    }
}

/// Programs that run AI models, found by their process name. Nothing is sent to them or changed.
public enum AIPrograms {
    public struct Found: Equatable, Identifiable, Sendable { public var id: String { name }; public var name: String; public var started: Date }
    static let known: [(prefix: String, name: String)] = [
        ("ollama", "Ollama"), ("lm studio", "LM Studio"), ("llama-", "llama.cpp"), ("omlx", "oMLX"), ("mlx_lm", "MLX LM"), ("koboldcpp", "KoboldCpp"),
        ("gpt4all", "GPT4All"), ("jan", "Jan"), ("msty", "Msty"), ("draw things", "Draw Things"), ("diffusionbee", "DiffusionBee"), ("comfyui", "ComfyUI")]
    public static func match(_ process: String) -> String? {
        let p = process.lowercased()
        // "Jan" alone, not "Janitor": short names must match completely.
        return known.first { $0.prefix.count <= 4 && $0.prefix != "omlx" ? p == $0.prefix : p.hasPrefix($0.prefix) }?.name
    }
    /// Running now, each with the start of its newest process (a server restarted by the app counts).
    public static func running() -> [Found] {
        let n = proc_listallpids(nil, 0); guard n > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(n) + 64)
        let got = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        var out: [String: Date] = [:]
        for pid in pids.prefix(Int(max(got, 0))) where pid > 0 {
            var b = proc_bsdinfo(); let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &b, size) == size, b.pbi_uid == getuid() else { continue }
            let raw = withUnsafeBytes(of: b.pbi_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            guard let name = match(raw) else { continue }
            let t = Date(timeIntervalSince1970: Double(b.pbi_start_tvsec))
            out[name] = max(out[name] ?? .distantPast, t)
        }
        return out.map { Found(name: $0.key, started: $0.value) }.sorted { $0.name < $1.name }
    }
}
