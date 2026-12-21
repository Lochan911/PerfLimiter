// Battery bands (T09), model reference (T11), advice (T12), goal fixture.
import Testing
import Foundation
@testable import PerfLimiterCore

/// Feeds (seconds, battery %) samples on battery and returns the band after each, plus announcements.
func run(_ samples: [(Double, Double)], state: inout PolicyState, onAC: Bool = false) -> (bands: [Band], announcements: [String]) {
    var bands: [Band] = [], notes: [String] = []
    for (t, p) in samples {
        let d = Policy.evaluate(PolicyInput(time: t, batteryPercent: p, onAC: onAC), state: &state)
        bands.append(d.band); if let a = d.announce { notes.append(a) }
    }
    return (bands, notes)
}

@Suite struct BatteryBands {
    /// 42 → 39 → 41 → 38 → 46: one entry into Balanced, no flapping around 40, exit only above 45.
    @Test func hysteresisAround40() {
        var s = PolicyState()
        let r = run([(0, 42), (60, 39), (80, 39), (140, 41), (200, 38), (260, 46), (280, 46)], state: &s)
        #expect(r.bands == [.normal, .normal, .balanced, .balanced, .balanced, .balanced, .normal])
        #expect(r.announcements.count == 2)               // entered Balanced once, left once — nothing repeated
    }
    /// A single low reading that does not repeat and does not last is not acted on.
    @Test func oneOffReadingIsIgnored() {
        var s = PolicyState()
        let r = run([(0, 42), (5, 39), (10, 41), (15, 38), (20, 46)], state: &s)
        #expect(r.bands.allSatisfy { $0 == .normal } && r.announcements.isEmpty)
    }
    /// 22 → 19 → 21 → 26.
    @Test func saverEntryAndExit() {
        var s = PolicyState()
        let r = run([(0, 22), (60, 19), (80, 19), (140, 21), (200, 26), (220, 26)], state: &s)
        #expect(r.bands == [.balanced, .balanced, .saver, .saver, .saver, .balanced])
    }
    /// 9 → 16: a jump enters Reserve directly; it is left only above 15.
    @Test func reserveJumpAndExit() {
        var s = PolicyState()
        let r = run([(0, 60), (40, 9), (41, 9), (100, 14), (160, 16), (180, 16)], state: &s)
        #expect(r.bands == [.normal, .normal, .reserve, .reserve, .reserve, .saver])
        #expect(r.announcements.first?.contains("Reserve") == true)
    }
    @Test func dwellHoldsBackRapidAdjustments() {
        var s = PolicyState()
        let r = run([(0, 22), (5, 19), (10, 19), (20, 19), (31, 19)], state: &s)
        #expect(r.bands == [.balanced, .balanced, .balanced, .balanced, .saver])     // not before 30 s after the last change
    }
    @Test func chargerChatterIsDebounced() {
        var s = PolicyState()
        _ = run([(0, 18), (20, 18)], state: &s)                                      // Saver on battery
        #expect(s.band == .saver)
        var d = Policy.evaluate(PolicyInput(time: 22, batteryPercent: 18, onAC: true), state: &s)   // plugged in…
        #expect(d.band == .saver)
        d = Policy.evaluate(PolicyInput(time: 24, batteryPercent: 18, onAC: false), state: &s)       // …and out again
        #expect(d.band == .saver && !d.changed)
        d = Policy.evaluate(PolicyInput(time: 30, batteryPercent: 18, onAC: true), state: &s)
        d = Policy.evaluate(PolicyInput(time: 41, batteryPercent: 19, onAC: true), state: &s)        // steady for 11 s
        d = Policy.evaluate(PolicyInput(time: 42, batteryPercent: 19, onAC: true), state: &s)
        #expect(d.band == .desk)
        #expect(d.actions.allSatisfy { $0.value == nil })                            // everything temporary is released
    }
    @Test func onlyApprovedControlsAreEverProposed() {
        var s = PolicyState()
        let d = Policy.evaluate(PolicyInput(time: 0, batteryPercent: 15, onAC: false, allowed: [.brightness]), state: &s)
        #expect(d.band == .saver)
        #expect(d.actions.map(\.control) == [.brightness] && d.actions[0].value == 55)
        #expect(d.skipped.count == 2)
    }
    @Test func balancedCapsGPUOnlyUnderSustainedLoad() {
        var s = PolicyState()
        var d = Policy.evaluate(PolicyInput(time: 0, batteryPercent: 35, onAC: false, gpuSustained: false), state: &s)
        #expect(d.actions.first { $0.control == .gpuCap }?.value == nil)
        d = Policy.evaluate(PolicyInput(time: 5, batteryPercent: 35, onAC: false, gpuSustained: true), state: &s)
        #expect(d.actions.first { $0.control == .gpuCap }?.value == 80)
    }
    @Test func thermalPressureAnnouncesOnceAndAddsNoRestriction() {
        var s = PolicyState()
        let a = Policy.evaluate(PolicyInput(time: 0, batteryPercent: 80, onAC: false, thermal: .serious), state: &s)
        let b = Policy.evaluate(PolicyInput(time: 5, batteryPercent: 80, onAC: false, thermal: .critical), state: &s)
        #expect(a.reduceOwnWork && a.announce != nil && b.announce == nil)
        #expect(a.actions.allSatisfy { $0.value == nil })
    }
    @Test func sameInputsGiveSameDecision() {
        var s1 = PolicyState(), s2 = PolicyState()
        let trace: [(Double, Double)] = [(0, 50), (30, 38), (50, 38), (90, 19), (130, 19), (200, 30)]
        #expect(run(trace, state: &s1).bands == run(trace, state: &s2).bands && s1 == s2)
    }
}

