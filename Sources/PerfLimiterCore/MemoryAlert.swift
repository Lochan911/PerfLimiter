// MemoryAlert.swift: warns once when an app stays above a chosen amount of memory.
//
// It warns; it does not limit, free or stop anything. One warning per episode:
//   quiet → above (for `hold` seconds) → WARN → back below 90 % (for `calm` seconds) → quiet
// Missing or partial readings never count as "back below".
import Foundation

public struct MemoryAlertRule: Hashable, Codable, Sendable {
    public var threshold: MemoryThreshold
    /// Seconds above the threshold before it warns.
    public var hold: Double
    public init(threshold: MemoryThreshold, hold: Double = 10) { self.threshold = threshold; self.hold = min(max(hold.isFinite ? hold : 10, 1), 600) }
}

public struct MemoryReading: Sendable, Equatable {
    public var bytes: UInt64
    /// Some parts of the app could not be read: the real number is this or more.
    public var partial: Bool
    public init(bytes: UInt64, partial: Bool = false) { self.bytes = bytes; self.partial = partial }
}

public struct MemoryAlertState: Sendable, Equatable {
    public enum Phase: Sendable, Equatable { case quiet, rising(since: Double), warned, falling(since: Double) }
    public private(set) var phase = Phase.quiet
    public private(set) var snoozedUntil: Double?
    public private(set) var lastWarning: Double?
    private var lastSeen: Double?
    public static let calm = 15.0, rearmAt = 0.9, cooldown = 60.0, longestGap = 5.0
    public init() {}

    public var isWarning: Bool { switch phase { case .warned, .falling: return true; default: return false } }

    public mutating func snooze(until t: Double) { snoozedUntil = t }
    /// After sleep, or when the rule was edited: start counting again, without a second warning
    /// for the same episode.
    public mutating func interrupt() {
        switch phase { case .rising: phase = .quiet; case .falling: phase = .warned; default: break }
        lastSeen = nil
    }

    /// The person changed the number. Above what the app uses now it is a new question, so the old
    /// warning is over and the next crossing warns again. Otherwise the episode goes on.
    public mutating func thresholdChanged(to rule: MemoryAlertRule, installed: UInt64, current: UInt64?) {
        if let current, rule.threshold.bytes(installed: installed) >= current { let s = snoozedUntil; self = MemoryAlertState(); snoozedUntil = s } else { interrupt() }
    }

    /// Returns true exactly when a warning is due. `now` is seconds on a clock that never goes back.
    public mutating func add(_ reading: MemoryReading?, rule: MemoryAlertRule, installed: UInt64, now: Double) -> Bool {
        if let l = lastSeen, now < l || now - l > Self.longestGap { interrupt() }
        guard let reading else { return false }                          // nothing known: nothing changes
        lastSeen = now
        let limit = rule.threshold.bytes(installed: installed)
        guard limit > 0 else { return false }
        let above = reading.bytes > limit, low = !reading.partial && Double(reading.bytes) < Double(limit) * Self.rearmAt
        switch phase {
        case .quiet: if above { phase = .rising(since: now) }
        case .rising(let since):
            if !above { if !reading.partial { phase = .quiet } }
            else if now - since >= rule.hold, now >= snoozedUntil ?? -.infinity, now - (lastWarning ?? -.infinity) >= Self.cooldown {
                phase = .warned; lastWarning = now; snoozedUntil = nil
                return true
            }
        case .warned: if low { phase = .falling(since: now) }
        case .falling(let since):
            if !low { phase = .warned } else if now - since >= Self.calm { phase = .quiet }
        }
        return false
    }
}
