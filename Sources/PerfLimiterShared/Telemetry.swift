// Telemetry.swift — live CPU / GPU / ANE usage, power and temperature without root.
//
// Sources (all readable by an ordinary user):
//  • CPU usage:      host_processor_info tick counters, per core.
//  • CPU/GPU/ANE W:  IOReport "Energy Model" channels (the same counters powermetrics reads).
//  • CPU/GPU MHz:    IOReport "CPU Stats"/"GPU Stats" performance-state residency.
//  • GPU usage:      AGXAccelerator PerformanceStatistics "Device Utilization %".
//  • GPU power cap:  AGXAccelerator MaxGPUAbsolutePower / FilteredGPUPower (mW).
//  • ANE usage:      Apple exposes no utilisation counter; we report ANE power and an
//                    activity estimate = power / ANE peak power.
//  • Temperatures:   IOHIDEventSystem PMU "tdie" (SoC die) sensors.
//  • Chip / system W: SMC "PHPC" / "PSTR"; fans, memory, battery: see Hardware.swift.
//  • CPU W:          IOReport "CPU Energy" where macOS still reports it; on chips/OS versions
//                    where it reads 0 it is estimated as chip power − GPU − ANE − idle floor.
import Foundation
import IOKit
import Darwin

public struct TelemetrySample: Codable, Sendable, Equatable {
    public var date = Date()
    public var cpuUsage: Double = 0            // 0...1 of all cores
    public var perCoreUsage: [Double] = []     // 0...1
    public var onlineCores: Int = 0
    public var totalCores: Int = 0
    public var cpuPowerW: Double = 0
    public var gpuPowerW: Double = 0
    public var anePowerW: Double = 0
    public var dramPowerW: Double = 0
    public var gpuUsage: Double = 0            // 0...1
    public var aneActivity: Double = 0         // 0...1 (estimate from power)
    public var pClusterMHz: Double = 0
    public var eClusterMHz: Double = 0
    public var gpuMHz: Double = 0
    public var socTempC: Double = 0            // average die temperature
    public var socTempMaxC: Double = 0
    public var gpuCapW: Double? = nil          // nil = uncapped (set only by the helper, which knows its own cap)
    public var gpuFilteredW: Double = 0
    public var cpuPowerEstimated = false       // true when cpuPowerW is derived from chip power
    public var socPowerW: Double = 0           // SMC PHPC: whole chip, 0 if unavailable
    public var systemPowerW: Double = 0        // SMC PSTR: whole Mac, 0 if unavailable
    public var fanRPM: [Double] = []
    public var memUsedGB: Double = 0
    public var memTotalGB: Double = 0
    public var swapUsedGB: Double = 0
    public var memPressure: Int = 1            // 1 normal, 2 warning, 4 critical
    public var batteryPercent: Double = -1     // 0...1, -1 = no battery
    public var batteryCharging = false
    public var onAC = true
    public init() {}
    public var packagePowerW: Double { cpuPowerW + gpuPowerW + anePowerW }
}

// MARK: - IOReport (libIOReport.dylib, private but stable since macOS 11)

