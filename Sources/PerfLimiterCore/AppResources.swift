// AppResources.swift: the words and numbers of per-app management. Pure values, no system calls.
//
// Units, used everywhere:
//   • CPU is counted in core equivalents: CPU seconds used per second. 1.0 = one fully busy core.
//     100 % CPU = 1 core equivalent. "Share of this Mac" = core equivalents / logical processors.
//   • Memory is bytes. MB means 1,000,000 bytes.
//   • GPU is milliseconds of GPU time per second, as the graphics driver books it per process.
import Foundation

/// One life of one process. A PID alone is never enough: macOS uses the numbers again.
public struct ProcessIdentity: Hashable, Codable, Sendable, CustomStringConvertible {
    public var pid: Int32
    public var startSec: UInt64
    public var startUsec: UInt64
    public init(pid: Int32, startSec: UInt64, startUsec: UInt64) { self.pid = pid; self.startSec = startSec; self.startUsec = startUsec }
    public var description: String { "\(pid)@\(startSec).\(startUsec)" }
    public func startedNoLaterThan(_ o: ProcessIdentity) -> Bool { (startSec, startUsec) <= (o.startSec, o.startUsec) }
}

// MARK: CPU budget

public enum CPUUnit: String, Codable, Sendable, CaseIterable { case cores, percent, share }

public enum BudgetProblem: Error, Equatable, Sendable {
    case notANumber, tooSmall(minimumCores: Double), tooLarge(logicalCPUs: Int)
}

/// What a person asked for, in the unit they used. A share of the Mac follows the number of
/// processors; core equivalents and percent do not.
public struct CPUBudget: Hashable, Codable, Sendable {
    public private(set) var value: Double
    public private(set) var unit: CPUUnit
    /// Less than this is refused: an app that gets almost no time looks frozen.
    public static let minimumCores = 0.1

    /// The only way to make one: checked here, and checked again by the helper.
    public static func make(_ value: Double, _ unit: CPUUnit, logicalCPUs: Int) -> Result<CPUBudget, BudgetProblem> {
        guard value.isFinite, logicalCPUs > 0 else { return .failure(.notANumber) }
        let cores = toCores(value, unit, logicalCPUs)
        guard cores >= minimumCores - 1e-9 else { return .failure(.tooSmall(minimumCores: minimumCores)) }
        guard cores <= Double(logicalCPUs) + 1e-9 else { return .failure(.tooLarge(logicalCPUs: logicalCPUs)) }
        return .success(CPUBudget(value: value, unit: unit))
    }
    private init(value: Double, unit: CPUUnit) { self.value = value; self.unit = unit }

    public func cores(logicalCPUs: Int) -> Double { min(max(Self.toCores(value, unit, logicalCPUs), 0), Double(max(logicalCPUs, 1))) }
    /// Still inside the allowed range on this Mac? (Decoded data has not been through `make`.)
    public func isValid(logicalCPUs: Int) -> Bool { if case .success = Self.make(value, unit, logicalCPUs: logicalCPUs) { return true }; return false }
    public func converted(to u: CPUUnit, logicalCPUs: Int) -> CPUBudget {
        u == unit ? self : CPUBudget(value: Self.fromCores(Self.toCores(value, unit, logicalCPUs), u, logicalCPUs), unit: u)
    }

    public static func toCores(_ v: Double, _ u: CPUUnit, _ n: Int) -> Double {
        switch u { case .cores: return v; case .percent: return v / 100; case .share: return v / 100 * Double(n) }
    }
    public static func fromCores(_ c: Double, _ u: CPUUnit, _ n: Int) -> Double {
        switch u { case .cores: return c; case .percent: return c * 100; case .share: return c / Double(max(n, 1)) * 100 }
    }
}

// MARK: memory threshold

/// "Warn me above this." It never limits memory.
public enum MemoryThreshold: Hashable, Codable, Sendable {
    case bytes(UInt64)
    case percentOfRAM(Double)
    public static let minimumBytes: UInt64 = 50_000_000

    public func bytes(installed: UInt64) -> UInt64 {
        switch self {
        case .bytes(let b): return b
        case .percentOfRAM(let p): return p.isFinite && p > 0 ? UInt64(min(Double(installed), Double(installed) * p / 100)) : 0
        }
    }
    public func percent(installed: UInt64) -> Double { installed > 0 ? Double(bytes(installed: installed)) / Double(installed) * 100 : 0 }
    public func isValid(installed: UInt64) -> Bool {
        if case .percentOfRAM(let p) = self, !(p.isFinite && p > 0 && p <= 100) { return false }
        let b = bytes(installed: installed); return b >= Self.minimumBytes && b <= installed
    }
}

