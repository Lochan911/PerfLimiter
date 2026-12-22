// LabApp.swift: a throwaway app for testing app budgets. It does no useful work.
//   main:    LabApp <log folder> <seconds> <worker>...      a worker is duty[@start[-end]], e.g. 1.0 or 0.5@10-20
//   memory worker in the same list: mem<MB>[@start[-end]] really writes that much memory and keeps it, e.g. mem300@6-30
//   worker:  LabApp --worker <duty> <seconds> <log file>
// With LAB_VISIBLE=1 the main program is an ordinary app, so it appears in PerfLimiter's own list.
// Every worker writes "<uptime ns> <own CPU ns (getrusage)> <work units> <longest gap ms>" ten times
// a second: a measurement that does not come from PerfLimiter.
import Foundation
import Darwin
import AppKit
func up() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
let a = CommandLine.arguments
if a.count == 5, a[1] == "--worker", let duty = Double(a[2]), let secs = Double(a[3]) {
    let parent = getppid(), out = fopen(a[4], "w")!; setvbuf(out, nil, _IOLBF, 0)
    let t0 = up(), end = t0 + UInt64(secs * 1e9); var units = 0, x = 1.0, next = t0, last = t0, gap: UInt64 = 0, busyFrom = t0
    while up() < end, getppid() == parent {
        for _ in 0..<4000 { x = (x * 1.0000001).truncatingRemainder(dividingBy: 9) }; units += 1
        let n = up(); gap = max(gap, n - last); last = n
        if duty < 1, Double(n - busyFrom) > duty * 2e7 { usleep(UInt32((1 - duty) * 20000)); busyFrom = up(); last = busyFrom }
        if n >= next { var r = rusage(); getrusage(RUSAGE_SELF, &r)
            let cpu = UInt64(r.ru_utime.tv_sec + r.ru_stime.tv_sec) * 1_000_000_000 + UInt64(r.ru_utime.tv_usec + r.ru_stime.tv_usec) * 1000
            fputs("\(n) \(cpu) \(units) \(Double(gap) / 1e6)\n", out); gap = 0; next = n + 100_000_000 }
    }
    exit(x == 42 ? 1 : 0)
}
if a.count == 5, a[1] == "--worker", a[2].hasPrefix("mem"), let mb = Int(a[2].dropFirst(3)), mb <= 1000, let secs = Double(a[3]) {
    let parent = getppid(), n = mb * 1_000_000, p = malloc(n)!.assumingMemoryBound(to: UInt8.self), end = up() + UInt64(secs * 1e9)
    for i in stride(from: 0, to: n, by: 64) { p[i] = UInt8(truncatingIfNeeded: i &* 31 &+ i >> 7) }
    while up() < end, getppid() == parent { usleep(100_000) }
    exit(p[n / 2] == 1 && p[n / 3] == 2 && p[1] == 3 ? 1 : 0)
}
guard a.count >= 4, let secs = Double(a[2]) else { print("usage"); exit(2) }
setvbuf(stdout, nil, _IOLBF, 0); print("PID \(getpid())")
let start = up(); var plan: [(duty: String, from: Double, to: Double)] = a.dropFirst(3).map { s in
    let p = s.split(separator: "@"), w = p.count > 1 ? p[1].split(separator: "-") : []
    return (String(p[0]), w.first.flatMap { Double($0) } ?? 0, w.count > 1 ? Double(w[1])! : secs) }
var kids: [Process] = [], n = 0
let visible = ProcessInfo.processInfo.environment["LAB_VISIBLE"] != nil
if visible { NSApplication.shared.setActivationPolicy(.regular); NSApp.finishLaunching() }
while Double(up() - start) / 1e9 < secs {
    let t = Double(up() - start) / 1e9
    for w in plan where w.from <= t { let p = Process(); p.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/worker"); n += 1
        p.arguments = ["--worker", w.duty, String(w.to - t), "\(a[1])/w\(n).log"]; try! p.run(); kids.append(p) }
    plan.removeAll { $0.from <= t }; if visible { while let e = NSApp.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.05), inMode: .default, dequeue: true) { NSApp.sendEvent(e) } } else { usleep(50_000) }
}
kids.forEach { if $0.isRunning { $0.terminate() } }
