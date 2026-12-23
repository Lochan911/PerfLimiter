import Testing
import Foundation
@testable import PerfLimiterCore
@testable import PerfLimiterShared

/// Simulated M-series Macs this project does not own. The names come from the open-source monitors
/// macmon and Stats; passing here means the code follows them, not that such a Mac was tested.
@Suite("Other M-series Macs (simulated)")
struct OtherMacsTests {
    @Test("Ultra: both halves of the chip are counted, a whole-chip total is not counted twice")
    func ultraEnergy() {
        let ultra = ["DIE_0_CPU Energy", "DIE_1_CPU Energy", "GPU Energy", "ANE0_0", "ANE0_1", "DRAM0_0", "DRAM0_1", "ANE DMA", "GPU SRAM0", "PCIe Port 0 Energy"]
        #expect(CounterNames.used(ultra) == ["DIE_0_CPU Energy", "DIE_1_CPU Energy", "GPU Energy", "ANE0_0", "ANE0_1", "DRAM0_0", "DRAM0_1"])
        #expect(CounterNames.used(["CPU Energy"] + ultra).contains("DIE_0_CPU Energy") == false)
        #expect(CounterNames.used(["CPU Energy", "ANE", "DRAM", "GPU Energy", "apciec1 Energy"]) == ["CPU Energy", "ANE", "DRAM", "GPU Energy"])
        #expect(CounterNames.used(["CPU Energy", "ANE0"]) == ["CPU Energy", "ANE0"])
    }

