import Testing
import Foundation
@testable import PerfLimiterCore

private func id(_ pid: Int32, _ start: UInt64 = 100) -> ProcessIdentity { ProcessIdentity(pid: pid, startSec: start, startUsec: 0) }

private final class FakeMac: ProcessActuator, HoldLedger {
    var alive: [Int32: ProcessIdentity] = [:], stopped: Set<Int32> = [], background: Set<Int32> = [], log: [String] = []
    var disk: [HoldEntry]? = [], canWrite = true, stubborn: Set<Int32> = [], refuses: Set<Int32> = [], beforePause: (() -> Void)?
    init(_ ids: ProcessIdentity...) { for i in ids { alive[i.pid] = i } }
    func look(_ i: ProcessIdentity) -> ProcessLook { alive[i.pid] == i ? (stopped.contains(i.pid) ? .stopped : .running) : .gone }
    func pause(_ p: Int32) -> Bool { beforePause?(); log.append("stop \(p)"); #expect(disk?.contains { $0.id.pid == p } == true, "paused before it was written down"); stopped.insert(p); return true }
    func resume(_ p: Int32) -> Bool { log.append("cont \(p)"); if refuses.contains(p) { return false }; if !stubborn.contains(p) { stopped.remove(p) }; return true }
    func setBackground(_ p: Int32, _ on: Bool) -> Bool { if on { #expect(disk?.contains { $0.id.pid == p && $0.background } == true); background.insert(p) } else { background.remove(p) }; return true }
    func isBackground(_ p: Int32) -> Bool { background.contains(p) }
    func write(_ e: [HoldEntry]) -> Bool { guard canWrite else { return false }; disk = e; return true }
    func read() -> [HoldEntry]? { disk }
}
private func keeper(_ m: FakeMac, guarded: @escaping () -> Bool = { true }) -> HoldKeeper { HoldKeeper(actuator: m, ledger: m, guarded: guarded) }

@Suite struct HoldKeeperTests {
    @Test func pausesOnlyWhatWasAdmitted() {
        let m = FakeMac(id(1), id(2)), k = keeper(m)
        #expect(!k.pause(id(1)) && m.log.isEmpty)
        k.admit([id(1)]); #expect(k.pause(id(1)) && !k.pause(id(2)) && m.stopped == [1])
        k.resumeAll(); #expect(m.stopped.isEmpty && !m.log.contains("cont 2"))
    }
    @Test func noRecordNoPause() {
        let m = FakeMac(id(1), id(2)), k = keeper(m); k.admit([id(1)]); k.pause(id(1)); m.canWrite = false
        #expect(k.admit([id(1), id(2)]).isEmpty && k.failure != nil); #expect(m.stopped.isEmpty)                 // the old pause ended too
        #expect(!k.pause(id(1)) && !k.pause(id(2))); m.canWrite = true
        #expect(k.admit([id(2)]) == [id(2)] && k.failure == nil && k.pause(id(2)))
    }
    @Test func noWatchdogNoPause() {
        var alive = true; let m = FakeMac(id(1)), k = keeper(m) { alive }; k.admit([id(1)]); k.pause(id(1)); alive = false
        #expect(k.admit([id(1)]).isEmpty && m.stopped.isEmpty && !k.pause(id(1)))
    }
    @Test func somebodyElsesStopIsLeftAlone() {
        let m = FakeMac(id(1), id(2)), k = keeper(m); m.stopped = [1]                                             // stopped before
        #expect(k.admit([id(1), id(2)]) == [id(2)] && k.foreignNow == [id(1)]); k.resumeAll(); k.releaseAll(); #expect(m.stopped == [1])
        let n = FakeMac(id(1)), j = keeper(n); j.admit([id(1)]); n.stopped = [1]                                  // stopped meanwhile
        #expect(!j.pause(id(1))); j.releaseAll(); #expect(n.stopped == [1] && !n.log.contains("cont 1"))
        n.stopped = []; #expect(j.admit([id(1)]) == [id(1)])                                                      // and later let go
    }
    @Test func aNumberUsedAgainIsNotTouched() {
        let m = FakeMac(id(1)), k = keeper(m); k.admit([id(1)]); k.pause(id(1)); m.alive[1] = id(1, 999); let n = m.log.count
        k.resumeAll(); #expect(!k.pause(id(1))); k.releaseAll(); #expect(m.log.count == n)
    }
    @Test func aLatePauseAfterReleaseDoesNothing() {
        let m = FakeMac(id(1)), k = keeper(m); k.admit([id(1)]); k.pause(id(1)); #expect(k.releaseAll().isEmpty)
        #expect(!k.pause(id(1)) && m.stopped.isEmpty && m.disk == [])
    }
    @Test func leavingTheListLetsGo() {
        let m = FakeMac(id(1), id(2)), k = keeper(m); k.admit([id(1), id(2)]); k.pause(id(1)); k.pause(id(2)); k.admit([id(2)])
        #expect(m.stopped == [2]); #expect(m.disk!.map(\.id) == [id(2)])
    }
    @Test func sleepLetsEverythingRun() {
        let m = FakeMac(id(1)), k = keeper(m); k.admit([id(1)]); k.pause(id(1)); k.suspend(true); #expect(m.stopped.isEmpty && !k.pause(id(1))); k.suspend(false); #expect(k.pause(id(1)))
    }
    @Test func backgroundPriorityIsGivenBack() {
        let m = FakeMac(id(1), id(2)), k = keeper(m); m.background = [2]
        k.admit([id(1), id(2)], background: [id(1), id(2)]); #expect(m.background == [1, 2]); k.admit([id(1), id(2)]); #expect(m.background == [2])
        k.admit([id(1)], background: [id(1)]); k.releaseAll(); #expect(m.background == [2])                       // it had that before us
    }
    @Test func backgroundPriorityComesBackAfterTheWatchdogTookIt() {
        let m = FakeMac(id(1)), k = keeper(m); k.admit([id(1)], background: [id(1)]); _ = HoldKeeper.recover(actuator: m, ledger: m, clear: false); #expect(m.background.isEmpty)
        k.admit([id(1)], background: [id(1)]); #expect(m.background == [1]); k.releaseAll(); #expect(m.background.isEmpty)
    }
    @Test func releaseNeverWakesWhatSomebodyElseStopped() {
        let m = FakeMac(id(1), id(2)), k = keeper(m); k.admit([id(1), id(2)]); k.pause(id(1)); m.stopped.insert(2)     // no pause of ours was tried on 2
        #expect(k.releaseAll().isEmpty && m.stopped == [2] && !m.log.contains("cont 2"))
    }
    @Test func aRefusedResumeIsTriedAgain() {
        let m = FakeMac(id(1)), k = keeper(m); k.admit([id(1)]); k.pause(id(1)); m.refuses = [1]; k.resumeAll(); #expect(m.stopped == [1])
        m.refuses = []; k.resumeAll(); #expect(m.stopped.isEmpty)
    }
    @Test func crashAtEveryPoint() {
        for at in ["written", "paused", "resumed"] {
            let m = FakeMac(id(1), id(2)), k = keeper(m); k.admit([id(1), id(2)], background: [id(2)]); if at != "written" { k.pause(id(1)) }; if at == "resumed" { k.resumeAll() }
            let r = HoldKeeper.recover(actuator: m, ledger: m)                                                    // the helper is gone; only the record is left
            #expect(m.stopped.isEmpty && m.background.isEmpty && r.stuck == 0 && r.resumed == (at == "paused" ? 1 : 0) && m.disk == [], "\(at)")
        }
    }
    @Test func recoveryNeverPretends() {
        let m = FakeMac(id(1)), k = keeper(m); k.admit([id(1)]); k.pause(id(1)); m.stubborn = [1]
        #expect(HoldKeeper.recover(actuator: m, ledger: m) == (0, 1, true) && m.disk!.count == 1)                 // stays on the list
        #expect(k.releaseAll() == [id(1)] && m.disk!.count == 1); m.stubborn = []; #expect(HoldKeeper.recover(actuator: m, ledger: m).resumed == 1 && m.disk == [])
        m.disk = nil; #expect(!HoldKeeper.recover(actuator: m, ledger: m).readable && m.disk == nil)
    }
    @Test func recoveryDuringAStallKeepsTheRecord() {
        let m = FakeMac(id(1)), k = keeper(m); k.admit([id(1)]); k.pause(id(1)); _ = HoldKeeper.recover(actuator: m, ledger: m, clear: false); #expect(m.stopped.isEmpty && m.disk!.count == 1)
    }
}

@Suite struct AppRuleBookTests {
    let me = RuleOwner(connection: 1, uid: 501), other = RuleOwner(connection: 2, uid: 501)
    func rule(_ pid: Int32, _ cores: Double = 1, seconds: Double? = nil) -> AppRule { AppRule(target: AppTarget(main: id(pid), bundleID: "a.b"), budget: try! CPUBudget.make(cores, .cores, logicalCPUs: 16).get(), seconds: seconds) }
    func opened() -> (AppRuleBook, UInt64) { var b = AppRuleBook(firstSession: 5); let s = try! b.begin(me, consoleUID: 501, now: 0).get(); return (b, s) }
    func send(_ b: inout AppRuleBook, _ s: UInt64, _ rev: UInt64, _ r: [AppRule], from: RuleOwner? = nil, console: UInt32? = 501, now: Double = 1) -> AppRuleBook.Refusal? {
        if case .failure(let e) = b.submit(AppRulesRequest(session: s, revision: rev, rules: r), from: from ?? me, consoleUID: console, logicalCPUs: 16, now: now) { return e }; return nil
    }
    @Test func onlyThePersonAtTheScreen() {
        var b = AppRuleBook(); #expect(b.begin(me, consoleUID: 502, now: 0) == .failure(.notConsoleUser)); #expect(b.begin(me, consoleUID: nil, now: 0) == .failure(.notConsoleUser))
        #expect(b.begin(RuleOwner(connection: 3, uid: 0), consoleUID: 501, now: 0) == .failure(.notConsoleUser))
        var (c, s) = opened(); #expect(send(&c, s, 1, [rule(10)]) == nil); #expect(send(&c, s, 2, [rule(10)], console: 502) == .notConsoleUser)
        #expect(c.tick(consoleUID: 502, now: 2) != nil && c.live.isEmpty)
    }
    @Test func oldAndForeignRequestsAreIgnored() {
        var (b, s) = opened(); #expect(send(&b, s, 2, [rule(10)]) == nil); #expect(send(&b, s, 1, []) == .old); #expect(send(&b, s, 2, []) == .old); #expect(b.live.count == 1)
        #expect(send(&b, s, 3, [], from: other) == .stale); #expect(b.begin(other, consoleUID: 501, now: 1) == .failure(.otherOwner)); #expect(send(&b, s + 1, 3, []) == .stale)
        b.endAll(); #expect(send(&b, s, 9, [rule(10)]) == .stale && b.live.isEmpty)
        let n = try! b.begin(me, consoleUID: 501, now: 3).get(); #expect(n != s); #expect(send(&b, s, 9, [rule(10)]) == .stale)
    }
    @Test func beginningAgainStartsEmptyAndCountsFromOne() {
        var (b, s) = opened(); #expect(send(&b, s, 7, [rule(10)]) == nil)                                            // then an answer is lost
        let n = try! b.begin(me, consoleUID: 501, now: 2).get(); #expect(n != s && b.live.isEmpty); #expect(send(&b, n, 1, [rule(11)], now: 3) == nil && b.live.count == 1)
        #expect(send(&b, s, 8, []) == .stale && b.live.count == 1)
    }
    @Test func sixteenIsTheLimitAndTheOldListStays() {
        var (b, s) = opened(); let all = (0..<16).map { rule(Int32(10 + $0)) }; #expect(send(&b, s, 1, all) == nil); #expect(send(&b, s, 2, all + [rule(90)]) == .tooMany)
        #expect(b.live.count == 16 && b.revision == 1); #expect(send(&b, s, 3, Array(all.dropLast())) == nil && b.live.count == 15)
    }
    @Test func aBudgetCanAlwaysEnd() {
        var (b, s) = opened(); let x = rule(10), y = rule(11); _ = send(&b, s, 1, [x, y]); let many = (0..<257).map { "App \($0)" }; #expect(AppRuleBook.sendable(many) == nil && AppRuleBook.sendable(["A"]) == ["A"])
        func bare(_ rev: UInt64, _ r: [AppRule], _ no: [String]?) -> Bool { if case .success = b.submit(AppRulesRequest(session: s, revision: rev, rules: r, excluded: no), from: me, consoleUID: 501, logicalCPUs: 16, now: 2) { return true }; return false }
        #expect(!bare(2, [y], many) && b.live.count == 2); #expect(!bare(2, [y, rule(12)], nil) && b.live.count == 2)      // no new budget without the list
        #expect(bare(2, [y], nil) && b.live.map(\.rule) == [y]); #expect(bare(3, [], nil) && b.live.isEmpty)
    }
    @Test func aLateCheckInNeverShortensTheLease() {
        var (b, s) = opened(); _ = send(&b, s, 1, [rule(10)], now: 20); b.heartbeat(me, now: 5); #expect(b.tick(consoleUID: 501, now: 34) == nil && b.live.count == 1)
    }
    @Test func badListsAreRefusedWhole() {
        var (b, s) = opened(); _ = send(&b, s, 1, [rule(10)])
        #expect(send(&b, s, 2, (0..<17).map { rule(Int32(10 + $0)) }) == .tooMany)
        var bad = rule(11); bad.target.bundleID = ""; var one = rule(1); one.target.main.pid = 1; let twice = rule(12)
        for l in [[bad], [one], [twice, twice], [rule(12), rule(12)], [rule(13, seconds: .nan)], [rule(13, seconds: -4)], [rule(13, seconds: 1e9)]] { #expect(send(&b, s, 2, l) != nil) }
        #expect(b.live.count == 1 && b.revision == 1)
    }
    @Test func aTimeLimitCountsFromTheFirstRequest() {
        var (b, s) = opened(); let r = rule(10, seconds: 900), p = rule(11); #expect(send(&b, s, 1, [r, p], now: 0) == nil); #expect(send(&b, s, 2, [r, p], now: 600) == nil)
        b.heartbeat(me, now: 899); #expect(b.tick(consoleUID: 501, now: 899) == nil && b.live.count == 2); #expect(b.tick(consoleUID: 501, now: 900) == nil && b.live.map(\.rule.id) == [p.id] && b.ended[0].state == .expired)
        #expect(send(&b, s, 3, [r, p], now: 901) == nil && b.live.map(\.rule.id) == [p.id])                       // it does not start again by itself
        #expect(send(&b, s, 4, [p, rule(10, seconds: 900)], now: 902) == nil && b.live.count == 2)
    }
    @Test func nobodyCheckingInEndsEverything() {
        var (b, s) = opened(); _ = send(&b, s, 1, [rule(10)], now: 1); b.heartbeat(me, now: 10); #expect(b.tick(consoleUID: 501, now: 24) == nil)
        b.heartbeat(other, now: 24); #expect(b.tick(consoleUID: 501, now: 26) != nil && b.live.isEmpty && b.session == 0)
    }
    @Test func onlyTheOwnersConnectionCounts() { var (b, s) = opened(); _ = send(&b, s, 1, [rule(10)]); #expect(!b.connectionEnded(other) && b.live.count == 1); #expect(b.connectionEnded(me) && b.live.isEmpty) }
    @Test func removingOneKeepsTheOther() { var (b, s) = opened(); let a = rule(10), c = rule(11); _ = send(&b, s, 1, [a, c]); _ = send(&b, s, 2, [c]); #expect(b.live.map(\.rule) == [c]); b.end(c.id, .appQuit, "x"); #expect(b.live.isEmpty && b.ended[0].state == .appQuit) }
}
