// Hardware.swift — chip detection and extra sensors that work on every Apple Silicon Mac (M1…M5).
//
// Everything here is read without root and degrades to "not available" instead of failing:
//  • ChipInfo:   chip name, P/E core counts, GPU cores, GPU driver class, which controls exist.
//  • SMC:        whole-chip power (PHPC), whole-system power (PSTR), fan speeds (F<n>Ac).
//  • Memory:     used / total, swap, macOS memory-pressure level.
//  • Battery:    charge, charging, on AC (IOPowerSources).
//  • TopProcesses: the current user's busiest processes by CPU.
import Foundation
import IOKit
import IOKit.ps
import Darwin

// MARK: - Chip

public struct ChipInfo: Codable, Sendable, Equatable {
    public var name = "Apple Silicon"         // e.g. "Apple M4 Max"
    public var generation = 0                 // 1…5, 0 = unknown
    public var modelID = ""                   // e.g. "Mac16,6"
    public var performanceCores = 0
    public var efficiencyCores = 0
    /// What this chip calls its core kinds: P and E on most, S and P on an M5 Pro or Max.
    public var fastCoreLetter = "P"
    public var slowCoreLetter = "E"
    public var gpuCores = 0
    public var gpuDriver = ""                 // e.g. "AGXAcceleratorG16X"
    public var memoryGB = 0.0
    public var hasGPUPowerCap = false
    public var hasNeuralEngine = false
    public var hasSMCPower = false
    public var fanCount = 0
    public var isAppleSilicon = true

    public var totalCores: Int { performanceCores + efficiencyCores }

    /// A starting value for "GPU 100 %" before the user calibrates: about 1.7 W per GPU core
    /// (measured 68 W on a 40-core M4 Max), never below 8 W.
    public var estimatedGPUPeakWatts: Double {
        guard gpuCores > 0 else { return 70 }
        return max(8, (Double(gpuCores) * 1.7).rounded())
    }

    public static let current: ChipInfo = detect()

    static func detect() -> ChipInfo {
        var c = ChipInfo()
        c.name = sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
        c.modelID = sysctlString("hw.model") ?? ""
        c.isAppleSilicon = (sysctlInt("hw.optional.arm64") ?? 0) == 1
        if let r = c.name.range(of: #"M(\d)"#, options: .regularExpression) {
            c.generation = Int(c.name[r].dropFirst()) ?? 0
        }
        // perflevel0 = performance cores, perflevel1 = efficiency cores (single-level chips: all in 0).
        c.performanceCores = sysctlInt("hw.perflevel0.physicalcpu") ?? ProcessInfo.processInfo.processorCount
        // perflevel2 exists only on chips with three kinds of core.
        c.efficiencyCores = (sysctlInt("hw.perflevel1.physicalcpu") ?? 0) + (sysctlInt("hw.perflevel2.physicalcpu") ?? 0)
        c.fastCoreLetter = sysctlString("hw.perflevel0.name")?.first.map { String($0) } ?? "P"
        c.slowCoreLetter = sysctlString("hw.perflevel1.name")?.first.map { String($0) } ?? "E"
        c.memoryGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        let agx = AGX.service()
        if agx != 0 {
            c.gpuDriver = IOObjectCopyClass(agx)?.takeRetainedValue() as String? ?? ""
            if let n = IORegistryEntryCreateCFProperty(agx, "gpu-core-count" as CFString, nil, 0)?.takeRetainedValue() as? NSNumber {
                c.gpuCores = n.intValue
            }
            IOObjectRelease(agx)
        }
        c.hasGPUPowerCap = AGX.isCapSupported
        let ane = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("H11ANEIn"))
        c.hasNeuralEngine = ane != 0
        if ane != 0 { IOObjectRelease(ane) }
        let smc = SMC.shared
        c.hasSMCPower = smc.float("PSTR") != nil
        c.fanCount = smc.fanCount
        return c
    }
}

func sysctlString(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var buf = [CChar](repeating: 0, count: size)
    guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
    return String(cString: buf)
}

func sysctlInt(_ name: String) -> Int? {
    var v: Int64 = 0
    var size = MemoryLayout<Int64>.size
    guard sysctlbyname(name, &v, &size, nil, 0) == 0 else { return nil }
    return size == 4 ? Int(Int32(truncatingIfNeeded: v)) : Int(v)
}

// MARK: - SMC

/// Minimal AppleSMC reader (read-only). Keys and types differ between Mac models, so every
/// read can return nil and callers fall back.
public final class SMC: @unchecked Sendable {
    public static let shared = SMC()

