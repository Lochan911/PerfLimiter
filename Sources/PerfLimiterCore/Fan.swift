// Fan.swift — a fixed fan speed, set through the Mac's system management controller (SMC).
//
// macOS normally manages the fans by itself. This control exists because the owner asked for it;
// it goes through the same writer as every other control, so Off, Quit, a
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
    /// Asked while waiting for the controller. True = stop waiting now (Off, Quit or sleep is
    /// waiting behind this call); the unlock is cancelled and the change is reported as failed.
    public var shouldAbort: (() -> Bool)?
    public init(bus: FanBus) { self.bus = bus }

    /// The key that holds fan `i`'s mode. M1–M4 write it "F0Md"; the M5 writes it "F0md".
    private lazy var lowercaseMode = bus.number("F0md") != nil
    func modeKey(_ i: Int) -> String { lowercaseMode ? "F\(i)md" : "F\(i)Md" }
    /// M1–M4 need an unlock before a fan can be forced. The M5 has no such key: its mode is
    /// written directly, and each fan is given back by itself.
    private var hasUnlock: Bool { bus.number("Ftst") != nil }
    /// What to write to give fan `i` back, where that is done by writing the mode.
    private func automaticMode(_ i: Int) -> Double? { originalMode[i] ?? (hasUnlock ? nil : 0) }

    /// The immediate part of handing every fan back: closes the unlock without waiting for the
    /// controller to follow (about 2.5 s on the measured Mac). `setAutomatic` verifies it later.
    public func requestAutomaticAll() {
        handBackRequested = true
        for i in 0..<count where bus.number(modeKey(i)) == Self.manualMode {
            if let o = automaticMode(i) { _ = bus.write(modeKey(i), o) }
        }
        if bus.number("Ftst") != nil { _ = bus.write("Ftst", 0) }
    }

    /// True from the moment PerfLimiter itself asked for the fans to go back until it next takes
    /// one. Closing the unlock hands back every fan at once, so the second fan is already with
    /// macOS when its turn comes; that is PerfLimiter's own doing, not a change from outside.
    public private(set) var handBackRequested = false

    public var count: Int { Int(bus.number("FNum") ?? 0) }

    public func info(_ i: Int) -> FanInfo? {
        guard i >= 0, i < count, let mn = bus.number("F\(i)Mn"), let mx = bus.number("F\(i)Mx"), mx > mn, mn >= 0,
              let mode = bus.number(modeKey(i)) else { return nil }
        if mode != Self.manualMode, originalMode[i] == nil { originalMode[i] = mode }
        return FanInfo(index: i, minRPM: mn, maxRPM: mx, actualRPM: max(0, bus.number("F\(i)Ac") ?? 0),
                       targetRPM: bus.number("F\(i)Tg") ?? 0, mode: mode)
    }
    public var all: [FanInfo] { (0..<count).compactMap(info) }

    public static func clamp(_ rpm: Double, _ f: FanInfo) -> Double { min(f.maxRPM, max(f.minRPM, rpm.rounded())) }

    /// Forces fan `i` to a fixed speed. Throws with a plain reason when the SMC does not go along.
    ///
    /// Measured on a 2024 MacBook Pro (Mac16,5, macOS 27.3): a mode change is refused until the
    /// unlock key is set, and after setting it macOS needs about 8 seconds to let go of the fans.
    /// So the first fan waits (up to 20 s); the others follow at once.
    public func setManual(_ i: Int, rpm: Double) throws {
        guard let f = info(i) else { throw ControlError.unavailable("This Mac does not report fan \(i + 1) as controllable.") }
        let target = Self.clamp(rpm, f)
        handBackRequested = false
        var manual = bus.number(modeKey(i)) == Self.manualMode
        if !manual {
            if let t = bus.number("Ftst"), t != 1 { _ = bus.write("Ftst", 1) }
            var tries = 0
            while !manual, tries < 80 {
                if shouldAbort?() == true {
                    relockIfUnused(force: true)
                    throw ControlError.writeFailed("Stopped waiting for the fan controller because PerfLimiter was switched off.")
                }
                _ = bus.write(modeKey(i), Self.manualMode)
                manual = bus.number(modeKey(i)) == Self.manualMode
                if !manual { bus.pause(0.25) }
                tries += 1
            }
        }
        guard manual else {
            relockIfUnused(force: true)        // the unlock may still be pending and read as 0: cancel it for sure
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
    ///
    /// On the Mac that was measured a single fan cannot be handed back by itself (writing the
    /// old mode is refused): closing the unlock hands back every fan, about 2.5 seconds later.
    /// PerfLimiter always switches all fans together, so that is the same thing.
    public func setAutomatic(_ i: Int) throws {
        guard i >= 0, i < count else { return }
        func isAuto() -> Bool { bus.number(modeKey(i)).map { $0 != Self.manualMode } ?? false }
        if isAuto() { relockIfUnused(); return }
        handBackRequested = true
        if let o = automaticMode(i) { _ = bus.write(modeKey(i), o) }     // works on some firmware; harmless where refused
        if !isAuto(), hasUnlock { _ = bus.write("Ftst", 0) }
        var waited = 0
        while !isAuto(), waited < 32 { bus.pause(0.25); waited += 1 }
        guard isAuto() else { throw ControlError.writeFailed("Fan \(i + 1) is still at a fixed speed; macOS has not taken it back.") }
        relockIfUnused()
    }

    /// Closes the unlock once no fan is forced any more, so macOS is fully in charge again.
    private func relockIfUnused(force: Bool = false) {
        let anyManual = (0..<count).contains { bus.number(modeKey($0)) == Self.manualMode }
        if !anyManual, let t = bus.number("Ftst"), t != 0 || force { _ = bus.write("Ftst", 0) }
    }
}

/// One fan as a control the coordinator can own, verify and give back.
public final class FanAdapter: ControlAdapter {
    public let index: Int
    public let driver: FanDriver
    public let descriptor: ControlDescriptor
    /// Set on wake: the SMC forgets a forced speed across sleep, which is not a user decision.
    public var wokeRecently = false
    /// Asked before a fan is taken away from macOS (not when only the speed of an already held
    /// fan changes). A returned sentence is the reason not to: unknown or high temperature.
    public var preflight: (() -> String?)?

    public static func key(_ i: Int) -> FieldKey { FieldKey("fan.speed", scope: "\(i)") }

    public init(index: Int, driver: FanDriver) {
        self.index = index; self.driver = driver
        descriptor = ControlDescriptor(key: Self.key(index), title: "Fan \(index + 1) speed", unit: " RPM",
                                       method: "SMC fan target (forced mode)",
                                       sideEffects: ["macOS no longer adjusts this fan while the fixed speed is held.",
                                                     "A speed that is too low makes the Mac run hotter and slower under load."],
                                       verifyDeadline: 2, verifyAttempts: 4, restoreLast: true)
    }
    public func probe() -> Capability { driver.info(index) == nil ? .unavailable : .direct }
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
        if driver.info(index)?.isManual != true, let why = preflight?() { throw ControlError.unavailable(why) }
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
        // PerfLimiter asked for the hand-back itself (all fans go back together).
        if current.value == .systemManaged, driver.handBackRequested { return .none }
        // Back to automatic without a wake, or a different fixed speed: another tool or the
        // person did that. We do not fight over the fans.
        return .userOverride
    }
    public func isReleased(current: Reading, baseline: ControlValue, applied: ControlValue?) -> Bool {
        current.value == .systemManaged
    }
}

