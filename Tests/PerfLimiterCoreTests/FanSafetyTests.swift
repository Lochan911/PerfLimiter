import Testing
import Foundation
@testable import PerfLimiterCore

/// Fault injection for fixed fan speeds, on a simulated fan controller modelled on the
/// measured one (FakeFanBus). Nothing here touches real hardware.
@Suite("Fan safety")
struct FanSafetyTests {
    final class SensorBox { var value = FanSensors(celsius: 50, pressure: .nominal) }
    final class Rig {
        let bus: FakeFanBus
        let driver: FanDriver
        let core: ControlCoordinator
        let group: FanGroup
        let other: FakeAdapter
        let box = SensorBox()
        var sensors: FanSensors { get { box.value } set { box.value = newValue } }
        var token: SessionToken
        init(fans: Int = 2) {
            let bus = FakeFanBus(fans: fans)
            let driver = FanDriver(bus: bus)
            let adapters = (0..<driver.count).map { FanAdapter(index: $0, driver: driver) }
            let other = FakeAdapter("gpu.cap", hardware: .systemManaged, title: "GPU power cap")
            let core = ControlCoordinator(adapters: adapters + [other], store: MemoryJournalStore(), clock: VirtualClock())
            core.start()
            let box = self.box
            self.bus = bus; self.driver = driver; self.other = other; self.core = core
            token = core.beginSession()!
            group = FanGroup(coordinator: core, adapters: adapters, driver: driver, sensors: { box.value })
        }
        var manual: [Bool] { (0..<driver.count).map { bus.number("F\($0)Md") == 1 } }
        var withMacOS: Bool { !manual.contains(true) && bus.number("Ftst") == 0 }
        var fanRecords: Int { core.records.filter { $0.key.field == "fan.speed" }.count }
    }

    // MARK: before the first write

    @Test("No temperature reading: the fans are not taken from macOS and nothing is written")
    func missingSensor() {
        let r = Rig(); r.sensors.celsius = nil
        guard case .refused(let why) = r.group.apply(rpm: 3000, token: r.token) else { Issue.record("must refuse"); return }
        #expect(why.contains("cannot be read"))
        #expect(r.bus.writes.isEmpty)
        #expect(r.fanRecords == 0)
    }

    @Test("A warm chip or macOS thermal pressure: not started, nothing written")
    func warmChip() {
        let r = Rig(); r.sensors.celsius = 88
        guard case .refused = r.group.apply(rpm: 3000, token: r.token) else { Issue.record("must refuse at 88 °C"); return }
        r.sensors = FanSensors(celsius: 60, pressure: .serious)
        guard case .refused = r.group.apply(rpm: 3000, token: r.token) else { Issue.record("must refuse under pressure"); return }
        #expect(r.bus.writes.isEmpty)
    }

    @Test("A Mac without fans gets a plain refusal")
    func fanless() {
        let r = Rig(fans: 0)
        guard case .refused(let why) = r.group.apply(rpm: 3000, token: r.token) else { Issue.record("must refuse"); return }
        #expect(why.contains("no controllable fans"))
    }

    // MARK: partial failures

    @Test("One fan refuses forced mode: every fan goes back to macOS and nothing stays owned")
    func partialModeFailure() {
        let r = Rig(); r.bus.refuseManualFor = [1]
        guard case .failed(let why, let pending) = r.group.apply(rpm: 3000, token: r.token) else { Issue.record("must fail"); return }
        #expect(why.contains("Every fan was handed back"))
        #expect(pending == 0)
        #expect(r.withMacOS)
        #expect(r.fanRecords == 0)
    }

    @Test("One fan refuses the target speed: every fan goes back to macOS")
    func partialTargetFailure() {
        let r = Rig(); r.bus.refuseTargetFor = [1]
        guard case .failed = r.group.apply(rpm: 3000, token: r.token) else { Issue.record("must fail"); return }
        #expect(r.withMacOS)
        #expect(r.fanRecords == 0)
    }

