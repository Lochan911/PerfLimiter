// Fan.swift — a fixed fan speed, set through the Mac's system management controller (SMC).
//
// macOS normally manages the fans by itself. This control exists because the owner asked for it;
// it is experimental and goes through the same writer as every other control, so Off, Quit, a
// crash or an expired authorization all hand the fans back to macOS.
//
// Rules:
//   • The speed is always kept between the fan's own minimum and maximum, as the SMC reports them.
//   • All fans are switched together (the manual-mode unlock is system-wide).
//   • Every write is read back. If the SMC does not show manual mode and the requested target,
//     the change is reported as failed — never assumed.
//   • The helper hands the fans back to macOS when the chip gets very hot (see Engine).
import Foundation

/// The few SMC operations fan control needs. The real one talks to AppleSMC; tests use a fake.
public protocol FanBus: AnyObject {
    func number(_ key: String) -> Double?
    /// True when the SMC accepted the write.
    func write(_ key: String, _ value: Double) -> Bool
    func pause(_ seconds: Double)
}

public struct FanInfo: Codable, Equatable, Sendable {
    public var index: Int
    public var minRPM: Double
    public var maxRPM: Double
    public var actualRPM: Double
    public var targetRPM: Double
    /// Raw SMC mode. 1 = a fixed speed is forced; anything else = macOS manages the fan.
    public var mode: Double
    public var isManual: Bool { mode == 1 }
}

public final class FanDriver {
    public static let manualMode = 1.0
    let bus: FanBus
    /// The mode each fan had before we touched it (3 on a 2024 MacBook Pro), to write back.
    private var originalMode: [Int: Double] = [:]
    public init(bus: FanBus) { self.bus = bus }

    public var count: Int { Int(bus.number("FNum") ?? 0) }

    public func info(_ i: Int) -> FanInfo? {
        guard i >= 0, i < count, let mn = bus.number("F\(i)Mn"), let mx = bus.number("F\(i)Mx"), mx > mn, mn >= 0,
              let mode = bus.number("F\(i)Md") else { return nil }
        if mode != Self.manualMode, originalMode[i] == nil { originalMode[i] = mode }
        return FanInfo(index: i, minRPM: mn, maxRPM: mx, actualRPM: max(0, bus.number("F\(i)Ac") ?? 0),
                       targetRPM: bus.number("F\(i)Tg") ?? 0, mode: mode)
    }
    public var all: [FanInfo] { (0..<count).compactMap(info) }

    public static func clamp(_ rpm: Double, _ f: FanInfo) -> Double { min(f.maxRPM, max(f.minRPM, rpm.rounded())) }

    /// Forces fan `i` to a fixed speed. Throws with a plain reason when the SMC does not go along.
    public func setManual(_ i: Int, rpm: Double) throws {
        guard let f = info(i) else { throw ControlError.unavailable("This Mac does not report fan \(i + 1) as controllable.") }
        let target = Self.clamp(rpm, f)
        // Unlock: without this the SMC ignores mode changes on Apple-silicon Macs.
        if let t = bus.number("Ftst"), t != 1 { _ = bus.write("Ftst", 1) }
        var manual = bus.number("F\(i)Md") == Self.manualMode
        var tries = 0
        while !manual, tries < 60 {                       // macOS's thermal service can take a few seconds to let go
            _ = bus.write("F\(i)Md", Self.manualMode)
            manual = bus.number("F\(i)Md") == Self.manualMode
            if !manual { bus.pause(0.1) }
            tries += 1
        }
        guard manual else {
            relock()
            throw ControlError.writeFailed("The fan controller did not accept a fixed speed for fan \(i + 1).")
        }
        for _ in 0..<10 {
            _ = bus.write("F\(i)Tg", target)
            if let t = bus.number("F\(i)Tg"), abs(t - target) <= 1 { return }
            bus.pause(0.1)
        }
        throw ControlError.writeFailed("Fan \(i + 1) did not take the target speed.")
    }

    /// Hands fan `i` back to macOS.
    public func setAutomatic(_ i: Int) throws {
        guard i >= 0, i < count else { return }
        func isAuto() -> Bool { bus.number("F\(i)Md").map { $0 != Self.manualMode } ?? false }
        if isAuto() { relock(); return }
        var candidates: [Double] = []
        if let o = originalMode[i] { candidates.append(o) }
        for c in [3.0, 0.0] where !candidates.contains(c) { candidates.append(c) }
        for c in candidates {
            _ = bus.write("F\(i)Md", c)
            if isAuto() { break }
        }
        relock()
        var waited = 0
        while !isAuto(), waited < 30 { bus.pause(0.1); waited += 1 }
        guard isAuto() else { throw ControlError.writeFailed("Fan \(i + 1) is still at a fixed speed; macOS has not taken it back.") }
    }

    /// Closes the unlock once no fan is forced any more, so macOS is fully in charge again.
    private func relock() {
        let anyManual = (0..<count).contains { bus.number("F\($0)Md") == Self.manualMode }
        if !anyManual, let t = bus.number("Ftst"), t != 0 { _ = bus.write("Ftst", 0) }
    }
}

