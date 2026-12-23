import Testing
import Foundation
@testable import PerfLimiterCore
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

    @Test("Apple's charge limit is only promised where macOS has it, and never below 80 %")
    func chargeLimit() {
        for (a, b, yes) in [(15, 7, false), (26, 0, false), (26, 3, false), (26, 4, true), (26, 5, true), (27, 0, true)] {
            #expect(AppleChargeLimit.offered(major: a, minor: b) == yes); #expect(AppleChargeLimit.text(major: a, minor: b).contains("needs macOS") != yes)
        }
    }
    @Test("After sleep only the fixed fan speed ends; everything else stays asked for")
    func fansAfterSleep() {
        var c = LimitConfig(); c.enabled = true; c.cpuLevel = 40; c.overclock = nil; c.gpuMemoryMB = 30000; c.fanRPM = 3000
        let first = c.endFixedFansAfterSleep(held: true); #expect(first); #expect(!c.wantsFixedFans && c.enabled && c.cpuLevel == 40 && c.gpuMemoryMB == 30000 && c.wantsManaging)
        let second = c.endFixedFansAfterSleep(held: false); #expect(!second)                 // a second wake has nothing to say
        var alone = LimitConfig(); alone.fanRPMs = [2000, 4000]
        let ended = alone.endFixedFansAfterSleep(held: false); #expect(ended); #expect(!alone.wantsManaging)       // nothing left: the session ends
        var gone = LimitConfig(); let told = gone.endFixedFansAfterSleep(held: true); #expect(told)              // held, but no longer asked for
    }

    @Test("Low Power Mode set only for the other power source is not called on")
    func energyText() {
        let other = EnergyModeText.before(highPower: true, lowNow: false, lowAnywhere: true, onAC: true)
        #expect(!other.contains("on now") && other.contains("set for the battery"))
        #expect(EnergyModeText.before(highPower: false, lowNow: false, lowAnywhere: true, onAC: false).contains("set for the power adapter"))
        #expect(EnergyModeText.before(highPower: true, lowNow: true, lowAnywhere: true, onAC: true).contains("on now"))
        #expect(EnergyModeText.before(highPower: true, lowNow: false, lowAnywhere: false, onAC: true) == "macOS changes to High Power Mode.")
        #expect(EnergyModeText.before(highPower: false, lowNow: false, lowAnywhere: false, onAC: true).contains("stays as it is"))
    }
    @Test("Dimming and Extra brightness never run together; without dimming nothing is blocked")
    func dimming() {
        #expect(BoostRule.dimmingReason(limitsOn: true, ceilingOn: true, optimizeOn: false, optimizeDims: false) != nil)
        #expect(BoostRule.dimmingReason(limitsOn: true, ceilingOn: false, optimizeOn: true, optimizeDims: true) != nil)
        #expect(BoostRule.dimmingReason(limitsOn: true, ceilingOn: true, optimizeOn: true, optimizeDims: false) == nil)
        #expect(BoostRule.dimmingReason(limitsOn: false, ceilingOn: true, optimizeOn: false, optimizeDims: false) == nil)
        #expect(BoostRule.headroomText(display: "X", potential: 1, now: 1).contains("no extra")); #expect(BoostRule.headroomText(display: "X", potential: .nan, now: 1).contains("no extra"))
        #expect(BoostRule.headroomText(display: "X", potential: 16, now: 2).contains("up to 16.0 times"))
    }
}
