// BoostRule.swift — how far Extra brightness may go, and when it has to end by itself.
import Foundation

/// The rule by itself, so it can be tested without a screen.
public enum BoostRule {
    public static let most = 1.6                       // about 500 → 800 nits on a MacBook Pro
    public static func factor(headroom: Double) -> Double { headroom.isFinite ? min(max(headroom, 1), most) : 1 }
    /// The normal brightness goes back to where it was only if it still stands at the maximum
    /// PerfLimiter set. Any other value was chosen since then, by the person or by macOS, and stays.
    public static func restoresBrightness(original: Double, now: Double) -> Bool { original < 99 && now >= 98.5 }
    /// Why the boost has to end by itself, or nil.
    public static func stopReason(thermal: ProcessInfo.ThermalState, onAC: Bool, batteryPercent: Double?) -> String? {
        if thermal == .serious || thermal == .critical { return "macOS reports that the Mac is too hot" }
        if !onAC, let p = batteryPercent, p <= 20 { return "the battery is at 20 % or less" }
        return nil
    }
}
