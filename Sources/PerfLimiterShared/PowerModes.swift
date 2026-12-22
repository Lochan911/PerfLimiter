// PowerModes.swift — which macOS energy modes this Mac offers.
import Foundation

public enum PowerModes {
    private static let lock = NSLock()
    private static var cached: (at: Date, high: Bool)?

    /// Reads `pmset -g custom`: the setting's name on this Mac and its value per power source.
    public static func parse(custom text: String) -> (key: String?, ac: Int?, battery: Int?) {
        var key: String?, ac: Int?, battery: Int?, section = ""
        for line in text.split(separator: "\n") {
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.hasSuffix("Power:") { section = l; continue }
            let parts = l.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count == 2, parts[0] == "powermode" || parts[0] == "lowpowermode", let n = Int(parts[1]) else { continue }
            // Where both names are printed, "powermode" is the full one.
            if key != "powermode" { key = String(parts[0]) } else if parts[0] != "powermode" { continue }
            if section.hasPrefix("AC") { ac = n } else if section.hasPrefix("Battery") { battery = n }
        }
        return (key, ac, battery)
    }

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
