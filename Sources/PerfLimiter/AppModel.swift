// AppModel.swift — state shared by the menu-bar popover and the settings window.
import Foundation
import SwiftUI
import ServiceManagement
import PerfLimiterShared

struct History {
    var values: [Double] = []
    let capacity = 90
    mutating func push(_ v: Double) {
        values.append(v)
        if values.count > capacity { values.removeFirst(values.count - capacity) }
    }
    var last: Double { values.last ?? 0 }
}

@MainActor
final class AppModel: ObservableObject {
    // Live telemetry
    @Published var sample = TelemetrySample()
    @Published var cpuHistory = History()
    @Published var gpuHistory = History()
    @Published var aneHistory = History()
    @Published var cpuPowerHistory = History()
    @Published var gpuPowerHistory = History()
    @Published var tempHistory = History()
    @Published var memHistory = History()
    @Published var systemPowerHistory = History()
    @Published var topProcesses: [ProcessUsage] = []
    let chip = ChipInfo.current

    // Helper
    @Published var helperInstalled = HelperInstaller.isInstalled
    @Published var helperReachable = false
    @Published var helperStatus: HelperStatus?
    @Published var installing = false
    @Published var installMessage = ""
    @Published var helperOutdated = false

    // Editable configuration (mirrors the helper's once connected)
    @Published var config = LimitConfig()
    @Published var applying = false
    @Published var calibrating = false
    @Published var calibrationMessage = ""
    // UI state (kept here: the Command Line Tools SDK lacks the @State macro plugin)
    @Published var showDetails = false
    @Published var pm = ""
    @Published var loadingPM = false
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var settingsTab = "general"
    @Published var showTopApps = false
    /// What the menu bar shows while limits are off: "icon", "cpu" or "cpugpu".
    /// The "Buy me a beer" button in the menu-bar window. Turning it off is permanent until turned back on.
    @Published var showSupportButton = UserDefaults.standard.object(forKey: "showSupportButton") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showSupportButton, forKey: "showSupportButton") }
    }
    @Published var menuBarStyle = UserDefaults.standard.string(forKey: "menuBarStyle") ?? "icon" {
        didSet { UserDefaults.standard.set(menuBarStyle, forKey: "menuBarStyle") }
    }
    let donation = DonationModel()
    private let top = TopProcesses()

    let helper = HelperClient()
    private let localMonitor = TelemetryMonitor()
    private var timer: Timer?
    private var heartbeatTimer: Timer?
    private var applyWork: DispatchWorkItem?
    private var syncedFromHelper = false

    init() {
        helper.onDisconnect = { [weak self] in
            self?.helperReachable = false
        }
        // First run: start at login so the app (and its failsafe heartbeat) is back after a restart.
        // The helper itself is a LaunchDaemon and reapplies limits at boot even before login.
        if !UserDefaults.standard.bool(forKey: "didSetupLoginItem") {
            UserDefaults.standard.set(true, forKey: "didSetupLoginItem")
            if SMAppService.mainApp.status != .enabled { try? SMAppService.mainApp.register() }
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.beat() }
        }
        beat()
        refreshStatus()
        helperOutdated = helperInstalled && !HelperInstaller.bundledHelperVersionMatches
    }

    // MARK: telemetry

    private func tick() {
        if helperReachable {
            helper.telemetry { [weak self] s in
                guard let self else { return }
                if let s { self.ingest(s) } else { self.ingest(self.localMonitor.sample()) }
            }
        } else {
            ingest(localMonitor.sample())
        }
        let sec = Int(Date().timeIntervalSince1970)
        if sec % 3 == 0 { refreshStatus() }
        if sec % 2 == 0 { topProcesses = top.sample(limit: 5) }
    }

    private func ingest(_ s: TelemetrySample) {
        sample = s
        cpuHistory.push(s.cpuUsage)
        gpuHistory.push(s.gpuUsage)
        aneHistory.push(s.aneActivity)
        cpuPowerHistory.push(s.cpuPowerW)
        gpuPowerHistory.push(s.gpuPowerW)
        tempHistory.push(s.socTempC)
        memHistory.push(s.memTotalGB > 0 ? s.memUsedGB / s.memTotalGB : 0)
        systemPowerHistory.push(s.systemPowerW)
    }

    private func beat() {
        helperInstalled = HelperInstaller.isInstalled
        guard helperInstalled else { helperReachable = false; return }
        helper.heartbeat { [weak self] ok in
            guard let self else { return }
            let was = self.helperReachable
            self.helperReachable = ok
            if ok && !was { self.refreshStatus() }
        }
    }

    func refreshStatus() {
        guard helperInstalled else { return }
        helper.status { [weak self] s in
            guard let self, let s else { return }
            self.helperStatus = s
            self.helperReachable = true
            if !self.syncedFromHelper || !self.applying && self.applyWork == nil {
                // Adopt the helper's truth unless the user is mid-edit.
                if !self.syncedFromHelper || self.config != s.config { self.config = s.config }
                self.syncedFromHelper = true
            }
        }
    }

    // MARK: editing

    var isLimiting: Bool { config.enabled }

    // Every setter below ignores calls that change nothing. SwiftUI controls (sliders, pickers,
    // number fields) can report their current value again while redrawing; without this guard
    // that echo would push the app's whole config and overwrite newer settings in the helper
    // (seen in testing: a `plctl set` undone 2 s later by the open app).

    func setEnabled(_ on: Bool) {
        guard on != config.enabled else { return }
        config.enabled = on
        if on { scheduleApply(immediate: true) } else { releaseNow() }
    }

    func setCPU(_ v: Int) {
        guard LimitConfig.clampLevel(v) != config.cpuLevel || (config.linked && config.gpuLevel != config.cpuLevel) else { return }
        config.cpuLevel = LimitConfig.clampLevel(v)
        if config.linked { config.gpuLevel = config.cpuLevel }
        if config.enabled { scheduleApply() } else { pushConfigQuietly() }
    }
    func setGPU(_ v: Int) {
        guard LimitConfig.clampLevel(v) != config.gpuLevel else { return }
        config.gpuLevel = LimitConfig.clampLevel(v)
        if config.linked { config.cpuLevel = config.gpuLevel }
        if config.enabled { scheduleApply() } else { pushConfigQuietly() }
    }
    func setLinked(_ on: Bool) {
        guard on != config.linked else { return }
        config.linked = on
        if on { config.gpuLevel = config.cpuLevel }
        if config.enabled { scheduleApply(immediate: true) } else { pushConfigQuietly() }
    }
    func update(_ change: (inout LimitConfig) -> Void) {
        var c = config
        change(&c)
        guard c != config else { return }
        config = c
        if config.enabled { scheduleApply() } else { pushConfigQuietly() }
    }

    /// Store preferences in the helper even while limits are off.
    private func pushConfigQuietly() {
        guard helperReachable else { return }
        var c = config; c.enabled = false
        helper.apply(c) { [weak self] s in if let s { self?.helperStatus = s } }
    }

    private func scheduleApply(immediate: Bool = false) {
        applyWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.applyNow() }
        }
        applyWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (immediate ? 0 : 0.35), execute: work)
    }

    private func applyNow() {
        applyWork = nil
        guard helperReachable else { return }
        applying = true
        helper.apply(config) { [weak self] s in
            guard let self else { return }
            self.applying = false
            if let s { self.helperStatus = s }
        }
    }

    private func releaseNow() {
        applyWork?.cancel(); applyWork = nil
        guard helperReachable else { return }
        applying = true
        helper.releaseAll { [weak self] s in
            guard let self else { return }
            self.applying = false
            if let s { self.helperStatus = s; self.config.enabled = s.config.enabled }
            self.pushConfigQuietly()
        }
    }

    // MARK: helper install

    func installHelper() {
        installing = true
        installMessage = "Waiting for administrator approval…"
        HelperInstaller.install { [weak self] ok, out in
            guard let self else { return }
            self.installing = false
            self.installMessage = ok ? "Helper installed." : (out.contains("-128") ? "Cancelled." : "Install failed: \(out)")
            self.helperInstalled = HelperInstaller.isInstalled
            self.helperOutdated = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.beat(); self.refreshStatus() }
        }
    }

    func uninstallHelper() {
        installing = true
        installMessage = "Restoring defaults and removing the helper…"
        HelperInstaller.uninstall { [weak self] ok, out in
            guard let self else { return }
            self.installing = false
            self.installMessage = ok ? "Helper removed. macOS manages performance." : (out.contains("-128") ? "Cancelled." : "Uninstall failed: \(out)")
            self.helperInstalled = HelperInstaller.isInstalled
            self.helperReachable = false
            self.helperStatus = nil
            self.config.enabled = false
        }
    }

    // MARK: launch at login

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            calibrationMessage = "Launch at login: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: GPU calibration

    /// Runs a 6-second full-GPU load with the GPU cap removed and stores the peak power as "100 %".
    func calibrateGPU() {
        guard helperReachable, !calibrating else { return }
        calibrating = true
        calibrationMessage = "Measuring full GPU power for 6 seconds…"
        let restore = config
        var probe = config
        probe.gpuLevel = 100
        if probe.linked { probe.linked = false }
        helper.apply(probe) { [weak self] _ in
            guard let self else { return }
            let burner = GPUBurner()
            burner.start()
            var peak = 0.0
            var ticks = 0
            Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { t in
                Task { @MainActor in
                    ticks += 1
                    if ticks > 2 { peak = max(peak, self.sample.gpuPowerW) }
                    if ticks >= 12 {
                        t.invalidate()
                        burner.stop()
                        let ref = peak > 5 ? (peak).rounded() : restore.gpuReferenceWatts
                        var c = restore
                        c.gpuReferenceWatts = ref
                        self.config = c
                        self.calibrating = false
                        self.calibrationMessage = peak > 5 ? String(format: "Full GPU load drew %.0f W. That is now 100 %%.", peak)
                                                           : "Could not measure GPU power; kept \(Int(ref)) W."
                        self.helper.apply(c) { s in if let s { self.helperStatus = s } }
                    }
                }
            }
        }
    }

    func mechanism(_ id: String) -> MechanismStatus? { helperStatus?.mechanisms.first { $0.id == id } }
}