    private struct Vers { var a: UInt8 = 0, b: UInt8 = 0, c: UInt8 = 0, d: UInt8 = 0, e: UInt16 = 0 }
    private struct PLimit { var a: UInt16 = 0, b: UInt16 = 0, c: UInt32 = 0, d: UInt32 = 0, e: UInt32 = 0 }
    private struct KeyInfo { var size: UInt32 = 0, type: UInt32 = 0, attr: UInt8 = 0, p1: UInt8 = 0, p2: UInt8 = 0, p3: UInt8 = 0 }
    private struct Param {
        var key: UInt32 = 0; var vers = Vers(); var limit = PLimit(); var info = KeyInfo()
        var result: UInt8 = 0, status: UInt8 = 0, cmd: UInt8 = 0; var data32: UInt32 = 0
        var bytes: (UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0)
    }

    private var conn: io_connect_t = 0
    private let lock = NSLock()
    private var infoCache: [UInt32: KeyInfo] = [:]

    private init() {
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard svc != 0 else { return }
        defer { IOObjectRelease(svc) }
        if IOServiceOpen(svc, mach_task_self_, 0, &conn) != KERN_SUCCESS { conn = 0 }
    }

    private static func code(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
    private static func text(_ v: UInt32) -> String {
        String(bytes: [24, 16, 8, 0].map { UInt8((v >> $0) & 0xff) }, encoding: .ascii) ?? ""
    }

    private func call(_ p: inout Param) -> Bool {
        guard conn != 0, MemoryLayout<Param>.stride == 80 else { return false }
        var out = Param()
        var size = MemoryLayout<Param>.stride
        let r = IOConnectCallStructMethod(conn, 2, &p, size, &out, &size)
        p = out
        return r == KERN_SUCCESS && out.result == 0
    }

    /// Raw bytes and 4-char type of a key.
    public func read(_ key: String) -> (type: String, bytes: [UInt8])? {
        lock.lock(); defer { lock.unlock() }
        let k = Self.code(key)
        var info = infoCache[k]
        if info == nil {
            var p = Param(); p.key = k; p.cmd = 9
            guard call(&p) else { return nil }
            info = p.info; infoCache[k] = p.info
        }
        guard let info, info.size > 0, info.size <= 32 else { return nil }
        var p = Param(); p.key = k; p.info = info; p.cmd = 5
        guard call(&p) else { return nil }
        let bytes = withUnsafeBytes(of: p.bytes) { Array($0.prefix(Int(info.size))) }
        return (Self.text(info.type), bytes)
    }

    /// Writes raw bytes to a key. Needs root. Returns the SMC result code (0 = accepted), or nil
    /// when the call itself was refused (for example: not running as root).
    public func write(_ key: String, _ bytes: [UInt8]) -> UInt8? {
        lock.lock(); defer { lock.unlock() }
        let k = Self.code(key)
        var info = infoCache[k]
        if info == nil {
            var p = Param(); p.key = k; p.cmd = 9
            guard call(&p) else { return nil }
            info = p.info; infoCache[k] = p.info
        }
        guard let info, Int(info.size) == bytes.count, bytes.count <= 32, conn != 0 else { return nil }
        var p = Param(); p.key = k; p.info = info; p.cmd = 6
        withUnsafeMutableBytes(of: &p.bytes) { $0.copyBytes(from: bytes) }
        var out = Param()
        var size = MemoryLayout<Param>.stride
        let r = IOConnectCallStructMethod(conn, 2, &p, size, &out, &size)
        return r == KERN_SUCCESS ? out.result : nil
    }
    public func writeFloat(_ key: String, _ v: Float) -> UInt8? { write(key, withUnsafeBytes(of: v) { Array($0) }) }

    /// Numeric value for the common SMC types ("flt ", "ui8 ", "ui16", "ui32", "fpe2", "sp78").
    public func float(_ key: String) -> Double? {
        guard let (t, b) = read(key) else { return nil }
        switch t {
        case "flt " where b.count == 4: return Double(b.withUnsafeBytes { $0.loadUnaligned(as: Float.self) })
        case "ui8 " where b.count >= 1: return Double(b[0])
        case "ui16" where b.count >= 2: return Double(UInt16(b[0]) << 8 | UInt16(b[1]))
        case "ui32" where b.count >= 4: return Double(b.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        case "fpe2" where b.count >= 2: return Double(UInt16(b[0]) << 8 | UInt16(b[1])) / 4
        case "sp78" where b.count >= 2: return Double(Int16(bitPattern: UInt16(b[0]) << 8 | UInt16(b[1]))) / 256
        default: return nil
        }
    }

    /// Like writeNumber, but returns what the SMC answered, for diagnostics.
    public func writeNumberCode(_ key: String, _ v: Double) -> String {
        guard let (t, _) = read(key) else { return "no such key" }
        let bytes: [UInt8]
        switch t {
        case "flt ": bytes = withUnsafeBytes(of: Float(v)) { Array($0) }
        case "ui8 ": bytes = [UInt8(max(0, min(255, v)))]
        case "ui16": let u = UInt16(max(0, min(65535, v))); bytes = [UInt8(u >> 8), UInt8(u & 0xff)]
        default: return "unknown type \(t)"
        }
        guard let r = write(key, bytes) else { return "call refused" }
        return r == 0 ? "ok" : String(format: "0x%02x", r)
    }

    /// Writes a number in the key's own type. Needs root.
    public func writeNumber(_ key: String, _ v: Double) -> Bool {
        guard let (t, _) = read(key) else { return false }
        let bytes: [UInt8]
        switch t {
        case "flt ": bytes = withUnsafeBytes(of: Float(v)) { Array($0) }
        case "ui8 ": bytes = [UInt8(max(0, min(255, v)))]
        case "ui16": let u = UInt16(max(0, min(65535, v))); bytes = [UInt8(u >> 8), UInt8(u & 0xff)]
        default: return false
        }
        return write(key, bytes) == 0
    }

    /// Every key the controller has whose name passes `wanted`. Slow (thousands of keys): ask once.
    public func keys(_ wanted: (String) -> Bool) -> [String] {
        let n = Int(float("#KEY") ?? 0)
        guard n > 0, n < 20_000 else { return [] }
        lock.lock(); defer { lock.unlock() }
        return (0..<n).compactMap { i in
            var p = Param(); p.cmd = 8; p.data32 = UInt32(i)
            guard call(&p) else { return nil }
            let k = Self.text(p.key)
            return wanted(k) ? k : nil
        }
    }

    public var fanCount: Int { Int(float("FNum") ?? 0) }

    public func fanRPMs() -> [Double] {
        (0..<fanCount).compactMap { float("F\($0)Ac") }.map { max(0, $0) }
    }
}

// MARK: - Memory

public struct MemoryStats: Sendable {
    public var usedGB = 0.0, totalGB = 0.0, swapUsedGB = 0.0
    public var pressure = 1          // 1 normal, 2 warning, 4 critical

    public static func read() -> MemoryStats {
        var m = MemoryStats()
        m.totalGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let r = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        if r == KERN_SUCCESS {
            let page = Double(vm_kernel_page_size)
            // Same definition as Activity Monitor's "Memory Used": app + wired + compressed.
            let app = Double(vm.internal_page_count) - Double(vm.purgeable_count)
            m.usedGB = (app + Double(vm.wire_count) + Double(vm.compressor_page_count)) * page / 1_073_741_824
        }
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 { m.swapUsedGB = Double(swap.xsu_used) / 1_073_741_824 }
        m.pressure = sysctlInt("kern.memorystatus_vm_pressure_level") ?? 1
        return m
    }
}

// MARK: - Battery

public struct BatteryStats: Sendable {
    public var present = false, percent = 0.0, charging = false, onAC = true

    public static func read() -> BatteryStats {
        var b = BatteryStats()
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return b }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            b.present = true
            let cur = (d[kIOPSCurrentCapacityKey] as? Double) ?? 0, mx = (d[kIOPSMaxCapacityKey] as? Double) ?? 100
            b.percent = mx > 0 ? cur / mx : 0
            b.charging = (d[kIOPSIsChargingKey] as? Bool) ?? false
            b.onAC = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
        }
        return b
    }
}

