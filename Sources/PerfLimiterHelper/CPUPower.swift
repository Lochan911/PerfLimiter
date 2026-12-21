// CPUPower.swift — real CPU power for the app's graphs.
//
// On macOS 27 the IOReport "CPU Energy" counter moves only at the moment Apple's own
// powermetrics takes a sample, and reads 0 otherwise, root included. So the helper runs
// powermetrics (cpu_power sampler, 1 s) while the app is asking for telemetry, and parses
// "CPU Power: N mW".
//
// Starting powermetrics costs about 0.55 s of CPU time (measured), as much as about 20
// samples, so one run lasts 10 minutes. It is stopped once nobody has asked for 15 s. If the
// helper dies, the run ends at its next write to the closed pipe, at the latest after 10 minutes.
import Foundation

final class CPUPowerStream: @unchecked Sendable {
    static let shared = CPUPowerStream()

    private let q = DispatchQueue(label: "cpupower")
    private var proc: Process?
    private var lastRequest = Date.distantPast
    private var latest: (watts: Double, at: Date)?
    private var buffer = Data()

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
        p.arguments = ["-i", "1000", "-n", "600", "--samplers", "cpu_power"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard let self, !d.isEmpty else { return }
            self.q.async {
                // Nobody is asking any more: end this run now instead of at its last sample.
                if Date().timeIntervalSince(self.lastRequest) >= 15 { if p.isRunning { p.terminate() }; return }
                self.consume(d)
            }
        }
        p.terminationHandler = { [weak self] _ in
            out.fileHandleForReading.readabilityHandler = nil
            guard let self else { return }
            self.q.async {
                if self.proc === p { self.proc = nil }
                self.buffer.removeAll()
                // Keep going only while the app is still asking.
                if self.proc == nil, Date().timeIntervalSince(self.lastRequest) < 15 { self.startLocked() }
            }
        }
        do { try p.run(); proc = p } catch { proc = nil }
    }

    private static let label = Data("CPU Power:".utf8)
    /// Looks for the one line that is needed instead of taking every line of the report apart.
    private func consume(_ d: Data) {
        buffer.append(d)
        while let hit = buffer.range(of: Self.label) {
            guard let nl = buffer[hit.upperBound...].firstIndex(of: 0x0A) else { return }   // the rest of the line is still coming
            let text = String(decoding: buffer[hit.upperBound..<nl], as: UTF8.self)
            if let mW = Double(text.trimmingCharacters(in: .whitespaces).split(separator: " ").first ?? "") { latest = (mW / 1000, Date()) }
            buffer = Data(buffer[(nl + 1)...])
        }
        // Keep only what could be the start of the label, split across two reads.
        if buffer.count > Self.label.count { buffer = Data(buffer.suffix(Self.label.count)) }
    }
}