    @Test("Core names of every generation", arguments: [
        ("PCPU030", CounterNames.Tier.fast), ("ECPU000", .efficient), ("DIE_0_PCPU1_CPU0", .fast), ("DIE_1_ECPU0_CPU1", .efficient),
        ("MCPU010", .middle), ("PACC0_MCPU2", .middle), ("PACC0_PCPU1", .fast), ("EACC_ECPU3", .efficient)])
    func tiers(name: String, tier: CounterNames.Tier) { #expect(CounterNames.tier(name) == tier) }

    /// One table entry: clock and voltage, both 32 bits.
    private func table(_ clocks: [UInt32]) -> Data {
        var d = Data(); for c in clocks { withUnsafeBytes(of: c.littleEndian) { d.append(contentsOf: $0) }; d.append(contentsOf: [0, 3, 0, 0]) }; return d
    }
    @Test("Clock tables in Hz (M1 to M3) and kHz (M4 and later)")
    func clockUnits() {
        #expect(ClockTables.decode(table([600_000_000, 3_204_000_000])) == [600, 3204])
        #expect(ClockTables.decode(table([1_260_000, 4_512_000])).last == 4512)
        #expect(ClockTables.decode(table([52_012, 43_338])).isEmpty)          // voltages, not clocks
        #expect(ClockTables.decode(nil).isEmpty)
    }
    @Test("M5 Max: tables are found through the cluster map, without efficiency cores")
    func m5Max() {
        let node: [String: Data] = ["voltage-states9": table([338_000_000, 1_620_000_000]), "voltage-states1": table([52_012]),
                                    "voltage-states23-sram": table([1_000_000, 4_380_000]), "voltage-states5-sram": table([1_300_000, 4_608_000]),
                                    "acc-clusters": Data([23, 1, 0, 0, 0, 0, 0, 0, 5, 2, 0, 0, 0, 0, 0, 0])]
        let t = ClockTables { node[$0] }
        #expect(t.fast.max() == 4608); #expect(t.middle.max() == 4380); #expect(t.efficient.isEmpty); #expect(t.gpu.max() == 1620)
    }
    @Test("M1: tables without the -sram names")
    func m1() {
        let node: [String: Data] = ["voltage-states1": table([600_000_000, 2_064_000_000]), "voltage-states5": table([600_000_000, 3_204_000_000]), "voltage-states9": table([396_000_000, 1_278_000_000])]
        let t = ClockTables { node[$0] }
        #expect(t.fast.max() == 3204); #expect(t.efficient.max() == 2064); #expect(t.middle.isEmpty)
    }

    private func held(_ d: FanDriver) -> Int { d.all.filter { $0.isManual }.count }
    @Test("M5 fan controller: other key names, no unlock, and every fan goes back")
    func m5Fans() throws {
        let bus = FakeFanBus(fans: 2, m5: true), d = FanDriver(bus: bus)
        #expect(d.all.count == 2)
        try d.setManual(0, rpm: 3000); try d.setManual(1, rpm: 4000)
        #expect(held(d) == 2); #expect(d.info(1)?.targetRPM == 4000)
        let unlocks = bus.writes.filter { $0.hasPrefix("Ftst") }.count
        #expect(unlocks == 0)
        try d.setAutomatic(0); try d.setAutomatic(1)
        #expect(held(d) == 0)
    }
    @Test("M5: fans left at a fixed speed by a helper that crashed are given back by a new one")
    func m5AfterCrash() throws {
        let bus = FakeFanBus(fans: 2, m5: true); try FanDriver(bus: bus).setManual(0, rpm: 3000)
        let fresh = FanDriver(bus: bus)
        try fresh.setAutomatic(0)
        #expect(fresh.info(0)?.isManual == false)
        try fresh.setManual(1, rpm: 3000); fresh.requestAutomaticAll()
        #expect(held(fresh) == 0)
    }
    @Test("M5: a controller that refuses is reported, not assumed")
    func m5Refuses() {
        let bus = FakeFanBus(fans: 1, m5: true); bus.refuseManual = true
        var refused = false
        do { try FanDriver(bus: bus).setManual(0, rpm: 3000) } catch { refused = true }
        #expect(refused)
    }
    @Test("Macs without a fan")
    func fanless() { #expect(FanDriver(bus: FakeFanBus(fans: 0)).all.isEmpty) }

    @Test("Energy mode: laptops, desktops, and Macs that name it differently")
    func energyModes() {
        let pro = PowerModes.parse(custom: "Battery Power:\n Sleep On Power Button 1\n powermode            1\nAC Power:\n powermode            0\n")
        #expect(pro.key == "powermode" && pro.battery == 1 && pro.ac == 0)
        let air = PowerModes.parse(custom: "Battery Power:\n lowpowermode         1\nAC Power:\n lowpowermode         0\n")
        #expect(air.key == "lowpowermode" && air.battery == 1 && air.ac == 0)
        let mini = PowerModes.parse(custom: "AC Power:\n womp                 1\n powermode            2\n")
        #expect(mini.ac == 2 && mini.battery == nil)
        #expect(PowerModes.parse(custom: "AC Power:\n womp 1\n").key == nil)
    }

    @Test("GPU memory choices from 8 to 512 GB always leave room for macOS", arguments: [(8, 5461), (16, 10922), (24, 16384), (36, 24576), (48, 38338), (64, 49152), (128, 98304), (512, 393216)])
    func memoryRange(gb: Int, own: Int) throws {
        let r = try #require(GPUMemoryRange(totalMB: gb * 1024, defaultMB: own))
        #expect(r.minMB >= 2048 && r.minMB < r.maxMB)
        #expect(r.leftGB(r.maxMB) >= min(4, r.leftGB(own)))
        #expect(r.recommendedMB <= r.maxMB && r.recommendedMB >= own / 1024 * 1024)
        #expect(r.maxMB % 1024 == 0 && r.clamp(1) == r.minMB && r.clamp(9_999_999) == r.maxMB)
    }
    @Test("GPU memory: impossible figures give no control")
    func noRange() {
        #expect(GPUMemoryRange(totalMB: 0, defaultMB: 0) == nil)
        #expect(GPUMemoryRange(totalMB: 16384, defaultMB: 0) == nil)
        #expect(GPUMemoryRange(totalMB: 16384, defaultMB: 20000) == nil)
    }

    @Test("Model sizes are in the right order of magnitude")
    func models() {
        #expect((4.0...5.0).contains(ModelFit.weightsGB(billions: 8, bits: 4)))         // an 8B Q4_K_M file is about 4.6 GiB
        #expect((37.0...42.0).contains(ModelFit.weightsGB(billions: 70, bits: 4)))      // a 70B one about 40 GiB
        #expect((0.8...1.3).contains(ModelFit.contextGB(billions: 8, tokens: 8192)))
        let big = ModelFit.largestBillions(limitGB: 40, bits: 4, tokens: 8192)
        #expect(ModelFit.needGB(weightsGB: ModelFit.weightsGB(billions: Double(big), bits: 4), billions: Double(big), tokens: 8192) <= 40)
        #expect(ModelFit.largestBillions(limitGB: 1, bits: 4, tokens: 8192) == 0)
    }
    @Test("Conversation memory from the model's own numbers: 1 GiB at 8k tokens, 4 at 32k")
    func exactContext() {
        #expect(ModelFit.contextGB(layers: 32, kvHeads: 8, headWidth: 128, tokens: 8192) == 1)
        #expect(ModelFit.contextGB(layers: 32, kvHeads: 8, headWidth: 128, tokens: 32768) == 4)
        #expect(ModelFit.contextGB(layers: 32, kvHeads: 8, headWidth: 128, tokens: 8192, bytes: 1, chats: 4) == 2)
    }
    @Test("On a 48 GB Mac (36 for the GPU): likely, tight and too big, and a guess is never surer than a measurement")
    func verdicts() {
        func v(_ w: Double, _ c: Double) -> ModelFit.Verdict { ModelFit.verdict(ModelFit.span(weightsGB: w, measured: true, contextGB: c, exactContext: true), limitGB: 36) }
        #expect(v(20, 4) == .likely); #expect(v(31, 4) == .tight); #expect(v(40, 1) == .tooBig)
        let sure = ModelFit.span(weightsGB: 20, measured: true, contextGB: 4, exactContext: true), guess = ModelFit.span(weightsGB: 20, measured: false, contextGB: 4, exactContext: false)
        #expect(guess.lowerBound < sure.lowerBound && guess.upperBound > sure.upperBound)
    }
    @Test("AI programs are recognised, look-alikes are not")
    func programs() {
        #expect(AIPrograms.match("ollama") == "Ollama"); #expect(AIPrograms.match("LM Studio Helper (Renderer)") == "LM Studio")
        #expect(AIPrograms.match("llama-server") == "llama.cpp"); #expect(AIPrograms.match("oMLX") == "oMLX")
        #expect(AIPrograms.match("Jan") == "Jan"); #expect(AIPrograms.match("janitord") == nil); #expect(AIPrograms.match("Safari") == nil)
    }
    @Test("GPU memory alone needs a session and never survives a full release")
    func alone() {
        var c = LimitConfig(); c.enabled = false; c.gpuMemoryMB = 40960
        #expect(c.wantsManaging); c.clearHeldRequests(); #expect(!c.wantsManaging)
    }
}
