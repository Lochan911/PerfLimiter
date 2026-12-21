import Testing
import Foundation
@testable import PerfLimiterCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)   // on a minute boundary
private func s(_ sec: Double, _ m: HistoryMetric, _ v: Double) -> HistorySample { HistorySample(time: t0.addingTimeInterval(sec), values: [m: v]) }

@Suite("History")
struct HistoryTests {
    @Test("A minute keeps its minimum, mean and maximum")
    func minuteStats() {
        let h = HistoryStore()
        for i in 0..<60 { h.add(s(Double(i), .gpuPower, i == 30 ? 60 : 10)) }
        h.add(s(60, .gpuPower, 10))
        let v = h.view(.gpuPower, .hour, now: t0.addingTimeInterval(61))
        #expect(v.min == 10)
        #expect(v.peak == 60)
        #expect(abs((v.mean ?? 0) - (59 * 10 + 60 + 10) / 61.0) < 0.001)
    }

    @Test("A one-second spike is still visible in the 7-day view")
    func spikeSurvivesDownsampling() {
        let h = HistoryStore()
        for i in 0..<3600 { h.add(s(Double(i), .systemPower, i == 1234 ? 140 : 12)) }
        let v = h.view(.systemPower, .week, now: t0.addingTimeInterval(3600))
        #expect(v.peak == 140)
        #expect(v.points.contains { $0.stat?.max == 140 })
    }

    @Test("A gap stays a gap: no points, no coverage and no energy across it")
    func gapsAreNotFilled() {
        let h = HistoryStore()
        for i in 0..<600 { h.add(s(Double(i), .systemPower, 36)) }                 // 10 min at 36 W
        for i in 0..<600 { h.add(s(Double(3000 + i), .systemPower, 36)) }          // 40 min later, 10 more min
        let v = h.view(.systemPower, .hour, now: t0.addingTimeInterval(3600))
        // 20 minutes observed, not 60.
        #expect(abs(v.observedSeconds - 1200) < 5)
        // 36 W for 20 min = 12 Wh; filling the 40-minute gap would have given 36 Wh.
        #expect(abs((v.wattHours ?? 0) - 12) < 0.1)
        let empty = v.points.filter { $0.stat == nil }.count
        #expect(empty >= 38)
        #expect(v.coverageText.contains("20 min"))
    }

    @Test("Energy is only reported for watts")
    func energyOnlyForPower() {
        let h = HistoryStore()
        for i in 0..<120 { h.add(s(Double(i), .cpuUsage, 50)) }
        #expect(h.view(.cpuUsage, .hour, now: t0.addingTimeInterval(120)).wattHours == nil)
        #expect(h.view(.gpuPower, .hour, now: t0.addingTimeInterval(120)).min == nil)   // never recorded → no number
    }

    @Test("The 1-minute and 15-minute views come from second-by-second readings")
    func shortRanges() {
        let h = HistoryStore()
        for i in 0..<900 { h.add(s(Double(i), .memoryUsed, 20 + Double(i) / 900)) }
        let m = h.view(.memoryUsed, .minute, now: t0.addingTimeInterval(899))
        #expect(m.points.count == 60)
        #expect(abs(m.observedSeconds - 60) <= 1)
        let q = h.view(.memoryUsed, .quarter, now: t0.addingTimeInterval(899))
        #expect(q.points.count == 180)
        #expect((q.min ?? 0) < 20.01 && (q.peak ?? 0) > 20.99)
    }

    @Test("Memory use stays bounded")
    func bounded() {
        let h = HistoryStore(retentionDays: 1)
        for i in 0..<(3 * 86400 / 10) { h.add(s(Double(i) * 10, .cpuUsage, 5)) }       // 3 days, one reading per 10 s
        #expect(h.storedMinutes <= 1441)
        for i in 0..<1000 { h.log(HistoryEvent(time: t0.addingTimeInterval(Double(i)), kind: .note, text: "e\(i)")) }
        #expect(h.events.count == HistoryStore.maxEvents)
    }

