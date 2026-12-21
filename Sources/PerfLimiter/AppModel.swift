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
    /// True while the menu-bar panel is on screen. A hidden panel draws nothing.
    @Published var panelVisible = false
    /// Last measured height of the menu-bar panel, so the empty stand-in has the same size.
    var panelHeight: CGFloat = 620
    /// Picture-rendering runs draw into off-screen windows: always draw there.
    let alwaysDraw = ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_DIR"] != nil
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
    /// Optional brightness ceiling (percent) while PerfLimiter is on. Off unless chosen.
    @Published var brightnessCeilingOn = UserDefaults.standard.bool(forKey: "brightnessCeilingOn") {
        didSet { UserDefaults.standard.set(brightnessCeilingOn, forKey: "brightnessCeilingOn"); syncUserControls() }
    }
    @Published var brightnessCeiling = UserDefaults.standard.object(forKey: "brightnessCeiling") as? Double ?? 55 {
        didSet { UserDefaults.standard.set(brightnessCeiling, forKey: "brightnessCeiling"); syncUserControls() }
    }
    @Published var userFields: [FieldStatus] = []

    // Battery (read-only)
    @Published var battery = BatteryReader.read()
    var officialHealth: (condition: BatteryCondition, maxCapacityPercent: Double?)?
    var officialHealthAt = Date.distantPast

    // Optimize — off until started by hand; never resumes by itself at launch.
    @Published var optimizeOn = false
    /// The controls the person approved for Optimize. Empty on a clean install.
    @Published var optimizeAllowed: Set<OptimizeControl> = Set((UserDefaults.standard.stringArray(forKey: "optimizeAllowed") ?? []).compactMap(OptimizeControl.init)) {
        didSet { UserDefaults.standard.set(optimizeAllowed.map(\.rawValue).sorted(), forKey: "optimizeAllowed") }
    }
    @Published var optimizeDecision: Decision?
    @Published var optimizeLog: [CoreEvent] = []
    /// Non-nil while paused: what the pause is waiting for, in words.
    @Published var optimizePause: String?
    var pauseUntil: Date?
    var pauseUntilUnplugged = false
    var policyState = PolicyState()
    var gpuBusySeconds = 0
    /// Controls the person took back while Optimize was running.
    @Published var optimizeDropped: Set<OptimizeControl> = []
    var optimizeApplied: OptimizeTarget?
    var optimizeBrightness: Double?

    // History — numbers only, on this Mac only.
    let history = HistoryStore()
    let historyFiles: HistoryFiles = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PerfLimiter")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return HistoryFiles(directory: dir.path)
    }()
    @Published var historyRetentionDays = UserDefaults.standard.object(forKey: "historyRetentionDays") as? Int ?? 7 {
        didSet { UserDefaults.standard.set(historyRetentionDays, forKey: "historyRetentionDays") }
    }
    @Published var historyMetric = HistoryMetric.systemPower
    @Published var historyRange = HistoryRange.hour
    @Published var historyRevision = 0
    @Published var historyHover: Int?
    @Published var confirmPurgeHistory = false
    @Published var exportNote: String?
    @Published var batteryNote: String?
    var lastOnAC: Bool?
    var lastThermal: Thermal?
    var lastEventSeen = Date()
    var userCoreEvents: [CoreEvent] { userCore.events }
    var sliderNoteWork: DispatchWorkItem?

    // Hardware page
    @Published var fans: [FanInfo] = []
    @Published var hardware: [HardwareItem] = []

    // Charge reminder — a reminder, never a charge limit.
    @Published var chargeReminderOn = UserDefaults.standard.bool(forKey: "chargeReminderOn") {
        didSet { UserDefaults.standard.set(chargeReminderOn, forKey: "chargeReminderOn") }
    }
    @Published var chargeReminderTarget = UserDefaults.standard.object(forKey: "chargeReminderTarget") as? Double ?? 70 {
        didSet { UserDefaults.standard.set(chargeReminderTarget, forKey: "chargeReminderTarget"); evaluateReminder() }
    }
    @Published var reminderState = ChargeReminderState()
    @Published var reminderText: String?
    /// "allowed", "off", "notAsked" or "unavailable".
    @Published var notificationStatus = "notAsked"
    /// Changes made in the user's own session (display) go through the same kind of writer as the
    /// helper's, with their own journal in the user's Library — never through root.
    private let userCore: ControlCoordinator = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PerfLimiter")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return ControlCoordinator(adapters: [BuiltinBrightnessAdapter()], store: FileJournalStore(path: dir.appendingPathComponent("journal.json").path))
    }()
    private var userToken: SessionToken?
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
        startUserControls()
        loadHistory()
        refreshHardware()
        ReminderNotifier.shared.setUp()
        refreshNotificationStatus()
        refreshBattery()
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
        if sec % 3 == 0 { refreshStatus(); observeUserControls(); refreshFans() }
        gpuBusySeconds = sample.gpuUsage > 0.5 ? min(gpuBusySeconds + 1, 600) : 0
        if sec % 15 == 0 || (optimizeOn && sec % 5 == 0) { refreshBattery(); optimizeTick() }
        if sec % 300 == 0 { flushHistory() }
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
        record(s)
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
                if self.syncedFromHelper, self.config.enabled, !s.config.enabled, !s.lastEvent.isEmpty {
                    self.logEvent(.change, "Switched off outside the app: " + s.lastEvent)
                }
                if !self.syncedFromHelper || self.config != s.config { self.config = s.config }
                // The helper switched off by itself (CLI, expired authorization): the display follows.
                if !self.config.enabled {
                    if self.optimizeOn { self.endOptimize() }
                    self.syncUserControls()
                    self.restoreManualSlidersIfNeeded()
                }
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
        guard on else { endOptimize(); logEvent(.mode, "Turned off — PerfLimiter handed back everything it had changed."); releaseNow(); return }
        if !optimizeOn { logEvent(.mode, "Manual limits turned on (CPU \(config.cpuLevel) %, GPU \(config.gpuLevel) %).") }
        // Turning management on is an explicit act: it opens a new session in the helper.
        // Everything sent later carries that session's number; after Off the number is dead,
        // so a late timer or callback cannot switch anything back on.
        guard helperReachable else { config.enabled = false; return }
        applying = true
        helper.beginSession(minutes: 2) { [weak self] gen in
            guard let self else { return }
            guard gen != 0, self.config.enabled else { self.applying = false; self.config.enabled = false; self.refreshStatus(); return }
            self.config.session = gen
            self.applyNow()
            self.syncUserControls()
            if self.optimizeOn { self.optimizeTick(force: true) }
        }
    }

    func setCPU(_ v: Int) {
        guard LimitConfig.clampLevel(v) != config.cpuLevel || (config.linked && config.gpuLevel != config.cpuLevel) else { return }
        takeOverFromOptimize()
        config.cpuLevel = LimitConfig.clampLevel(v)
        if config.linked { config.gpuLevel = config.cpuLevel }
        noteSliderChange()
        if config.enabled { scheduleApply() } else { pushConfigQuietly() }
    }
    func setGPU(_ v: Int) {
        guard LimitConfig.clampLevel(v) != config.gpuLevel else { return }
        takeOverFromOptimize()
        config.gpuLevel = LimitConfig.clampLevel(v)
        if config.linked { config.cpuLevel = config.gpuLevel }
        noteSliderChange()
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
    func pushConfigQuietly() {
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

    func applyNow() {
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
        config.session = nil
        restoreUserControls(reason: "off")
        guard helperReachable else { return }
        applying = true
        helper.releaseAll { [weak self] s in
            guard let self else { return }
            self.applying = false
            if let s { self.helperStatus = s; self.config.enabled = s.config.enabled }
            if !self.restoreManualSlidersIfNeeded() { self.pushConfigQuietly() }
        }
    }

    /// Restore actions (also reachable while a chart or the rest of the window fails).
    func retryRestore() { helper.retryRestore { [weak self] s in if let s { self?.helperStatus = s } } }
    func giveUpRestore(_ key: FieldKey) { helper.giveUpRestore(key) { [weak self] s in if let s { self?.helperStatus = s } } }

    /// One line that says who is managing the Mac right now. Never an all-clear while a restore is pending.
    var managerLine: String {
        guard let st = helperStatus else { return "Managed by macOS" }
        let pending = st.restorePending
        if !pending.isEmpty { return "Restore pending — \(pending.map(\.title).joined(separator: ", "))" }
        let owned = (st.fields ?? []).filter { $0.state == .applied }
        if optimizeOn {
            if let p = optimizePause { return "Optimize — \(p.lowercased())" }
            return "Optimize · \(optimizeDecision?.band.rawValue.capitalized ?? "starting")" + (owned.isEmpty ? " — nothing changed" : " — " + owned.map(\.title).joined(separator: ", "))
        }
        if st.applied { return owned.isEmpty ? "PerfLimiter is on — nothing changed yet" : "PerfLimiter manages: " + owned.map(\.title).joined(separator: ", ") }
        return "Managed by macOS"
    }

    // MARK: user-session controls (display)

    /// Launch: undo anything a previous run of the app left behind, before anything else.
    func startUserControls() {
        if HelperClient.readOnly { return }       // a picture-rendering run changes nothing
        userCore.start(); userFields = userCore.status()
    }

    /// Applies or releases the brightness ceiling to match the switches. Only while PerfLimiter is on.
    func syncUserControls() {
        if HelperClient.readOnly { return }       // a picture-rendering run changes nothing
        if config.enabled {
            if userToken == nil || !userCore.isCurrent(userToken!) { userToken = userCore.beginSession() }
            if let t = userToken {
                if optimizeOn {
                    // Automatic: never takes back a brightness the person changed by hand.
                    if let b = optimizeBrightness { _ = userCore.apply(BuiltinBrightnessAdapter.key, .number(b), token: t) }
                    else if userCore.records.contains(where: { $0.key == BuiltinBrightnessAdapter.key }) { userCore.releaseField(BuiltinBrightnessAdapter.key) }
                } else if brightnessCeilingOn {
                    userCore.resume(BuiltinBrightnessAdapter.key)       // a new choice in the app is the latest word
                    _ = userCore.apply(BuiltinBrightnessAdapter.key, .number(brightnessCeiling), token: t)
                } else { userCore.releaseField(BuiltinBrightnessAdapter.key) }
            }
        } else if userCore.mode == .managing { restoreUserControls(reason: "off") }
        userFields = userCore.status()
    }
    func resumeBrightnessField() { userCore.resume(BuiltinBrightnessAdapter.key) }
    func restoreUserControls(reason: String) {
        if HelperClient.readOnly { return }       // a picture-rendering run changes nothing
        userCore.turnOff(reason: reason); userToken = nil
        userFields = userCore.status()
    }
    /// A manual brightness change wins: noticed here, never fought.
    private func observeUserControls() {
        guard userCore.mode == .managing else { return }
        if !userCore.observe().isEmpty { userFields = userCore.status() }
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
