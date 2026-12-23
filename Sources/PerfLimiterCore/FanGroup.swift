// FanGroup.swift — all fans as one decision, with the safety rules around it.
//
// Rules, each covered by a test with a simulated fan controller:
//   • All fans or none. If one fan refuses, every fan goes back to macOS. Each fan may be
//     given its own speed, but never one fan held next to one that macOS manages.
//   • Fans are taken from macOS only when the chip temperature can be read and is moderate,
//     and macOS itself reports no thermal pressure.
//   • While a speed is held: hand back when the chip is hot, when macOS reports serious thermal
//     pressure, or when the temperature can no longer be read. An unknown temperature is never
//     treated as a safe one.
//   • Exception: with every fan at its own maximum, heat alone is no reason to hand back. macOS
//     could not cool more than that, and letting go would only slow the fans down. A critical
//     warning from macOS or a missing temperature still hands them back.
//   • Sleep hands the fans back. After wake they return only when a live client has checked in
//     again and the temperature rules pass.
//
// The temperature numbers are PerfLimiter's own conservative limits, not a claim about what is
// safe for a particular Mac. macOS thermal pressure is the model-independent signal, and macOS
// keeps protecting the chip (by slowing it) whatever the fans do.
import Foundation

public enum ThermalPressure: Int, Comparable, Sendable {
    case nominal, fair, serious, critical
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public struct FanSensors: Sendable {
    /// Hottest chip temperature. nil = no sensor, an invalid value or a failed read.
    public var celsius: Double?
    public var pressure: ThermalPressure
    public init(celsius: Double?, pressure: ThermalPressure) { self.celsius = celsius; self.pressure = pressure }
}

public struct FanSafety: Sendable {
    /// A fixed speed may start only below this chip temperature.
    public var engageBelowCelsius = 85.0
    /// A held speed is handed back at or above this temperature…
    public var handBackAtCelsius = 95.0
    /// …seen this many checks in a row (checks are 5 s apart in the helper).
    public var hotChecks = 2
    /// Checks in a row without a temperature before the fans are handed back.
    public var blindChecks = 2
    public init() {}

    /// A sentence when the fans must not be taken from macOS right now, nil when it is fine.
    public func engageRefusal(_ s: FanSensors) -> String? {
        guard let c = s.celsius else {
            return "The chip temperature cannot be read on this Mac, so PerfLimiter will not hold a fixed fan speed."
        }
        if s.pressure >= .serious { return "macOS reports thermal pressure, so the fans stay with macOS." }
        if c >= engageBelowCelsius {
            return "The chip is at \(Int(c.rounded())) °C. A fixed fan speed can only be started below \(Int(engageBelowCelsius)) °C."
        }
        return nil
    }
}

public final class FanGroup {
    public enum Outcome: Equatable, Sendable {
        /// The speed asked for each fan, in fan order.
        case applied([Int])
        case released(pending: Int)
        /// Not attempted (temperature rules, no fans, a fan the person took back).
        case refused(String)
        /// Attempted, failed, and every fan was handed back (`pending` restores not yet confirmed).
        case failed(String, pending: Int)
    }

    private let core: ControlCoordinator
    public let adapters: [FanAdapter]
    private let driver: FanDriver
    public var safety: FanSafety
    private let sensors: () -> FanSensors
    private var hot = 0, blind = 0
    private var heldBeforeSleep = false
    /// Every fan is held at the top of its range.
    public private(set) var heldAtMaximum = false

    public init(coordinator: ControlCoordinator, adapters: [FanAdapter], driver: FanDriver,
                safety: FanSafety = FanSafety(), sensors: @escaping () -> FanSensors) {
        core = coordinator; self.adapters = adapters; self.driver = driver; self.safety = safety; self.sensors = sensors
        for a in adapters {
            // The same rule also guards a re-assert that does not come through `apply(rpm:)`.
            a.preflight = { [weak self] in self.flatMap { $0.safety.engageRefusal($0.sensors()) } }
        }
    }

    private var keys: Set<FieldKey> { Set(adapters.map(\.descriptor.key)) }
    /// A fan is currently owned (held at a fixed speed, or its hand-back is still pending).
    public var ownsAny: Bool { core.records.contains { keys.contains($0.key) } }
    public var isHolding: Bool { core.records.contains { keys.contains($0.key) && $0.phase == .applied } }
    public var pendingRestores: Int { core.records.filter { keys.contains($0.key) && $0.phase == .restorePending }.count }

    /// One fixed speed for every fan, or (nil) back to macOS.
    public func apply(rpm: Int?, token: SessionToken) -> Outcome {
        apply(speeds: rpm.map { Array(repeating: $0, count: adapters.count) }, token: token)
    }

