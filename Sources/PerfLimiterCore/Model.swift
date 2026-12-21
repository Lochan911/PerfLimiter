// Model.swift — the vocabulary of the control core: values, readings, journal records.
// Pure Swift: no IOKit, no AppKit. Everything here can run in tests without hardware.
import Foundation

/// How a control really works. Shown in the UI as a badge; only `direct`, `approximate`
/// and `experimental` controls accept a live change.
public enum Capability: String, Codable, Sendable, CaseIterable {
    case direct, approximate, readOnly, openSettings, reminder, experimental, unavailable
    public var isWritable: Bool { self == .direct || self == .approximate || self == .experimental }
}

/// A setting's value. `systemManaged` means "macOS decides" (for example: no GPU cap).
public enum ControlValue: Codable, Equatable, Sendable, CustomStringConvertible {
    case number(Double)
    case flag(Bool)
    case text(String)
    case systemManaged

    public var number: Double? { if case .number(let n) = self { return n }; return nil }
    public var description: String {
        switch self {
        case .number(let n): return n == n.rounded() ? String(Int(n)) : String(format: "%.3g", n)
        case .flag(let b): return b ? "on" : "off"
        case .text(let s): return s
        case .systemManaged: return "managed by macOS"
        }
    }
}

public enum Confidence: String, Codable, Sendable { case verified, likely, unknown }

/// One observation of a control's real state.
public struct Reading: Codable, Equatable, Sendable {
    public var value: ControlValue
    public var unit: String
    public var source: String
    public var timestamp: Date
    public var confidence: Confidence
    /// True when macOS adjusts this value by itself (auto-brightness, a schedule…).
    public var automatic: Bool
    public init(_ value: ControlValue, unit: String = "", source: String = "", timestamp: Date = Date(),
                confidence: Confidence = .verified, automatic: Bool = false) {
        self.value = value; self.unit = unit; self.source = source; self.timestamp = timestamp
        self.confidence = confidence; self.automatic = automatic
    }
}

/// Identifies one control in one scope ("power.mode" on "battery", "display.brightness" on a display id).
public struct FieldKey: Codable, Hashable, Sendable, CustomStringConvertible {
    public var field: String
    public var scope: String
    public init(_ field: String, scope: String = "system") { self.field = field; self.scope = scope }
    public var description: String { scope == "system" ? field : "\(field)[\(scope)]" }
}

public struct ControlDescriptor: Sendable {
    public var key: FieldKey
    public var title: String
    public var unit: String
    /// Plain words for how the control is applied ("AGX firmware power target", "pmset powermode"…).
    public var method: String
    public var sideEffects: [String]
    /// Seconds allowed for a write to show up in a fresh read.
    public var verifyDeadline: TimeInterval
    /// Verify attempts inside the deadline.
    public var verifyAttempts: Int
    /// Giving this control back can take seconds (a fan controller). On Off it is restored after
    /// the quick controls, so a slow device never delays the others.
    public var restoreLast: Bool
    public init(key: FieldKey, title: String, unit: String, method: String, sideEffects: [String] = [],
                verifyDeadline: TimeInterval = 1, verifyAttempts: Int = 3, restoreLast: Bool = false) {
        self.key = key; self.title = title; self.unit = unit; self.method = method
        self.sideEffects = sideEffects; self.verifyDeadline = verifyDeadline; self.verifyAttempts = verifyAttempts
        self.restoreLast = restoreLast
    }
}

/// What the adapter intends to do with a request, before anything is written.
public enum Plan: Equatable, Sendable {
    /// Write `expected` (the request after rounding / clamping).
    case write(expected: ControlValue)
    /// Nothing to do and nothing to own (already there, or the request would raise a ceiling).
    case skip(reason: String)
    /// Cannot be done here; tell the user what to do instead.
    case refuse(reason: String)
}

/// Why a value no longer equals what we wrote.
public enum Drift: Equatable, Sendable {
    case none
    /// The person (or another tool acting for them) changed it. Their value wins.
    case userOverride
    /// macOS / firmware moved it on its own; the control is still in force.
    case systemAdaptation
    /// Cannot tell. Treated like a user change: we stop managing and never overwrite.
    case ambiguous
}

public enum ControlError: Error, Equatable, CustomStringConvertible {
    case unavailable(String), writeFailed(String), readFailed(String), injected(String)
    public var description: String {
        switch self {
        case .unavailable(let s), .writeFailed(let s), .readFailed(let s), .injected(let s): return s
        }
    }
}

