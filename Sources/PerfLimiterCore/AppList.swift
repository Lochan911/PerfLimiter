// AppList.swift: what the Apps list shows and in which order, what the editor accepts, and the
// last minute of readings. No AppKit, no clock of its own: everything here has tests.
import Foundation

public enum AppFilter: String, CaseIterable, Sendable { case running, managed, alerts, saved, background }
public enum AppSort: String, CaseIterable, Sendable { case cpu, memory, gpu, name }

public struct AppListItem: Identifiable, Equatable, Sendable {
    public var id: ProcessIdentity
    public var name: String
    public var bundleID: String
    public var path: String
    public var background = false
    public var pinned = false, budget = false, alert = false, saved = false
    public var cores: Double?, footprint: UInt64?, gpu: Double?
    public var members = 0, measured = 0
    /// Parts that belong to one of several running copies, but not provably to which one.
    public var unresolved = 0
    /// Why it cannot have a CPU budget; nil = it can.
    public var lock: String?
    public init(id: ProcessIdentity, name: String, bundleID: String, path: String) { self.id = id; self.name = name; self.bundleID = bundleID; self.path = path }
    public var partial: Bool { measured < members || unresolved > 0 }
}

public enum AppList {
    public static func matches(_ i: AppListItem, _ filter: AppFilter, _ search: String) -> Bool {
        switch filter {
        case .running: if i.background { return false }
        case .managed: if !i.budget { return false }
        case .alerts: if !i.alert { return false }
        case .saved: if !i.saved { return false }
        case .background: if !i.background { return false }
        }
        let s = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty || i.name.localizedStandardContains(s) || i.bundleID.localizedCaseInsensitiveContains(s)
    }
    /// Pinned first, then the chosen column; unknown values last; equal ones by name, then age.
    public static func order(_ items: [AppListItem], by sort: AppSort) -> [ProcessIdentity] {
        func value(_ i: AppListItem) -> Double {
            switch sort { case .cpu: return i.cores.map { ($0 * 100).rounded() } ?? -1; case .memory: return i.footprint.map { (Double($0) / 1e7).rounded() } ?? -1; case .gpu: return i.gpu.map { $0.rounded() } ?? -1; case .name: return 0 }
        }
        return items.sorted { a, b in
            if a.pinned != b.pinned { return a.pinned }
            let x = value(a), y = value(b); if x != y { return x > y }
            let n = a.name.localizedStandardCompare(b.name); if n != .orderedSame { return n == .orderedAscending }
            return (a.id.startSec, a.id.startUsec, a.id.pid) < (b.id.startSec, b.id.startUsec, b.id.pid)
        }.map(\.id)
    }
    /// The same order as before: apps that are gone leave, new ones go to the end. Nothing else moves.
    public static func keep(_ old: [ProcessIdentity], _ items: [AppListItem], by sort: AppSort) -> [ProcessIdentity] {
        let now = Set(items.map(\.id)), had = Set(old)
        return old.filter(now.contains) + order(items.filter { !had.contains($0.id) }, by: sort)
    }
}

// MARK: the last minute

public struct AppHistory: Sendable, Equatable {
    public struct Point: Sendable, Equatable { public var t: Double; public var cores: Double?; public var bytes: Double?; public init(t: Double, cores: Double?, bytes: Double?) { self.t = t; self.cores = cores; self.bytes = bytes } }
    public private(set) var points: [Point] = []
    public static let span = 60.0, gap = 3.5
    public init() {}
    public mutating func add(_ p: Point) { if let l = points.last, p.t <= l.t { points = [] }; points.append(p); points.removeAll { $0.t < p.t - Self.span } }
    /// Pieces without holes: a missing reading breaks the line instead of being drawn through.
    public func lines(_ value: (Point) -> Double?) -> [[(t: Double, v: Double)]] {
        var out: [[(t: Double, v: Double)]] = [], last = -Double.infinity
        for p in points { guard let v = value(p) else { last = -.infinity; continue }; if p.t - last > Self.gap { out.append([]) }; out[out.count - 1].append((p.t, v)); last = p.t }
        return out
    }
    /// Mean cores over at most the last `seconds`, and how many seconds that really covers.
    public func mean(last seconds: Double) -> (cores: Double, seconds: Double)? {
        guard let end = points.last else { return nil }
        var sum = 0.0, time = 0.0
        for (a, b) in zip(points, points.dropFirst()) where b.t > end.t - seconds + 0.01 { if let c = b.cores, b.t - a.t <= Self.gap { sum += c * (b.t - a.t); time += b.t - a.t } }
        return time > 0 ? (sum / time, time) : nil
    }
    public var peakBytes: Double? { points.compactMap(\.bytes).max() }
}

