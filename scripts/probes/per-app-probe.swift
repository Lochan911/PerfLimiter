// per-app-probe.swift: what can macOS tell us, and do for us, about ONE app?
// Evidence for docs/per-app-resources.md. It reads counters and starts small child processes of
// itself. It never pauses, limits or signals any process it did not start.
//
//   swiftc -O scripts/probes/per-app-probe.swift -o build/per-app-probe && build/per-app-probe
import Foundation
import AppKit
import Metal
import IOKit
import Darwin

@_silgen_name("proc_setcpu_percentage") func proc_setcpu_percentage(_ pid: pid_t, _ action: Int32, _ percentage: Int32) -> Int32
@_silgen_name("memorystatus_control") func memorystatus_control(_ cmd: UInt32, _ pid: Int32, _ flags: UInt32, _ buf: UnsafeMutableRawPointer?, _ size: Int) -> Int32
@_silgen_name("responsibility_get_pid_responsible_for_pid") func responsiblePID(_ pid: pid_t) -> pid_t

let tb: Double = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) }()
func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) }
func usage(_ pid: pid_t) -> rusage_info_v4? {
    var r = rusage_info_v4()
    let ok = withUnsafeMutablePointer(to: &r) { p in p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) } }
    return ok == 0 ? r : nil
}
func taskTicks(_ pid: pid_t) -> UInt64? {
    var t = proc_taskinfo(); let n = Int32(MemoryLayout<proc_taskinfo>.size)
    return proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &t, n) == n ? t.pti_total_user + t.pti_total_system : nil
}
/// GPU time per process as the graphics driver books it, in ns, summed over the process's clients.
func gpuByPID() -> [pid_t: UInt64] {
    var out: [pid_t: UInt64] = [:], it: io_iterator_t = 0
    let acc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator")); defer { IOObjectRelease(acc) }
    guard IORegistryEntryGetChildIterator(acc, kIOServicePlane, &it) == KERN_SUCCESS else { return [:] }
    defer { IOObjectRelease(it) }
    while case let e = IOIteratorNext(it), e != 0 {
        defer { IOObjectRelease(e) }
        guard let who = IORegistryEntryCreateCFProperty(e, "IOUserClientCreator" as CFString, nil, 0)?.takeRetainedValue() as? String,
              let pid = pid_t(who.dropFirst(4).prefix { $0.isNumber }) else { continue }
        let use = IORegistryEntryCreateCFProperty(e, "AppUsage" as CFString, nil, 0)?.takeRetainedValue() as? [[String: Any]] ?? []
        out[pid, default: 0] += use.reduce(0) { $0 + (($1["accumulatedGPUTime"] as? NSNumber)?.uint64Value ?? 0) }
    }
    return out
}

