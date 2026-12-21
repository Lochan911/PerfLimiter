// The restoration invariant. Fake hardware, virtual clock, no real Mac needed.
import Testing
import Foundation
@testable import PerfLimiterCore

let brightnessKey = FieldKey("display.brightness", scope: "builtin")
let gpuKey = FieldKey("gpu.cap")

func rig(_ adapters: [FakeAdapter], store: MemoryJournalStore = MemoryJournalStore()) -> (ControlCoordinator, MemoryJournalStore) {
    let c = ControlCoordinator(adapters: adapters, store: store, clock: VirtualClock())
    c.start()
    return (c, store)
}
func brightness(_ v: Double) -> FakeAdapter {
    let a = FakeAdapter("display.brightness", scope: "builtin", hardware: .number(v), title: "Brightness", unit: "%")
    a.ceilingOnly = true; a.tolerance = 0.5
    return a
}

@Suite struct OffIsFinal {
    /// Brief §01.4 — "Off during an in-flight change".
    @Test func offDuringInFlightChangeLeavesNothingApplied() {
        let gpu = FakeAdapter("gpu.cap", hardware: .systemManaged, title: "GPU cap", unit: " W")
        let (c, _) = rig([gpu])
        let t = c.beginSession()!
        // The person presses Off while the write is on its way to the hardware.
        gpu.duringApply = { c.invalidate() }
        let outcome = c.apply(gpuKey, .number(35), token: t)
        let report = c.turnOff(reason: "test")          // the queued part of that same Off
        #expect(outcome == .stale)
        #expect(gpu.hardware == .systemManaged)          // nothing left applied
        #expect(c.ownedCount == 0)
        #expect(report.clean)
        #expect(c.mode == .monitoring)
    }

    @Test func offDuringInFlightChangeOnAnotherThread() {
        let gpu = FakeAdapter("gpu.cap", hardware: .systemManaged)
        let (c, _) = rig([gpu])
        let t = c.beginSession()!
        let inApply = DispatchSemaphore(value: 0), go = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        gpu.duringApply = { inApply.signal(); go.wait() }
        DispatchQueue.global().async { _ = c.apply(gpuKey, .number(35), token: t); done.signal() }
        inApply.wait()
        DispatchQueue.global().async { c.turnOff(reason: "test"); done.signal() }
        Thread.sleep(forTimeInterval: 0.05)              // Off is now waiting behind the in-flight write
        #expect(c.mode == .restoring)                    // …but new writes are already blocked
        go.signal(); done.wait(); done.wait()
        #expect(gpu.hardware == .systemManaged)
        #expect(c.ownedCount == 0)
    }

    /// A delayed callback (debounce timer, calibration, schedule) from before Off cannot re-enable anything.
    @Test func staleCallbackCannotReapplyAfterOff() {
        let gpu = FakeAdapter("gpu.cap", hardware: .systemManaged)
        let (c, _) = rig([gpu])
        let old = c.beginSession()!
        #expect(c.apply(gpuKey, .number(35), token: old) == .applied(.number(35)))
        c.turnOff(reason: "test")
        let writesAfterOff = gpu.writes.count
        #expect(c.apply(gpuKey, .number(35), token: old) == .stale)
        #expect(gpu.writes.count == writesAfterOff)      // not even attempted
        #expect(gpu.hardware == .systemManaged)
    }

    @Test func doubleOffIsIdempotent() {
        let gpu = FakeAdapter("gpu.cap", hardware: .systemManaged)
        let (c, _) = rig([gpu])
        let t = c.beginSession()!
        _ = c.apply(gpuKey, .number(21), token: t)
        #expect(c.turnOff(reason: "one").items == [RestoreItem(key: gpuKey, outcome: .restored(.systemManaged))])
        let n = gpu.writes.count
        #expect(c.turnOff(reason: "two").items.isEmpty)
        #expect(gpu.writes.count == n)
    }
}

@Suite struct ManualChoiceWins {
    /// Brief §01.4 and T04 — 72 % → ceiling 55 % → the person raises it to 68 % → Off keeps 68 %.
    @Test func userBrightnessChangeDuringOptimizeIsPreserved() {
        let b = brightness(72)
        let (c, _) = rig([b])
        let t = c.beginSession()!
        #expect(c.apply(brightnessKey, .number(55), token: t) == .applied(.number(55)))
        b.hardware = .number(68)                         // the person turns brightness up
        let events = c.observe()
        #expect(events.count == 1)                       // explained once
        #expect(b.hardware == .number(68))               // not fought
        #expect(c.status().first?.state == .userOverride)
        #expect(c.apply(brightnessKey, .number(55), token: t) != .applied(.number(55)))   // stays theirs until resumed
        let report = c.turnOff(reason: "test")
        #expect(b.hardware == .number(68))               // Off keeps their choice
        #expect(report.clean && c.ownedCount == 0)
    }

    /// The person changes it and presses Off before any periodic check ran.
    @Test func userChangeJustBeforeOffIsPreserved() {
        let b = brightness(72)
        let (c, _) = rig([b])
        let t = c.beginSession()!
        _ = c.apply(brightnessKey, .number(55), token: t)
        b.hardware = .number(68)
        let report = c.turnOff(reason: "test")
        #expect(b.hardware == .number(68))
        #expect(report.items == [RestoreItem(key: brightnessKey, outcome: .keptUserChange(.number(68)))])
    }

    /// T04, second half — with no override the original 72 % comes back.
    @Test func withoutOverrideTheOriginalReturns() {
        let b = brightness(72)
        let (c, _) = rig([b])
        let t = c.beginSession()!
        _ = c.apply(brightnessKey, .number(55), token: t)
        _ = c.apply(brightnessKey, .number(40), token: t)        // profile change: baseline stays 72
        c.turnOff(reason: "test")
        #expect(b.hardware == .number(72))
    }

    @Test func aCeilingNeverRaisesADimmerScreen() {
        let b = brightness(41)
        let (c, _) = rig([b])
        let t = c.beginSession()!
        if case .skipped = c.apply(brightnessKey, .number(55), token: t) {} else { Issue.record("expected skip") }
        #expect(b.writes.isEmpty && c.ownedCount == 0)
    }

    /// Brief §03 worked example: GPU cap + brightness ceiling, charge limit and schedule untouched.
    @Test func workedExample() {
        let b = brightness(72)
        let gpu = FakeAdapter("gpu.cap", hardware: .systemManaged)
        let charge = FakeAdapter("battery.chargeLimit", hardware: .number(85))
        let night = FakeAdapter("display.nightShift", hardware: .text("schedule"))
        let (c, _) = rig([b, gpu, charge, night])
        let t = c.beginSession()!
        _ = c.apply(gpuKey, .number(35), token: t)
        _ = c.apply(brightnessKey, .number(55), token: t)
        b.hardware = .number(68)
        c.observe()
        c.turnOff(reason: "test")
        #expect(gpu.hardware == .systemManaged)
        #expect(b.hardware == .number(68))
        #expect(charge.hardware == .number(85) && charge.writes.isEmpty)
        #expect(night.hardware == .text("schedule") && night.writes.isEmpty)
    }
}
