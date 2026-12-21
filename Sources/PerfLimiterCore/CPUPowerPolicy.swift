// CPUPowerPolicy.swift — which source of CPU power can be believed right now.
//
// macOS fills the CPU energy counter only while Apple's powermetrics is running (measured on a
// Mac16,5, macOS 27.3: real values with it, exactly 0 without it). So the helper lets
// powermetrics wake rarely and reads the counter itself every second. On a Mac where the
// counter does not stay live that way, it goes back to parsing powermetrics once a second.
import Foundation

public struct CPUPowerPolicy: Sendable {
    public enum Decision: Equatable, Sendable {
        /// The counter's value is a full, live reading.
        case useCounter
        /// Too early to tell: powermetrics just started, so the first reading is only partly filled.
        case wait
        /// The counter does not stay live here; parse powermetrics instead.
        case fallBack
    }
    /// Age of the powermetrics run from which a one-second reading is completely filled.
    public var settleSeconds = 2.5
    /// Readings of exactly nothing in a row (after settling) before the counter is given up.
    public var zerosAllowed = 3
    private var zeros = 0
    public init() {}

    /// `age`: seconds since powermetrics started. `counterW`: the counter's reading, 0 = not live.
    public mutating func decide(age: Double, counterW: Double) -> Decision {
        guard age >= settleSeconds else { zeros = 0; return .wait }
        if counterW > 0.001 { zeros = 0; return .useCounter }
        zeros += 1
        return zeros >= zerosAllowed ? .fallBack : .wait
    }
}
