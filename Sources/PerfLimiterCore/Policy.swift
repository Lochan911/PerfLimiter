// Policy.swift — Optimize's decision function. Pure and deterministic: same inputs and same
// state in, same decision out. No clock reads, no network, no hardware.
//
// It only PROPOSES. Writing happens in the coordinator, and only for controls the person
// approved. Thresholds are editable product defaults, not Apple recommendations.
import Foundation

public enum Band: String, Codable, Sendable, Comparable {
    case desk, normal, balanced, saver, reserve
    var depth: Int { [.desk: 0, .normal: 0, .balanced: 1, .saver: 2, .reserve: 3][self]! }
    public static func < (a: Band, b: Band) -> Bool { a.depth < b.depth }
}
public enum Thermal: String, Codable, Sendable { case nominal, fair, serious, critical }
public enum OptimizeControl: String, Codable, Sendable, CaseIterable { case gpuCap, brightness, lowPowerMode }

public struct PolicyConfig: Codable, Equatable, Sendable {
    public var balancedAt = 40.0, saverAt = 20.0, reserveAt = 10.0
    public var balancedExit = 45.0, saverExit = 25.0, reserveExit = 15.0
    public var gpuBalanced = 80, gpuSaver = 50, gpuReserve = 30
    public var brightnessBalanced = 70.0, brightnessSaver = 55.0, brightnessReserve = 40.0
    /// Two consistent readings, or this many seconds, before a normal change of band.
    public var confirmSeconds = 15.0
    /// Minimum time between two automatic adjustments.
    public var dwellSeconds = 30.0
    /// The charger must be steady this long before on-battery rules are released (and vice versa).
    public var sourceDebounceSeconds = 10.0
    public init() {}
}

public struct PolicyInput: Equatable, Sendable {
    /// Monotonic seconds.
    public var time: Double
    public var batteryPercent: Double?
    public var onAC: Bool
    public var thermal: Thermal
    /// The GPU has been busy for a while (caps are only useful under sustained load).
    public var gpuSustained: Bool
    /// What the person approved in the preview. Nothing else is ever proposed.
    public var allowed: Set<OptimizeControl>
    public init(time: Double, batteryPercent: Double?, onAC: Bool, thermal: Thermal = .nominal, gpuSustained: Bool = false,
                allowed: Set<OptimizeControl> = Set(OptimizeControl.allCases)) {
        self.time = time; self.batteryPercent = batteryPercent; self.onAC = onAC; self.thermal = thermal
        self.gpuSustained = gpuSustained; self.allowed = allowed
    }
}

public struct PolicyState: Codable, Equatable, Sendable {
    public var band: Band = .normal
    public var lastChange: Double = -.infinity
    var candidate: Band?
    var candidateSince: Double = 0
    var candidateReadings = 0
    var sourceIsAC: Bool?
    var sourceSince: Double = 0
    var thermalAlerted = false
    var started = false
    public init() {}
}

public struct ProposedAction: Equatable, Sendable {
    public var control: OptimizeControl
    /// nil = release this control.
    public var value: Double?
    public var reason: String
    public var tradeoff: String
}

public struct Decision: Equatable, Sendable {
    public var band: Band
    public var changed: Bool
    /// Show one notification / log entry (never repeated while nothing changes).
    public var announce: String?
    public var actions: [ProposedAction]
    public var skipped: [String]
    /// Stop the app's own stress tests and expensive sampling (thermal pressure).
    public var reduceOwnWork: Bool
    public var why: String
}

public enum Policy {
    /// The band a battery level belongs to, with exit hysteresis relative to the current band.
    static func band(for p: Double, current: Band, _ c: PolicyConfig) -> Band {
        let natural: Band = p <= c.reserveAt ? .reserve : p <= c.saverAt ? .saver : p <= c.balancedAt ? .balanced : .normal
        if natural >= current { return natural }                     // deeper (or same): enter directly, even across bands
        let exit = current == .reserve ? c.reserveExit : current == .saver ? c.saverExit : c.balancedExit
        return p > exit ? natural : current                          // shallower: only past the exit threshold
    }