private enum IOR {
    static let h = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW)
    static func sym<T>(_ n: String, _ t: T.Type) -> T? {
        guard let h, let p = dlsym(h, n) else { return nil }
        return unsafeBitCast(p, to: t)
    }
    typealias CopyCh = @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFMutableDictionary>?
    typealias Merge = @convention(c) (CFMutableDictionary, CFDictionary, CFTypeRef?) -> Void
    typealias CreateSub = @convention(c) (UnsafeRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, UInt64, CFTypeRef?) -> Unmanaged<AnyObject>?
    typealias CreateSamples = @convention(c) (AnyObject, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    typealias Delta = @convention(c) (CFDictionary, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    typealias GetStr = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    typealias GetInt = @convention(c) (CFDictionary, Int32) -> Int64
    typealias GetCount = @convention(c) (CFDictionary) -> Int32
    typealias GetStateName = @convention(c) (CFDictionary, Int32) -> Unmanaged<CFString>?
    typealias GetResidency = @convention(c) (CFDictionary, Int32) -> Int64

    static let copy = sym("IOReportCopyChannelsInGroup", CopyCh.self)
    static let merge = sym("IOReportMergeChannels", Merge.self)
    static let createSub = sym("IOReportCreateSubscription", CreateSub.self)
    static let createSamples = sym("IOReportCreateSamples", CreateSamples.self)
    static let delta = sym("IOReportCreateSamplesDelta", Delta.self)
    static let group = sym("IOReportChannelGetGroup", GetStr.self)
    static let subgroup = sym("IOReportChannelGetSubGroup", GetStr.self)
    static let name = sym("IOReportChannelGetChannelName", GetStr.self)
    static let unit = sym("IOReportChannelGetUnitLabel", GetStr.self)
    static let intValue = sym("IOReportSimpleGetIntegerValue", GetInt.self)
    static let stateCount = sym("IOReportStateGetCount", GetCount.self)
    static let stateName = sym("IOReportStateGetNameForIndex", GetStateName.self)
    static let residency = sym("IOReportStateGetResidency", GetResidency.self)
}

private final class IOReportSampler {
    private var sub: AnyObject?
    private var channels: CFMutableDictionary?
    private var last: CFDictionary?
    private var lastTime = Date()
    /// Frequency tables (MHz) for P cluster, E cluster, GPU, read from the device tree.
    private let pFreqs: [Double], eFreqs: [Double], gFreqs: [Double]

    init() {
        (eFreqs, pFreqs, gFreqs) = IOReportSampler.loadFrequencyTables()
        guard let copy = IOR.copy, let merge = IOR.merge, let createSub = IOR.createSub,
              let energy = copy("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue() else { return }
        Self.keepOnlyUsed(energy)
        for (g, s) in [("CPU Stats", "CPU Core Performance States"), ("GPU Stats", "GPU Performance States")] {
            if let c = copy(g as CFString, s as CFString, 0, 0, 0)?.takeRetainedValue() { merge(energy, c, nil) }
        }
        var subbed: Unmanaged<CFMutableDictionary>?
        sub = createSub(nil, energy, &subbed, 0, nil)?.takeRetainedValue()
        channels = subbed?.takeRetainedValue()
    }

    /// The energy counters `fill` reads.
    private static let usedEnergy: Set<String> = ["CPU Energy", "GPU Energy", "ANE", "DRAM"]
    /// The group holds hundreds of counters (328 on an M4 Max) and every one is copied and
    /// compared on each reading. Subscribe only to the ones that are used.
    private static func keepOnlyUsed(_ energy: CFMutableDictionary) {
        let d = energy as NSMutableDictionary
        guard let all = d["IOReportChannels"] as? [NSDictionary] else { return }
        let used = all.filter { usedEnergy.contains((IOR.name?($0 as CFDictionary)?.takeUnretainedValue() as String?) ?? "") }
        if !used.isEmpty { d["IOReportChannels"] = NSMutableArray(array: used) }
    }

    /// Fills power and frequency fields in `s` using the delta since the last call.
    func fill(_ s: inout TelemetrySample) {
        guard let sub, let channels, let create = IOR.createSamples, let delta = IOR.delta,
              let now = create(sub, channels, nil)?.takeRetainedValue() else { return }
        let t = Date()
        defer { last = now; lastTime = t }
        guard let prev = last, let d = delta(prev, now, nil)?.takeRetainedValue() as NSDictionary?,
              let list = d["IOReportChannels"] as? [NSDictionary] else { return }
        let dt = max(t.timeIntervalSince(lastTime), 0.05)
        var cpuJ = 0.0, gpuJ = 0.0, aneJ = 0.0, dramJ = 0.0
        var pRes = [Double](repeating: 0, count: pFreqs.count), eRes = [Double](repeating: 0, count: eFreqs.count)
        var gRes = [Double](repeating: 0, count: gFreqs.count)
        for c in list {
            let cf = c as CFDictionary
            let group = IOR.group?(cf)?.takeUnretainedValue() as String? ?? ""
            let name = IOR.name?(cf)?.takeUnretainedValue() as String? ?? ""
            if group == "Energy Model" {
                let unit = IOR.unit?(cf)?.takeUnretainedValue() as String? ?? "mJ"
                let v = Double(IOR.intValue?(cf, 0) ?? 0)
                let j: Double = unit == "nJ" ? v / 1e9 : unit == "uJ" ? v / 1e6 : v / 1e3
                switch name {
                case "CPU Energy": cpuJ += j
                case "GPU Energy": gpuJ += j
                case "ANE": aneJ += j
                case "DRAM": dramJ += j
                default: break
                }
            } else if group == "CPU Stats" || group == "GPU Stats" {
                // Residency per performance state; state 0 is idle/off, then DVFS states.
                guard let count = IOR.stateCount?(cf), count > 0 else { continue }
                var res = [Double]()
                for i in 0..<count {
                    let sn = IOR.stateName?(cf, i)?.takeUnretainedValue() as String? ?? ""
                    if sn == "IDLE" || sn == "OFF" || sn == "DOWN" { continue }
                    res.append(Double(IOR.residency?(cf, i) ?? 0))
                }
                if group == "GPU Stats", name == "GPUPH" {
                    for i in 0..<min(res.count, gRes.count) { gRes[i] += res[i] }
                } else if name.hasPrefix("PCPU") {
                    for i in 0..<min(res.count, pRes.count) { pRes[i] += res[i] }
                } else if name.hasPrefix("ECPU") {
                    for i in 0..<min(res.count, eRes.count) { eRes[i] += res[i] }
                }
            }
        }
        s.cpuPowerW = cpuJ / dt
        s.gpuPowerW = gpuJ / dt
        s.anePowerW = aneJ / dt
        s.dramPowerW = dramJ / dt
        s.pClusterMHz = Self.weighted(pRes, pFreqs)
        s.eClusterMHz = Self.weighted(eRes, eFreqs)
        s.gpuMHz = Self.weighted(gRes, gFreqs)
    }

    private static func weighted(_ res: [Double], _ freqs: [Double]) -> Double {
        let total = res.reduce(0, +)
        guard total > 0 else { return 0 }
        var sum = 0.0
        for i in 0..<min(res.count, freqs.count) { sum += res[i] * freqs[i] }
        return sum / total
    }

    /// Reads voltage-states tables from the "pmgr" device-tree node (frequency in Hz, 32-bit LE pairs).
    fileprivate static func loadFrequencyTables() -> ([Double], [Double], [Double]) {
        var e = [Double](), p = [Double](), g = [Double]()
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceNameMatching("pmgr"), &it) == KERN_SUCCESS else { return (e, p, g) }
        defer { IOObjectRelease(it) }
        while case let entry = IOIteratorNext(it), entry != 0 {
            defer { IOObjectRelease(entry) }
            func table(_ key: String) -> [Double] {
                guard let data = IORegistryEntryCreateCFProperty(entry, key as CFString, nil, 0)?.takeRetainedValue() as? Data else { return [] }
                var out = [Double]()
                data.withUnsafeBytes { raw in
                    let n = raw.count / 8
                    for i in 0..<n {
                        let f = raw.loadUnaligned(fromByteOffset: i * 8, as: UInt32.self)
                        if f > 0 { out.append(Double(f) / 1e6) }
                    }
                }
                // Newer chips store kHz in this table; normalise to MHz.
                if let mx = out.max(), mx < 10 { out = out.map { $0 * 1000 } }
                return out
            }
            // Key names differ between generations (M1/M2 lack the "-sram" variants).
            for k in ["voltage-states1-sram", "voltage-states1"] where e.isEmpty { e = table(k) }
            for k in ["voltage-states5-sram", "voltage-states5"] where p.isEmpty { p = table(k) }
            for k in ["voltage-states9", "voltage-states9-sram"] where g.isEmpty { g = table(k) }
        }
        return (e, p, g)
    }
}

/// The highest clocks Apple built into this Mac's chip, from its own frequency tables. No app can
/// go above them: the tables and the voltages belong to signed firmware.
public enum ChipClocks {
    public static let maxMHz: (performance: Double, efficiency: Double, gpu: Double) = {
        let (e, p, g) = IOReportSampler.loadFrequencyTables()
        return (p.max() ?? 0, e.max() ?? 0, g.max() ?? 0)
    }()
}

// MARK: - Temperatures (IOHIDEventSystem)

@_silgen_name("IOHIDEventSystemClientCreate") private func IOHIDEventSystemClientCreate(_ a: CFAllocator?) -> Unmanaged<AnyObject>?
@_silgen_name("IOHIDEventSystemClientSetMatching") private func IOHIDEventSystemClientSetMatching(_ c: AnyObject, _ m: CFDictionary) -> Int32
@_silgen_name("IOHIDEventSystemClientCopyServices") private func IOHIDEventSystemClientCopyServices(_ c: AnyObject) -> Unmanaged<CFArray>?
@_silgen_name("IOHIDServiceClientCopyProperty") private func IOHIDServiceClientCopyProperty(_ s: AnyObject, _ k: CFString) -> Unmanaged<AnyObject>?
@_silgen_name("IOHIDServiceClientCopyEvent") private func IOHIDServiceClientCopyEvent(_ s: AnyObject, _ t: Int64, _ a: Int32, _ b: Int64) -> Unmanaged<AnyObject>?
@_silgen_name("IOHIDEventGetFloatValue") private func IOHIDEventGetFloatValue(_ e: AnyObject, _ f: Int32) -> Double

/// Hottest chip temperature, for safety checks outside the telemetry stream.
public final class TemperatureProbe {
    private let reader = TempReader()
    public init() {}
    /// nil when this Mac has no readable chip temperature sensor or the read failed. A missing
    /// reading must never be taken for a cool chip.
    public func maxCelsius() -> Double? {
        let m = reader.read().max
        return m > 0 ? m : nil
    }
}

private final class TempReader {
    private var services: [AnyObject] = []
    private var client: AnyObject?
    init() {
        guard let c = IOHIDEventSystemClientCreate(kCFAllocatorDefault)?.takeRetainedValue() else { return }
        client = c
        _ = IOHIDEventSystemClientSetMatching(c, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        let all = (IOHIDEventSystemClientCopyServices(c)?.takeRetainedValue() as? [AnyObject]) ?? []
        services = all.filter {
            let n = IOHIDServiceClientCopyProperty($0, "Product" as CFString)?.takeRetainedValue() as? String ?? ""
            return n.contains("tdie")
        }
    }
    func read() -> (avg: Double, max: Double) {
        var vals = [Double]()
        for s in services {
            if let e = IOHIDServiceClientCopyEvent(s, 15, 0, 0)?.takeRetainedValue() {
                let v = IOHIDEventGetFloatValue(e, 15 << 16)
                if v > 0, v < 150 { vals.append(v) }
            }
        }
        guard !vals.isEmpty else { return (0, 0) }
        return (vals.reduce(0, +) / Double(vals.count), vals.max() ?? 0)
    }
}

// MARK: - CPU ticks

private final class CPUTicks {
    private var prev: [(user: UInt32, sys: UInt32, idle: UInt32, nice: UInt32)] = []
    func read() -> [Double] {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return [] }
        defer { vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)) }
        var cur: [(UInt32, UInt32, UInt32, UInt32)] = []
        for i in 0..<Int(count) {
            let b = i * Int(CPU_STATE_MAX)
            cur.append((UInt32(bitPattern: info[b + Int(CPU_STATE_USER)]), UInt32(bitPattern: info[b + Int(CPU_STATE_SYSTEM)]),
                        UInt32(bitPattern: info[b + Int(CPU_STATE_IDLE)]), UInt32(bitPattern: info[b + Int(CPU_STATE_NICE)])))
        }
        defer { prev = cur.map { (user: $0.0, sys: $0.1, idle: $0.2, nice: $0.3) } }
        guard prev.count == cur.count else { return cur.map { _ in 0 } }
        return zip(prev, cur).map { p, c in
            let busy = Double((c.0 &- p.user) &+ (c.1 &- p.sys) &+ (c.3 &- p.nice))
            let idle = Double(c.2 &- p.idle)
            return busy + idle > 0 ? busy / (busy + idle) : 0
        }
    }
}

