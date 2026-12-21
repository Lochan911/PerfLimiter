import Testing
import Foundation
@testable import PerfLimiterCore

@Suite("Fans")
struct FanTests {
    private func make(_ bus: FakeFanBus) -> (ControlCoordinator, [FanAdapter]) {
        let d = FanDriver(bus: bus)
        let adapters = (0..<d.count).map { FanAdapter(index: $0, driver: d) }
        let c = ControlCoordinator(adapters: adapters, store: MemoryJournalStore())
        c.start()
        return (c, adapters)
    }

    @Test("A fixed speed is set on both fans, and Off hands them back to macOS")
    func setAndOff() {
        let bus = FakeFanBus()
        let (c, _) = make(bus)
        let t = c.beginSession()!
        for i in 0..<2 {
            let out = c.apply(FanAdapter.key(i), .number(3000), token: t)
            guard case .applied = out else { Issue.record("fan \(i): \(out)"); return }
        }
        #expect(bus.values["F0Md"] == 1 && bus.values["F1Md"] == 1)
        #expect(bus.values["F0Tg"] == 3000 && bus.values["F1Tg"] == 3000)
        #expect(bus.values["Ftst"] == 1)
        let r = c.turnOff(reason: "test")
        #expect(r.clean)
        #expect(bus.number("F0Md") == 3 && bus.number("F1Md") == 3)      // back with macOS
        #expect(bus.number("F0Tg") == 0)
        #expect(bus.number("Ftst") == 0)                                  // unlock closed again
    }

    @Test("The first fan waits for macOS to let go (about 8 s on the measured Mac); the second follows at once")
    func slowUnlock() {
        let bus = FakeFanBus(); bus.pollsUntilUnlocked = 31                 // 31 polls x 0.25 s = 7.75 s
        let (c, _) = make(bus)
        let t = c.beginSession()!
        guard case .applied = c.apply(FanAdapter.key(0), .number(2500), token: t) else { Issue.record("fan 1 gave up too early"); return }
        let after1 = bus.pauses
        guard case .applied = c.apply(FanAdapter.key(1), .number(2500), token: t) else { Issue.record("fan 2 failed"); return }
        #expect(bus.pauses == after1)                                       // no second wait
        #expect(!bus.writes.contains("Ftst=0"))                             // the unlock was never cancelled on the way
    }

    @Test("The speed is kept inside the fan's own minimum and maximum")
    func clamped() {
        let bus = FakeFanBus()
        let (c, _) = make(bus)
        let t = c.beginSession()!
        _ = c.apply(FanAdapter.key(0), .number(200), token: t)
        #expect(bus.values["F0Tg"] == 1350)
        _ = c.apply(FanAdapter.key(0), .number(99999), token: t)
        #expect(bus.values["F0Tg"] == 5777)
    }

    @Test("If the fan controller refuses, the change is reported as failed and nothing is left unlocked")
    func refused() {
        let bus = FakeFanBus(); bus.refuseManual = true
        let (c, _) = make(bus)
        let t = c.beginSession()!
        let out = c.apply(FanAdapter.key(0), .number(3000), token: t)
        if case .applied = out { Issue.record("must not report success") }
        #expect(bus.number("F0Md") == 3)
        #expect(bus.number("Ftst") == 0)
        #expect(bus.writes.last == "Ftst=0")                                // a pending unlock is cancelled, not left to complete later
        #expect(c.turnOff(reason: "test").clean)
    }

    @Test("A fan that cannot be handed back is listed as restore pending, not hidden")
    func stuck() {
        let bus = FakeFanBus()
        let (c, _) = make(bus)
        let t = c.beginSession()!
        _ = c.apply(FanAdapter.key(0), .number(3000), token: t)
        bus.stuckManual = true
        let r = c.turnOff(reason: "test")
        #expect(!r.clean)
        #expect(c.mode == .recoveryPending)
        bus.stuckManual = false
        #expect(c.retryPending().clean)
        #expect(bus.number("F0Md") == 3)
    }

    @Test("Fans taken back by something else are left alone; after a wake the speed is set again")
    func drift() {
        let bus = FakeFanBus()
        let (c, adapters) = make(bus)
        let t = c.beginSession()!
        _ = c.apply(FanAdapter.key(0), .number(3000), token: t)
        // After sleep the SMC is back in automatic: that is the system, so the speed returns.
        bus.values["F0Md"] = 3; bus.values["F0Tg"] = 0; bus.values["Ftst"] = 0
        adapters[0].wokeRecently = true
        _ = c.observe()
        #expect(bus.number("F0Md") == 1 && bus.number("F0Tg") == 3000)
        // Another tool sets its own speed: PerfLimiter lets go and does not write again.
        bus.values["F0Tg"] = 4500
        _ = c.observe()
        let before = bus.writes.count
        _ = c.apply(FanAdapter.key(0), .number(3000), token: t)
        #expect(bus.writes.count == before)
        #expect(bus.values["F0Tg"] == 4500)
        _ = c.turnOff(reason: "test")
        #expect(bus.values["F0Tg"] == 4500 && bus.values["F0Md"] == 1)    // their setting is kept
    }

    @Test("A Mac with no fans offers no fan control")
    func fanless() {
        let bus = FakeFanBus(fans: 0)
        #expect(FanDriver(bus: bus).all.isEmpty)
        #expect(FanAdapter(index: 0, driver: FanDriver(bus: bus)).probe() == .unavailable)
    }
}