/// The contract every control implements.
public protocol ControlAdapter: AnyObject {
    var descriptor: ControlDescriptor { get }
    /// What is really possible right now on this Mac.
    func probe() -> Capability
    /// The actual current state, read fresh.
    func read() throws -> Reading
    /// Turn a request into a concrete, normalized intention. Must not write.
    func plan(_ requested: ControlValue, baseline: Reading) -> Plan
    /// The smallest necessary change. A successful return is NOT proof — the coordinator reads back.
    func apply(_ value: ControlValue) throws
    /// Independent fresh read used for verification.
    func readBack() throws -> Reading
    /// The exact inverse: put the original value back.
    func release(to baseline: ControlValue) throws
    /// Are two values the same within this control's hardware tolerance?
    func matches(_ a: ControlValue, _ b: ControlValue) -> Bool
    /// `current` differs from what we last verified. Who moved it?
    func classifyDrift(applied: ControlValue, current: Reading) -> Drift
    /// After `release`, does `current` show that our change is gone?
    func isReleased(current: Reading, baseline: ControlValue, applied: ControlValue?) -> Bool
}

public extension ControlAdapter {
    func readBack() throws -> Reading { try read() }
    func matches(_ a: ControlValue, _ b: ControlValue) -> Bool { a == b }
    func classifyDrift(applied: ControlValue, current: Reading) -> Drift {
        matches(applied, current.value) ? .none : (current.automatic ? .ambiguous : .userOverride)
    }
    func isReleased(current: Reading, baseline: ControlValue, applied: ControlValue?) -> Bool {
        matches(current.value, baseline)
    }
}

// MARK: - Journal

public enum Phase: String, Codable, Sendable {
    /// Written before the hardware is touched. If we die here, the write may or may not have happened.
    case intent
    /// Verified by an independent read.
    case applied
    /// A restore was tried and is not yet verified.
    case restorePending
}

public struct JournalRecord: Codable, Equatable, Sendable {
    public var schema = 1
    public var txn: UUID
    public var session: UUID
    public var generation: UInt64
    public var key: FieldKey
    public var baseline: Reading
    public var requested: ControlValue
    public var expected: ControlValue
    public var applied: ControlValue?
    public var phase: Phase
    public var timestamp: Date
    public var lastCheck: Date?
    public var attempts = 0
    public var reason: String?
}

/// What the person last asked for. Persisted BEFORE any restoration is queued.
public enum Intent: String, Codable, Sendable { case disabled, monitoring, managing }

public struct JournalFile: Codable, Equatable, Sendable {
    public var schema = 1
    public var intent: Intent = .monitoring
    public var generation: UInt64 = 0
    public var session: UUID?
    public var records: [JournalRecord] = []
    public var updated = Date(timeIntervalSince1970: 0)
    public init() {}
}

public protocol JournalStore: AnyObject {
    func load() throws -> JournalFile?
    func save(_ file: JournalFile) throws
}

/// Atomic JSON file. The caller chooses the path (a fixed, owned location — never user input).
public final class FileJournalStore: JournalStore {
    public let url: URL
    public let mode: Int16
    public init(path: String, mode: Int16 = 0o600) { url = URL(fileURLWithPath: path); self.mode = mode }
    public func load() throws -> JournalFile? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(JournalFile.self, from: Data(contentsOf: url))
    }
    public func save(_ file: JournalFile) throws {
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        try enc.encode(file).write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: NSNumber(value: mode)], ofItemAtPath: url.path)
    }
}

public final class MemoryJournalStore: JournalStore {
    public var file: JournalFile?
    public var saves = 0
    /// Test hook: throw on the n-th save (1-based).
    public var failOnSave: Int?
    public init() {}
    public func load() throws -> JournalFile? { file }
    public func save(_ f: JournalFile) throws {
        saves += 1
        if failOnSave == saves { throw ControlError.injected("journal save \(saves) failed") }
        file = f
    }
}

public protocol CoreClock: AnyObject { var now: Date { get }; func sleep(_ seconds: TimeInterval) }
public final class SystemClock: CoreClock {
    public init() {}
    public var now: Date { Date() }
    public func sleep(_ s: TimeInterval) { Thread.sleep(forTimeInterval: s) }
}
/// Deterministic clock for tests: `sleep` only advances time.
public final class VirtualClock: CoreClock {
    public var now: Date
    public init(_ start: Date = Date(timeIntervalSince1970: 1_800_000_000)) { now = start }
    public func sleep(_ s: TimeInterval) { now = now.addingTimeInterval(s) }
}