// MARK: - GPU (AGXAccelerator)

public enum AGX {
    public static func service() -> io_service_t {
        IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"))
    }
    public static func intProperty(_ key: String) -> Int64? {
        let s = service(); guard s != 0 else { return nil }
        defer { IOObjectRelease(s) }
        return (IORegistryEntryCreateCFProperty(s, key as CFString, nil, 0)?.takeRetainedValue() as? NSNumber)?.int64Value
    }
    public static func utilization() -> Double {
        let s = service(); guard s != 0 else { return 0 }
        defer { IOObjectRelease(s) }
        guard let stats = IORegistryEntryCreateCFProperty(s, "PerformanceStatistics" as CFString, nil, 0)?.takeRetainedValue() as? [String: Any],
              let u = stats["Device Utilization %"] as? NSNumber else { return 0 }
        return min(max(u.doubleValue / 100, 0), 1)
    }
    /// Current GPU power cap in milliwatts as accepted by the driver; nil when uncapped (negative value).
    public static var capMilliwatts: Int64? {
        guard let v = intProperty("MaxGPUAbsolutePower"), v >= 0 else { return nil }
        return v
    }
    public static var isCapSupported: Bool { intProperty("MaxGPUAbsolutePower") != nil }
    public static var filteredPowerMilliwatts: Int64 { intProperty("FilteredGPUPower") ?? 0 }
}