    public static func evaluate(_ i: PolicyInput, state s: inout PolicyState, config c: PolicyConfig = PolicyConfig()) -> Decision {
        // Charger chatter: the power source must be steady before it counts.
        if s.sourceIsAC != i.onAC { s.sourceIsAC = i.onAC; s.sourceSince = i.time; s.candidate = nil; s.candidateReadings = 0 }
        let first = !s.started
        s.started = true
        let sourceSteady = i.time - s.sourceSince >= c.sourceDebounceSeconds || first

        var target = s.band
        if i.onAC { if sourceSteady { target = .desk } }
        else if let p = i.batteryPercent {
            let from: Band = s.band == .desk ? .normal : s.band
            if sourceSteady || from != .normal { target = band(for: p, current: from, c) }
        }

        var changed = false, announce: String?
        if target == s.band { s.candidate = nil; s.candidateReadings = 0 }
        else {
            if s.candidate != target { s.candidate = target; s.candidateSince = i.time; s.candidateReadings = 1 }
            else { s.candidateReadings += 1 }
            let confirmed = first || s.candidateReadings >= 2 || i.time - s.candidateSince >= c.confirmSeconds
            // Leaving on-battery rules (AC attached) and entering Reserve are never held back by the dwell timer.
            let dwellOK = first || target == .desk || target == .reserve || i.time - s.lastChange >= c.dwellSeconds
            if confirmed && dwellOK {
                let was = s.band
                s.band = target; s.lastChange = i.time; s.candidate = nil; s.candidateReadings = 0
                changed = true
                // Moving between "no limits" states is silent; so is a first reading that needs no limits.
                if !(was.depth == 0 && target.depth == 0) { announce = describe(target, i) }
            }
        }

        // Thermal pressure: announce once, reduce our own work, add no new restriction of our own.
        let hot = i.thermal == .serious || i.thermal == .critical
        if hot && !s.thermalAlerted { s.thermalAlerted = true; announce = "The Mac is under thermal pressure. PerfLimiter paused its own heavy sampling; macOS's thermal protection is in charge." }
        if !hot { s.thermalAlerted = false }

        var actions: [ProposedAction] = [], skipped: [String] = []
        func propose(_ ctl: OptimizeControl, _ v: Double?, _ reason: String, _ tradeoff: String) {
            if i.allowed.contains(ctl) { actions.append(.init(control: ctl, value: v, reason: reason, tradeoff: tradeoff)) }
            else if v != nil { skipped.append("\(ctl.rawValue): not approved, left alone") }
        }
        let pct = i.batteryPercent.map { "\(Int($0)) %" } ?? "unknown level"
        switch s.band {
        case .desk, .normal:
            for ctl in OptimizeControl.allCases where i.allowed.contains(ctl) {
                actions.append(.init(control: ctl, value: nil, reason: s.band == .desk ? "On power adapter" : "Battery above \(Int(c.balancedAt)) %", tradeoff: "none"))
            }
        case .balanced:
            if i.gpuSustained { propose(.gpuCap, Double(c.gpuBalanced), "Battery at \(pct), GPU busy", "Graphics-heavy work runs somewhat slower.") }
            else { propose(.gpuCap, nil, "GPU not under sustained load", "none") }
            propose(.brightness, c.brightnessBalanced, "Battery at \(pct)", "The screen may get dimmer; it is never made brighter.")
            propose(.lowPowerMode, nil, "Not needed above \(Int(c.saverAt)) %", "none")
        case .saver:
            propose(.gpuCap, Double(c.gpuSaver), "Battery at \(pct)", "Graphics and local AI run noticeably slower.")
            propose(.brightness, c.brightnessSaver, "Battery at \(pct)", "The screen may get dimmer; it is never made brighter.")
            propose(.lowPowerMode, 1, "Battery at \(pct)", "macOS slows the whole Mac and may lower the display refresh rate.")
        case .reserve:
            propose(.gpuCap, Double(c.gpuReserve), "Battery at \(pct) — reserve", "Graphics and local AI run much slower.")
            propose(.brightness, c.brightnessReserve, "Battery at \(pct) — reserve", "The screen may get dimmer, never below the reading floor.")
            propose(.lowPowerMode, 1, "Battery at \(pct) — reserve", "macOS slows the whole Mac.")
        }
        return Decision(band: s.band, changed: changed, announce: announce, actions: actions, skipped: skipped,
                        reduceOwnWork: hot, why: describe(s.band, i))
    }

    static func describe(_ b: Band, _ i: PolicyInput) -> String {
        let pct = i.batteryPercent.map { "\(Int($0)) %" } ?? "an unknown level"
        switch b {
        case .desk: return "On the power adapter: temporary battery rules are released."
        case .normal: return "Battery at \(pct): no extra limits."
        case .balanced: return "Battery at \(pct): Balanced."
        case .saver: return "Battery at \(pct): Saver."
        case .reserve: return "Battery at \(pct): Reserve. Connect power when you can."
        }
    }
}
