// PowerModes.swift — which macOS energy modes this Mac offers.
import Foundation

public enum PowerModes {
    private static let lock = NSLock()
    private static var cached: (at: Date, high: Bool)?

    /// macOS offers High Power Mode on this Mac (`pmset -g cap` lists "highpowermode"). The Mac is
    /// asked instead of looking its model up in a list, so new models need no update.
    public static var highPowerSupported: Bool {
        lock.lock(); defer { lock.unlock() }
        if let c = cached, c.high || Date().timeIntervalSince(c.at) < 60 { return c.high }
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["-g", "cap"]
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        let high = text.split(separator: "\n").contains { $0.trimmingCharacters(in: .whitespaces) == "highpowermode" }
        cached = (Date(), high)
        return high
    }
}
