// Optimize.swift — connects the pure policy (PerfLimiterCore.Policy) to the app.
//
// Rules:
//   • Optimize starts only when the person presses Start, with the controls they ticked.
//     It never starts by itself, not even at launch.
//   • It writes through the same session and the same writers as Manual, so Off ends it too.
//   • Its requests are marked automatic: they never take back a control the person changed.
//   • Moving a PerfLimiter slider while Optimize runs is a manual choice: Optimize stops and
//     the manual limits apply.
import Foundation
import AppKit
import PerfLimiterShared

/// What Optimize currently wants from the three controls (nil / false = released).
struct OptimizeTarget: Equatable {
    var gpuLevel: Int?
    var lowPower = false
    var brightness: Double?
}

extension AppModel {
    private static let snapshotKey = "manualSlidersBeforeOptimize"

    // MARK: battery

    func refreshBattery() {
        var b = BatteryReader.read()
        // macOS's own verdict: asked rarely (one short Apple tool), off the main thread.
        if b.facts.hasBattery, Date().timeIntervalSince(officialHealthAt) > 6 * 3600 {
            officialHealthAt = Date()
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let h = BatteryReader.officialHealth()
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.officialHealth = h; self?.refreshBattery() } }
            }
        }
        // Developer test mode (app started with PERFLIMITER_DEV=1): the battery level and source can
        // be overridden so Optimize's real controls can be exercised without draining the battery.
        // Always shown as a test in the UI. Never active in a normal launch.
        if Self.devMode, let sim = UserDefaults.standard.string(forKey: "devSimulatedBattery")?.split(separator: ","), sim.count == 2, let p = Double(sim[0]) {
            b.facts.chargePercent = p; b.onAC = sim[1] == "ac"; b.isCharging = false; b.simulated = true
        }
        if let h = officialHealth {
            b.facts.condition = h.condition
            if let c = h.maxCapacityPercent { b.facts.maxCapacityPercent = c; b.capacitySource = "macOS System Information" }
        }
        battery = b
        batteryChanged()
    }

    var thermal: Thermal {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        default: return .critical
        }
    }

    // MARK: preview

    private func input(allowed: Set<OptimizeControl>) -> PolicyInput {
        PolicyInput(time: ProcessInfo.processInfo.systemUptime, batteryPercent: battery.facts.hasBattery ? battery.facts.chargePercent : nil,
                    onAC: battery.onAC || !battery.facts.hasBattery, thermal: thermal, gpuSustained: gpuBusySeconds >= 15, allowed: allowed)
    }

    /// What Optimize would do right now with the ticked controls. Changes nothing.
    var optimizePreview: Decision {
        var scratch = PolicyState()
        return Policy.evaluate(input(allowed: optimizeAllowed), state: &scratch)
    }

    func setOptimizeAllowed(_ c: OptimizeControl, _ on: Bool) {
        if on { optimizeAllowed.insert(c) } else { optimizeAllowed.remove(c) }
        if optimizeOn { optimizeDropped.remove(c); optimizeTick(force: true) }
    }

    // MARK: start / stop

    func startOptimize() {
        guard helperReachable, !optimizeAllowed.isEmpty, !optimizeOn else { return }
        // Remember the manual slider positions; they come back when Optimize ends.
        if UserDefaults.standard.data(forKey: Self.snapshotKey) == nil { UserDefaults.standard.set(config.json(), forKey: Self.snapshotKey) }
        optimizeOn = true
        optimizeDropped = []; optimizeApplied = nil; optimizeBrightness = nil
        policyState = PolicyState(); pauseUntil = nil; pauseUntilUnplugged = false; optimizePause = nil
        note("Optimize started with: \(optimizeAllowed.map(Self.name).sorted().joined(separator: ", ")).")
        // Start from "no limits": the manual sliders must not apply for even a moment.
        config.linked = false; config.cpuLevel = 100; config.gpuLevel = 100; config.lowPowerModeAtOrBelow = nil; config.automatic = true
        if config.enabled { applyNow(); optimizeTick(force: true) } else { setEnabled(true) }
    }

    /// Ends Optimize bookkeeping. Releasing and restoring is done by the caller (Off / take-over).
    func endOptimize() {
        guard optimizeOn else { return }
        optimizeOn = false; optimizePause = nil; pauseUntil = nil; pauseUntilUnplugged = false
        optimizeApplied = nil; optimizeBrightness = nil; optimizeDecision = nil
        note("Optimize stopped.")
    }

    /// Puts the manual slider positions back after Optimize (also after a crash during Optimize).
    @discardableResult
    func restoreManualSlidersIfNeeded() -> Bool {
        guard !config.enabled, !optimizeOn, let d = UserDefaults.standard.data(forKey: Self.snapshotKey), let snap = LimitConfig.from(d) else { return false }
        UserDefaults.standard.removeObject(forKey: Self.snapshotKey)
        config.linked = snap.linked; config.cpuLevel = snap.cpuLevel; config.gpuLevel = snap.gpuLevel
        config.lowPowerModeAtOrBelow = snap.lowPowerModeAtOrBelow; config.automatic = nil
        pushConfigQuietly()
        return true
    }

    /// A slider was moved by hand while Optimize was running: the person takes over.
    func takeOverFromOptimize() {
        config.automatic = nil
        guard optimizeOn else { return }
        endOptimize()
        if let d = UserDefaults.standard.data(forKey: Self.snapshotKey), let snap = LimitConfig.from(d) {
            config.lowPowerModeAtOrBelow = snap.lowPowerModeAtOrBelow
            UserDefaults.standard.removeObject(forKey: Self.snapshotKey)
        }
        syncUserControls()
        note("You moved a limit yourself — Optimize is off and your manual limits apply.")
    }

    // MARK: pause

    enum PauseKind { case fifteenMinutes, untilUnplugged, untilResumed }
    func pauseOptimize(_ kind: PauseKind) {
        guard optimizeOn else { return }
        switch kind {
        case .fifteenMinutes: pauseUntil = Date().addingTimeInterval(15 * 60); optimizePause = "Paused for 15 minutes"
        case .untilUnplugged: pauseUntilUnplugged = true; optimizePause = "Paused until the charger is unplugged"
        case .untilResumed: optimizePause = "Paused until you resume"
        }
        note("\(optimizePause!). Optimize's temporary changes were released.")
        apply(OptimizeTarget(), reasons: [])
    }
    func resumeOptimize() {
        guard optimizeOn, optimizePause != nil else { return }
        optimizePause = nil; pauseUntil = nil; pauseUntilUnplugged = false
        note("Optimize resumed.")
        optimizeTick(force: true)
    }
    /// The person lets Optimize manage a control again after taking it back.
    func resumeControl(_ c: OptimizeControl) {
        optimizeDropped.remove(c)
        if c == .brightness { resumeBrightnessField() }
        optimizeApplied = nil
        optimizeTick(force: true, byHand: true)    // this one request is the person's own word
    }

    static let devMode = ProcessInfo.processInfo.environment["PERFLIMITER_DEV"] == "1"
    /// Developer test mode only: lets a test script press Start / Off.
    private func runDevCommand() {
        guard Self.devMode, let cmd = UserDefaults.standard.string(forKey: "devOptimizeCommand") else { return }
        UserDefaults.standard.removeObject(forKey: "devOptimizeCommand")
        switch cmd {
        case "start": startOptimize()
        case "off": setEnabled(false)
        case "pause": pauseOptimize(.untilResumed)
        case "resume": resumeOptimize()
        default: break
        }
    }

    // MARK: the loop

    func optimizeTick(force: Bool = false, byHand: Bool = false) {
        runDevCommand()
        guard optimizeOn, config.enabled, helperReachable else { return }
        if let until = pauseUntil, Date() >= until { resumeOptimize(); return }
        if pauseUntilUnplugged, !battery.onAC { resumeOptimize(); return }

        // A control the person changed by hand leaves Optimize until they resume it.
        for f in (helperStatus?.fields ?? []) + userFields where f.state == .userOverride {
            let c: OptimizeControl? = f.key.field == "gpu.cap" ? .gpuCap : f.key.field == "power.mode" ? .lowPowerMode : f.key.field == "display.brightness" ? .brightness : nil
            if let c, optimizeAllowed.contains(c), !optimizeDropped.contains(c) {
                optimizeDropped.insert(c)
                note("\(Self.name(c)): you changed it yourself, so Optimize let go of it. Resume it on the Optimize page when you want.")
            }
        }

        let d = Policy.evaluate(input(allowed: optimizeAllowed.subtracting(optimizeDropped)), state: &policyState)
        optimizeDecision = d
        if let a = d.announce { note(a) }
        guard optimizePause == nil else { return }

        var t = OptimizeTarget()
        var reasons: [String] = []
        for a in d.actions {
            guard let v = a.value else { continue }
            switch a.control {
            case .gpuCap: t.gpuLevel = Int(v); reasons.append("GPU limited to \(Int(v)) % (\(a.reason)). Trade-off: \(a.tradeoff)")
            case .lowPowerMode: t.lowPower = true; reasons.append("Low Power Mode on (\(a.reason)). Trade-off: \(a.tradeoff)")
            case .brightness: t.brightness = v; reasons.append("Brightness at most \(Int(v)) % (\(a.reason)). Trade-off: \(a.tradeoff)")
            }
        }
        if force || t != optimizeApplied { apply(t, reasons: reasons, byHand: byHand) }
    }

    private func apply(_ t: OptimizeTarget, reasons: [String], byHand: Bool = false) {
        let was = optimizeApplied
        optimizeApplied = t
        var c = config
        c.linked = false; c.cpuLevel = 100
        c.gpuLevel = t.gpuLevel ?? 100
        c.lowPowerModeAtOrBelow = t.lowPower ? 100 : nil
        // Automatic requests never take back a control the person changed; a Resume click may.
        c.automatic = byHand ? nil : true
        let helperChanged = c != config || was == nil
        config = c
        if helperChanged { applyNow() }
        optimizeBrightness = t.brightness
        syncUserControls()
        if t != was {
            if reasons.isEmpty { if was != nil, was != OptimizeTarget() { note("Optimize released its changes: \(optimizeDecision?.why ?? "")") } }
            else { for r in reasons { note(r) } }
        }
    }

    // MARK: helpers

    static func name(_ c: OptimizeControl) -> String {
        switch c {
        case .gpuCap: return "GPU limit"
        case .brightness: return "Display brightness"
        case .lowPowerMode: return "Low Power Mode"
        }
    }
    func note(_ text: String) {
        optimizeLog.append(CoreEvent(time: Date(), key: nil, text: text))
        logEvent(.mode, (battery.simulated ? "TEST MODE — " : "") + text)
        if optimizeLog.count > 60 { optimizeLog.removeFirst(optimizeLog.count - 60) }
    }
    func openBatterySettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") { NSWorkspace.shared.open(u) }
    }
}