// MARK: - Public monitor

public final class TelemetryMonitor {
    private let ior = IOReportSampler()
    private let temps = TempReader()
    private let ticks = CPUTicks()
    /// Peak ANE power used to turn ANE watts into an activity estimate.
    public var anePeakW: Double = 8.0
    /// Non-CPU part of chip power at idle, in W (learned; nil until first idle moment).
    private var idleFloor: Double? = UserDefaults.standard.object(forKey: TelemetryMonitor.floorKey) as? Double
    private static let floorKey = "PerfLimiter.chipIdleFloorW.\(ChipInfo.current.modelID)"
    public init() { _ = ticks.read(); var s = TelemetrySample(); ior.fill(&s) }

    public func sample() -> TelemetrySample {
        var s = TelemetrySample()
        let per = ticks.read()
        s.perCoreUsage = per
        s.totalCores = per.count
        s.onlineCores = Int(sysconf(_SC_NPROCESSORS_ONLN))
        s.cpuUsage = per.isEmpty ? 0 : per.reduce(0, +) / Double(per.count)
        ior.fill(&s)
        s.gpuUsage = AGX.utilization()
        s.aneActivity = min(s.anePowerW / anePeakW, 1)
        let t = temps.read()
        s.socTempC = t.avg; s.socTempMaxC = t.max
        s.gpuFilteredW = Double(AGX.filteredPowerMilliwatts) / 1000
        // MaxGPUAbsolutePower is not reported as the cap: with no cap set, the firmware's own
        // budget moves around (57–137 W seen on an M4 Max), so it would look like a cap.
        let smc = SMC.shared
        s.socPowerW = smc.float("PHPC") ?? 0
        s.systemPowerW = smc.float("PSTR") ?? 0
        if s.cpuPowerW <= 0.001, s.socPowerW > 0 {
            // Chip power minus GPU and ANE still contains a fixed non-CPU part (fabric, memory
            // controller, media blocks). Learn it only while CPU and GPU are idle, keep it across
            // launches, and report "unknown" (0) until it has been seen once.
            let residual = max(0, s.socPowerW - s.gpuPowerW - s.anePowerW)
            if s.cpuUsage < 0.06 && s.gpuUsage < 0.05 {
                let f = idleFloor.map { residual < $0 ? residual : $0 + min(0.002, residual - $0) } ?? residual
                idleFloor = f
                if abs(f - (UserDefaults.standard.object(forKey: Self.floorKey) as? Double ?? -1)) > 0.05 {
                    UserDefaults.standard.set(f, forKey: Self.floorKey)
                }
            }
            // With the GPU busy, chip power also carries GPU power-delivery losses (measured:
            // 50 W "CPU" vs 24 W from powermetrics), so no estimate is shown then.
            if let f = idleFloor, s.gpuUsage < 0.10 {
                // ~0.4 W: an idle CPU is never at 0.
                s.cpuPowerW = max(0, residual - f + 0.4)
            }
            s.cpuPowerEstimated = true
        }
        s.fanRPM = smc.fanRPMs()
        let m = MemoryStats.read()
        s.memUsedGB = m.usedGB; s.memTotalGB = m.totalGB; s.swapUsedGB = m.swapUsedGB; s.memPressure = m.pressure
        let b = BatteryStats.read()
        s.batteryPercent = b.present ? b.percent : -1; s.batteryCharging = b.charging; s.onAC = b.onAC
        return s
    }
}