    @Test("Saving and loading keeps the minutes; old and unreadable lines are dropped")
    func saveLoadRetention() {
        let h = HistoryStore(retentionDays: 7)
        for i in 0..<300 { h.add(s(Double(i), .gpuPower, 30)) }
        h.log(HistoryEvent(time: t0.addingTimeInterval(100), kind: .mode, text: "Saver set the GPU target to 50 %."))
        var lines = h.takeUnsavedLines()
        #expect(lines.count == 5)                      // 4 finished minutes + 1 event
        #expect(h.takeUnsavedLines().isEmpty)          // nothing is written twice
        lines.append("{ not json")
        let fresh = HistoryStore(retentionDays: 7)
        #expect(fresh.load(lines: lines, now: t0.addingTimeInterval(400)) == true)      // the broken line was dropped
        #expect(fresh.storedMinutes == 4)
        #expect(fresh.events.first?.text == "Saver set the GPU target to 50 %.")
        let later = HistoryStore(retentionDays: 7)
        #expect(later.load(lines: lines, now: t0.addingTimeInterval(8 * 86400)) == true)
        #expect(later.storedMinutes == 0 && later.events.isEmpty)
    }

    @Test("Files: append, reload, purge")
    func files() throws {
        let dir = NSTemporaryDirectory() + "plhist-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let files = HistoryFiles(directory: dir)
        let h = HistoryStore()
        for i in 0..<200 { h.add(s(Double(i), .systemPower, 20)) }
        h.recordBatteryDay(day: "2026-12-21", cycles: 94, maxCapacityPercent: 90)
        files.flush(h); files.flush(h)
        #expect(files.bytesOnDisk > 0)
        let again = HistoryStore()
        files.load(into: again, now: t0.addingTimeInterval(300))
        #expect(again.storedMinutes == 3)
        #expect(again.batteryDays.first?.cycles == 94)
        files.purge(again)
        #expect(again.storedMinutes == 0 && again.batteryDays.isEmpty && files.bytesOnDisk == 0)
    }

    @Test("Export has numbers and times only")
    func export() {
        let h = HistoryStore()
        for i in 0..<90 { h.add(HistorySample(time: t0.addingTimeInterval(Double(i)), values: [.systemPower: 20, .batteryCharge: 80])) }
        let csv = h.exportCSV()
        let rows = csv.split(separator: "\n")
        #expect(rows.count == 3)
        #expect(rows[0].hasPrefix("minute_start_utc,observed_seconds,systemPower_min_W"))
        #expect(rows[1].contains("20.00,20.00,20.00"))
        for banned in ["serial", "Mac16", "user", "host", "/Users"] { #expect(!csv.contains(banned)) }
    }

    @Test("A lower cycle count starts a new battery segment instead of one merged curve")
    func batterySegments() {
        let h = HistoryStore()
        #expect(h.recordBatteryDay(day: "2026-12-20", cycles: 612, maxCapacityPercent: 84) == nil)
        #expect(h.recordBatteryDay(day: "2026-12-21", cycles: 613, maxCapacityPercent: 84) == nil)
        let note = h.recordBatteryDay(day: "2026-12-22", cycles: 2, maxCapacityPercent: 100)
        #expect(note?.contains("may have been replaced") == true)
        #expect(h.batteryDays.map(\.segment) == [0, 0, 1])
        #expect(h.recordBatteryDay(day: "2026-12-22", cycles: 2, maxCapacityPercent: 100) == nil)   // same day, same reading
        #expect(h.batteryDays.count == 3)
    }
}

@Suite("Charge reminder (T10)")
struct ChargeReminderTests {
    private func run(_ c: ChargeReminderConfig, _ steps: [(Double, Bool)], state: inout ChargeReminderState, start: TimeInterval = 0) -> [String?] {
        steps.enumerated().map { ChargeReminder.evaluate(percent: $0.element.0, onAC: $0.element.1, time: start + Double($0.offset) * 60, config: c, state: &state) }
    }

    @Test("Notifies once on crossing 70 %, and says charging continues")
    func firesOnce() {
        var st = ChargeReminderState()
        let out = run(ChargeReminderConfig(enabled: true), [(66, true), (68, true), (70, true), (71, true), (75, true), (80, true)], state: &st)
        #expect(out.compactMap { $0 }.count == 1)
        #expect(out[2]?.contains("70 %") == true)
        #expect(out[2]?.contains("Charging will continue") == true)
        #expect(out[2]?.contains("80") == false)
    }

