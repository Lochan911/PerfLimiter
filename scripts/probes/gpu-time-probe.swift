// gpu-time-probe.swift: is the graphics driver's per-process GPU time a number that can be shown?
//   swiftc -O scripts/probes/gpu-time-probe.swift -o build/gpu-time-probe && build/gpu-time-probe
// Child processes run short compute jobs and log what Metal itself says about each job
// (gpuStartTime…gpuEndTime). The parent reads the driver's total for the same moments.
import Foundation
import IOKit
import Metal
func up() -> Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 }
if CommandLine.arguments.count == 5 {                    // --job <duty> <seconds> <log>
    let duty = Double(CommandLine.arguments[2])!, end = up() + Double(CommandLine.arguments[3])!, out = fopen(CommandLine.arguments[4], "w")!
    let d = MTLCreateSystemDefaultDevice()!, q = d.makeCommandQueue()!
    let lib = try! d.makeLibrary(source: "#include <metal_stdlib>\nusing namespace metal; kernel void k(device float *b [[buffer(0)]], uint i [[thread_position_in_grid]]) { float x = b[i]; for (int n = 0; n < 6000; n++) x = fma(x, 1.0001f, 0.5f); b[i] = x; }", options: nil)
    let p = try! d.makeComputePipelineState(function: lib.makeFunction(name: "k")!), b = d.makeBuffer(length: 4 << 18)!
    while up() < end {
        let c = q.makeCommandBuffer()!, e = c.makeComputeCommandEncoder()!; e.setComputePipelineState(p); e.setBuffer(b, offset: 0, index: 0)
        e.dispatchThreads(MTLSize(width: 1 << 18, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 256, height: 1, depth: 1)); e.endEncoding(); c.commit(); c.waitUntilCompleted()
        fputs("\(c.gpuStartTime) \(c.gpuEndTime)\n", out)
        if duty < 1 { usleep(UInt32((c.gpuEndTime - c.gpuStartTime) * (1 / duty - 1) * 1e6)) }
    }
    fclose(out); exit(0)
}
func driver() -> [pid_t: UInt64] {
    var out: [pid_t: UInt64] = [:], it: io_iterator_t = 0; let acc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator")); IORegistryEntryGetChildIterator(acc, kIOServicePlane, &it)
    while case let e = IOIteratorNext(it), e != 0 { defer { IOObjectRelease(e) }
        guard let who = IORegistryEntryCreateCFProperty(e, "IOUserClientCreator" as CFString, nil, 0)?.takeRetainedValue() as? String, let pid = pid_t(who.dropFirst(4).prefix { $0.isNumber }), let u = IORegistryEntryCreateCFProperty(e, "AppUsage" as CFString, nil, 0)?.takeRetainedValue() as? [[String: Any]] else { continue }
        out[pid, default: 0] += u.compactMap { ($0["accumulatedGPUTime"] as? NSNumber)?.uint64Value }.reduce(0, +) }
    return out
}
let dir = NSTemporaryDirectory() + "gpuprobe-\(getpid())"; try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
func run(_ duties: [Double]) {
    let kids = duties.enumerated().map { k, d -> (Process, String) in let p = Process(), f = "\(dir)/\(k)"; p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]); p.arguments = ["--job", "\(d)", "5.5", f]; try! p.run(); return (p, f) }
    usleep(1_200_000); let a = driver(), t0 = up(); usleep(4_000_000); let b = driver(), t1 = up(); kids.forEach { $0.0.waitUntilExit() }
    for (k, (p, f)) in kids.enumerated() {
        let jobs = try! String(contentsOfFile: f, encoding: .utf8).split(separator: "\n").map { l -> (Double, Double) in let w = l.split(separator: " "); return (Double(w[0])!, Double(w[1])!) }
        let own = jobs.reduce(0) { $0 + max(0, min($1.1, t1) - max($1.0, t0)) } / (t1 - t0) * 1000, drv = Double((b[p.processIdentifier] ?? 0) - (a[p.processIdentifier] ?? 0)) / 1e6 / (t1 - t0)
        print(String(format: "  duty %.2f: driver %.0f ms/s, Metal's own log %.0f ms/s, ratio %.2f, %d jobs", duties[k], drv, own, drv / max(own, 0.001), jobs.count)); fflush(stdout)
    }
}
for set in [[0.1], [0.25], [0.5], [1.0], [0.5, 0.5], [1.0, 1.0]] { print("\(set.count) process(es)"); run(set) }
try? FileManager.default.removeItem(atPath: dir)