@Suite struct ModelsAndAdvice {
    let table = ModelReferenceTable.bundled
    @Test func m4MaxPros() {
        for id in ["Mac16,5", "Mac16,7", "Mac16,6", "Mac16,8"] { #expect(table.lookup(id)?.cycleReference == 1000) }
        #expect(table.lookup("Mac16,5")?.label == "MacBook Pro (16-inch, 2024)")
        #expect(table.lookup("Mac16,6")?.label == "MacBook Pro (14-inch, 2024)")
    }
    @Test func everyIdentifierIsListedOnceAndEveryRowIsALaptop() {
        let ids = table.models.flatMap(\.identifiers)
        #expect(Set(ids).count == ids.count && ids.count == 41)
        #expect(table.models.allSatisfy { ["MacBook Pro", "MacBook Air"].contains($0.family) && $0.label.hasPrefix($0.family) })
    }
    @Test func desktopsAndUnknownMacsGetNoReference() {
        for id in ["Mac16,10", "Mac16,9", "Mac15,14", "Mac99,1", "Macmini9,1", ""] { #expect(table.lookup(id) == nil) }
        let desk = BatteryAdvisor.advise(BatteryFacts(hasBattery: false, modelIdentifier: "Mac16,10"))
        #expect(desk.kind == .noBattery && desk.cycleLine == nil)
        let unknown = BatteryAdvisor.advise(BatteryFacts(modelIdentifier: "Mac99,1", maxCapacityPercent: 95, cycleCount: 200, condition: .normal))
        #expect(unknown.cycleLine?.contains("no reference count") == true && unknown.cycleLine?.contains("1000") == false)
    }
    @Test func cyclesAreNeverShownAsLifeRemaining() {
        let a = BatteryAdvisor.advise(BatteryFacts(modelIdentifier: "Mac16,5", maxCapacityPercent: 92, cycleCount: 612, condition: .normal))
        #expect(a.cycleLine == "612 cycles — 388 cycles to Apple's reference count of 1000 for MacBook Pro (16-inch, 2024).")
        #expect(!(a.cycleLine! + a.detail + a.headline).contains("38.8"))
    }
    @Test func adviceHierarchy() {
        func adv(_ cap: Double?, _ cycles: Int?, _ cond: BatteryCondition, age: TimeInterval = 0) -> BatteryAdvice {
            BatteryAdvisor.advise(BatteryFacts(modelIdentifier: "Mac16,5", maxCapacityPercent: cap, cycleCount: cycles, condition: cond, age: age))
        }
        #expect(adv(90, 94, .normal).kind == .normal && !adv(90, 94, .normal).showServiceLink)        // no alarm at 90 %
        #expect(adv(97, 40, .serviceRecommended).kind == .serviceRecommended)                        // macOS wins, even at low cycles
        #expect(adv(88, 1000, .normal).kind == .reachedReference)
        #expect(adv(88, 1000, .normal).detail.contains("not a sign that it is about to fail"))
        #expect(adv(76, 500, .normal).kind == .lowCapacity)
        #expect(adv(nil, nil, .unknown).kind == .unknown)
        #expect(adv(90, 94, .normal, age: 3600).kind == .unknown)                                    // stale → no verdict
    }
    @Test func goalFixture() {
        #expect(GoalPlanner.budget(usableWh: 30, hoursRemaining: 3)?.averageWatts == 10)
        #expect(GoalPlanner.budget(usableWh: 30, hoursRemaining: 0) == nil)
        #expect(GoalPlanner.budget(usableWh: 5, reserveWh: 8, hoursRemaining: 2) == nil)
    }
}
