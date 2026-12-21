// CPUPower.swift — real CPU power for the app's graphs.
//
// macOS 27 fills the IOReport "CPU Energy" counter only while Apple's own powermetrics is
// running; without it the counter reads 0 for every reader, root included. While the app is
// asking for telemetry the helper therefore keeps one powermetrics running that wakes only every
// 10 s, and takes the one-second readings from the counter itself (TelemetryMonitor). If the
// counter does not stay live that way (CPUPowerPolicy), it falls back to a powermetrics that
// samples every second and parses "CPU Power: N mW".
// Every run ends by itself (10 minutes, or 30 s in the fallback), and it is stopped once nobody
// has asked for 15 s, so an orphaned powermetrics never stays behind if the helper dies.
import PerfLimiterCore
import Foundation

final class CPUPowerStream: @unchecked Sendable {
    static let shared = CPUPowerStream()

    private let q = DispatchQueue(label: "cpupower")
    private var proc: Process?
    private var lastRequest = Date.distantPast
    private var latest: (watts: Double, at: Date)?
    private var buffer = ""
    private var startedAt = Date.distantPast
    private var policy = CPUPowerPolicy()
    /// Set for the life of the helper once the counter turned out not to stay live on this Mac.
    private var parsing = false

    /// The counter has been live for a whole reading (see CPUPowerPolicy.settleSeconds).
    var counterSettled: Bool {
        q.sync { !parsing && proc != nil && Date().timeIntervalSince(startedAt) >= policy.settleSeconds }
    }

    /// Measured CPU power in W, or nil when there is none right now; also keeps the sampler alive.
    /// `counterW` is what the energy counter just read (0 = nothing).
    func current(counterW: Double) -> Double? {
        q.sync {
            lastRequest = Date()
            if proc == nil { startLocked() }
            if !parsing {
                switch policy.decide(age: Date().timeIntervalSince(startedAt), counterW: counterW) {
                case .useCounter: return counterW
                case .wait: return nil
                case .fallBack:
                    Log.write("CPU power: the energy counter does not stay live here; reading powermetrics once a second instead.")
                    parsing = true
                    proc?.terminate()              // the termination handler starts the one-second run
                    return nil
                }
            }
            guard let l = latest, Date().timeIntervalSince(l.at) < 3 else { return nil }
            return l.watts
        }
    }

    func stop() {
        q.sync { proc?.terminate(); proc = nil }
    }

    private func startLocked() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/powermetrics")
        p.arguments = parsing ? ["-i", "1000", "-n", "30", "--samplers", "cpu_power"]
                              : ["-i", "10000", "-n", "60", "--samplers", "cpu_power"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard let self, !d.isEmpty else { return }
            self.q.async {
                // Nobody is asking any more: end this run now instead of at its last sample.
                if Date().timeIntervalSince(self.lastRequest) >= 15 { self.proc?.terminate(); return }
                if self.parsing, let s = String(data: d, encoding: .utf8) { self.consume(s) }
            }
        }
        p.terminationHandler = { [weak self] _ in
            out.fileHandleForReading.readabilityHandler = nil
            guard let self else { return }
            self.q.async {
                self.proc = nil
                // Keep going only while the app is still asking.
                if Date().timeIntervalSince(self.lastRequest) < 15 { self.startLocked() }
            }
        }
        do { try p.run(); proc = p; startedAt = Date() } catch { proc = nil }
    }

    private func consume(_ s: String) {
        buffer += s
        while let nl = buffer.firstIndex(of: "\n") {
            let line = buffer[..<nl]
            buffer.removeSubrange(...nl)
            if line.hasPrefix("CPU Power:"), let mW = Double(line.dropFirst(10).trimmingCharacters(in: .whitespaces).split(separator: " ").first ?? "") {
                latest = (mW / 1000, Date())
            }
        }
        if buffer.count > 100_000 { buffer = "" }
    }
}
