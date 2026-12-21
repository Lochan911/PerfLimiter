// Adapters.swift — the real controls behind the coordinator's contract.
import Foundation
import IOKit
import PerfLimiterShared

enum Keys {
    static let gpu = FieldKey("gpu.cap")
    static let lpmAC = FieldKey("power.mode", scope: "ac")
    static let lpmBattery = FieldKey("power.mode", scope: "battery")
    static let gpuMemory = FieldKey("gpu.memory")
    static var fans: [FieldKey] { (0..<Fans.driver.count).map(FanAdapter.key) }
    static var all: [FieldKey] { [gpu, lpmAC, lpmBattery, gpuMemory] + fans }
}

enum HelperAdapters {
    /// Every control this helper may own. Used by the engine, the uninstaller's recovery and the self-test.
    static func fans() -> [FanAdapter] { (0..<Fans.driver.count).map { FanAdapter(index: $0, driver: Fans.driver) } }
}

/// GPU power target in milliwatts. The driver property is undocumented, so this control is
/// `experimental`: it is offered only where the property exists, and every write is read back.
///
/// What a read means (measured on Mac16,5 / macOS 27.3):
///   • -1000            no cap — macOS manages GPU power.
///   • the value we set right after a write.
///   • some other positive number while the GPU is busy: the firmware's own moving budget.
///     That is not somebody else's setting, so the cap is simply written again.
final class GPUCapAdapter: ControlAdapter {
    let descriptor = ControlDescriptor(key: Keys.gpu, title: "GPU power cap", unit: " mW",
                                       method: "AGX firmware power target (undocumented driver property)",
                                       sideEffects: ["Applies to every app that uses the GPU."],
                                       verifyDeadline: 1.0, verifyAttempts: 4)
    /// Set on wake: the driver forgets the cap across sleep, which is not a user decision.
    var wokeRecently = false

    func probe() -> Capability { AGX.isCapSupported ? .experimental : .unavailable }
    private func raw() throws -> Int64 {
        guard let v = AGX.intProperty("MaxGPUAbsolutePower") else { throw ControlError.readFailed("The GPU driver did not report its power target.") }
        return v
    }
    func read() throws -> Reading {
        let v = try raw()
        // A positive value before our first write is the firmware's own budget, not a cap we may keep.
        return Reading(.systemManaged, unit: "mW", source: "AGXAccelerator.MaxGPUAbsolutePower=\(v)",
                       confidence: v < 0 ? .verified : .likely)
    }
    func readBack() throws -> Reading {
        let v = try raw()
        return Reading(v < 0 ? .systemManaged : .number(Double(v)), unit: "mW", source: "AGXAccelerator.MaxGPUAbsolutePower")
    }
    func plan(_ requested: ControlValue, baseline: Reading) -> Plan {
        guard let mW = requested.number, mW >= 500, mW <= 200_000 else { return .refuse(reason: "GPU cap out of range.") }
        return .write(expected: .number(mW.rounded()))
    }
    func apply(_ value: ControlValue) throws {
        guard let mW = value.number else { throw ControlError.writeFailed("no value") }
        try write(Int64(mW))
    }
    func release(to baseline: ControlValue) throws { try write(GPUCap.uncapped) }
    private func write(_ mW: Int64) throws {
        let s = AGX.service()
        guard s != 0 else { throw ControlError.unavailable("No AGX GPU driver.") }
        defer { IOObjectRelease(s) }
        let d: [String: Any] = ["SetMaxGPUAbsolutePower": true, "AbsoluteTarget": mW]
        let kr = IORegistryEntrySetCFProperties(s, d as CFDictionary)
        guard kr == KERN_SUCCESS else { throw ControlError.writeFailed("GPU driver refused the write (0x\(String(kr, radix: 16))).") }
    }
    func matches(_ a: ControlValue, _ b: ControlValue) -> Bool {
        if let x = a.number, let y = b.number { return abs(x - y) <= 1 }
        return a == b
    }
    func classifyDrift(applied: ControlValue, current: Reading) -> Drift {
        if matches(applied, current.value) { wokeRecently = false; return .none }
        if current.value == .systemManaged {
            // The cap is gone. After a wake that is the driver's doing; otherwise something
            // else removed it and we do not fight over it.
            if wokeRecently { wokeRecently = false; return .systemAdaptation }
            return .userOverride
        }
        return .systemAdaptation
    }
    func isReleased(current: Reading, baseline: ControlValue, applied: ControlValue?) -> Bool {
        if current.value == .systemManaged { return true }
        // Busy GPU: a positive number that is not our cap is the firmware's own budget.
        if let applied { return !matches(current.value, applied) }
        return false
    }
}

