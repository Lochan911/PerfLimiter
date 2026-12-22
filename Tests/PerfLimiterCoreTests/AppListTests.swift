import Testing
import Foundation
@testable import PerfLimiterCore

private func item(_ pid: Int32, _ name: String, cores: Double? = nil, mb: Double? = nil) -> AppListItem {
    var i = AppListItem(id: ProcessIdentity(pid: pid, startSec: 1, startUsec: 0), name: name, bundleID: "org.example.\(name.lowercased())", path: "/Applications/\(name).app")
    i.cores = cores; i.footprint = mb.map { UInt64($0 * 1e6) }; return i
}
private let ram: UInt64 = 34_359_738_368           // 32 GiB

@Suite struct AppListTests {
    @Test func filtersAndSearch() {
        var a = item(1, "Chrome"), b = item(2, "Notes"), c = item(3, "syncd"); a.budget = true; b.alert = true; c.background = true
        func ids(_ f: AppFilter, _ s: String = "") -> [Int32] { [a, b, c].filter { AppList.matches($0, f, s) }.map(\.id.pid) }
        #expect(ids(.running) == [1, 2] && ids(.managed) == [1] && ids(.alerts) == [2] && ids(.saved) == [] && ids(.background) == [3])
        #expect(ids(.running, " chro ") == [1] && ids(.running, "ORG.example.notes") == [2] && ids(.running, "zzz") == [])
    }
    @Test func orderIsStable() {
        let a = item(1, "B", cores: 0.501, mb: 100), b = item(2, "A", cores: 0.499, mb: 900), c = item(3, "C"); var d = item(4, "D", cores: 0.01); d.pinned = true
        #expect(AppList.order([a, b, c, d], by: .cpu).map(\.pid) == [4, 2, 1, 3])                    // 50 % and 50 %: by name; unknown last; pinned first
        #expect(AppList.order([a, b, c], by: .memory).map(\.pid) == [2, 1, 3]); #expect(AppList.order([c, a, b], by: .name).map(\.pid) == [2, 1, 3])
    }
    @Test func keepingMovesNobody() {
        let old = [3, 1, 2].map { ProcessIdentity(pid: $0, startSec: 1, startUsec: 0) }
        #expect(AppList.keep(old, [item(1, "A", cores: 9), item(3, "C", cores: 0), item(5, "New", cores: 12)], by: .cpu).map(\.pid) == [3, 1, 5])
    }
    @Test func historyKeepsHolesAndAMinute() {
        var h = AppHistory(); for t in 0..<100 where !(80..<90).contains(t) { h.add(.init(t: Double(t), cores: t == 95 ? nil : 1, bytes: Double(t))) }
        #expect(h.points.first!.t == 39 && h.lines(\.cores).count == 3 && h.lines(\.bytes).count == 2 && h.peakBytes == 99)
        let m = h.mean(last: 5)!; #expect(m.cores == 1 && m.seconds < 5.1); #expect(AppHistory().mean(last: 10) == nil)
        h.add(.init(t: 3, cores: 1, bytes: 1)); #expect(h.points.count == 1)                          // the clock went back: start again
    }
}

@Suite struct AppDraftTests {
    @Test func theChromeExample() {
        var d = AppDraft(); d.cpuOn = true; d.cpuText = "1.5"; d.memoryOn = true; d.memoryText = "4,000"
        let c = try! d.check(logicalCPUs: 16, installed: ram).get(); #expect(c.budget!.cores(logicalCPUs: 16) == 1.5 && c.alert!.threshold == .bytes(4_000_000_000))
        #expect(AppText.allUnits(1.5, 16) == "1.5 cores = 150% CPU = 9.4% of this Mac"); #expect(AppText.budgetName(1.5, .cores, 16) == "1.5 core budget" && AppText.budgetName(1.5, .percent, 16) == "Budget of 150% CPU")
        d.setCPUUnit(.share, logicalCPUs: 16); #expect(d.cpuText == "9.375"); d.setCPUUnit(.percent, logicalCPUs: 16); #expect(d.cpuText == "150"); d.setCPUUnit(.cores, logicalCPUs: 16); #expect(d.cpuText == "1.5")
    }
    @Test func tenPercentOfMemory() {
        var d = AppDraft(); d.memoryOn = true; d.memoryUnit = .percent; d.memoryText = "10"; let t = try! d.threshold(installed: ram).get()
        #expect(AppText.megabytes(t.bytes(installed: ram)) == "3,436 MB"); d.setMemoryUnit(.megabytes, installed: ram); #expect(d.memoryText == "3,436")
    }
    @Test func everyMistakeHasAMessage() {
        for s in ["", "abc", "0", "-1", "nan", "99", "0.05"] { var d = AppDraft(); d.cpuOn = true; d.cpuText = s; guard case .failure(let p) = d.check(logicalCPUs: 16, installed: ram) else { Issue.record("\(s) was accepted"); continue }; #expect(p.cpu != nil && p.memory == nil) }
        for s in ["", "x", "0", "10", "99999999"] { var d = AppDraft(); d.memoryOn = true; d.memoryText = s; guard case .failure(let p) = d.check(logicalCPUs: 16, installed: ram) else { Issue.record("\(s) was accepted"); continue }; #expect(p.memory != nil) }
        var off = AppDraft(); off.cpuText = "junk"; off.memoryText = "junk"; #expect((try? off.check(logicalCPUs: 16, installed: ram).get()) == AppDraft.Checked())   // switched off: not looked at
    }
    @Test func whatIsShownCanBeTypedBack() {
        for v in [0.1, 0.5, 1, 1.5, 9.375, 12.345, 150, 999, 1000, 4000, 34_360, 1_234_567] { #expect(NumberEntry.parse(AppText.number(v)) == v, "\(AppText.number(v))") }
        let b = try! CPUBudget.make(9.375, .share, logicalCPUs: 16).get(), a = MemoryAlertRule(threshold: .percentOfRAM(12.5), hold: 30); let d = AppDraft(budget: b, alert: a, seconds: 900)
        #expect(try! d.check(logicalCPUs: 16, installed: ram).get() == AppDraft.Checked(budget: b, alert: a) && d.seconds == 900)
    }
    @Test func membersInWords() {
        #expect(AppText.members([]) == "Main app only"); #expect(AppText.members(["Google Chrome Helper (Renderer)", "Google Chrome Helper (Renderer)", "Google Chrome Helper (GPU)", "Google Chrome Helper"]) == "Main app, 2 renderers, 1 GPU helper and 1 helper"); #expect(AppText.members(["x"]) == "Main app and 1 helper")
        #expect(AppText.time(59.2) == "60 s" && AppText.time(840) == "14 min" && AppText.time(5400) == "1 h 30 min")
    }
}