// MARK: children
func burnCPU(_ seconds: Double) { let end = now() + UInt64(seconds * 1e9); var x = 1.0; while now() < end { for _ in 0..<20000 { x = (x * 1.0000001).truncatingRemainder(dividingBy: 9) } }; if x == 42 { print(x) } }
func burnGPU(_ seconds: Double) {
    let d = MTLCreateSystemDefaultDevice()!, q = d.makeCommandQueue()!
    let lib = try! d.makeLibrary(source: "#include <metal_stdlib>\nusing namespace metal; kernel void k(device float *a [[buffer(0)]], uint i [[thread_position_in_grid]]) { float x = a[i]; for (int n = 0; n < 1500; n++) x = fma(x, 1.0001f, 0.5f); a[i] = x; }", options: nil)
    let p = try! d.makeComputePipelineState(function: lib.makeFunction(name: "k")!), b = d.makeBuffer(length: 1 << 20)!
    let end = now() + UInt64(seconds * 1e9); var own = 0.0
    while now() < end {
        let c = q.makeCommandBuffer()!, e = c.makeComputeCommandEncoder()!
        e.setComputePipelineState(p); e.setBuffer(b, offset: 0, index: 0)
        e.dispatchThreads(MTLSize(width: 1 << 18, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
        e.endEncoding(); c.commit(); c.waitUntilCompleted(); own += c.gpuEndTime - c.gpuStartTime
        usleep(6000)                                       // light: leaves the GPU to others most of the time
    }
    print(String(format: "OWN %.4f", own)); fflush(stdout)
}
let a = CommandLine.arguments
if a.count > 2, let s = Double(a[2]) {
    switch a[1] {
    case "cpu": burnCPU(s); var r = rusage(); getrusage(RUSAGE_SELF, &r)
        print(String(format: "OWN %.4f", Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6)); exit(0)
    case "gpu": burnGPU(s); exit(0)
    case "mem": let n = 300_000_000, m = mmap(nil, n, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0)!
        usleep(700_000); for i in stride(from: 0, to: n, by: 4096) { m.storeBytes(of: UInt64(i) &* 0x9E3779B97F4A7C15 | 1, toByteOffset: i, as: UInt64.self) }
        usleep(UInt32(s * 1e6)); exit(0)
    default: break
    }
}
func child(_ kind: String, _ s: Double) -> (Process, Pipe) {
    let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: a[0]); p.arguments = [kind, String(s)]; p.standardOutput = o; try! p.run(); return (p, o)
}
func own(_ o: Pipe) -> Double { Double(String(decoding: o.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: " ").last?.trimmingCharacters(in: .newlines) ?? "") ?? -1 }
func line(_ s: String) { print(s); fflush(stdout) }

line("== machine: \(ProcessInfo.processInfo.operatingSystemVersionString), \(ProcessInfo.processInfo.activeProcessorCount) logical CPUs, timebase \(tb)")
do {    // 1 CPU units
    let (p, o) = child("cpu", 4); usleep(300_000)
    let t0 = now(), k0 = taskTicks(p.processIdentifier)!, r0 = usage(p.processIdentifier)!; sleep(3)
    let t1 = now(), k1 = taskTicks(p.processIdentifier)!, r1 = usage(p.processIdentifier)!, dt = Double(t1 - t0)
    let last = p.processIdentifier; let mine = own(o); p.waitUntilExit(); _ = last
    line(String(format: "== CPU units: one busy thread reads %.3f cores (taskinfo ticks x timebase), %.3f (rusage x timebase), %.3f (rusage without it); its own getrusage total %.3f s over 4 s", Double(k1 - k0) * tb / dt,
                Double(r1.ri_user_time + r1.ri_system_time - r0.ri_user_time - r0.ri_system_time) * tb / dt, Double(r1.ri_user_time + r1.ri_system_time - r0.ri_user_time - r0.ri_system_time) / dt, mine))
}
do {    // 2 memory: allocated is not used
    let (p, _) = child("mem", 1.5); usleep(450_000); let before = usage(p.processIdentifier)!; usleep(1_100_000); let after = usage(p.processIdentifier)!
    line(String(format: "== memory: 300 MB mapped but untouched reads %.1f MB footprint; after writing to it %.1f MB (resident %.1f MB)", Double(before.ri_phys_footprint) / 1e6, Double(after.ri_phys_footprint) / 1e6, Double(after.ri_resident_size) / 1e6)); p.waitUntilExit()
}
do {    // 3 GPU: CPU-only control, GPU load alone, both, two GPU processes
    func run(_ kinds: [String]) -> [String] {
        let c = kinds.map { child($0, 3.0) }; usleep(500_000); let g0 = gpuByPID(), t0 = now(); usleep(2_000_000); let g1 = gpuByPID(), dt = Double(now() - t0)
        let read = c.map { (p, _) in g1[p.processIdentifier].map { Double($0 - (g0[p.processIdentifier] ?? 0)) / dt * 1000 } }
        let total = c.map { (p, _) in p.processIdentifier }; _ = total
        let mine = c.map { own($0.1) }; c.forEach { $0.0.waitUntilExit() }
        return zip(kinds, zip(read, mine)).map { k, v in "\(k): " + (v.0.map { String(format: "driver %.0f ms/s", $0) } ?? "no GPU client") + (k == "gpu" ? String(format: ", its own Metal timing %.0f ms/s", v.1 / 3 * 1000) : "") }
    }
    for set in [["cpu"], ["gpu"], ["cpu", "gpu"], ["gpu", "gpu"]] { line("== GPU \(set.joined(separator: "+")): " + run(set).joined(separator: " | ")) }
}
do {    // 4 does macOS cap another process for us? Tried on our own child only.
    let (p, _) = child("cpu", 3); usleep(200_000); let pid = p.processIdentifier
    errno = 0; let c = proc_setcpu_percentage(pid, 1, 50); let ce = errno
    var lim: (Int32, UInt32, Int32, UInt32) = (200, 0, 200, 0); errno = 0
    let m = withUnsafeMutablePointer(to: &lim) { memorystatus_control(7, pid, 0, $0, 16) }; let me = errno
    let k0 = taskTicks(pid)!, t0 = now(); sleep(1); let used = Double(taskTicks(pid)! - k0) * tb / Double(now() - t0)
    line("== kernel CPU percentage on another process: result \(c) (\(ce != 0 ? String(cString: strerror(ce)) : "no error")); the child still uses \(String(format: "%.2f", used)) cores")
    line("== kernel memory limit on another process, as an ordinary user: result \(m) (\(me != 0 ? String(cString: strerror(me)) : "no error"))"); p.waitUntilExit()
}
do {    // 5 grouping evidence for running apps; counts only, no paths
    let me = getuid(); var pids = [pid_t](repeating: 0, count: 8192); let n = Int(proc_listallpids(&pids, Int32(pids.count * 4))); pids = Array(pids.prefix(n))
    var seen = 0, foreign = 0, denied = 0; for q in pids { var b = proc_bsdinfo(); let s = Int32(MemoryLayout<proc_bsdinfo>.size); if proc_pidinfo(q, PROC_PIDTBSDINFO, 0, &b, s) != s { denied += 1; continue }; if b.pbi_uid == me { seen += 1; if usage(q) == nil { foreign += 1 } } }
    line("== inventory: \(n) processes, \(denied) not readable, \(seen) of this user, \(foreign) of those without usage")
    let t0 = now(); for q in pids { _ = usage(q) }; line(String(format: "   one usage pass over all of them: %.2f ms; one GPU pass %.2f ms", Double(now() - t0) / 1e6, { let t = now(); _ = gpuByPID(); return Double(now() - t) / 1e6 }()))
    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
        guard let root = app.bundleURL?.path else { continue }
        let resp = pids.filter { responsiblePID($0) == app.processIdentifier }.count
        let inside = pids.filter { q in var b = [CChar](repeating: 0, count: 4096); return proc_pidpath(q, &b, 4096) > 0 && String(cString: b).hasPrefix(root + "/") }
        let both = inside.filter { responsiblePID($0) == app.processIdentifier }.count
        line("   \(app.localizedName ?? "?"): \(inside.count) inside its bundle, \(resp) macOS holds it responsible for, \(both) both")
    }
}
