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
    static let logPath = ProcessInfo.processInfo.environment["PERFLIMITER_FANCHECK"] ?? ocPath ?? devPath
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

    /// PERFLIMITER_OCCHECK=<log file>: the same kind of test for Overclock. It really switches the
    /// energy mode and the fans, calls what the switch and its buttons call, and ends with everything back.
    private static let ocPath = ProcessInfo.processInfo.environment["PERFLIMITER_OCCHECK"]
    /// PERFLIMITER_DEVCHECK=<file>: runs "Check this Mac" and the GPU memory control through the app's own functions.
    private static let devPath = ProcessInfo.processInfo.environment["PERFLIMITER_DEVCHECK"]
    private static func startDeviceCheck(_ m: AppModel, _ path: String) {
        Task { @MainActor in
            func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
            @MainActor func note(_ l: String) async {
                for _ in 0..<2 { m.refreshStatus(); m.refreshFans(); await pause(0.7) }
                write("\(l): asked \(m.config.gpuMemoryMB ?? 0) MB, really \(GPUMemory.limitMB ?? -1) MB, limits \(m.config.enabled), overclock \(m.overclockOn), fans \(m.config.fanRPM ?? 0), “\(m.gpuMemoryLine.text)” / “\(m.managerLine)”")
            }
            await pause(8); await note("start")
            if ProcessInfo.processInfo.environment["PERFLIMITER_FANCHECK_END"] != "memory" {
                let t = Date(); await m.deviceCheck.run(m)
                write(m.deviceCheck.message + m.deviceCheck.report(m) + String(format: "\n(%.0f s)", Date().timeIntervalSince(t)))
            }
            guard let r = m.gpuMemoryRange else { write("no GPU memory control"); write("DONE"); return }
            m.setGPUMemoryCustom(true); await pause(2); await note("Custom")
            m.setGPUMemory(r.maxMB); await pause(2); await note("maximum")
            m.setGPUMemory(24 * 1024); await pause(2); await note("24 GB, below macOS's own")
            m.setFanRPM(2500); await pause(13); await note("fans 2500 as well")
            m.setFanCustom(false); await pause(4); await note("fans Auto, memory stays")
            m.startOverclock(fullFans: false); await pause(3); await note("Overclock on")
            m.stopOverclock(); await pause(3); await note("Overclock off, 24 GB back")
            m.setGPUMemoryCustom(false); await pause(3); await note("Auto")
            write("DONE")
        }
    }

    private static func startOverclockCheck(_ m: AppModel) {
        Task { @MainActor in
            @MainActor func note(_ label: String) async {
                for _ in 0..<2 { m.refreshStatus(); m.refreshFans(); try? await Task.sleep(nanoseconds: 700_000_000) }
                snap(m, label)
                write("         overclock \(m.overclockOn) asking \(m.overclockAsking) limits \(m.config.enabled)  shows: “\(m.overclockStateLine)”  GPU memory limit \(GPUMemory.limitMB ?? -1) MB, Metal \(GPUMemory.budgetMB) MB")
            }
            func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
            await pause(6); m.refreshFans(); await note("start")
            guard m.overclockAvailable, !m.config.enabled, !m.fanCustom, m.config.cpuLevel == 100, m.config.effectiveGPU == 100 else {
                write("NOT RUN: needs the new helper, limits off, fans on Auto and both limit sliders at 100 %."); write("DONE"); return
            }
            let part = ProcessInfo.processInfo.environment["PERFLIMITER_FANCHECK_END"]
            if part != "light", part != "bright" {
            write("-- 1  switch moved: only the warning may open"); m.overclockSwitched(true); await pause(2); await note("asking")
            write("-- 2  Cancel"); m.overclockAsking = false; await pause(1); await note("cancelled")
            write("-- 3  switch, then the red button, fans at full speed"); m.overclockSwitched(true); m.startOverclock(fullFans: true); await pause(14); await note("on, full fans")
            if ProcessInfo.processInfo.environment["PERFLIMITER_FANCHECK_END"] == "hold" { write("HOLDING"); return }
            write("-- 4  fans set to Auto while Overclock stays on"); m.setFanCustom(false); await pause(5); await note("on, fans Auto")
            write("-- 5  off"); m.overclockSwitched(false); await pause(4); await note("off")
            write("-- 6  Custom fan speed 2500 first, then Overclock, then off: 2500 must come back")
            m.setFanRPM(2500); await pause(13); m.startOverclock(fullFans: true); await pause(6); await note("on")
            m.overclockSwitched(false); await pause(5); await note("off, 2500 again")
            write("-- 7  Overclock, then Limit performance on (sliders at 100 %): Overclock must end")
            m.startOverclock(fullFans: true); await pause(6); await note("on")
            m.setEnabled(true); await pause(5); await note("limits on")
            m.setEnabled(false); m.setFanCustom(false); await pause(6); await note("everything off")
            }
            @MainActor func light(_ label: String) {
                let b = m.extraBrightness
                write(String(format: "         %@: brightness %.1f %% on %@ asking %@ factor %.2f table top %.2f note %@", label, DisplayBrightness.builtin.flatMap(DisplayBrightness.percent) ?? -1, "\(b.on)", "\(b.asking)", b.factor, ExtraBrightness.tableTop ?? -1, b.note ?? "-"))
            }
            write("-- 8  Extra brightness (supported: \(ExtraBrightness.supported)): switch, Cancel, switch, button, off")
            light("start"); m.extraBrightness.switched(true); await pause(1); light("asking")
            m.extraBrightness.asking = false; await pause(1); light("cancelled")
            m.extraBrightness.switched(true); m.extraBrightness.start(); await pause(5); light("on")
            m.extraBrightness.switched(false); await pause(1); light("off")
            if let d = DisplayBrightness.builtin, let mine = DisplayBrightness.percent(d) {
                write("-- 9  brightness changed by hand to 80 % while on: 80 % must stay; then put back to \(mine) %")
                m.extraBrightness.start(); await pause(3); light("on"); DisplayBrightness.set(d, percent: 80); await pause(2); light("80 % by hand")
                m.extraBrightness.switched(false); await pause(1); light("off"); DisplayBrightness.set(d, percent: mine); await pause(1)
                write("-- 10 checkbox off: the brightness must not move")
                let had = UserDefaults.standard.object(forKey: ExtraBrightness.maxFirstKey)
                UserDefaults.standard.set(false, forKey: ExtraBrightness.maxFirstKey)
                m.extraBrightness.start(); await pause(3); light("on"); m.extraBrightness.switched(false); await pause(1); light("off")
                if let had { UserDefaults.standard.set(had, forKey: ExtraBrightness.maxFirstKey) } else { UserDefaults.standard.removeObject(forKey: ExtraBrightness.maxFirstKey) }
            }
            write("-- 11 ends by itself on (simulated) heat")
            let real = m.extraBrightness.stopReason
            m.extraBrightness.start(); await pause(3); light("on again")
            m.extraBrightness.stopReason = { "simulated heat" }; await pause(3); light("after simulated heat"); m.extraBrightness.stopReason = real
            if ProcessInfo.processInfo.environment["PERFLIMITER_FANCHECK_END"] == "bright" { m.extraBrightness.start(); await pause(3); light("left on") }
            write("DONE")
        }
    }

    static func start(_ m: AppModel) {
        if ocPath != nil, !HelperClient.readOnly { startOverclockCheck(m); return }
        if let p = devPath, !HelperClient.readOnly { startDeviceCheck(m, p); return }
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
