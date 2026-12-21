// Crash recovery, fault injection, mixed scopes, randomized sequences (T03, T05, T06).
import Testing
import Foundation
@testable import PerfLimiterCore

func mode(_ scope: String, _ v: Double) -> FakeAdapter {
    FakeAdapter("power.mode", scope: scope, hardware: .number(v), title: "Energy mode (\(scope))")
}
let acKey = FieldKey("power.mode", scope: "ac"), battKey = FieldKey("power.mode", scope: "battery")

@Suite struct Baselines {
    /// T03 — Automatic on AC, Low Power on battery: each scope comes back exactly.
    @Test func mixedScopesRestoreSeparately() {
        let ac = mode("ac", 0), batt = mode("battery", 1)
        let (c, _) = rig([ac, batt])
        let t = c.beginSession()!
        #expect(c.apply(acKey, .number(1), token: t) == .applied(.number(1)))
        if case .skipped = c.apply(battKey, .number(1), token: t) {} else { Issue.record("battery was already low power: nothing to own") }
        c.turnOff(reason: "test")
        #expect(ac.hardware == .number(0) && batt.hardware == .number(1))
        #expect(batt.writes.isEmpty)
    }

    /// The person switches Low Power Mode off by hand while we hold it: never re-asserted.
    @Test func manualPowerModeChangeIsNotFought() {
        let ac = mode("ac", 0)
        let (c, _) = rig([ac])
        let t = c.beginSession()!
        _ = c.apply(acKey, .number(1), token: t)
        ac.hardware = .number(2)                          // they pick High Power
        c.observe(); c.observe()
        #expect(ac.hardware == .number(2))
        c.turnOff(reason: "test")
        #expect(ac.hardware == .number(2))
    }

    @Test func individualToggleOffReleasesAndNextOptInTakesAFreshBaseline() {
        let b = brightness(72)
        let (c, _) = rig([b])
        let t = c.beginSession()!
        _ = c.apply(brightnessKey, .number(55), token: t)
        #expect(c.releaseField(brightnessKey).outcome == .restored(.number(72)))
        b.hardware = .number(60)                          // the person picks a new level
        _ = c.apply(brightnessKey, .number(50), token: t)
        c.turnOff(reason: "test")
        #expect(b.hardware == .number(60))                // fresh baseline, not the old 72
    }

    @Test func unreadableOrReadOnlyControlIsNeverWritten() {
        let a = FakeAdapter("x", hardware: .number(1)); a.failRead = true
        let ro = FakeAdapter("y", hardware: .number(1)); ro.capability = .readOnly
        let (c, _) = rig([a, ro])
        let t = c.beginSession()!
        if case .refused = c.apply(FieldKey("x"), .number(2), token: t) {} else { Issue.record("must refuse") }
        if case .refused = c.apply(FieldKey("y"), .number(2), token: t) {} else { Issue.record("must refuse") }
        #expect(a.writes.isEmpty && ro.writes.isEmpty && c.ownedCount == 0)
    }
}