/// One fan as a control the coordinator can own, verify and give back.
public final class FanAdapter: ControlAdapter {
    public let index: Int
    public let driver: FanDriver
    public let descriptor: ControlDescriptor
    /// Set on wake: the SMC forgets a forced speed across sleep, which is not a user decision.
    public var wokeRecently = false

    public static func key(_ i: Int) -> FieldKey { FieldKey("fan.speed", scope: "\(i)") }

    public init(index: Int, driver: FanDriver) {
        self.index = index; self.driver = driver
        descriptor = ControlDescriptor(key: Self.key(index), title: "Fan \(index + 1) speed", unit: " RPM",
                                       method: "SMC fan target (forced mode)",
                                       sideEffects: ["macOS no longer adjusts this fan while the fixed speed is held.",
                                                     "A speed that is too low makes the Mac run hotter and slower under load."],
                                       verifyDeadline: 2, verifyAttempts: 4)
    }
    public func probe() -> Capability { driver.info(index) == nil ? .unavailable : .experimental }
    private func now() throws -> FanInfo {
        guard let f = driver.info(index) else { throw ControlError.readFailed("Fan \(index + 1) could not be read.") }
        return f
    }
    public func read() throws -> Reading {
        let f = try now()
        return Reading(f.isManual ? .number(f.targetRPM) : .systemManaged, unit: "RPM", source: "SMC F\(index)Md=\(Int(f.mode))",
                       confidence: f.isManual ? .likely : .verified, automatic: !f.isManual)
    }
    public func readBack() throws -> Reading {
        let f = try now()
        return Reading(f.isManual ? .number(f.targetRPM) : .systemManaged, unit: "RPM", source: "SMC F\(index)Md/F\(index)Tg")
    }
    public func plan(_ requested: ControlValue, baseline: Reading) -> Plan {
        guard let rpm = requested.number, let f = driver.info(index) else { return .refuse(reason: "Fan \(index + 1) is not controllable on this Mac.") }
        return .write(expected: .number(FanDriver.clamp(rpm, f)))
    }
    public func apply(_ value: ControlValue) throws {
        guard let rpm = value.number else { throw ControlError.writeFailed("no value") }
        try driver.setManual(index, rpm: rpm)
    }
    public func release(to baseline: ControlValue) throws { try driver.setAutomatic(index) }
    public func matches(_ a: ControlValue, _ b: ControlValue) -> Bool {
        if let x = a.number, let y = b.number { return abs(x - y) <= 1 }
        return a == b
    }
    public func classifyDrift(applied: ControlValue, current: Reading) -> Drift {
        if matches(applied, current.value) { wokeRecently = false; return .none }
        if current.value == .systemManaged, wokeRecently { wokeRecently = false; return .systemAdaptation }
        // Back to automatic without a wake, or a different fixed speed: another tool or the
        // person did that. We do not fight over the fans.
        return .userOverride
    }
    public func isReleased(current: Reading, baseline: ControlValue, applied: ControlValue?) -> Bool {
        current.value == .systemManaged
    }
}

/// Pretend SMC for tests. Behaves like the 2024 MacBook Pro that was probed: mode 3 = automatic,
/// mode changes are ignored until the unlock key is set, and the thermal service lets go only
/// after a few attempts.
public final class FakeFanBus: FanBus {
    public var values: [String: Double]
    public var attemptsBeforeManual = 3
    public var refuseManual = false
    public var stuckManual = false
    public var writes: [String] = []
    private var modeAttempts: [String: Int] = [:]
    public init(fans: Int = 2, min: Double = 1350, max: Double = 5777) {
        values = ["FNum": Double(fans), "Ftst": 0]
        for i in 0..<fans { values["F\(i)Mn"] = min; values["F\(i)Mx"] = max; values["F\(i)Ac"] = 0; values["F\(i)Tg"] = 0; values["F\(i)Md"] = 3 }
    }
    public func number(_ key: String) -> Double? { values[key] }
    public func pause(_ seconds: Double) {}
    public func write(_ key: String, _ value: Double) -> Bool {
        writes.append("\(key)=\(Int(value))")
        guard values[key] != nil else { return false }
        if key == "Ftst" {
            values[key] = value
            // Closing the unlock gives every fan back to the system.
            if value == 0, !stuckManual { for k in values.keys where k.hasSuffix("Md") { values[k] = 3 } }
            return true
        }
        if key.hasSuffix("Md") {
            if value == 1 {
                guard values["Ftst"] == 1, !refuseManual else { return false }
                modeAttempts[key, default: 0] += 1
                guard modeAttempts[key]! >= attemptsBeforeManual else { return false }
                values[key] = 1; return true
            }
            if stuckManual { return false }
            values[key] = value; modeAttempts[key] = 0; return true
        }
        if key.hasSuffix("Tg") {
            let fan = String(key.prefix(2))
            guard values[fan + "Md"] == 1 else { return false }
            values[key] = value; values[fan + "Ac"] = value; return true
        }
        return false
    }
}