    @Test("A failure is never reported as applied, and a later Off is clean")
    func failureThenOff() {
        let r = Rig(); r.bus.refuseManual = true
        if case .applied = r.group.apply(rpm: 3000, token: r.token) { Issue.record("must not report success") }
        #expect(r.withMacOS)
        #expect(r.core.turnOff(reason: "test").clean)
    }

    // MARK: while a speed is held

    @Test("Hot chip twice in a row: fans handed back; one hot reading alone is not enough")
    func hotChip() {
        let r = Rig()
        #expect(r.group.apply(rpm: 3000, token: r.token) == .applied([3000, 3000]))
        r.sensors.celsius = 97
        #expect(r.group.guardTick() == nil)
        r.sensors.celsius = 70
        #expect(r.group.guardTick() == nil)                 // the count starts again
        r.sensors.celsius = 96
        #expect(r.group.guardTick() == nil)
        let why = r.group.guardTick()
        #expect(why?.contains("96 °C") == true)
        #expect(r.withMacOS)
        #expect(r.fanRecords == 0)
    }

    @Test("The temperature sensor disappears while a speed is held: fans handed back, never assumed cool")
    func sensorLost() {
        let r = Rig()
        _ = r.group.apply(rpm: 3000, token: r.token)
        r.sensors.celsius = nil
        #expect(r.group.guardTick() == nil)
        #expect(r.group.guardTick()?.contains("can no longer be read") == true)
        #expect(r.withMacOS)
    }

    @Test("macOS reports serious thermal pressure: fans handed back at the first check")
    func pressure() {
        let r = Rig()
        _ = r.group.apply(rpm: 3000, token: r.token)
        r.sensors.pressure = .serious
        #expect(r.group.guardTick()?.contains("thermal pressure") == true)
        #expect(r.withMacOS)
    }