// MARK: the editor

public enum MemoryUnit: String, CaseIterable, Sendable, Codable { case megabytes, percent }

/// What is typed in the inspector. Nothing in it does anything until it is checked and applied.
public struct AppDraft: Equatable, Sendable {
    public var cpuOn = false, cpuText = "1", cpuUnit = CPUUnit.cores
    public var memoryOn = false, memoryText = "", memoryUnit = MemoryUnit.megabytes, hold = 10.0
    /// nil = until the app quits.
    public var seconds: Double?
    public init() {}
    public init(budget: CPUBudget?, alert: MemoryAlertRule?, seconds: Double?) {
        if let b = budget { cpuOn = true; cpuUnit = b.unit; cpuText = AppText.number(b.value) }
        if let a = alert { memoryOn = true; hold = a.hold; switch a.threshold { case .bytes(let b): memoryUnit = .megabytes; memoryText = AppText.number(Double(b) / 1e6); case .percentOfRAM(let p): memoryUnit = .percent; memoryText = AppText.number(p) } }
        self.seconds = seconds
    }
    public struct Problem: Error, Equatable, Sendable { public var cpu: String?; public var memory: String? }
    public struct Checked: Equatable, Sendable { public var budget: CPUBudget?; public var alert: MemoryAlertRule? }

    public func budget(logicalCPUs n: Int) -> Result<CPUBudget, Problem> {
        guard let v = NumberEntry.parse(cpuText) else { return .failure(Problem(cpu: "Enter a number, for example 1.5.")) }
        switch CPUBudget.make(v, cpuUnit, logicalCPUs: n) {
        case .success(let b): return .success(b)
        case .failure(.notANumber): return .failure(Problem(cpu: "Enter a number, for example 1.5."))
        case .failure(.tooSmall(let m)): return .failure(Problem(cpu: "The smallest budget is \(AppText.budget(m, cpuUnit, n)). With less, an app looks frozen."))
        case .failure(.tooLarge): return .failure(Problem(cpu: "This Mac has \(n) cores: the largest budget is \(AppText.budget(Double(n), cpuUnit, n))."))
        }
    }
    public func threshold(installed: UInt64) -> Result<MemoryThreshold, Problem> {
        guard let v = NumberEntry.parse(memoryText), v > 0, v < 1e9 else { return .failure(Problem(memory: memoryUnit == .percent ? "Enter a number, for example 10." : "Enter a number, for example 4,000.")) }
        let t: MemoryThreshold = memoryUnit == .percent ? .percentOfRAM(v) : .bytes(UInt64((v * 1e6).rounded()))
        return t.isValid(installed: installed) ? .success(t) : .failure(Problem(memory: "Choose between 50 MB and the \(AppText.megabytes(installed)) in this Mac."))
    }
    /// Both parts are checked, so both messages can be shown at once.
    public func check(logicalCPUs n: Int, installed: UInt64) -> Result<Checked, Problem> {
        var c = Checked(), p = Problem()
        if cpuOn { switch budget(logicalCPUs: n) { case .success(let b): c.budget = b; case .failure(let e): p.cpu = e.cpu } }
        if memoryOn { switch threshold(installed: installed) { case .success(let t): c.alert = MemoryAlertRule(threshold: t, hold: hold); case .failure(let e): p.memory = e.memory } }
        return p == Problem() ? .success(c) : .failure(p)
    }
    /// The same amount in another unit. Text that is not a number is left as it is.
    public mutating func setCPUUnit(_ u: CPUUnit, logicalCPUs n: Int) {
        if case .success(let b) = budget(logicalCPUs: n) { cpuText = AppText.number(b.converted(to: u, logicalCPUs: n).value) }
        cpuUnit = u
    }
    public mutating func setMemoryUnit(_ u: MemoryUnit, installed: UInt64) {
        guard u != memoryUnit else { return }
        if case .success(let t) = threshold(installed: installed) { memoryText = u == .percent ? AppText.number(t.percent(installed: installed)) : AppText.number((Double(t.bytes(installed: installed)) / 1e6).rounded()) }
        memoryUnit = u
    }
    public mutating func setCores(_ c: Double, logicalCPUs n: Int) { cpuText = AppText.number(CPUBudget.fromCores(c, cpuUnit, n)) }
}