    @Test("Re-arms only at 65 % or lower")
    func rearm() {
        var st = ChargeReminderState()
        let c = ChargeReminderConfig(enabled: true)
        var out = run(c, [(60, true), (70, true), (69, false), (66, false), (70, true), (72, true)], state: &st)
        #expect(out.compactMap { $0 }.count == 1)             // dipping to 66 % does not re-arm
        out = run(c, [(65, false), (68, true), (70, true)], state: &st)
        #expect(out[2] != nil)                                // 65 % does
    }

    @Test("Switched on while already above the target: silent until the next real crossing")
    func enabledAbove() {
        var st = ChargeReminderState()
        let c = ChargeReminderConfig(enabled: true)
        #expect(run(c, [(80, true), (81, true), (80, true)], state: &st).allSatisfy { $0 == nil })
        #expect(ChargeReminder.status(percent: 80, onAC: true, time: 0, config: c, state: st).contains("after dropping to 65 %"))
    }

    @Test("Never on battery; never when off; never without a reading")
    func quietCases() {
        var st = ChargeReminderState()
        #expect(run(ChargeReminderConfig(enabled: true), [(60, false), (72, false)], state: &st).allSatisfy { $0 == nil })
        st = ChargeReminderState()
        #expect(run(ChargeReminderConfig(enabled: false), [(60, true), (72, true)], state: &st).allSatisfy { $0 == nil })
        st = ChargeReminderState()
        #expect(ChargeReminder.evaluate(percent: nil, onAC: true, time: 0, config: ChargeReminderConfig(enabled: true), state: &st) == nil)
    }

    @Test("Snooze asks again only if still plugged in and still above the target")
    func snooze() {
        let c = ChargeReminderConfig(enabled: true)
        var st = ChargeReminderState()
        _ = run(c, [(60, true), (70, true)], state: &st)
        ChargeReminder.snooze(minutes: 30, time: 60, state: &st)
        #expect(ChargeReminder.evaluate(percent: 74, onAC: true, time: 60 + 29 * 60, config: c, state: &st) == nil)
        #expect(ChargeReminder.evaluate(percent: 76, onAC: true, time: 60 + 30 * 60, config: c, state: &st)?.contains("at 76 %") == true)
        #expect(ChargeReminder.evaluate(percent: 77, onAC: true, time: 60 + 31 * 60, config: c, state: &st) == nil)

        st = ChargeReminderState()
        _ = run(c, [(60, true), (70, true)], state: &st)
        ChargeReminder.snooze(minutes: 30, time: 60, state: &st)
        #expect(ChargeReminder.evaluate(percent: 71, onAC: false, time: 120, config: c, state: &st) == nil)   // unplugged
        #expect(ChargeReminder.evaluate(percent: 71, onAC: true, time: 60 + 31 * 60, config: c, state: &st) == nil)
    }

    @Test("The target is the person's number: 70 stays 70, and the label never calls it a limit")
    func labels() {
        let c = ChargeReminderConfig(enabled: true, target: 70)
        #expect(c.label == "70 % reminder · Charging will continue.")
        #expect(!c.label.lowercased().contains("limit"))
        #expect(c.rearmAt == 65)
        var st = ChargeReminderState()
        _ = run(ChargeReminderConfig(enabled: true, target: 75), [(60, true), (72, true)], state: &st)
        #expect(st.armed)                                     // 72 % has not reached a 75 % target
    }

    @Test("Changing the target starts over cleanly")
    func retarget() {
        var st = ChargeReminderState()
        _ = run(ChargeReminderConfig(enabled: true, target: 70), [(60, true), (72, true)], state: &st)
        // Now at 72 % with a new 80 % target: armed again, fires at 80.
        let out = run(ChargeReminderConfig(enabled: true, target: 80), [(72, true), (79, true), (80, true)], state: &st)
        #expect(out[0] == nil && out[1] == nil && out[2] != nil)
    }
}