/// Pretend SMC for tests, modelled on what was measured on a 2024 MacBook Pro (evidence 20):
///   • a mode change is refused until the unlock key is set AND the system has let go, which
///     takes a number of polls; until then the unlock key still reads 0;
///   • writing the old mode back is refused; closing the unlock hands every fan back a few polls later.
public final class FakeFanBus: FanBus {
    public var values: [String: Double]
    /// Polls (pauses) the system needs before it lets go after the unlock was requested.
    public var pollsUntilUnlocked = 30
    /// Polls until the system has taken the fans back after the unlock was closed.
    public var pollsUntilReclaimed = 10
    public var refuseManual = false
    public var stuckManual = false
    /// Fans (0-based) whose mode write is refused although the unlock is open.
    public var refuseManualFor: Set<Int> = []
    /// Fans (0-based) that accept forced mode but refuse a target speed.
    public var refuseTargetFor: Set<Int> = []
    public var writes: [String] = []
    public private(set) var pauses = 0
    private var unlockAt: Int?
    private var reclaimAt: Int?
    /// An M5: lowercase mode keys, no unlock, every fan accepts any mode at once.
    private let m5: Bool
    public init(fans: Int = 2, min: Double = 1350, max: Double = 5777, m5: Bool = false) {
        self.m5 = m5
        values = ["FNum": Double(fans), "Ftst": 0]
        for i in 0..<fans { values["F\(i)Mn"] = min; values["F\(i)Mx"] = max; values["F\(i)Ac"] = 0; values["F\(i)Tg"] = 0; values["F\(i)Md"] = 3 }
        if m5 {
            values["Ftst"] = nil
            for i in 0..<fans { values["F\(i)Md"] = nil; values["F\(i)md"] = 0 }
        }
    }
    private func settle() {
        if let u = unlockAt, pauses >= u, !refuseManual {
            unlockAt = nil; values["Ftst"] = 1
            for k in values.keys where k.hasSuffix("Md") && values[k] == 3 { values[k] = 0 }
        }
        if let r = reclaimAt, pauses >= r, !stuckManual {
            reclaimAt = nil
            for k in values.keys where k.hasSuffix("Md") { values[k] = 3 }
            for k in values.keys where k.hasSuffix("Tg") || k.hasSuffix("Ac") { values[k] = 0 }
        }
    }
    public func number(_ key: String) -> Double? { settle(); return values[key] }
    public func pause(_ seconds: Double) { pauses += 1 }
    public func write(_ key: String, _ value: Double) -> Bool {
        settle()
        writes.append("\(key)=\(Int(value))")
        guard values[key] != nil else { return false }
        if m5, key.hasSuffix("md") {
            if value == 1, refuseManual { return false }
            if value != 1, stuckManual { return false }
            values[key] = value; return true
        }
        if key == "Ftst" {
            if value == 1 { if values["Ftst"] != 1, unlockAt == nil { unlockAt = pauses + pollsUntilUnlocked }; reclaimAt = nil }
            else { values["Ftst"] = 0; unlockAt = nil; reclaimAt = pauses + pollsUntilReclaimed }
            return true
        }
        if key.hasSuffix("Md") {
            guard value == 1, values["Ftst"] == 1 else { return false }       // old mode cannot be written back
            if let i = Int(key.dropFirst().prefix(1)), refuseManualFor.contains(i) { return false }
            values[key] = 1; return true
        }
        if key.hasSuffix("Tg") {
            let fan = String(key.prefix(2))
            guard values[fan + (m5 ? "md" : "Md")] == 1 else { return false }
            if let i = Int(fan.dropFirst()), refuseTargetFor.contains(i) { return false }
            values[key] = value; values[fan + "Ac"] = value; return true
        }
        return false
    }
}
