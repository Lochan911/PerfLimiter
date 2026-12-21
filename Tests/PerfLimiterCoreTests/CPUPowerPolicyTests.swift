import Testing
@testable import PerfLimiterCore

@Suite("CPU power source")
struct CPUPowerPolicyTests {
    @Test("A reading taken while the counter is only partly filled is not used")
    func settles() {
        var p = CPUPowerPolicy()
        #expect(p.decide(age: 0.5, counterW: 0.4) == .wait)
        #expect(p.decide(age: 2.4, counterW: 5) == .wait)
        #expect(p.decide(age: 2.6, counterW: 5) == .useCounter)
    }
    @Test("A counter that stays at zero is given up after three readings, not before")
    func deadCounter() {
        var p = CPUPowerPolicy()
        #expect(p.decide(age: 1, counterW: 0) == .wait)
        #expect(p.decide(age: 3, counterW: 0) == .wait)
        #expect(p.decide(age: 4, counterW: 0) == .wait)
        #expect(p.decide(age: 5, counterW: 0) == .fallBack)
    }
    @Test("One missed reading does not count against a live counter")
    func oneGap() {
        var p = CPUPowerPolicy()
        for i in 0..<20 { #expect(p.decide(age: 3 + Double(i), counterW: i % 3 == 0 ? 0 : 2) != .fallBack) }
    }
    @Test("A counter filled only when powermetrics wakes (every 10 s) is recognised as not live")
    func lumpyCounter() {
        var p = CPUPowerPolicy(); var fell = false
        for s in 3..<14 where p.decide(age: Double(s), counterW: s % 10 == 0 ? 20 : 0) == .fallBack { fell = true }
        #expect(fell)
    }
}
