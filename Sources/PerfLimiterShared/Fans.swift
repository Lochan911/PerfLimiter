// Fans.swift — the real SMC behind PerfLimiterCore's fan control.
import Foundation

public final class SMCFanBus: FanBus {
    public init() {}
    public func number(_ key: String) -> Double? { SMC.shared.float(key) }
    public func write(_ key: String, _ value: Double) -> Bool { SMC.shared.writeNumber(key, value) }
    public func pause(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
}

public enum Fans {
    /// One driver per process, so the fans' original mode is remembered between calls.
    public static let driver = FanDriver(bus: SMCFanBus())
    /// PerfLimiter's own limits for a fixed fan speed (see FanGroup.swift).
    public static let safety = FanSafety()
    /// Hand the fans back to macOS at this chip temperature.
    public static var guardCelsius: Double { safety.handBackAtCelsius }
}
