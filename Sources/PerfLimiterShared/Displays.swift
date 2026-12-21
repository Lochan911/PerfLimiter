// Displays.swift — built-in display brightness as a coordinator control.
//
// macOS has no public brightness API. This uses the DisplayServices framework that the
// brightness keys themselves use; it is undocumented, so the control is `experimental` and is
// offered only when the calls exist and the display says it can change.
// Runs in the logged-in user's session (never in the root helper).
import Foundation
import CoreGraphics

public enum DisplayBrightness {
    private typealias GetF = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetF = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias CanF = @convention(c) (CGDirectDisplayID) -> Bool
    private static let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private static let getF = handle.flatMap { dlsym($0, "DisplayServicesGetBrightness") }.map { unsafeBitCast($0, to: GetF.self) }
    private static let setF = handle.flatMap { dlsym($0, "DisplayServicesSetBrightness") }.map { unsafeBitCast($0, to: SetF.self) }
    private static let canF = handle.flatMap { dlsym($0, "DisplayServicesCanChangeBrightness") }.map { unsafeBitCast($0, to: CanF.self) }

    public static var builtin: CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16); var n: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &n) == .success else { return nil }
        return ids.prefix(Int(n)).first { CGDisplayIsBuiltin($0) != 0 }
    }
    public static func canChange(_ d: CGDirectDisplayID) -> Bool {
        getF != nil && setF != nil && (canF?(d) ?? false) && CGDisplayIsAsleep(d) == 0
    }
    /// 0…100, or nil when it cannot be read.
    public static func percent(_ d: CGDirectDisplayID) -> Double? {
        var b: Float = -1
        guard let getF, getF(d, &b) == 0, b >= 0 else { return nil }
        return (Double(b) * 1000).rounded() / 10
    }
    @discardableResult
    public static func set(_ d: CGDirectDisplayID, percent: Double) -> Bool {
        guard let setF else { return false }
        return setF(d, Float(min(max(percent, 0), 100) / 100)) == 0
    }
}

/// A brightness CEILING for the built-in display: it can dim, never brighten.
public final class BuiltinBrightnessAdapter: ControlAdapter {
    public static let key = FieldKey("display.brightness", scope: "builtin")
    /// Never dim below this (a readable floor).
    public var floorPercent: Double = 10
    public let descriptor = ControlDescriptor(
        key: BuiltinBrightnessAdapter.key, title: "Display brightness", unit: " %",
        method: "DisplayServices (undocumented; the same path the brightness keys use)",
        sideEffects: ["Only lowers brightness. If you or auto-brightness change it afterwards, PerfLimiter lets go."],
        verifyDeadline: 1.0, verifyAttempts: 4)
    public init() {}

    public func probe() -> Capability {
        guard let d = DisplayBrightness.builtin else { return .unavailable }
        return DisplayBrightness.canChange(d) ? .experimental : .unavailable
    }
    public func read() throws -> Reading {
        guard let d = DisplayBrightness.builtin, let p = DisplayBrightness.percent(d) else {
            throw ControlError.readFailed("The built-in display's brightness could not be read.")
        }
        // Auto-brightness state cannot be read reliably, so every later change is treated as
        // "not ours": ownership is dropped and the value is never overwritten.
        return Reading(.number(p), unit: "%", source: "DisplayServicesGetBrightness", automatic: true)
    }
    public func plan(_ requested: ControlValue, baseline: Reading) -> Plan {
        guard let want = requested.number, let now = baseline.value.number else { return .refuse(reason: "No brightness value.") }
        let target = max(want, floorPercent)
        if target >= now - 1 { return .skip(reason: "The display is already at or below this ceiling — nothing to change.") }
        return .write(expected: .number(target))
    }
    public func apply(_ value: ControlValue) throws {
        guard let d = DisplayBrightness.builtin, let p = value.number, DisplayBrightness.set(d, percent: p) else {
            throw ControlError.writeFailed("Brightness could not be set.")
        }
    }
    public func release(to baseline: ControlValue) throws { try apply(baseline) }
    public func matches(_ a: ControlValue, _ b: ControlValue) -> Bool {
        if let x = a.number, let y = b.number { return abs(x - y) <= 1.0 }
        return a == b
    }
}