// MARK: words and numbers

public enum AppText {
    /// Always the same style, and always something the editor can read back.
    public static func number(_ v: Double, digits: Int = 3) -> String {
        guard v.isFinite else { return "–" }
        var s = String(format: "%.\(digits)f", abs(v))
        if s.contains(".") { while s.hasSuffix("0") { s.removeLast() }; if s.hasSuffix(".") { s.removeLast() } }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false); var whole = "", n = 0
        for c in parts[0].reversed() { if n > 0, n % 3 == 0 { whole.append(",") }; whole.append(c); n += 1 }
        return (v < 0 && s != "0" ? "-" : "") + String(whole.reversed()) + (parts.count > 1 ? "." + parts[1] : "")
    }
    public static func budget(_ cores: Double, _ u: CPUUnit, _ n: Int) -> String {
        let v = CPUBudget.fromCores(cores, u, n)
        switch u { case .cores: return v == 1 ? "1 core" : number(v, digits: 2) + " cores"; case .percent: return number(v, digits: 0) + "% CPU"; case .share: return number(v, digits: v < 1 ? 2 : 1) + "% of this Mac" }
    }
    /// "1.5 core budget", "Budget of 9.4% of this Mac"
    public static func budgetName(_ cores: Double, _ u: CPUUnit, _ n: Int) -> String { u == .cores ? number(cores, digits: 2) + " core budget" : "Budget of " + budget(cores, u, n) }
    /// "1.5 cores = 150% CPU = 9.4% of this Mac"
    public static func allUnits(_ cores: Double, _ n: Int) -> String { CPUUnit.allCases.map { budget(cores, $0, n) }.joined(separator: " = ") }
    public static func percent(_ cores: Double?) -> String { cores.map { String(format: "%.0f%%", $0 * 100) } ?? "–" }
    public static func cores(_ c: Double) -> String { String(format: "%.2f cores", c) }
    public static func megabytes(_ b: UInt64) -> String { number((Double(b) / 1e6).rounded(), digits: 0) + " MB" }
    public static func time(_ s: Double) -> String { let m = Int((s / 60).rounded(.up)); return s < 60 ? "\(Int(s.rounded(.up))) s" : m < 90 ? "\(m) min" : "\(m / 60) h \(m % 60) min" }
    public static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
    /// "Main app, 8 renderers and 2 helpers", from the names of the real processes.
    public static func members(_ names: [String]) -> String {
        var r = 0, g = 0, h = 0
        for n in names { let l = n.lowercased(); if l.contains("(renderer") || l.contains("web content") { r += 1 } else if l.contains("(gpu") { g += 1 } else { h += 1 } }
        let p = [r > 0 ? count(r, "renderer", "renderers") : nil, g > 0 ? count(g, "GPU helper", "GPU helpers") : nil, h > 0 ? count(h, "helper", "helpers") : nil].compactMap { $0 }
        guard let last = p.last else { return "Main app only" }
        return "Main app" + (p.count > 1 ? ", " + p.dropLast().joined(separator: ", ") : "") + " and " + last
    }
}
