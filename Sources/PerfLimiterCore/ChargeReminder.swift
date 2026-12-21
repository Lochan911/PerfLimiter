// ChargeReminder.swift — "tell me when the battery reaches 70 %".
//
// This is a reminder, not a charge limit: charging continues, and the text always says so.
// The target is the person's own number and is never rounded to Apple's 80–100 % range.
//   • Notifies once when the charge rises to the target while on the power adapter.
//   • Arms again only after the charge has dropped to target − 5 or lower (70 → 65).
//   • Snooze: asks again after the chosen time, only if still plugged in and still at/above target.
// It never keeps the Mac awake, never discharges the battery and writes nothing to the system.
import Foundation

public struct ChargeReminderConfig: Equatable, Sendable {
    public var enabled: Bool
    public var target: Double
    public var rearmGap: Double
    public init(enabled: Bool = false, target: Double = 70, rearmGap: Double = 5) {
        self.enabled = enabled; self.target = target; self.rearmGap = rearmGap
    }
    public var rearmAt: Double { target - rearmGap }
    /// The label for this control. A reminder is never described as a limit.
    public var label: String { "\(Int(target)) % reminder · Charging will continue." }
}

public struct ChargeReminderState: Equatable, Sendable {
    public var started = false
    public var armed = false
    public var snoozeUntil: TimeInterval?
    /// True from a notification until the person dismisses it, snoozes it or the charge re-arms.
    public var showing = false
    public var forTarget: Double?
    public init() {}
}

public enum ChargeReminder {
    /// Returns the notification text when one should be sent now, else nil.
    public static func evaluate(percent: Double?, onAC: Bool, time: TimeInterval, config: ChargeReminderConfig, state: inout ChargeReminderState) -> String? {
        guard config.enabled, let p = percent else { state = ChargeReminderState(); return nil }
        if state.forTarget != config.target { state = ChargeReminderState(); state.forTarget = config.target }
        if !state.started {
            // First reading: only a later rise past the target counts as "reaching" it.
            state.started = true
            state.armed = p < config.target
            return nil
        }
        if p <= config.rearmAt {
            state.armed = true; state.snoozeUntil = nil; state.showing = false
            return nil
        }
        if !onAC { state.snoozeUntil = nil }               // unplugged: nothing left to remind about
        if let until = state.snoozeUntil, time >= until {
            state.snoozeUntil = nil
            if onAC, p >= config.target { state.showing = true; return text(p, config) }
        }
        if state.armed, onAC, p >= config.target {
            state.armed = false; state.showing = true
            return text(p, config)
        }
        return nil
    }

    public static func snooze(minutes: Double, time: TimeInterval, state: inout ChargeReminderState) {
        state.snoozeUntil = time + minutes * 60; state.showing = false
    }
    public static func dismiss(state: inout ChargeReminderState) { state.showing = false; state.snoozeUntil = nil }

    static func text(_ p: Double, _ c: ChargeReminderConfig) -> String {
        let now = Int(p.rounded()), target = Int(c.target)
        let reached = now > target ? "The battery is at \(now) %, past your \(target) % reminder." : "The battery reached your \(target) % reminder."
        return reached + " Charging will continue until you unplug or macOS stops it."
    }

    /// One plain sentence about where the reminder stands.
    public static func status(percent: Double?, onAC: Bool, time: TimeInterval, config: ChargeReminderConfig, state: ChargeReminderState) -> String {
        guard config.enabled else { return "Off." }
        guard let p = percent else { return "No battery reading — the reminder cannot work right now." }
        let t = Int(config.target), r = Int(config.rearmAt)
        if let until = state.snoozeUntil, until > time { return "Snoozed for \(Int(((until - time) / 60).rounded(.up))) more min." }
        if state.armed { return onAC ? "Waiting: will remind you once when the charge reaches \(t) %." : "Waiting: will remind you once when the charge reaches \(t) % on the power adapter." }
        return "Already at \(Int(p.rounded())) %. It will remind you the next time the charge rises to \(t) % after dropping to \(r) % or lower."
    }
}