    @Test("At full speed a hot chip or serious pressure does not slow the fans down; critical pressure still hands back")
    func fullSpeedStaysWhenHot() {
        let r = Rig()
        #expect(r.group.apply(rpm: 5777, token: r.token) == .applied([5777, 5777]))
        #expect(r.group.heldAtMaximum)
        r.sensors = FanSensors(celsius: 104, pressure: .serious)
        for _ in 0..<5 { #expect(r.group.guardTick() == nil) }
        #expect(r.manual == [true, true])
        r.sensors.pressure = .critical
        #expect(r.group.guardTick()?.contains("thermal pressure") == true)
        #expect(r.withMacOS)
    }

    @Test("At full speed a lost temperature reading still hands the fans back")
    func fullSpeedBlind() {
        let r = Rig()
        _ = r.group.apply(rpm: 5777, token: r.token)
        r.sensors.celsius = nil
        #expect(r.group.guardTick() == nil)
        #expect(r.group.guardTick()?.contains("can no longer be read") == true)
        #expect(r.withMacOS)
    }

    @Test("Only real full speed on every fan counts, and lowering the speed brings the heat rule back")
    func belowFullSpeedIsGuarded() {
        let r = Rig()
        _ = r.group.apply(speeds: [5777, 4000], token: r.token)
        #expect(!r.group.heldAtMaximum)
        _ = r.group.apply(rpm: 5777, token: r.token)
        _ = r.group.apply(rpm: 5000, token: r.token)
        #expect(!r.group.heldAtMaximum)
        r.sensors.celsius = 97
        #expect(r.group.guardTick() == nil)
        #expect(r.group.guardTick() != nil)
        #expect(r.withMacOS)
    }

    @Test("Raising the speed of fans that are already held is allowed on a warm chip")
    func raiseWhileWarm() {
        let r = Rig()
        _ = r.group.apply(rpm: 2000, token: r.token)
        r.sensors.celsius = 90
        #expect(r.group.apply(rpm: 5000, token: r.token) == .applied([5000, 5000]))
        #expect(r.bus.number("F0Tg") == 5000 && r.bus.number("F1Tg") == 5000)
    }

    @Test("Twenty quick speed changes: the last one holds, with no second unlock and no hand-back in between")
    func rapidChanges() {
        let r = Rig()
        _ = r.group.apply(rpm: 2000, token: r.token)
        let pauses = r.bus.pauses
        for i in 1...20 { #expect(r.group.apply(rpm: 2000 + i * 100, token: r.token) == .applied([2000 + i * 100, 2000 + i * 100])) }
        #expect(r.bus.number("F0Tg") == 4000 && r.bus.number("F1Tg") == 4000)
        #expect(r.bus.pauses == pauses)
        #expect(!r.bus.writes.contains("Ftst=0"))
    }

    // MARK: handing back

    @Test("A hand-back that fails stays listed as pending and is retried while another control stays on")
    func pendingHandBackWhileManaging() {
        let r = Rig()
        guard case .applied = r.core.apply(r.other.descriptor.key, .number(21000), token: r.token) else { Issue.record("gpu"); return }
        _ = r.group.apply(rpm: 3000, token: r.token)
        r.bus.stuckManual = true
        #expect(r.group.apply(rpm: nil, token: r.token) == .released(pending: 2))
        #expect(r.core.status().filter { $0.state == .restorePending }.count == 2)      // visible, not hidden
        #expect(r.core.mode == .managing)
        #expect(!r.core.retryPending().clean)                                           // still stuck: still pending
        r.bus.stuckManual = false
        let again = r.core.retryPending()
        #expect(again.clean && again.items.count == 2)
        #expect(r.withMacOS)
        #expect(r.other.hardware == .number(21000))                                     // the other control was not touched
        #expect(r.core.records.count == 1)
    }

    @Test("Off gives the quick controls back before it waits for the fans")
    func fansRestoreLast() {
        let r = Rig()
        _ = r.core.apply(r.other.descriptor.key, .number(21000), token: r.token)
        _ = r.group.apply(rpm: 3000, token: r.token)                                    // fans were set last
        let report = r.core.turnOff(reason: "test")
        #expect(report.clean)
        #expect(report.items.first?.key == r.other.descriptor.key)
        #expect(report.items.dropFirst().allSatisfy { $0.key.field == "fan.speed" })
    }

    @Test("Off while the fan controller is still being waited for: the wait stops at once and nothing is left unlocked")
    func abortableWait() {
        let r = Rig(); r.bus.pollsUntilUnlocked = 1000                                  // would wait the full 20 s
        var asked = 0
        r.driver.shouldAbort = { asked += 1; return asked > 3 }                         // Off arrives after three polls
        guard case .failed = r.group.apply(rpm: 3000, token: r.token) else { Issue.record("must fail"); return }
        #expect(r.bus.pauses <= 4)
        #expect(r.bus.writes.last == "Ftst=0")
        #expect(r.withMacOS)
        #expect(r.fanRecords == 0)
    }

    @Test("A fan speed another tool set is not taken back when PerfLimiter lets go of the fans")
    func foreignSpeedIsKept() {
        let r = Rig()
        _ = r.group.apply(rpm: 3000, token: r.token)
        r.bus.values["F0Tg"] = 4500; r.bus.values["F1Tg"] = 4500                         // another tool
        _ = r.core.observe()
        #expect(r.fanRecords == 0)
        _ = r.group.apply(rpm: nil, token: r.token)
        _ = r.core.turnOff(reason: "test")
        #expect(r.bus.number("F0Tg") == 4500 && r.bus.number("F0Md") == 1)
    }

    @Test("PerfLimiter's own hand-back is never reported as a change from outside (closing the unlock returns every fan at once)")
    func ownHandBackIsNotAnOutsideChange() {
        // Seen on the real Mac: the second fan was already with macOS when its turn came, and
        // the log said it "was changed after PerfLimiter set it".
        for off in [false, true] {
            let r = Rig()
            _ = r.group.apply(speeds: [2000, 4000], token: r.token)
            if off {
                r.driver.requestAutomaticAll()                                           // what the helper does first on Off
                let report = r.core.turnOff(reason: "test")
                #expect(report.clean)
                #expect(report.items.filter { $0.key.field == "fan.speed" }.allSatisfy { if case .restored = $0.outcome { return true }; return false })
            } else {
                #expect(r.group.apply(speeds: nil, token: r.token) == .released(pending: 0))
            }
            #expect(r.withMacOS)
            #expect(r.fanRecords == 0)
            #expect(!r.core.events.contains { $0.text.contains("was changed after") || $0.text.contains("from outside") })
        }
    }

    @Test("A hand-back from outside while a speed is held is still noticed, and PerfLimiter lets go")
    func outsideHandBackIsStillNoticed() {
        let r = Rig()
        _ = r.group.apply(rpm: 3000, token: r.token)
        r.bus.values["F0Md"] = 0; r.bus.values["F1Md"] = 0; r.bus.values["Ftst"] = 0     // another tool gave the fans back
        let events = r.core.observe()
        #expect(events.contains { $0.text.contains("from outside PerfLimiter") })
        #expect(r.fanRecords == 0)
    }

    // MARK: sleep and wake

    @Test("Sleep hands the fans back at once; wake does not bring the speed back by itself")
    func sleepWake() {
        let r = Rig()
        _ = r.group.apply(rpm: 3000, token: r.token)
        let pauses = r.bus.pauses
        r.group.prepareForSleep()
        #expect(r.bus.pauses == pauses)                                                 // no waiting before sleep
        #expect(r.bus.writes.last == "Ftst=0")
        #expect(r.group.afterWake() == true)                                            // a speed was held: the caller drops the request
        #expect(r.withMacOS)
        #expect(r.fanRecords == 0)
        #expect(r.group.afterWake() == false)
    }

    @Test("Chosen again after wake: the temperature rules still have to pass")
    func wakeThenHot() {
        let r = Rig()
        _ = r.group.apply(rpm: 3000, token: r.token)
        r.group.prepareForSleep(); _ = r.group.afterWake()
        r.sensors.celsius = nil                                                         // sensors not answering right after wake
        guard case .refused = r.group.apply(rpm: 3000, token: r.token) else { Issue.record("must refuse"); return }
        #expect(r.withMacOS)
        r.sensors.celsius = 45
        #expect(r.group.apply(rpm: 3000, token: r.token) == .applied([3000, 3000]))
    }

    @Test("A session that ended (expired authorization, Off) cannot set the fans")
    func staleSession() {
        let r = Rig()
        let old = r.token
        _ = r.core.turnOff(reason: "authorization expired")
        if case .applied = r.group.apply(rpm: 3000, token: old) { Issue.record("a stale session must not write") }
        #expect(r.withMacOS)
        #expect(r.bus.writes.allSatisfy { $0 == "Ftst=0" })
    }

    // MARK: coordinator

    @Test("A control that cannot be set again after the system moved it is given back, not left looking applied")
    func failedReassert() {
        let r = Rig()
        _ = r.group.apply(rpm: 3000, token: r.token)
        for i in 0..<2 { r.bus.values["F\(i)Md"] = 3; r.bus.values["F\(i)Tg"] = 0 }; r.bus.values["Ftst"] = 0
        r.group.adapters.forEach { $0.wokeRecently = true }
        r.sensors.celsius = nil                                                         // the re-assert is refused
        let events = r.core.observe()
        #expect(events.count == 2)
        #expect(r.fanRecords == 0)
        #expect(r.core.status().filter { $0.key.field == "fan.speed" }.allSatisfy { $0.state == .userOverride && $0.note.contains("could not be set again") })
        #expect(r.withMacOS)
    }
    // MARK: one speed per fan

    @Test("Each fan can hold its own speed, and both are held")
    func perFanSpeeds() {
        let r = Rig()
        #expect(r.group.apply(speeds: [2000, 4200], token: r.token) == .applied([2000, 4200]))
        #expect(r.bus.number("F0Tg") == 2000)
        #expect(r.bus.number("F1Tg") == 4200)
        #expect(r.manual == [true, true])
        #expect(r.group.isHolding)
    }

    @Test("Changing one fan's speed while held leaves the other alone and does not wait again")
    func perFanChangeIsImmediate() {
        let r = Rig()
        _ = r.group.apply(speeds: [2000, 2000], token: r.token)
        let pausesBefore = r.bus.pauses
        #expect(r.group.apply(speeds: [2000, 5000], token: r.token) == .applied([2000, 5000]))
        #expect(r.bus.number("F0Tg") == 2000)
        #expect(r.bus.number("F1Tg") == 5000)
        #expect(r.bus.pauses == pausesBefore)           // no new unlock wait: the fans are already held
    }

    @Test("Per-fan speeds are kept inside each fan's own range")
    func perFanSpeedsAreClamped() {
        let r = Rig()
        _ = r.group.apply(speeds: [100, 99999], token: r.token)
        #expect(r.bus.number("F0Tg") == 1350)
        #expect(r.bus.number("F1Tg") == 5777)
    }

    @Test("The wrong number of speeds is refused and nothing is written")
    func wrongNumberOfSpeeds() {
        let r = Rig()
        guard case .refused(let why) = r.group.apply(speeds: [3000], token: r.token) else { Issue.record("must refuse"); return }
        #expect(why.contains("2 fans"))
        #expect(r.bus.writes.isEmpty)
        #expect(r.withMacOS)
    }

    @Test("The wrong number of speeds while fans are held hands every fan back")
    func wrongNumberOfSpeedsWhileHeld() {
        let r = Rig()
        _ = r.group.apply(speeds: [3000, 3000], token: r.token)
        switch r.group.apply(speeds: [3000, 3000, 3000], token: r.token) {
        case .refused, .failed: break
        default: Issue.record("must not apply")
        }
        #expect(r.withMacOS)
    }

    @Test("With per-fan speeds, one fan refusing still hands every fan back")
    func perFanAllOrNone() {
        let r = Rig()
        r.bus.refuseTargetFor = [1]
        guard case .failed = r.group.apply(speeds: [2000, 4000], token: r.token) else { Issue.record("must fail"); return }
        #expect(r.withMacOS)
    }

    @Test("Auto after per-fan speeds gives both fans back to macOS")
    func perFanRelease() {
        let r = Rig()
        _ = r.group.apply(speeds: [2000, 4000], token: r.token)
        #expect(r.group.apply(speeds: nil, token: r.token) == .released(pending: 0))
        #expect(r.withMacOS)
        #expect(r.fanRecords == 0)
    }

    // MARK: what the fans are called

    @Test("Fan names: the Mac's own names win; otherwise left and right in a notebook, marked unconfirmed; never CPU or GPU")
    func fanNames() {
        let own = FanNames.names(controller: ["Left side", "Right side"], laptop: true)
        #expect(own.names == ["Left fan", "Right fan"] && own.confirmed)
        let guess = FanNames.names(controller: [nil, nil], laptop: true)
        #expect(guess.names == ["Left fan", "Right fan"] && !guess.confirmed)
        let desktop = FanNames.names(controller: [nil, nil], laptop: false)
        #expect(desktop.names == ["Fan 1", "Fan 2"] && desktop.confirmed)
        #expect(FanNames.names(controller: [nil], laptop: true).names == ["Fan"])
        #expect(FanNames.names(controller: [nil, nil, nil], laptop: true).names == ["Fan 1", "Fan 2", "Fan 3"])
        // Two fans the Mac gives the same name are not told apart by that name.
        #expect(!FanNames.names(controller: ["Main", "Main"], laptop: true).confirmed)
        #expect(FanNames.names(controller: ["Exhaust", "Intake"], laptop: false).names == ["Exhaust fan", "Intake fan"])
        for n in [own, guess, desktop] { #expect(!n.names.contains { $0.contains("CPU") || $0.contains("GPU") }) }
    }

}
