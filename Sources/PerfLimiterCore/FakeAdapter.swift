// FakeAdapter.swift — pretend hardware that records every read and write. Used by the tests
// and by `plctl selftest`. It is never registered for a real control.
import Foundation

public final class FakeAdapter: ControlAdapter {
    public enum Op: Equatable { case read, apply(ControlValue), release(ControlValue) }
    public var descriptor: ControlDescriptor
    public var capability: Capability = .direct
    /// The pretend hardware register.
    public var hardware: ControlValue
    public var automatic = false
    public private(set) var ops: [Op] = []
    public var writes: [Op] { ops.filter { $0 != .read } }
    /// Lower-only controls (a brightness ceiling can dim, never brighten).
    public var ceilingOnly = false
    public var tolerance: Double = 0
    /// Rounds a request the way real hardware would (e.g. 10-point steps).
    public var normalize: (ControlValue) -> ControlValue = { $0 }
    // Fault injection
    public var failApply = false, failRelease = false, failRead = false
    /// The write call "succeeds" but the hardware does not change.
    public var swallowWrites = false
    /// Runs in the middle of apply(), after the hardware changed — simulates something else
    /// happening while a write is in flight.
    public var duringApply: (() -> Void)?
    public var afterWrite: (() -> Void)?

    public init(_ field: String, scope: String = "system", hardware: ControlValue, title: String? = nil, unit: String = "") {
        descriptor = ControlDescriptor(key: FieldKey(field, scope: scope), title: title ?? field, unit: unit,
                                       method: "fake", verifyDeadline: 0.3, verifyAttempts: 3)
        self.hardware = hardware
    }
    public func probe() -> Capability { capability }
    public func read() throws -> Reading {
        ops.append(.read)
        if failRead { throw ControlError.injected("read failed") }
        return Reading(hardware, unit: descriptor.unit, source: "fake", automatic: automatic)
    }
    public func plan(_ requested: ControlValue, baseline: Reading) -> Plan {
        let want = normalize(requested)
        if ceilingOnly, let w = want.number, let b = baseline.value.number, w >= b - tolerance {
            return .skip(reason: "Already at or below the ceiling.")
        }
        if matches(want, baseline.value) { return .skip(reason: "Already at this value.") }
        return .write(expected: want)
    }
    public func apply(_ value: ControlValue) throws {
        ops.append(.apply(value))
        if failApply { throw ControlError.injected("apply failed") }
        if !swallowWrites { hardware = value }
        duringApply?()
        afterWrite?()
    }
    public func release(to baseline: ControlValue) throws {
        ops.append(.release(baseline))
        if failRelease { throw ControlError.injected("release failed") }
        if !swallowWrites { hardware = baseline }
    }
    public func matches(_ a: ControlValue, _ b: ControlValue) -> Bool {
        if let x = a.number, let y = b.number { return abs(x - y) <= tolerance }
        return a == b
    }
}
