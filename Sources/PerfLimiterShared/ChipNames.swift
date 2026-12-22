// ChipNames.swift — the names macOS uses for the same thing on different Apple Silicon chips.
//
// Everything here works on plain text and bytes, so every generation can be tested without
// owning that Mac. Sources: this project's own M4 Max, and the open-source monitor macmon
// (github.com/vladkens/macmon), which documents the names on the other chips.
import Foundation

public enum CounterNames {
    public enum Energy: Sendable { case cpu, gpu, ane, dram }
    /// Kinds of CPU core, fastest first. M1–M4 and the M5: performance + efficiency (the M5 calls its
    /// fast cores "super"). M5 Pro and Max: fast + middle, no efficiency cores.
    public enum Tier: Sendable { case fast, middle, efficient }

    /// "DIE_1_CPU Energy" → "CPU Energy". An Ultra is two chips in one, and names each half.
    static func withoutDie(_ name: String) -> (name: String, die: Bool) {
        guard name.hasPrefix("DIE_"), let end = name.dropFirst(4).firstIndex(of: "_"),
              name[name.index(name.startIndex, offsetBy: 4)..<end].allSatisfy(\.isNumber) else { return (name, false) }
        return (String(name[name.index(after: end)...]), true)
    }
    /// "ANE", "ANE0", "ANE0_1", but not "ANE DMA".
    private static func numbered(_ name: String, _ base: String) -> Bool {
        name.hasPrefix(base) && name.dropFirst(base.count).allSatisfy { $0.isNumber || $0 == "_" }
    }
    public static func energy(_ full: String) -> Energy? {
        let (name, _) = withoutDie(full)
        if name == "CPU Energy" { return .cpu }
        if full == "GPU Energy" { return .gpu }
        if numbered(name, "ANE") { return .ane }
        if numbered(name, "DRAM") { return .dram }
        return nil
    }
    /// The counters to add up: a total for the whole chip wins over the halves, so nothing counts twice.
    public static func used(_ names: [String]) -> Set<String> {
        var out = Set<String>()
        for kind in [Energy.cpu, .gpu, .ane, .dram] {
            let all = names.filter { energy($0) == kind }, whole = all.filter { !withoutDie($0).die }
            out.formUnion(whole.isEmpty ? all : whole)
        }
        return out
    }
    /// "PCPU030", "DIE_0_PCPU1_CPU0", "MCPU010", "PACC0_MCPU2", "EACC_ECPU1" …
    public static func tier(_ name: String) -> Tier? {
        name.contains("PCPU") ? .fast : name.contains("MCPU") ? .middle : name.contains("ECPU") ? .efficient : nil
    }
}

/// Clock tables in MHz from the chip's power manager.
public struct ClockTables: Equatable, Sendable {
    public var fast: [Double] = [], middle: [Double] = [], efficient: [Double] = [], gpu: [Double] = []
    public init() {}

    /// Pairs of 32-bit numbers, the first being the clock. In Hz up to M3 and kHz since M4. A
    /// table that is neither (some hold voltages only) is not used.
    public static func decode(_ data: Data?) -> [Double] {
        guard let data else { return [] }
        var out = [Double]()
        data.withUnsafeBytes { raw in
            for i in 0..<(raw.count / 8) {
                let f = raw.loadUnaligned(fromByteOffset: i * 8, as: UInt32.self)
                if f > 0 { out.append(Double(f) / 1e6) }
            }
        }
        if let mx = out.max(), mx < 10 { out = out.map { $0 * 1000 } }
        guard let mx = out.max(), (500...10_000).contains(mx) else { return [] }
        return out
    }

    /// `property` reads one entry of the power manager's device-tree node.
    public init(property: (String) -> Data?) {
        func first(_ keys: [String]) -> [Double] {
            for k in keys { let t = Self.decode(property(k)); if !t.isEmpty { return t } }
            return []
        }
        gpu = first(["voltage-states9", "voltage-states9-sram"])
        fast = first(["voltage-states5-sram"]); efficient = first(["voltage-states1-sram"])
        if fast.isEmpty || efficient.isEmpty, let map = property("acc-clusters") {
            // M5 Pro/Max and later: 8 bytes per cluster, [0] = table number, [1] = kind (0 = efficiency, higher = faster).
            var byKind: [UInt8: [Double]] = [:]
            let b = [UInt8](map)
            for i in stride(from: 0, to: b.count - 7, by: 8) {
                let t = Self.decode(property("voltage-states\(b[i])-sram"))
                if !t.isEmpty { byKind[b[i + 1]] = t }
            }
            let kinds = byKind.keys.sorted()
            if let top = kinds.last, kinds.count >= 2 {
                fast = byKind[top]!; efficient = byKind[0] ?? []
                middle = kinds.dropLast().last { $0 != 0 }.flatMap { byKind[$0] } ?? []
            }
        }
        if fast.isEmpty { fast = first(["voltage-states5"]) }
        if efficient.isEmpty, middle.isEmpty { efficient = first(["voltage-states1"]) }
    }
}
