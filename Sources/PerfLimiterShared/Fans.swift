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

    /// The name the Mac's own controller gives fan `i` (for example "Left side"), or nil when it
    /// gives none. Read-only. Older Macs have it in "F<n>ID"; many Apple Silicon Macs do not.
    public static func controllerName(_ i: Int) -> String? {
        guard let (_, bytes) = SMC.shared.read("F\(i)ID") else { return nil }
        let text = String(decoding: bytes.map { (32...126).contains($0) ? $0 : 0 }, as: UTF8.self)
        let name = text.split(separator: "\0").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count >= 3 }.max { $0.count < $1.count }
        return name.flatMap { $0.contains(where: \.isLetter) ? $0 : nil }
    }
}