// MARK: numbers typed by people

public enum NumberEntry {
    /// "1.5", "1,5", "4,000", "4 000 MB", "9.375 %". Ambiguous or malformed input gives nil, never a guess.
    public static func parse(_ text: String) -> Double? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for unit in ["cores", "core", "mb", "%"] where s.hasSuffix(unit) { s = String(s.dropLast(unit.count)).trimmingCharacters(in: .whitespaces); break }
        s = s.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
        guard !s.isEmpty, s.allSatisfy({ ($0.isASCII && $0.isNumber) || $0 == "." || $0 == "," || $0 == " " }) else { return nil }
        func grouped(_ t: Substring, by c: Character) -> String? {
            let p = t.split(separator: c, omittingEmptySubsequences: false)
            guard p.count > 1 else { return String(t) }
            guard let f = p.first, (1...3).contains(f.count), p.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
            return p.joined()
        }
        if s.contains(" ") { guard let j = grouped(s.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)[0], by: " ") else { return nil }
            s = j + (s.firstIndex(of: ".").map { String(s[$0...]) } ?? "") }
        let dots = s.filter { $0 == "." }.count, commas = s.filter { $0 == "," }.count
        guard dots <= 1 else { return nil }
        if commas > 0 {
            if dots == 1 {
                let cut = s.firstIndex(of: ".")!
                guard let whole = grouped(s[..<cut], by: ","), !s[cut...].contains(",") else { return nil }
                s = whole + s[cut...]
            } else if commas == 1, let c = s.firstIndex(of: ","), s.distance(from: c, to: s.endIndex) != 4 {
                s = s.replacingOccurrences(of: ",", with: ".")            // 1,5: a decimal comma
            } else { guard let j = grouped(s[...], by: ",") else { return nil }; s = j }      // 4,000
        }
        guard s != ".", let v = Double(s), v.isFinite else { return nil }
        return v
    }
}

// MARK: which process belongs to which app

/// What one look at one process gave. Nothing here is guessed: what could not be read is nil.
public struct ProcessRecord: Sendable, Equatable {
    public var id: ProcessIdentity
    public var parent: Int32
    public var uid: UInt32
    public var name: String
    public var path: String
    /// Stopped (by a signal) at the moment of the look.
    public var stopped: Bool
    public var cpuNanos: UInt64?
    public var footprint: UInt64?
    public var gpuNanos: UInt64?
    public init(id: ProcessIdentity, parent: Int32, uid: UInt32, name: String, path: String, stopped: Bool = false,
                cpuNanos: UInt64? = nil, footprint: UInt64? = nil, gpuNanos: UInt64? = nil) {
        self.id = id; self.parent = parent; self.uid = uid; self.name = name; self.path = path; self.stopped = stopped
        self.cpuNanos = cpuNanos; self.footprint = footprint; self.gpuNanos = gpuNanos
    }
}

/// One running copy of an app: its main process and the bundle that process runs from.
public struct AppInstance: Hashable, Sendable {
    public var main: ProcessIdentity
    public var uid: UInt32
    public var bundlePath: String
    public init(main: ProcessIdentity, uid: UInt32, bundlePath: String) { self.main = main; self.uid = uid; self.bundlePath = bundlePath }
}

public enum AppGrouping {
    /// ".../Name.app/Contents/MacOS/Name" → ".../Name.app". Only a main executable names a bundle.
    public static func bundlePath(ofMainExecutable path: String) -> String? {
        let parts = path.components(separatedBy: "/Contents/MacOS/")
        guard parts.count >= 2, let last = parts.last, !last.isEmpty, !last.contains("/") else { return nil }
        let root = parts.dropLast().joined(separator: "/Contents/MacOS/")
        return root.hasSuffix(".app") ? root : nil
    }