// MARK: - Top processes

public struct ProcessUsage: Codable, Sendable, Hashable, Identifiable {
    public var pid: Int32
    public var name: String
    public var cpu: Double          // cores (1.0 = one full core)
    public var id: Int32 { pid }
}

/// Busiest processes by CPU. Without root this sees the current user's processes, which is
/// where the apps PerfLimiter can throttle live anyway.
public final class TopProcesses {
    private var last: [Int32: UInt64] = [:]
    private var lastTime = DispatchTime.now().uptimeNanoseconds
    private static let timebase: Double = {
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
        return Double(tb.numer) / Double(tb.denom)
    }()

    public init() {}

    public func sample(limit: Int = 5) -> [ProcessUsage] {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(n) + 32)
        let got = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        let now = DispatchTime.now().uptimeNanoseconds
        let dt = Double(now - lastTime)
        var cur: [Int32: UInt64] = [:]
        var out: [ProcessUsage] = []
        for pid in pids.prefix(Int(max(got, 0))) where pid > 0 {
            var ti = proc_taskinfo()
            let sz = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &ti, Int32(MemoryLayout<proc_taskinfo>.size))
            guard sz == Int32(MemoryLayout<proc_taskinfo>.size) else { continue }
            let t = ti.pti_total_user + ti.pti_total_system
            cur[pid] = t
            guard let p = last[pid], t >= p, dt > 0 else { continue }
            let cores = Double(t - p) * Self.timebase / dt
            if cores > 0.005 {
                var buf = [CChar](repeating: 0, count: 256)
                proc_name(pid, &buf, UInt32(buf.count))
                out.append(ProcessUsage(pid: pid, name: String(cString: buf), cpu: cores))
            }
        }
        last = cur; lastTime = now
        return Array(out.sorted { $0.cpu > $1.cpu }.prefix(limit))
    }
}