    /// One fixed speed per fan, in fan order, or (nil) back to macOS. Still all fans or none:
    /// each fan may have its own speed, but a fan is never left with macOS next to a held one
    /// (the controller's unlock is system-wide, and a single fan cannot be handed back alone).
    public func apply(speeds: [Int]?, token: SessionToken) -> Outcome {
        guard let speeds else { return .released(pending: releaseAll()) }
        guard !adapters.isEmpty else { return .refused("This Mac reports no controllable fans.") }
        guard speeds.count == adapters.count else {
            let p = releaseAll()
            return Outcome.refused("This Mac has \(adapters.count) fan\(adapters.count == 1 ? "" : "s"), but \(speeds.count) speed\(speeds.count == 1 ? " was" : "s were") given. The fans stay with macOS.")
                .withPending(p)
        }
        if !isHolding, let why = safety.engageRefusal(sensors()) { return .refused(why) }
        for (a, rpm) in zip(adapters, speeds) {
            switch core.apply(a.descriptor.key, .number(Double(rpm)), token: token) {
            case .applied: continue
            case .stale:
                // Off arrived meanwhile; Off gives back whatever was set.
                if ownsAny { driver.requestAutomaticAll() }
                return .failed("PerfLimiter was switched off while the fans were being set.", pending: pendingRestores)
            case .skipped(let why):
                let p = releaseAll()
                return .refused(why + (adapters.count > 1 ? " All fans stay with macOS." : ""))
                    .withPending(p)
            case .refused(let why):
                let p = releaseAll()
                return .failed(why, pending: p)
            case .failed(let why):
                // All fans or none: one fan at a fixed speed next to one that is not would
                // leave the controller unlocked with a fan nobody manages.
                let p = releaseAll()
                return .failed(why + (adapters.count > 1 ? " Every fan was handed back to macOS." : ""), pending: p)
            }
        }
        hot = 0; blind = 0
        heldAtMaximum = zip(adapters, speeds).allSatisfy { a, rpm in driver.info(a.index).map { Double(rpm) >= $0.maxRPM - 1 } ?? false }
        return .applied(speeds)
    }

    /// Hands every fan back. Returns how many hand-backs could not be confirmed yet.
    @discardableResult
    public func releaseAll() -> Int {
        // Only fans PerfLimiter still owns: a speed another tool set is not ours to take back.
        if ownsAny { driver.requestAutomaticAll() }        // instant; the checks below wait for it
        for a in adapters { core.releaseField(a.descriptor.key) }
        hot = 0; blind = 0
        return pendingRestores
    }

    /// Periodic check while a speed is held. Returns the reason when the fans were handed back.
    public func guardTick() -> String? {
        guard isHolding else { hot = 0; blind = 0; return nil }
        let s = sensors()
        var why: String?
        if s.pressure >= (heldAtMaximum ? .critical : .serious) {
            why = "macOS reports thermal pressure"
        } else if let c = s.celsius {
            blind = 0
            hot = c >= safety.handBackAtCelsius && !heldAtMaximum ? hot + 1 : 0
            if hot >= safety.hotChecks { why = "The chip reached \(Int(c.rounded())) °C" }
        } else {
            hot = 0; blind += 1
            if blind >= safety.blindChecks { why = "The chip temperature can no longer be read" }
        }
        guard let why else { return nil }
        let p = releaseAll()
        return why + " — fans handed back to macOS and the fixed speed switched off"
            + (p > 0 ? " (\(p) hand-back(s) still being confirmed)." : ".")
    }

    /// Before sleep: the fans go back to macOS at once, without waiting for the controller.
    public func prepareForSleep() {
        heldBeforeSleep = heldBeforeSleep || isHolding
        if ownsAny { driver.requestAutomaticAll() }
    }

    /// After wake: confirm the hand-back. True when a speed was held before sleep: the
    /// caller drops the request, so the fans stay with macOS until a person chooses a speed again.
    public func afterWake() -> Bool {
        let held = heldBeforeSleep || isHolding
        heldBeforeSleep = false
        if ownsAny { releaseAll() }
        return held
    }
}

private extension FanGroup.Outcome {
    func withPending(_ p: Int) -> FanGroup.Outcome {
        if p > 0, case .refused(let why) = self { return .failed(why, pending: p) }
        return self
    }
}

/// What to call each fan in the interface.
public enum FanNames {
    /// - `controller`: the names the Mac itself reports, per fan (nil where it reports none).
    /// - `laptop`: true on a notebook, where two fans sit left and right of the hinge.
    ///
    /// The Mac's own names win. Without them, two fans in a notebook are called left and right
    /// in the controller's order (fan 1 = left on the MacBook Pro models this order is known
    /// from); `confirmed` is false then, and the interface says so. Anything else is numbered.
    /// Fans are never named after the CPU or GPU: on Apple Silicon both cool the same chip.
    public static func names(controller: [String?], laptop: Bool) -> (names: [String], confirmed: Bool) {
        let n = controller.count
        if n > 0, controller.allSatisfy({ $0 != nil }), Set(controller.map { $0!.lowercased() }).count == n {
            return (controller.map { pretty($0!) }, true)
        }
        if n == 1 { return (["Fan"], true) }
        if n == 2, laptop { return (["Left fan", "Right fan"], false) }
        return ((0..<n).map { "Fan \($0 + 1)" }, true)
    }
    private static func pretty(_ raw: String) -> String {
        let l = raw.lowercased()
        if l.contains("left") { return "Left fan" }
        if l.contains("right") { return "Right fan" }
        return raw.prefix(1).uppercased() + raw.dropFirst() + (l.contains("fan") ? "" : " fan")
    }
}
