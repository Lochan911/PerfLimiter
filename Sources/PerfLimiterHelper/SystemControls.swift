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
        let c = PowerModes.parse(custom: run("/usr/bin/pmset", ["-g", "custom"]))
        if let k = c.key { key = k }
        return Values(ac: c.ac, battery: c.battery)
    }
    /// The name this Mac uses for the setting, as it prints it: "powermode", or "lowpowermode" on Macs without High Power Mode.
    private(set) static var key = "powermode"
    static let isSupported: Bool = { let v = read(); return v.ac != nil || v.battery != nil }()

    static func set(_ v: Values) {
        if let ac = v.ac { _ = run("/usr/bin/pmset", ["-c", key, String(ac)]) }
        if let b = v.battery { _ = run("/usr/bin/pmset", ["-b", key, String(b)]) }
    }
    static func setLow() {
        let cur = read()
        set(Values(ac: cur.ac == nil ? nil : 1, battery: cur.battery == nil ? nil : 1))
    }
    static var isLow: Bool { let v = read(); return v.ac == 1 || v.battery == 1 }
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
