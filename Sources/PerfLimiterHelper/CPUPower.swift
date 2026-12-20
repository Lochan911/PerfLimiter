// CPUPower.swift — real CPU power for the app's graphs.
//
// On macOS 27 the IOReport "CPU Energy" counter reads 0 for every reader, root included, so the
// helper runs Apple's own powermetrics (cpu_power sampler, 1 s) while the app is asking for
// telemetry, and parses "CPU Power: N mW". It runs in batches of 30 samples and is not restarted
// once nobody has asked for 15 s, so even if the helper died an orphaned powermetrics ends by itself.
import Foundation

final class CPUPowerStream: @unchecked Sendable {
    static let shared = CPUPowerStream()

    private let q = DispatchQueue(label: "cpupower")
    private var proc: Process?
    private var lastRequest = Date.distantPast
    private var latest: (watts: Double, at: Date)?
    private var buffer = ""

    /// Latest CPU power in W if it is fresh; also keeps the stream alive.
    func current() -> Double? {
        q.sync {
            lastRequest = Date()
            if proc == nil { startLocked() }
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
        p.arguments = ["-i", "1000", "-n", "30", "--samplers", "cpu_power"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard let self, !d.isEmpty, let s = String(data: d, encoding: .utf8) else { return }
            self.q.async { self.consume(s) }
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
        do { try p.run(); proc = p } catch { proc = nil }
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
