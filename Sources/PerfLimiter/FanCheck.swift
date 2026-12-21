// FanCheck.swift — developer self-test of the fan control on the real fans.
//
// Started only with PERFLIMITER_FANCHECK=<log file>. It calls the same functions the fan controls
// in the menu-bar panel and in Settings call, in the order a person would use them, and writes
// what the app shows next to what the fans really do. It refuses to run unless the limit sliders
// are parked at 100 % and the limits are off (so nothing slows down), and it ends with the fans
// on Auto and the limits off. PERFLIMITER_FANCHECK_END=hold instead stops after the first step
// with a fixed speed held, so the caller can check what Quit or a crash does.
import Foundation
import PerfLimiterShared

@MainActor
enum FanCheck {
    static let logPath = ProcessInfo.processInfo.environment["PERFLIMITER_FANCHECK"]
    private static let t0 = Date()

    private static func write(_ line: String) {
        guard let logPath, let data = (line + "\n").data(using: .utf8) else { return }
        if let h = FileHandle(forWritingAtPath: logPath) { h.seekToEndOfFile(); h.write(data); try? h.close() }
        else { FileManager.default.createFile(atPath: logPath, contents: data) }
    }
    private static func snap(_ m: AppModel, _ label: String) {
        let hw = Fans.driver.all.map { "\($0.isManual ? "fixed" : "macOS") now \(Int($0.actualRPM)) target \(Int($0.targetRPM))" }.joined(separator: " | ")
        let asked = m.fans.indices.map { m.fanRequested($0).map(String.init) ?? "-" }.joined(separator: "/")
        write(String(format: "%6.1fs  %-26@ limits %@  fans %@ asked %@  helper %@  hardware: %@  shows: “%@” / “%@”  menu bar: %@",
                     Date().timeIntervalSince(t0), label as NSString, (m.config.enabled ? "on " : "off") as NSString,
                     (m.fanCustom ? (m.fanPerFan ? "Custom(each)" : "Custom") : "Auto") as NSString, asked as NSString,
                     (m.helperStatus?.coreMode ?? "?") as NSString, hw as NSString, m.fanStateLine as NSString, m.managerLine as NSString,
                     m.menuBar.content.symbol as NSString))
    }
    private static func watch(_ m: AppModel, _ label: String, seconds: Double, every: Double = 1) async {
        var left = seconds
        while left > 0 { try? await Task.sleep(nanoseconds: UInt64(every * 1e9)); left -= every; m.refreshFans(); snap(m, label) }
    }

    static func start(_ m: AppModel) {
        guard logPath != nil, !HelperClient.readOnly else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            m.refreshFans()
            snap(m, "start")
            guard m.helperReachable, !m.config.enabled, !m.fanCustom, m.config.cpuLevel == 100, m.config.effectiveGPU == 100,
                  m.fans.count >= 1, m.fansAloneAvailable else {
                write("NOT RUN: needs the helper, limits off, fans on Auto and both limit sliders at 100 %."); write("DONE"); return
            }
            write("-- 1  Custom chosen with Limit performance off")
            m.setFanCustom(true); snap(m, "Custom clicked")
            await watch(m, "waiting for the fans", seconds: 14)
            if ProcessInfo.processInfo.environment["PERFLIMITER_FANCHECK_END"] == "hold" { write("HOLDING"); return }
            write("-- 2  slider to 3200")
            m.setFanRPM(3200); await watch(m, "3200", seconds: 5)
            write("-- 3  slider dragged 3250 → 3600 in 50 RPM steps")
            for v in stride(from: 3250, through: 3600, by: 50) { m.setFanRPM(v); try? await Task.sleep(nanoseconds: 60_000_000) }
            await watch(m, "after the drag", seconds: 6)
            if m.fans.count > 1 {
                write("-- 4  Set each fan separately: first fan 2000, second fan 4000")
                m.setFanPerFan(true); m.setFanSpeed(0, 2000); m.setFanSpeed(1, 4000)
                await watch(m, "2000 / 4000", seconds: 8)
                write("-- 5  Set each fan separately switched off (the faster speed is kept)")
                m.setFanPerFan(false); await watch(m, "one speed again", seconds: 6)
            }
            write("-- 6  Limit performance on (sliders at 100 %), fans stay")
            m.setEnabled(true); await watch(m, "limits on", seconds: 5)
            write("-- 7  Limit performance off, fans stay")
            m.setEnabled(false); await watch(m, "limits off", seconds: 6)
            write("-- 8  Auto")
            m.setFanCustom(false); snap(m, "Auto clicked"); await watch(m, "Auto", seconds: 7)
            write("-- 9  Custom again (comes back with the speed used last)")
            m.setFanCustom(true); await watch(m, "Custom again", seconds: 13)
            write("-- 10 Auto, end")
            m.setFanCustom(false); await watch(m, "Auto", seconds: 6)
            write("DONE")
        }
    }
}