@Suite struct Faults {
    @Test func journalIsWrittenBeforeTheHardware() {
        let gpu = FakeAdapter("gpu.cap", hardware: .systemManaged)
        let (c, store) = rig([gpu])
        let t = c.beginSession()!
        gpu.duringApply = { #expect(store.file?.records.first?.phase == .intent) }
        _ = c.apply(gpuKey, .number(35), token: t)
        #expect(store.file?.records.first?.phase == .applied)
    }

    @Test func journalSaveFailureMeansNoHardwareWrite() {
        let gpu = FakeAdapter("gpu.cap", hardware: .systemManaged)
        let (c, store) = rig([gpu])
        let t = c.beginSession()!
        store.failOnSave = store.saves + 1
        if case .failed = c.apply(gpuKey, .number(35), token: t) {} else { Issue.record("must fail") }
        #expect(gpu.writes.isEmpty && c.ownedCount == 0)
    }

    @Test func writeThatDoesNotShowUpIsNotReportedAsApplied() {
        let gpu = FakeAdapter("gpu.cap", hardware: .systemManaged); gpu.swallowWrites = true
        let (c, _) = rig([gpu])
        let t = c.beginSession()!
        if case .failed = c.apply(gpuKey, .number(35), token: t) {} else { Issue.record("a silent no-op is not success") }
        #expect(c.ownedCount == 0 && c.status().first?.state == .managedByMacOS)
    }

    @Test func failedRestoreIsReportedPendingThenRetried() {
        let gpu = FakeAdapter("gpu.cap", hardware: .systemManaged)
        let (c, _) = rig([gpu])
        let t = c.beginSession()!
        _ = c.apply(gpuKey, .number(35), token: t)
        gpu.failRelease = true
        let r = c.turnOff(reason: "test")
        #expect(!r.clean && c.mode == .recoveryPending)   // never an all-clear
        #expect(c.status().first?.state == .restorePending)
        #expect(c.beginSession(automatic: true) == nil)   // blocks automatic resumption
        gpu.failRelease = false
        #expect(c.retryPending().clean && c.mode == .monitoring && gpu.hardware == .systemManaged)
    }

    @Test func absentDeviceStaysPendingForThatDeviceAndCanBeGivenUp() {
        let ext = FakeAdapter("display.brightness", scope: "ext-A", hardware: .number(80)); ext.ceilingOnly = true
        let store = MemoryJournalStore()
        let (c, _) = rig([ext], store: store)
        let t = c.beginSession()!
        _ = c.apply(ext.descriptor.key, .number(50), token: t)
        // The monitor is unplugged; next launch has no adapter for it.
        let c2 = ControlCoordinator(adapters: [], store: store, clock: VirtualClock())
        #expect(!c2.start().clean && c2.mode == .recoveryPending)
        // It comes back: the exact same device is restored.
        c2.addAdapter(ext)
        #expect(c2.retryPending().clean && ext.hardware == .number(80))
    }

    /// T06 — die before or after each step; the next launch repairs or reports, never guesses.
    @Test func crashAtEveryStepRecovers() {
        for crashAfterSave in 1...4 {
            let gpu = FakeAdapter("gpu.cap", hardware: .systemManaged)
            let store = MemoryJournalStore()
            let (c, _) = rig([gpu], store: store)
            let t = c.beginSession()!
            // Freeze the journal at an earlier point to model a process that died there.
            var snapshots: [JournalFile] = []
            gpu.duringApply = { snapshots.append(store.file!) }             // after intent, hardware written
            _ = c.apply(gpuKey, .number(35), token: t)
            snapshots.append(store.file!)                                    // applied + verified
            let frozen = MemoryJournalStore(); frozen.file = snapshots[min(crashAfterSave - 1, snapshots.count - 1)]
            let next = ControlCoordinator(adapters: [gpu], store: frozen, clock: VirtualClock())
            let report = next.start()
            #expect(report.clean, "crash point \(crashAfterSave)")
            #expect(gpu.hardware == .systemManaged && next.ownedCount == 0 && next.mode == .monitoring)
        }
    }

    @Test func crashWithIntentButNoHardwareWriteLeavesUserValueAlone() {
        let b = brightness(72)
        let store = MemoryJournalStore()
        let (c, _) = rig([b], store: store)
        let t = c.beginSession()!
        b.failApply = true
        _ = c.apply(brightnessKey, .number(55), token: t)
        #expect(b.hardware == .number(72) && c.ownedCount == 0)
    }

    @Test func restartNeverResumesByItselfUnlessAdoptIsChosen() {
        let ac = mode("ac", 0)
        let store = MemoryJournalStore()
        let (c, _) = rig([ac], store: store)
        let t = c.beginSession()!
        _ = c.apply(acKey, .number(1), token: t)
        // Reboot (pmset is persistent, so hardware still says 1).
        let plain = MemoryJournalStore(); plain.file = store.file
        let a = ControlCoordinator(adapters: [ac], store: plain, clock: VirtualClock())
        a.start()
        #expect(ac.hardware == .number(0) && a.mode == .monitoring && a.intent == .monitoring)
        // Same reboot with "resume after restart" chosen: ours is kept, with the ORIGINAL baseline.
        ac.hardware = .number(1)
        let adopt = MemoryJournalStore(); adopt.file = store.file
        let b2 = ControlCoordinator(adapters: [ac], store: adopt, clock: VirtualClock())
        b2.start(adopt: true)
        #expect(ac.hardware == .number(1) && b2.records.first?.baseline.value == .number(0))
        #expect(!b2.isCurrent(t))                         // the old process's token is dead
        b2.turnOff(reason: "test")
        #expect(ac.hardware == .number(0))
    }

    @Test func explicitOffSurvivesRestart() {
        let ac = mode("ac", 0)
        let store = MemoryJournalStore()
        let (c, _) = rig([ac], store: store)
        let t = c.beginSession()!
        _ = c.apply(acKey, .number(1), token: t)
        c.turnOff(reason: "user", to: .disabled)
        let next = ControlCoordinator(adapters: [ac], store: store, clock: VirtualClock())
        next.start(adopt: true)
        #expect(next.mode == .disabled && next.beginSession(automatic: true) == nil && ac.writes.count == 2)
    }

    @Test func corruptJournalBlocksWritesAndIsNotOverwritten() {
        final class Broken: JournalStore {
            var saved = 0
            func load() throws -> JournalFile? { throw ControlError.injected("corrupt") }
            func save(_ f: JournalFile) throws { saved += 1 }
        }
        let s = Broken()
        let c = ControlCoordinator(adapters: [FakeAdapter("gpu.cap", hardware: .systemManaged)], store: s, clock: VirtualClock())
        c.start()
        #expect(c.mode == .recoveryPending && c.beginSession() == nil && s.saved == 0)
    }
}

@Suite struct RandomSequences {
    struct LCG: RandomNumberGenerator {
        var s: UInt64
        mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s }
    }
    /// T05 — random interleavings of apply / user change / observe / stale apply / toggle / off.
    /// Invariant after Off: nothing owned; each control is at its original value, or at the value
    /// the person last set by hand.
    @Test(arguments: [1, 7, 42, 1337, 20261220] as [UInt64])
    func invariantHoldsForSeed(_ seed: UInt64) {
        var rng = LCG(s: seed)
        for _ in 0..<40 {
            let b = brightness(72), ac = mode("ac", 0)
            let gpu = FakeAdapter("gpu.cap", hardware: .systemManaged)
            let all = [b, ac, gpu], originals = all.map(\.hardware)
            var userSet: [ControlValue?] = [nil, nil, nil]
            var managedSinceUser = [false, false, false]
            let (c, _) = rig(all)
            var token = c.beginSession()!
            var stale: [SessionToken] = []
            for _ in 0..<Int.random(in: 3...25, using: &rng) {
                let i = Int.random(in: 0..<3, using: &rng), a = all[i]
                switch Int.random(in: 0..<8, using: &rng) {
                case 0, 1, 2:
                    let v: ControlValue = i == 0 ? .number(Double(Int.random(in: 20...90, using: &rng))) : i == 1 ? .number(1) : .number(Double(Int.random(in: 1...6, using: &rng) * 7))
                    if case .applied = c.apply(a.descriptor.key, v, token: token) { managedSinceUser[i] = true }
                case 3:
                    let v: ControlValue = i == 0 ? .number(Double(Int.random(in: 20...100, using: &rng))) : i == 1 ? .number(2) : .number(99)
                    let owned = c.records.contains { $0.key == a.descriptor.key }
                    if !owned || !a.matches(v, c.records.first { $0.key == a.descriptor.key }!.applied ?? .text("-")) {
                        a.hardware = v; userSet[i] = v; managedSinceUser[i] = false
                    }
                case 4: c.observe()
                case 5: if let s = stale.randomElement(using: &rng) { #expect(c.apply(a.descriptor.key, .number(33), token: s) == .stale) }
                case 6: c.releaseField(a.descriptor.key); c.resume(a.descriptor.key)
                default:
                    c.turnOff(reason: "mid"); stale.append(token); token = c.beginSession()!
                }
            }
            let report = c.turnOff(reason: "end")
            #expect(report.clean && c.ownedCount == 0, "seed \(seed)")
            for (i, a) in all.enumerated() {
                let ok = a.hardware == originals[i] || (userSet[i] != nil && a.hardware == userSet[i]!)
                #expect(ok, "seed \(seed): \(a.descriptor.key) ended at \(a.hardware), original \(originals[i]), user \(String(describing: userSet[i]))")
            }
        }
    }
}
