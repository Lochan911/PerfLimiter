import Testing
import Foundation
@testable import PerfLimiterShared

@Suite("Overclock and Extra brightness rules")
struct BoostTests {
    @Test("The brightness boost never exceeds what macOS offers, nor 1.6")
    func factor() {
        #expect(BoostRule.factor(headroom: 5) == 1.6)
        #expect(BoostRule.factor(headroom: 1.3) == 1.3)
        #expect(BoostRule.factor(headroom: 0.4) == 1)
        #expect(BoostRule.factor(headroom: .nan) == 1)
        #expect(BoostRule.factor(headroom: .infinity) == 1)
    }

    @Test("Extra brightness ends on heat or a low battery, not on the adapter")
    func stops() {
        #expect(BoostRule.stopReason(thermal: .nominal, onAC: true, batteryPercent: 5) == nil)
        #expect(BoostRule.stopReason(thermal: .fair, onAC: false, batteryPercent: 21) == nil)
        #expect(BoostRule.stopReason(thermal: .fair, onAC: false, batteryPercent: 20) != nil)
        #expect(BoostRule.stopReason(thermal: .serious, onAC: true, batteryPercent: 100) != nil)
        #expect(BoostRule.stopReason(thermal: .critical, onAC: true, batteryPercent: nil) != nil)
    }

    @Test("The earlier brightness comes back only if nobody changed it since")
    func brightnessBack() {
        #expect(BoostRule.restoresBrightness(original: 60, now: 100))
        #expect(BoostRule.restoresBrightness(original: 60, now: 98.9))
        #expect(!BoostRule.restoresBrightness(original: 60, now: 80))
        #expect(!BoostRule.restoresBrightness(original: 100, now: 100))
    }

    @Test("GPU memory: enough stays for macOS, and Macs with little memory get no offer")
    func gpuMemory() {
        #expect(GPUMemory.offerMB(totalMB: 49152, budgetMB: 38338) == 40960)
        #expect(GPUMemory.offerMB(totalMB: 131072, budgetMB: 98304) == 131072 - 131072 * 15 / 100)
        #expect(GPUMemory.offerMB(totalMB: 8192, budgetMB: 5461) == nil)
        #expect(GPUMemory.offerMB(totalMB: 16384, budgetMB: 10922) == nil)
        #expect(GPUMemory.offerMB(totalMB: 49152, budgetMB: 0) == nil)
    }

    @Test("A held request never survives a full release, and Overclock alone needs a session")
    func clearing() {
        var c = LimitConfig()
        c.enabled = false; c.overclock = true; c.gpuMemoryMB = 40960; c.fanRPMs = [5777, 5777]
        #expect(c.wantsManaging && c.wantsOverclock)
        c.clearHeldRequests()
        #expect(!c.wantsManaging && c.overclock == nil && c.gpuMemoryMB == nil && !c.wantsFixedFans)
    }
}
