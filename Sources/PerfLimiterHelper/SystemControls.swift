// SystemControls.swift — the individual levers the helper can pull. Each one is real
// (it changes hardware or scheduler state) and each has an exact undo.
import Foundation
import IOKit
import Darwin
import PerfLimiterShared

// MARK: - GPU power cap (AGX firmware power target)

enum GPUCap {
    /// "No limit" value understood by the AGX driver.
    static let uncapped: Int64 = -1000

    /// Writes { SetMaxGPUAbsolutePower: true, AbsoluteTarget: mW } to AGXAccelerator.
    /// Returns the value the driver reports afterwards.
    @discardableResult
    static func set(milliwatts: Int64) -> Int64? {
        let s = AGX.service()
        guard s != 0 else { return nil }
        defer { IOObjectRelease(s) }
        let d: [String: Any] = ["SetMaxGPUAbsolutePower": true, "AbsoluteTarget": milliwatts]
        let kr = IORegistryEntrySetCFProperties(s, d as CFDictionary)
        if kr != KERN_SUCCESS { Log.write("GPU cap write \(milliwatts) mW failed: 0x\(String(kr, radix: 16))") }
        return AGX.intProperty("MaxGPUAbsolutePower")
    }
    static func remove() { set(milliwatts: uncapped) }
    static var current: Int64? { AGX.intProperty("MaxGPUAbsolutePower") }
}

// MARK: - Low Power Mode (pmset powermode)

enum PowerMode {
    /// powermode per power source: 0 = automatic, 1 = low power, 2 = high power.
    struct Values: Codable, Equatable { var ac: Int?; var battery: Int? }

    private static var cache: (at: Date, v: Values)?
    private static let cacheLock = NSLock()
    /// For status displays only: at most one pmset launch every 5 s. Control decisions use read().
    static func readCached() -> Values {
        cacheLock.lock(); defer { cacheLock.unlock() }
        if let c = cache, Date().timeIntervalSince(c.at) < 5 { return c.v }
        let v = read(); cache = (Date(), v); return v
    }
    /// Called after a change, so the next status shows the new mode at once.
    static func forgetCache() { cacheLock.lock(); cache = nil; cacheLock.unlock() }
    static func read() -> Values {
        let out = run("/usr/bin/pmset", ["-g", "custom"])
        var v = Values(), section = ""
        for line in out.split(separator: "\n") {
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.hasSuffix("Power:") { section = l; continue }
            let parts = l.split(separator: " ", omittingEmptySubsequences: true)
            if parts.count == 2, parts[0] == "powermode" || parts[0] == "lowpowermode", let n = Int(parts[1]) {
                if section.hasPrefix("AC") { v.ac = n } else if section.hasPrefix("Battery") { v.battery = n }
            }
        }
        return v
    }
    static let isSupported: Bool = { let v = read(); return v.ac != nil || v.battery != nil }()

    static func set(_ v: Values) {
        if let ac = v.ac { _ = run("/usr/bin/pmset", ["-c", "powermode", String(ac)]) }
        if let b = v.battery { _ = run("/usr/bin/pmset", ["-b", "powermode", String(b)]) }
    }
    static func setLow() {
        let cur = read()
        set(Values(ac: cur.ac == nil ? nil : 1, battery: cur.battery == nil ? nil : 1))
    }
    static var isLow: Bool { let v = read(); return v.ac == 1 || v.battery == 1 }
}

// MARK: - Per-process controls (pause/resume, efficiency-core confinement)

struct ProcInfo {
    var pid: pid_t
    var uid: uid_t
    var name: String
    var startSec: UInt64
    var startUsec: UInt64
    var cpuNanos: UInt64
}

enum Procs {
    static let timebase: (UInt64, UInt64) = {
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
        return (UInt64(tb.numer), UInt64(tb.denom))
    }()

    static func allPIDs() -> [pid_t] {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return [] }
        var buf = [pid_t](repeating: 0, count: Int(n) + 64)
        let got = buf.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        return Array(buf.prefix(Int(max(got, 0)))).filter { $0 > 0 }
    }

    static func info(_ pid: pid_t) -> ProcInfo? {
        var bsd = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, Int32(MemoryLayout<proc_bsdinfo>.size)) == Int32(MemoryLayout<proc_bsdinfo>.size) else { return nil }
        var ti = proc_taskinfo()
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &ti, Int32(MemoryLayout<proc_taskinfo>.size)) == Int32(MemoryLayout<proc_taskinfo>.size) else { return nil }
        let name = withUnsafeBytes(of: bsd.pbi_name) { raw -> String in
            let s = String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            return s.isEmpty ? withUnsafeBytes(of: bsd.pbi_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } : s
        }
        // pti_total_* are Mach absolute-time units on Apple Silicon.
        let ticks = ti.pti_total_user &+ ti.pti_total_system
        let ns = ticks &* timebase.0 / max(timebase.1, 1)
        return ProcInfo(pid: pid, uid: bsd.pbi_uid, name: name, startSec: bsd.pbi_start_tvsec,
                        startUsec: bsd.pbi_start_tvusec, cpuNanos: ns)
    }

    /// Same process as recorded (guards against PID reuse).
    static func matches(_ pid: pid_t, startSec: UInt64, startUsec: UInt64) -> Bool {
        var bsd = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return false }
        return bsd.pbi_start_tvsec == startSec && bsd.pbi_start_tvusec == startUsec
    }

    static func path(_ pid: pid_t) -> String {
        var buf = [CChar](repeating: 0, count: 4096)
        let n = proc_pidpath(pid, &buf, UInt32(buf.count))
        return n > 0 ? String(cString: buf) : ""
    }

    /// macOS's own binaries (system daemons and agents, even those running as the user) are
    /// never paused: only apps and tools installed outside the system folders are eligible.
    static func isSystemBinary(_ pid: pid_t) -> Bool {
        let p = path(pid)
        if p.isEmpty { return true }
        for prefix in ["/System/", "/usr/", "/sbin/", "/bin/", "/Library/Apple/", "/Library/PrivilegedHelperTools/",
                       "/private/var/db/", "/Library/Developer/CommandLineTools/"] where p.hasPrefix(prefix) {
            return !p.hasPrefix("/usr/local/")
        }
        return false
    }

    static func isDarwinBackground(_ pid: pid_t) -> Bool {
        errno = 0
        let r = getpriority(PRIO_DARWIN_PROCESS, id_t(pid))
        return errno == 0 && r != 0
    }
    @discardableResult
    static func setDarwinBackground(_ pid: pid_t, _ on: Bool) -> Bool {
        setpriority(PRIO_DARWIN_PROCESS, id_t(pid), on ? PRIO_DARWIN_BG : 0) == 0
    }
}

// MARK: - helpers

@discardableResult
func run(_ path: String, _ args: [String]) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    do { try p.run() } catch { return "" }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

enum Log {
    private static let q = DispatchQueue(label: "log")
    static func write(_ s: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) [\(getpid())] \(s)\n"
        q.async {
            let path = PL.logPath
            if let a = try? FileManager.default.attributesOfItem(atPath: path), let size = a[.size] as? Int, size > 1_000_000 {
                try? FileManager.default.removeItem(atPath: path + ".1")
                try? FileManager.default.moveItem(atPath: path, toPath: path + ".1")
            }
            if let h = FileHandle(forWritingAtPath: path) {
                h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
            } else {
                FileManager.default.createFile(atPath: path, contents: Data(line.utf8), attributes: [.posixPermissions: 0o644])
            }
            FileHandle.standardError.write(Data(line.utf8))
        }
    }
}