    /// Assigns each process to at most one app. A process belongs to an app when it runs as the
    /// same user, from inside that app's own bundle, and started no earlier than the app. Two
    /// running copies of one bundle are told apart by the chain of parents; if that chain does
    /// not lead to one of them, the process is left out and counted as unresolved.
    /// Shared system services, and tools an app starts from elsewhere, are never included.
    public static func assign(_ records: [ProcessRecord], to apps: [AppInstance]) -> (members: [ProcessIdentity: [ProcessRecord]], unresolved: [ProcessIdentity: Int]) {
        var members: [ProcessIdentity: [ProcessRecord]] = [:], unresolved: [ProcessIdentity: Int] = [:]
        let byPID = Dictionary(records.map { ($0.id.pid, $0) }, uniquingKeysWith: { a, _ in a })
        let mains = Dictionary(apps.map { ($0.main, $0) }, uniquingKeysWith: { a, _ in a })
        let byRoot = Dictionary(grouping: apps, by: \.bundlePath)
        let roots = byRoot.keys.sorted { $0.count > $1.count }                    // an app inside an app: the inner one wins
        for r in records {
            if mains[r.id] != nil { members[r.id, default: []].append(r); continue }
            guard let root = roots.first(where: { r.path.hasPrefix($0 + "/") }) else { continue }
            let candidates = byRoot[root]!.filter { $0.uid == r.uid && $0.main.startedNoLaterThan(r.id) }
            if candidates.isEmpty { continue }
            if candidates.count == 1, byRoot[root]!.count == 1 { members[candidates[0].main, default: []].append(r); continue }
            var at = r, found: ProcessIdentity?, steps = 0
            while steps < 32, let up = byPID[at.parent], up.id != at.id, up.id.startedNoLaterThan(at.id) {
                if let a = candidates.first(where: { $0.main == up.id }) { found = a.main; break }
                at = up; steps += 1
            }
            if let found { members[found, default: []].append(r) } else { for c in candidates { unresolved[c.main, default: 0] += 1 } }
        }
        return (members, unresolved)
    }
}

// MARK: use over time

/// What one app used between two looks.
public struct AppUse: Sendable, Equatable {
    /// Core equivalents over the interval; nil until there are two good looks.
    public var cores: Double?
    /// Sum of the physical footprints that could be read, in bytes.
    public var footprint: UInt64?
    /// GPU milliseconds per second; nil when the driver has booked nothing for this app.
    public var gpuMsPerSec: Double?
    public var members = 0
    public var measured = 0
    /// Per process, for the expanded list and the planner.
    public var perProcess: [ProcessIdentity: Double] = [:]
    public var partial: Bool { measured < members }
}

/// Turns running totals into rates. It forgets a process when its identity changes, when a
/// counter goes backwards, and after a gap that is too long to describe as "now".
public struct UseMeter: Sendable {
    private var last: [ProcessIdentity: (cpu: UInt64?, gpu: UInt64?)] = [:]
    private var lastNanos: UInt64 = 0
    public var longestGap: Double
    public init(longestGapSeconds: Double = 10) { longestGap = longestGapSeconds }

    public mutating func reset() { last = [:]; lastNanos = 0 }

    /// `nanos` must come from a clock that never goes backwards. Call once per look with all groups.
    public mutating func add(_ groups: [ProcessIdentity: [ProcessRecord]], at nanos: UInt64) -> [ProcessIdentity: AppUse] {
        let good = lastNanos > 0 && nanos > lastNanos
        let dt = good ? Double(nanos - lastNanos) / 1e9 : 0
        let usable = good && dt >= 0.05 && dt <= longestGap
        var next: [ProcessIdentity: (cpu: UInt64?, gpu: UInt64?)] = [:], out: [ProcessIdentity: AppUse] = [:]
        for (key, records) in groups {
            var u = AppUse(); u.members = records.count
            var cores = 0.0, gotCPU = 0, bytes: UInt64 = 0, gotMem = 0, gpu = 0.0, gotGPU = false
            for r in records {
                next[r.id] = (r.cpuNanos, r.gpuNanos)
                if let f = r.footprint { bytes &+= f; gotMem += 1 }
                guard usable, let was = last[r.id] else { continue }
                if let a = was.cpu, let b = r.cpuNanos, b >= a { let c = Double(b - a) / 1e9 / dt; cores += c; gotCPU += 1; u.perProcess[r.id] = c }
                if let b = r.gpuNanos, b >= was.gpu ?? 0 { gpu += Double(b - (was.gpu ?? 0)) / 1e6 / dt; gotGPU = true }
            }
            if gotCPU > 0 { u.cores = cores }
            if gotMem > 0 { u.footprint = bytes }
            if gotGPU { u.gpuMsPerSec = gpu }
            u.measured = min(usable ? gotCPU : records.filter { $0.cpuNanos != nil }.count, gotMem)
            out[key] = u
        }
        last = next; lastNanos = nanos
        return out
    }
}