/// macOS energy mode for one power source (pmset powermode: 0 automatic, 1 low power, 2 high power).
final class PowerModeAdapter: ControlAdapter {
    enum Source: String { case ac, battery }
    let source: Source
    let descriptor: ControlDescriptor
    init(_ source: Source) {
        self.source = source
        descriptor = ControlDescriptor(key: FieldKey("power.mode", scope: source.rawValue),
                                       title: "Energy mode (\(source == .ac ? "power adapter" : "battery"))", unit: "",
                                       method: "pmset powermode", sideEffects: ["Low Power Mode also lowers display refresh behaviour and background activity."],
                                       verifyDeadline: 1.5, verifyAttempts: 3)
    }
    private func current() -> Int? { let v = PowerMode.read(); return source == .ac ? v.ac : v.battery }
    func probe() -> Capability { PowerMode.isSupported ? .direct : .unavailable }
    func read() throws -> Reading {
        guard let v = current() else { throw ControlError.readFailed("pmset does not report an energy mode for \(source.rawValue).") }
        return Reading(.number(Double(v)), source: "pmset -g custom")
    }
    func plan(_ requested: ControlValue, baseline: Reading) -> Plan {
        guard let n = requested.number, [0, 1, 2].contains(Int(n)) else { return .refuse(reason: "Unknown energy mode.") }
        if baseline.value == .number(n) { return .skip(reason: "Already in this energy mode — nothing to change or own.") }
        return .write(expected: .number(n))
    }
    func apply(_ value: ControlValue) throws {
        guard let n = value.number else { throw ControlError.writeFailed("no value") }
        _ = run("/usr/bin/pmset", [source == .ac ? "-c" : "-b", "powermode", String(Int(n))])
        PowerMode.forgetCache()
    }
    func release(to baseline: ControlValue) throws { try apply(baseline) }
}

/// How much of the shared memory the GPU may use (kernel setting `iogpu.wired_limit_mb`, 0 = macOS decides).
final class GPUMemoryAdapter: ControlAdapter {
    let descriptor = ControlDescriptor(key: Keys.gpuMemory, title: "GPU memory limit", unit: " MB",
                                       method: "kernel setting iogpu.wired_limit_mb (undocumented)",
                                       sideEffects: ["Less memory is left for other apps while something really uses it."],
                                       verifyDeadline: 1, verifyAttempts: 3)
    func probe() -> Capability { GPUMemory.limitMB == nil ? .unavailable : .experimental }
    func read() throws -> Reading {
        guard let mb = GPUMemory.limitMB else { throw ControlError.readFailed("This macOS has no GPU memory setting.") }
        return Reading(.number(Double(mb)), unit: "MB", source: "sysctl iogpu.wired_limit_mb")
    }
    func plan(_ requested: ControlValue, baseline: Reading) -> Plan {
        guard let mb = requested.number, let most = GPUMemory.offer, mb > 0, Int(mb) <= most else { return .refuse(reason: "Not offered on this Mac.") }
        // Somebody already chose a value (the setting is not 0): theirs stays.
        if let own = baseline.value.number, own > 0 { return .skip(reason: "A GPU memory limit of \(Int(own)) MB was already set by someone else; it stays.") }
        return .write(expected: .number(mb.rounded()))
    }
    func apply(_ value: ControlValue) throws {
        guard let mb = value.number, GPUMemory.set(Int(mb)) else { throw ControlError.writeFailed("macOS refused the GPU memory limit.") }
    }
    func release(to baseline: ControlValue) throws { try apply(baseline) }
}
