import Testing
import Foundation
@testable import PerfLimiterCore

private func id(_ pid: Int32, _ start: UInt64 = 100) -> ProcessIdentity { ProcessIdentity(pid: pid, startSec: start, startUsec: 0) }
private func rec(_ pid: Int32, parent: Int32 = 1, uid: UInt32 = 501, path: String, start: UInt64 = 100, cpu: UInt64? = 0, mem: UInt64? = 0, gpu: UInt64? = nil) -> ProcessRecord {
    ProcessRecord(id: id(pid, start), parent: parent, uid: uid, name: "p\(pid)", path: path, cpuNanos: cpu, footprint: mem, gpuNanos: gpu)
}
private func ok(_ v: Double, _ u: CPUUnit, _ n: Int = 16) -> CPUBudget? { try? CPUBudget.make(v, u, logicalCPUs: n).get() }

@Suite struct CPUBudgetTests {
    @Test func theThreeUnitsAgree() {
        let b = ok(1.5, .cores)!
        #expect(b.converted(to: .percent, logicalCPUs: 16).value == 150)
        #expect(b.converted(to: .share, logicalCPUs: 16).value == 9.375)
        #expect(CPUBudget.fromCores(2.4, .percent, 16) == 240)
        #expect(abs(CPUBudget.fromCores(2.4, .share, 16) - 15) < 1e-9)
        for u in CPUUnit.allCases { #expect(abs(b.converted(to: u, logicalCPUs: 16).cores(logicalCPUs: 16) - 1.5) < 1e-12) }
    }
    @Test func aShareFollowsTheProcessorsAndCoresDoNot() {
        #expect(ok(25, .share)!.cores(logicalCPUs: 8) == 2)
        #expect(ok(2, .cores)!.cores(logicalCPUs: 8) == 2)
        #expect(ok(12, .cores)!.cores(logicalCPUs: 8) == 8)
    }
    @Test func badValuesAreRefused() {
        for v in [Double.nan, .infinity, -.infinity] { #expect(CPUBudget.make(v, .cores, logicalCPUs: 16) == .failure(.notANumber)) }
        for v in [0, -1, 0.05] { #expect(CPUBudget.make(v, .cores, logicalCPUs: 16) == .failure(.tooSmall(minimumCores: 0.1))) }
        #expect(CPUBudget.make(16.1, .cores, logicalCPUs: 16) == .failure(.tooLarge(logicalCPUs: 16)))
        #expect(CPUBudget.make(1, .cores, logicalCPUs: 0) == .failure(.notANumber))
        #expect(ok(16, .cores) != nil && ok(100, .share) != nil && ok(10, .percent) != nil)
        let sneaky = try! JSONDecoder().decode(CPUBudget.self, from: Data(#"{"value":-3,"unit":"cores"}"#.utf8))
        #expect(!sneaky.isValid(logicalCPUs: 16))
    }
    @Test func typedNumbers() {
        let good: [(String, Double)] = [("1.5", 1.5), ("1,5", 1.5), (" 4,000 MB", 4000), ("4 000", 4000), ("1,234,567", 1_234_567), ("9.375 %", 9.375), ("1,234.5", 1234.5), ("2 cores", 2), ("0.5", 0.5)]
        for (t, v) in good { #expect(NumberEntry.parse(t) == v, "\(t)") }
        for t in ["", " ", "-1", "abc", "1.2.3", "1,23,4", "nan", "inf", "1e3", "12,34,567", ".", "1.5.", "0x10", "4 00"] { #expect(NumberEntry.parse(t) == nil, "\(t)") }
    }
    @Test func memoryThresholds() {
        let gib32: UInt64 = 32 * 1_073_741_824
        #expect(MemoryThreshold.percentOfRAM(10).bytes(installed: gib32) / 1_000_000 == 3435)       // 3,436 MB rounded
        #expect(abs(MemoryThreshold.bytes(4_000_000_000).percent(installed: gib32) - 11.64) < 0.01)
        for p in [Double.nan, 0, -5, 101, .infinity] { #expect(!MemoryThreshold.percentOfRAM(p).isValid(installed: gib32)) }
        #expect(!MemoryThreshold.bytes(1000).isValid(installed: gib32) && !MemoryThreshold.bytes(gib32 + 1).isValid(installed: gib32))
        #expect(MemoryThreshold.bytes(4_000_000_000).isValid(installed: gib32))
    }
}

@Suite struct AppGroupingTests {
    let chrome = "/Applications/Google Chrome.app"
    @Test func helpersInsideTheBundleBelongToTheApp() {
        let app = AppInstance(main: id(10), uid: 501, bundlePath: chrome)
        let r = AppGrouping.assign([rec(10, path: chrome + "/Contents/MacOS/Google Chrome"), rec(11, parent: 10, path: chrome + "/Contents/Frameworks/H.app/Contents/MacOS/H", start: 101),
                                    rec(12, parent: 1, path: chrome + "/Contents/XPCServices/x", start: 101),
                                    rec(13, parent: 10, path: "/usr/bin/ssh", start: 101),                       // started by it, not part of it
                                    rec(14, uid: 502, path: chrome + "/Contents/MacOS/Google Chrome", start: 101), // another person's
                                    rec(15, path: chrome + " Beta.app/Contents/MacOS/x", start: 101),              // only looks alike
                                    rec(16, path: chrome + "/Contents/old", start: 50)], to: [app])               // older than the app
        #expect(r.members[id(10)]!.map(\.id.pid).sorted() == [10, 11, 12]); #expect(r.unresolved.isEmpty)
    }
    @Test func twoCopiesAreToldApartByTheirParents() {
        let a = AppInstance(main: id(10), uid: 501, bundlePath: chrome), b = AppInstance(main: id(20, 110), uid: 501, bundlePath: chrome)
        let r = AppGrouping.assign([rec(10, path: chrome + "/m"), rec(20, path: chrome + "/m", start: 110), rec(11, parent: 10, path: chrome + "/h", start: 120), rec(12, parent: 11, path: chrome + "/h", start: 121),
                                    rec(21, parent: 20, path: chrome + "/h", start: 122), rec(30, parent: 1, path: chrome + "/xpc", start: 123)], to: [a, b])
        #expect(r.members[a.main]!.map(\.id.pid).sorted() == [10, 11, 12]); #expect(r.members[b.main]!.map(\.id.pid).sorted() == [20, 21])
        #expect(r.unresolved[a.main] == 1 && r.unresolved[b.main] == 1)
    }
    @Test func anAppInsideAnAppIsItsOwn() {
        let outer = AppInstance(main: id(10), uid: 501, bundlePath: "/A/X.app"), inner = AppInstance(main: id(20), uid: 501, bundlePath: "/A/X.app/Contents/Apps/S.app")
        let r = AppGrouping.assign([rec(10, path: "/A/X.app/Contents/MacOS/X"), rec(20, path: "/A/X.app/Contents/Apps/S.app/Contents/MacOS/S"), rec(21, path: "/A/X.app/Contents/Apps/S.app/h", start: 101)], to: [outer, inner])
        #expect(r.members[outer.main]!.count == 1 && r.members[inner.main]!.count == 2)
    }
    @Test func bundlePaths() {
        #expect(AppGrouping.bundlePath(ofMainExecutable: "/Applications/A.app/Contents/MacOS/A") == "/Applications/A.app")
        #expect(AppGrouping.bundlePath(ofMainExecutable: "/A.app/Contents/Frameworks/H.app/Contents/MacOS/H") == "/A.app/Contents/Frameworks/H.app")
        for p in ["/usr/bin/top", "", "/A.app/Contents/MacOS/", "/A.app/Contents/MacOS/x/y", "/tmp/Contents/MacOS/x"] { #expect(AppGrouping.bundlePath(ofMainExecutable: p) == nil) }
    }
}

@Suite struct UseMeterTests {
    let s: UInt64 = 1_000_000_000
    @Test func addsUpAllMembersOnce() {
        var m = UseMeter()
        let first = m.add([id(1): [rec(1, path: "", cpu: 0, mem: 10), rec(2, path: "", cpu: 5 * s, mem: 20)]], at: 10 * s)
        #expect(first[id(1)]!.cores == nil && first[id(1)]!.footprint == 30)
        let u = m.add([id(1): [rec(1, path: "", cpu: s, mem: 10, gpu: 50_000_000), rec(2, path: "", cpu: 5 * s + s * 14 / 10, mem: 20)]], at: 11 * s)[id(1)]!
        #expect(abs(u.cores! - 2.4) < 1e-9 && u.members == 2 && !u.partial && u.gpuMsPerSec == 50)
    }
    @Test func neverInventsARate() {
        var m = UseMeter()
        _ = m.add([id(1): [rec(1, path: "", cpu: 9 * s)]], at: 10 * s)
        #expect(m.add([id(1): [rec(1, path: "", cpu: 1 * s)]], at: 11 * s)[id(1)]!.cores == nil)                    // counter went back
        #expect(m.add([id(1): [rec(1, path: "", start: 200, cpu: 5 * s)]], at: 12 * s)[id(1)]!.cores == nil)        // PID used again
        #expect(m.add([id(1): [rec(1, path: "", start: 200, cpu: 6 * s)]], at: 12 * s)[id(1)]!.cores == nil)        // no time passed
        #expect(m.add([id(1): [rec(1, path: "", start: 200, cpu: 7 * s)]], at: 60 * s)[id(1)]!.cores == nil)        // slept
        #expect(m.add([id(1): [rec(1, path: "", start: 200, cpu: 8 * s)]], at: 5 * s)[id(1)]!.cores == nil)         // clock went back
    }
    @Test func saysWhenItIsPartial() {
        var m = UseMeter()
        _ = m.add([id(1): [rec(1, path: "", cpu: 0), rec(2, path: "", cpu: nil, mem: nil)]], at: s)
        let u = m.add([id(1): [rec(1, path: "", cpu: s), rec(2, path: "", cpu: nil, mem: nil), rec(3, path: "", cpu: s)]], at: 2 * s)[id(1)]!
        #expect(u.cores == 1 && u.partial && u.members == 3 && u.measured == 1 && u.gpuMsPerSec == nil)
    }
}

/// A pretend Mac: each process wants some cores and gets them for the planned part of the time.
private struct Sim {
    var want: [String: [Int32: Double]], caps: [String: Double], fixed: Set<Int32> = [], mac: Double?, outside = 0.0
    var planner = AppBudgetPlanner(), fraction: [Int32: Double] = [:], plans: [GroupPlan] = [], noise = 0.0, late = 0.0
    var seed: UInt64 = 7
    mutating func random() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) * 2 - 1 }
    /// Runs and returns the mean use per group over the last `measure` seconds.
    mutating func run(_ seconds: Double, measure: Double) -> [String: Double] {
        var sum: [String: Double] = [:]; let steps = Int(seconds * 2), from = steps - Int(measure * 2)
        for i in 0..<steps {
            var groups: [BudgetGroup] = []
            for (k, ps) in want.sorted(by: { $0.key < $1.key }) {
                let members = ps.sorted { $0.key < $1.key }.map { pid, w -> BudgetMember in
                    let f = fraction[pid] ?? 1, got = w * (f < 1 ? min(f + late, 1) : 1) * (1 + noise * random())
                    return BudgetMember(id: id(pid), use: max(got, 0), controllable: !fixed.contains(pid))
                }
                if i >= from { sum[k, default: 0] += members.reduce(0) { $0 + $1.use } }
                groups.append(BudgetGroup(key: k, cap: caps[k], members: members))
            }
            plans = planner.plan(groups, macBudget: mac, outside: outside, dt: 0.5)
            fraction = [:]; for p in plans { for c in p.controlled { fraction[c.pid] = p.fraction } }
        }
        return sum.mapValues { $0 / Double(steps - from) }
    }
    func plan(_ k: String) -> GroupPlan { plans.first { $0.key == k }! }
}
private func near(_ a: Double?, _ b: Double, _ tol: Double? = nil) -> Bool { abs((a ?? -9) - b) <= tol ?? max(0.1, b * 0.1) }

@Suite struct PlannerTests {
    @Test func oneAppIsHeldAndNobodyElseIsTouched() {
        var s = Sim(want: ["chrome": [1: 1, 2: 0.9, 3: 0.5], "other": [9: 6]], caps: ["chrome": 1.5], mac: nil)
        let u = s.run(30, measure: 20)
        #expect(near(u["chrome"], 1.5) && u["other"] == 6); #expect(s.plan("other").controlled.isEmpty && s.plan("other").target == nil)
    }
    @Test func twoBudgetsAreIndependentAndCanBeRemovedInEitherOrder() {
        for first in ["chrome", "export"] {
            let second = first == "chrome" ? "export" : "chrome", caps = ["chrome": 1.5, "export": 0.5]
            var s = Sim(want: ["chrome": [1: 2, 2: 2], "export": [5: 1, 6: 1, 7: 1]], caps: caps, mac: nil)
            var u = s.run(30, measure: 20); #expect(near(u["chrome"], 1.5) && near(u["export"], 0.5))
            s.caps[first] = nil; u = s.run(20, measure: 10)
            #expect(near(u[first], first == "chrome" ? 4 : 3, 0.01) && near(u[second], caps[second]!)); #expect(s.plan(first).controlled.isEmpty)
            s.caps = [:]; _ = s.run(5, measure: 2); #expect(s.fraction.isEmpty)
        }
    }
    @Test func manySmallHelpersTogether() {
        var s = Sim(want: ["a": Dictionary(uniqueKeysWithValues: (1...30).map { (Int32($0), 0.09) })], caps: ["a": 1], mac: nil)
        #expect(near(s.run(30, measure: 20)["a"], 1))
    }
    @Test func theNumberOfHelpersNeverMultipliesTheBudget() {
        var s = Sim(want: ["a": [1: 1]], caps: ["a": 0.5], mac: nil); #expect(near(s.run(20, measure: 10)["a"], 0.5))
        for p in Int32(2)...8 { s.want["a"]![p] = 1 }
        #expect(near(s.run(20, measure: 15)["a"], 0.5)); s.want["a"] = [3: 1]; #expect(near(s.run(20, measure: 10)["a"], 0.5))
    }
    @Test func aSleepingWindowIsNotPaused() {
        var s = Sim(want: ["a": [1: 0.01, 2: 3]], caps: ["a": 1], mac: nil); _ = s.run(20, measure: 5)
        #expect(s.plan("a").controlled.map(\.pid) == [2])
    }
    @Test func anIdleAppIsLeftAloneAndSavesNothingUp() {
        var s = Sim(want: ["a": [1: 0.2]], caps: ["a": 1], mac: nil); #expect(near(s.run(60, measure: 20)["a"], 0.2, 0.001)); #expect(s.fraction.isEmpty)
        s.want["a"] = [1: 4]; #expect(near(s.run(12, measure: 10)["a"], 1, 0.2))
    }
    @Test func theTableFromTheBrief() {
        let want: [String: [Int32: Double]] = ["chrome": [1: 1.5, 2: 1], "export": [5: 2], "rest": [8: 3]]
        var off = Sim(want: want, caps: ["chrome": 1.5, "export": 0.5], mac: nil); var u = off.run(30, measure: 20)
        #expect(near(u["chrome"], 1.5) && near(u["export"], 0.5) && u["rest"] == 3)
        var half = Sim(want: want, caps: ["chrome": 1.5, "export": 0.5], mac: 8, outside: 3); u = half.run(30, measure: 20)
        #expect(near(u["chrome"], 1.5) && near(u["export"], 0.5) && near(u["rest"], 3)); #expect(!half.plan("chrome").limitedByMac)
        var tight = Sim(want: want, caps: ["chrome": 1.5, "export": 0.5], mac: 5.5, outside: 3); u = tight.run(40, measure: 20)
        #expect(near(u["chrome"], 0.75) && near(u["export"], 0.25) && near(u["rest"], 1.5)); #expect(tight.plan("chrome").limitedByMac && tight.plan("chrome").target! < 1.5)
        var removed = Sim(want: want, caps: ["export": 0.5], mac: nil); u = removed.run(30, measure: 20); #expect(u["chrome"] == 2.5 && near(u["export"], 0.5))
    }
    @Test func protectedPartsCountButAreNeverPaused() {
        var s = Sim(want: ["a": [1: 0.5, 2: 3]], caps: ["a": 1], fixed: [1], mac: nil); #expect(near(s.run(30, measure: 20)["a"], 1)); #expect(s.plan("a").controlled.map(\.pid) == [2])
        var t = Sim(want: ["a": [1: 2, 2: 1]], caps: ["a": 1], fixed: [1], mac: nil); _ = t.run(10, measure: 2); #expect(t.plan("a").outOfReach && t.plan("a").fraction >= AppBudgetPlanner.leastFraction)
    }
    @Test func noisyAndLatePausesStillAverageOut() {
        for cap in [0.5, 1, 1.5] { var s = Sim(want: ["a": [1: 1, 2: 1, 3: 1, 4: 1]], caps: ["a": cap], mac: nil, noise: 0.25, late: 0.02); let u = s.run(40, measure: 30); #expect(near(u["a"], cap), "\(cap) gave \(u["a"]!)") }
    }
    @Test func thereIsAlwaysSomeProgress() {
        var s = Sim(want: ["a": Dictionary(uniqueKeysWithValues: (1...16).map { (Int32($0), 1.0) })], caps: ["a": 0.1], mac: 0); _ = s.run(20, measure: 5)
        #expect(s.plan("a").fraction >= AppBudgetPlanner.leastFraction)
    }
    @Test func badInputPlansNothing() {
        var p = AppBudgetPlanner(); #expect(p.plan([BudgetGroup(key: "a", cap: 1, members: [])], macBudget: nil, outside: 0, dt: 0).isEmpty)
        let r = p.plan([BudgetGroup(key: "a", cap: 1, members: [BudgetMember(id: id(1), use: .nan, controllable: true)])], macBudget: nil, outside: .nan, dt: 0.5)
        #expect(r.count == 1 && r[0].controlled.isEmpty && r[0].fraction == 1)
    }
}

@Suite struct BusySetTests {
    /// Eight threads, four efficiency cores, a budget above four cores: once confined, the job fits and
    /// needs no pause. It must stay confined all the same instead of jumping back and forth.
    @Test func confinementDoesNotFlipOnAndOff() {
        var b = BusySet(), changes = 0, was = false
        for _ in 0..<120 { b.update([id(1): was ? 4 : 8], fraction: 1); let now = b.ids.contains(id(1)); if now != was { changes += 1 }; was = now }
        #expect(changes == 1 && was)
    }
    @Test func aLightLoadIsConfinedToo() { var b = BusySet(); b.update([id(1): 0.3, id(2): 0.05], fraction: 1); #expect(b.ids == [id(1)]) }
    @Test func itLeavesAfterThreeQuietSecondsOrWhenItIsGone() {
        var b = BusySet(); b.update([id(1): 1, id(2): 1], fraction: 1); for _ in 0..<5 { b.update([id(1): 0.01, id(2): 1], fraction: 1) }; #expect(b.ids.count == 2)
        b.update([id(1): 0.01, id(2): 1], fraction: 1); #expect(b.ids == [id(2)]); b.update([:], fraction: 1); #expect(b.ids.isEmpty)
    }
    @Test func aJobHeldFarDownIsStillBusy() { var b = BusySet(); b.update([id(1): 1], fraction: 1); for _ in 0..<40 { b.update([id(1): 0.04], fraction: 0.05) }; #expect(b.ids == [id(1)]) }
}

@Suite struct MemoryAlertTests {
    @Test func aHigherNumberIsANewQuestion() {
        var s = MemoryAlertState(); _ = feed(&s, 1.2, 0...20); #expect(s.isWarning); let high = MemoryAlertRule(threshold: .bytes(2_000_000_000))
        s.thresholdChanged(to: high, installed: ram, current: 1_200_000_000); #expect(!s.isWarning)
        var due: [Int] = []; for t in 100...130 where s.add(MemoryReading(bytes: 2_500_000_000, partial: false), rule: high, installed: ram, now: Double(t)) { due.append(t) }; #expect(due.count == 1)
        s.thresholdChanged(to: rule, installed: ram, current: 2_500_000_000); #expect(s.isWarning)                    // still above: the same episode
    }
    let rule = MemoryAlertRule(threshold: .bytes(1_000_000_000)), ram: UInt64 = 32_000_000_000
    func feed(_ s: inout MemoryAlertState, _ gb: Double?, _ range: ClosedRange<Int>, partial: Bool = false) -> [Int] {
        range.filter { s.add(gb.map { MemoryReading(bytes: UInt64($0 * 1e9), partial: partial) }, rule: rule, installed: ram, now: Double($0)) }
    }
    @Test func warnsOncePerEpisode() {
        var s = MemoryAlertState(); #expect(feed(&s, 0.5, 0...20) == []); #expect(feed(&s, 1.2, 21...200) == [31])
        #expect(feed(&s, 0.95, 201...230) == [] && s.isWarning)                    // below, but not below 90 %
        #expect(feed(&s, 0.5, 231...240) == [] && s.isWarning); #expect(feed(&s, 1.2, 241...260) == [])        // too short to count as over
        #expect(feed(&s, 0.5, 261...280) == [] && !s.isWarning); #expect(feed(&s, 1.2, 281...300) == [291])
    }
    @Test func aShortPeakIsNotAWarning() { var s = MemoryAlertState(); #expect(feed(&s, 1.2, 0...8) + feed(&s, 0.5, 9...9) + feed(&s, 1.2, 10...18) == []) }
    @Test func missingDataNeverMeansFine() {
        var s = MemoryAlertState(); _ = feed(&s, 1.2, 0...20); #expect(s.isWarning)
        #expect(feed(&s, nil, 21...60) == [] && s.isWarning); #expect(feed(&s, 0.1, 61...100, partial: true) == [] && s.isWarning)
    }
    @Test func sleepStartsTheCountAgain() {
        var s = MemoryAlertState(); _ = feed(&s, 1.2, 0...8); #expect(feed(&s, 1.2, 500...508) == []); #expect(feed(&s, 1.2, 509...512) == [510])
        #expect(feed(&s, 1.2, 9000...9100) == [])                                   // same episode after another sleep
    }
    @Test func snoozeAndCooldown() {
        var s = MemoryAlertState(); s.snooze(until: 100); #expect(feed(&s, 1.2, 0...120) == [100])
        var t = MemoryAlertState(); _ = feed(&t, 1.2, 0...10); _ = feed(&t, 0.1, 11...30); #expect(feed(&t, 1.2, 31...90) == [70])
    }
}
