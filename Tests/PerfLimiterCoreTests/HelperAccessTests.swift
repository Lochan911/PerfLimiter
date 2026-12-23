import Testing
@testable import PerfLimiterCore

@Suite struct HelperAccessTests {
    private func now(_ installed: Bool, _ answering: Bool, _ unreadable: Int = 0, _ current: Bool = true) -> HelperAccess { .now(installed: installed, answering: answering, unreadable: unreadable, current: current) }

    @Test func everyStateHasItsOwnName() {
        #expect(now(false, false) == .notInstalled); #expect(now(true, false) == .silent); #expect(now(true, true) == .ready)
        #expect(now(true, true, 0, false) == .updateAvailable)
    }
    @Test func aHelperNobodyUnderstandsIsNotAnUpdate() {
        #expect(now(true, true, 2, false) == .unreadable); #expect(now(true, false, 5, true) == .unreadable)
        #expect(now(true, true, 1, true) == .ready)                 // one lost answer is no reason
        #expect(now(false, true, 9, false) == .notInstalled)        // removed: nothing else counts
    }
    @Test func controlsWaitForAWorkingHelper() {
        #expect(HelperAccess.allCases.filter(\.controls) == [.updateAvailable, .ready]); #expect(HelperAccess.allCases.filter(\.canWait) == [.updateAvailable])
    }
    @Test func everySwitchedOffStateSaysWhy() { for s in HelperAccess.allCases where s != .ready { #expect(!s.title.isEmpty && s.reason.count > 30) } }
}
