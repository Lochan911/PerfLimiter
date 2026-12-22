// ProcessTable.swift: read-only looks at running processes (libproc and the I/O registry).
//
// CPU totals come in Mach ticks on Apple silicon and are converted once, here. Checked against
// getrusage and Metal's own timing by scripts/probes/per-app-probe.swift.
import Foundation
import IOKit
import Darwin
import PerfLimiterCore

public final class ProcessTable {
    /// A program can replace itself (exec) and keep its number and start time; its name then changes too.
    private var paths: [ProcessIdentity: (name: String, path: String)] = [:]
    private static let timebase: (UInt64, UInt64) = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return (UInt64(t.numer), UInt64(max(t.denom, 1))) }()
    public init() {}

    public static func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }        // stands still while the Mac sleeps

    static func ticksToNanos(_ t: UInt64) -> UInt64 {
        let p = t.multipliedFullWidth(by: timebase.0); return p.high < timebase.1 ? timebase.1.dividingFullWidth(p).quotient : .max
    }

    static func bsd(_ pid: Int32) -> proc_bsdinfo? {
        var b = proc_bsdinfo(); let n = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &b, n) == n && b.pbi_status != UInt32(SZOMB) ? b : nil
    }
    private static func identity(_ pid: Int32, _ b: proc_bsdinfo) -> ProcessIdentity { ProcessIdentity(pid: pid, startSec: b.pbi_start_tvsec, startUsec: b.pbi_start_tvusec) }

    public static func identity(of pid: Int32) -> ProcessIdentity? { bsd(pid).map { identity(pid, $0) } }

    /// Is this still the same process, and is it stopped?
    public static func look(_ id: ProcessIdentity) -> ProcessLook {
        guard let b = bsd(id.pid), identity(id.pid, b) == id else { return .gone }
        return b.pbi_status == UInt32(SSTOP) ? .stopped : .running
    }

    public static func path(_ pid: Int32) -> String {
        var buf = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : ""
    }

    public static func allPIDs() -> [Int32] {
        let n = proc_listallpids(nil, 0); guard n > 0 else { return [] }
        var buf = [Int32](repeating: 0, count: Int(n) + 64)
        let got = buf.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        return buf.prefix(Int(max(got, 0))).filter { $0 > 0 }
    }

    /// One look at every process this user may read. `uid` limits it to one person's processes.
    public func read(uid: UInt32? = nil, gpu: Bool = false) -> [ProcessRecord] {
        let gpuTimes = gpu ? Self.gpuNanosByPID() : [:]
        var out: [ProcessRecord] = [], keep: [ProcessIdentity: (name: String, path: String)] = [:]
        for pid in Self.allPIDs() {
            guard let b = Self.bsd(pid), uid == nil || b.pbi_uid == uid else { continue }
            let id = Self.identity(pid, b), name = Self.name(b), known = paths[id], path = known?.name == name ? known!.path : Self.path(pid)
            // A process that has just been started may still show its parent's program: ask again next time.
            if !path.isEmpty, Date().timeIntervalSince1970 - Double(id.startSec) > 3 { keep[id] = (name, path) }
            var r = ProcessRecord(id: id, parent: Int32(bitPattern: b.pbi_ppid), uid: b.pbi_uid, name: name, path: path, stopped: b.pbi_status == UInt32(SSTOP), gpuNanos: gpuTimes[pid])
            var u = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &u) { p in p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) } }
            if ok == 0 { r.cpuNanos = Self.ticksToNanos(u.ri_user_time &+ u.ri_system_time); r.footprint = u.ri_phys_footprint }
            // The number may have gone to a new process between the two reads.
            if ok == 0, let again = Self.bsd(pid), Self.identity(pid, again) != id { continue }
            out.append(r)
        }
        paths = keep
        return out
    }

    public func forget(_ id: ProcessIdentity) { paths[id] = nil }

    static func name(_ b: proc_bsdinfo) -> String {
        func text(_ raw: UnsafeRawBufferPointer) -> String { String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self) }
        let long = withUnsafeBytes(of: b.pbi_name) { text($0) }
        return long.isEmpty ? withUnsafeBytes(of: b.pbi_comm) { text($0) } : long
    }

    /// GPU time the graphics driver has booked per process, in nanoseconds. The driver publishes
    /// it in the I/O registry ("AppUsage"); that is not a documented interface, so a missing or
    /// unreadable value means "not known", never zero.
    public static func gpuNanosByPID() -> [Int32: UInt64] {
        var out: [Int32: UInt64] = [:], it: io_iterator_t = 0
        let acc = AGX.service(); guard acc != 0 else { return [:] }
        defer { IOObjectRelease(acc) }
        guard IORegistryEntryGetChildIterator(acc, kIOServicePlane, &it) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(it) }
        while case let e = IOIteratorNext(it), e != 0 {
            defer { IOObjectRelease(e) }
            guard let who = IORegistryEntryCreateCFProperty(e, "IOUserClientCreator" as CFString, nil, 0)?.takeRetainedValue() as? String, who.hasPrefix("pid "),
                  let pid = Int32(who.dropFirst(4).prefix { $0.isNumber }),
                  let use = IORegistryEntryCreateCFProperty(e, "AppUsage" as CFString, nil, 0)?.takeRetainedValue() as? [[String: Any]] else { continue }
            let t = use.compactMap { ($0["accumulatedGPUTime"] as? NSNumber)?.uint64Value }
            if !t.isEmpty { out[pid, default: 0] &+= t.reduce(0, &+) }
        }
        return out
    }

    /// macOS's own programs, even those running as the user, are never slowed down.
    public static func isSystemPath(_ p: String) -> Bool {
        if p.isEmpty { return true }
        for prefix in ["/System/", "/usr/", "/sbin/", "/bin/", "/Library/Apple/", "/Library/PrivilegedHelperTools/", "/private/var/db/", "/Library/Developer/CommandLineTools/"] where p.hasPrefix(prefix) {
            return !p.hasPrefix("/usr/local/")
        }
        return false
    }
}

/// Programs that are never slowed down, by name. The app shows them as protected; the helper enforces it.
public enum Protected {
    public static let names: Set<String> = [
        "WindowServer", "loginwindow", "Dock", "Finder", "SystemUIServer", "ControlCenter", "NotificationCenter", "PerfLimiter", "plctl", "coreaudiod",
        "kernel_task", "launchd", "Activity Monitor", "Terminal", "iTerm2", "screencaptureui", "universalaccessd", "WindowManager", "Spotlight",
        "TextInputMenuAgent", "com.perflimiter.helper",
    ]
    /// Why an app cannot have a CPU budget, or nil when it can.
    public static func reason(path: String, name: String, bundleID: String, excluded: Set<String>) -> String? {
        if bundleID == PL.appBundleID { return "PerfLimiter does not slow itself down." }
        if ProcessTable.isSystemPath(path) { return "Part of macOS. It is shown, never slowed down." }
        if names.contains(name) { return "Protected, because slowing it down could lock you out of the Mac or a running shell." }
        if excluded.contains(name) { return "On your list of apps that are never slowed down." }
        return nil
    }
}
