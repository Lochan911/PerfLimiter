// AppModel.swift — state shared by the menu-bar popover and the settings window.
import Foundation
import SwiftUI
import ServiceManagement
import Combine
import PerfLimiterCore
import PerfLimiterShared

/// What the menu-bar item shows. Kept apart from AppModel so the item is redrawn only when
/// this actually changes: redrawing it once a second cost more than everything else the idle
/// app did (profiled: over half of its CPU time with all windows closed).
struct MenuBarContent: Equatable {
    var symbol = "gauge.with.dots.needle.67percent"
    var text: String?
    var bold = false
}
@MainActor final class MenuBarState: ObservableObject {
    @Published var content = MenuBarContent()
}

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
    let chip = ChipInfo.current

    // Helper
    /// How tall the menu-bar panel may get. A first guess; the panel itself reports the real value of its screen.
    @Published var panelRoom: CGFloat = (NSScreen.main?.visibleFrame.height ?? 900) - 12
    @Published var helperInstalled = HelperInstaller.isInstalled
    @Published var helperReachable = false
    @Published var helperStatus: HelperStatus?
    @Published var installing = false
    @Published var installMessage = ""
    @Published var helperOutdated = false
    /// Statuses in a row that a living helper sent and this app could not read.
    @Published var helperUnreadable = 0
    /// "Not now" for one version of the helper. The next version asks again.
    @Published var helperUpdateLater = UserDefaults.standard.string(forKey: "helperUpdateLater") == PL.helperVersion {
        didSet { if !HelperClient.readOnly { UserDefaults.standard.set(helperUpdateLater ? PL.helperVersion : "", forKey: "helperUpdateLater") } }
    }
    var helperAccess: HelperAccess { .now(installed: helperInstalled, answering: helperReachable, unreadable: helperUnreadable, current: !helperOutdated) }

    // Editable configuration (mirrors the helper's once connected)
    @Published var config = LimitConfig()
    @Published var applying = false
    @Published var calibrating = false
    @Published var calibrationMessage = ""
    // UI state (kept here: the Command Line Tools SDK lacks the @State macro plugin)
    @Published var showDetails = false
    /// True while the menu-bar panel is on screen. A hidden panel draws nothing.
    @Published var panelVisible = false { didSet { if panelVisible != oldValue { visibilityChanged() } } }
    /// True while the settings window is on screen. Hidden, it draws nothing either.
    @Published var settingsVisible = false { didSet { if settingsVisible != oldValue { visibilityChanged() } } }
    let menuBar = MenuBarState()
    /// Asks the always-present menu-bar item to open the settings window (it owns the SwiftUI action).
    let openSettingsRequests = PassthroughSubject<Void, Never>()
    private var menuBarSink: AnyCancellable?
    /// PERFLIMITER_MEASURE=1: a second, passive copy for overhead measurements. It reads like
    /// the real app but changes nothing: no helper commands, no history file, no notifications.
    nonisolated static let measureMode = ProcessInfo.processInfo.environment["PERFLIMITER_MEASURE"] == "1"
    /// Last measured height of the menu-bar panel, so the empty stand-in has the same size.
    var panelHeight: CGFloat = 620
    var panelDrawn = CGSize.zero          // what the panel really draws; only read by PanelCheck
    /// Picture-rendering runs draw into off-screen windows: always draw there.
    let alwaysDraw = ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_DIR"] != nil
    @Published var pm = ""
    @Published var loadingPM = false
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var settingsTab = "general"
    /// The warning in front of Overclock is open.
    @Published var overclockAsking = false
    let extraBrightness = ExtraBrightness()
    let deviceCheck = DeviceCheck()
    let aiPage = AIPage()
    private var boostSink: AnyCancellable?, checkSink: AnyCancellable?
    /// The fan choice to go back to when Overclock ends.
    var fansBeforeOverclock: (one: Int?, each: [Int]?) = (nil, nil)
    var gpuMemoryBeforeOverclock: Int?
    /// When the GPU memory setting last changed: programs older than this still see the old value.
    @Published var gpuMemoryChangedAt: Date?
    var gpuMemoryNote: DispatchWorkItem?
    /// The hardware check is running: it drives the helper by itself, so nothing here interferes.
    @Published var checking = false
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
    /// What the Mac's own controller calls each fan (read once; nil where it gives no name).
    private(set) lazy var fanControllerNames: [String?] = (0..<chip.fanCount).map { Fans.controllerName($0) }
    /// "More settings" under the fan control is open.
    @Published var fanMoreShown = false
    /// Left and right are shown the other way round (the Mac does not say which fan is which).
    @Published var fanSidesSwapped = UserDefaults.standard.bool(forKey: "fan.sidesSwapped") {
        didSet { UserDefaults.standard.set(fanSidesSwapped, forKey: "fan.sidesSwapped") }
    }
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
    /// Running apps, their budgets and alerts (AppsModel.swift).
    private(set) lazy var apps = AppsModel(app: self)

    let helper = HelperClient()
    private let localMonitor = TelemetryMonitor()
    private var timer: Timer?
    private var heartbeatTimer: Timer?
    var applyWork: DispatchWorkItem?
    /// A session for the fans alone is being opened (see `startFansAlone`).
    var fanSessionStarting = false
    private var syncedFromHelper = false

    init() {
        helper.onDisconnect = { [weak self] in
            self?.helperReachable = false
            self?.apps.helperGone()
        }
        // First run: start at login so the app (and its failsafe heartbeat) is back after a restart.
        // The helper itself is a LaunchDaemon and reapplies limits at boot even before login.
        if !UserDefaults.standard.bool(forKey: "didSetupLoginItem") {
            UserDefaults.standard.set(true, forKey: "didSetupLoginItem")
            if SMAppService.mainApp.status != .enabled { try? SMAppService.mainApp.register() }
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer?.tolerance = 0.1                     // lets macOS line this timer up with others
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.beat() }
        }
        heartbeatTimer?.tolerance = 0.5
        menuBarSink = objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.updateMenuBar() }
        }
        extraBrightness.stopReason = { [weak self] in
            guard let self else { return nil }
            let f = self.battery.facts
            return self.dimmingReason ?? BoostRule.stopReason(thermal: ProcessInfo.processInfo.thermalState, onAC: self.battery.onAC || !f.hasBattery, batteryPercent: f.chargePercent)
        }
        extraBrightness.log = { [weak self] in self?.logEvent(.mode, $0) }
        extraBrightness.recover()
        boostSink = extraBrightness.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        checkSink = deviceCheck.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        FanCheck.start(self)        // developer self-test; does nothing unless PERFLIMITER_FANCHECK is set
        PanelCheck.start(self)      // the panel's window; needs PERFLIMITER_PANELCHECK in measuring mode
        AppsCheck.start(self)       // the same for app budgets; needs PERFLIMITER_APPSCHECK
        if Self.measureMode, ProcessInfo.processInfo.environment["PERFLIMITER_OPEN"] == "panel" {
            // The real panel only opens for a real click (macOS 27 ignores a simulated one), so the
            // same view, on the same live model, is put in an ordinary window to measure its cost.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let w = NSWindow(contentViewController: NSHostingController(rootView: PopoverView().environmentObject(self)))
                    w.title = "PerfLimiter panel (measuring)"
                    w.isReleasedWhenClosed = false
                    w.setFrameTopLeftPoint(NSPoint(x: 40, y: (NSScreen.main?.visibleFrame.maxY ?? 900) - 40))
                    w.orderFrontRegardless()
                    self.measureWindow = w
                }
            }
        }
        if Self.measureMode, let open = ProcessInfo.processInfo.environment["PERFLIMITER_OPEN"], open.hasPrefix("apps") {
            // "apps" = the list, "apps:first" = with the busiest app chosen. Only counts are printed, no names.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in MainActor.assumeIsolated { self?.apps.openWindow() } }
            if open == "apps:first" { DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in MainActor.assumeIsolated { self?.apps.select(self?.apps.windowOrder.first) } } }
        }
        if Self.measureMode, let open = ProcessInfo.processInfo.environment["PERFLIMITER_OPEN"], open.hasPrefix("settings") {
            let tab = open.split(separator: ":").dropFirst().first.map(String.init) ?? "general"
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                MainActor.assumeIsolated { self?.settingsTab = tab; self?.openSettingsRequests.send() }
            }
            // A copy started from a shell is not the active app, so macOS creates the window
            // without showing it. Put it on screen so the measurement is of a visible window.
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                MainActor.assumeIsolated {
                    for w in NSApp.windows where w.styleMask.contains(.titled) { w.orderFrontRegardless() }
                }
            }
            // PERFLIMITER_THEN=minimize|close: what the window costs once it is out of sight.
            if let then = ProcessInfo.processInfo.environment["PERFLIMITER_THEN"] {
                DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
                    MainActor.assumeIsolated {
                        for w in NSApp.windows where w.isVisible && w.styleMask.contains(.titled) {
                            if then == "minimize" { w.miniaturize(nil) } else { w.close() }
                        }
                    }
                }
            }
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

    private var measureTicks = 0
    private var measureWindow: NSWindow?
    private var measureSince = Date()

    private func tick() {
        if apps.example { return }                  // example pictures show no reading of this Mac
        if Self.measureMode {
            // Proof that the readings keep coming once a second while nothing is on screen.
            measureTicks += 1
            let dt = Date().timeIntervalSince(measureSince)
            if dt >= 30 {
                FileHandle.standardError.write(Data(String(format: "MEASURE: %d readings in %.1f s, panel %@, settings %@\n", measureTicks, dt,
                                                           panelVisible ? "open" : "closed", settingsVisible ? "open" : "closed").utf8))
                FileHandle.standardError.write(Data(("MEASURE: " + apps.countsForTest + "\n").utf8))
                measureTicks = 0; measureSince = Date()
            }
        }
        if helperReachable {
            helper.telemetry { [weak self] s in
                guard let self else { return }
                if let s { self.ingest(s) } else { self.ingest(self.localMonitor.sample()) }
            }
        } else {
            ingest(localMonitor.sample())
        }
        let sec = Int(Date().timeIntervalSince1970)
        // Read only what somebody is looking at. Safety does not depend on any of this: the
        // helper checks its own limits, temperature and authorization by itself.
        let watching = panelVisible || settingsVisible
        if sec % 3 == 0 { observeUserControls() }
        if sec % ((watching || config.enabled || optimizeOn || heldAlone || overclockOn) ? 3 : 12) == 0 { refreshStatus() }
        if fansOnScreen, sec % 3 == 0 { refreshFans() }
        gpuBusySeconds = sample.gpuUsage > 0.5 ? min(gpuBusySeconds + 1, 600) : 0
        if sec % 15 == 0 || (optimizeOn && sec % 5 == 0) { refreshBattery(); optimizeTick() }
        if sec % 300 == 0 { flushHistory() }
        apps.tick()
    }

    /// The fan controls are visible (panel, or the Limits or Hardware page of Settings).
    private var fansOnScreen: Bool {
        chip.fanCount > 0 && (panelVisible || (settingsVisible && (settingsTab == "hardware" || settingsTab == "limits")))
    }

    /// A window opened or closed: bring what it shows up to date at once.
    private func visibilityChanged() {
        if panelVisible || settingsVisible { refreshStatus() }
        apps.menuVisible = panelVisible
        if fansOnScreen { refreshFans() }
    }

    private func updateMenuBar() {
        var c = MenuBarContent()
        if config.enabled && helperReachable {
            c.symbol = "gauge.with.dots.needle.33percent"
            c.text = config.linked ? "\(config.cpuLevel)%" : "\(config.cpuLevel)·\(config.gpuLevel)"
            c.bold = true
        } else if menuBarStyle != "icon" {
            c.text = menuBarStyle == "cpu" ? String(format: "%.0f%%", sample.cpuUsage * 100)
                : String(format: "%.0f·%.0f", sample.cpuUsage * 100, sample.gpuUsage * 100)
        }
        // A fixed fan speed held with the limits off still shows in the menu bar: PerfLimiter
        // is changing something.
        if !config.enabled, fanCustom, fansAloneAvailable, helperReachable { c.symbol = "fan" }
        else if !config.enabled, gpuMemoryCustom, helperReachable { c.symbol = "memorychip.fill" }
        if overclockOn, helperReachable { c.symbol = "flame.fill" }
        if c.symbol == MenuBarContent().symbol, apps.budgetCount > 0 { c.symbol = "gauge.with.dots.needle.33percent" }
        if !apps.warnings.isEmpty { c.symbol = "exclamationmark.triangle.fill" }
        if menuBar.content != c { menuBar.content = c }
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
        if apps.example { return }
        helperInstalled = HelperInstaller.isInstalled
        guard helperInstalled else { helperReachable = false; return }
        helper.heartbeat { [weak self] ok in
            guard let self else { return }
            let was = self.helperReachable
            self.helperReachable = ok && self.helperUnreadable < 2
            if ok { self.apps.helperAnswered() }
            if ok && !was { self.refreshStatus() }
        }
    }

    /// A budget or an alert was set, ended or fired.
    func appsChanged() { updateMenuBar() }

    /// Gives back what the Mac-wide controls changed. App budgets are their own control: while one
    /// is set only the rest is released; otherwise everything is, as always.
    func releaseMacControls(_ done: @escaping (HelperStatus?) -> Void) {
        guard apps.budgetCount > 0 else { helper.releaseAll(done); return }
        var c = config; c.enabled = false; c.session = nil; c.clearHeldRequests()
        helper.apply(c, done)
    }

    func refreshStatus() {
        guard helperInstalled, !apps.example else { return }
        helper.status { [weak self] s in
            guard let self else { return }
            guard let s else {
                if self.helperReachable || self.helperUnreadable > 0 { self.helperUnreadable = min(self.helperUnreadable + 1, 9) }
                if self.helperUnreadable >= 2, self.helperReachable { self.helperReachable = false }
                return
            }
            if self.helperUnreadable != 0 { self.helperUnreadable = 0 }
            if self.helperStatus != s { self.helperStatus = s }
            if !self.helperReachable { self.helperReachable = true }
            if self.checking { return }
            if !self.syncedFromHelper || !self.applying && self.applyWork == nil {
                // Adopt the helper's truth unless the user is mid-edit.
                if self.syncedFromHelper, self.config.enabled, !s.config.enabled, !s.lastEvent.isEmpty {
                    self.logEvent(.change, "Switched off outside the app: " + s.lastEvent)
                }
                if self.syncedFromHelper, self.fanCustom, !s.config.wantsFixedFans, !s.lastEvent.isEmpty {
                    self.logEvent(.change, "The fans are back with macOS: " + s.lastEvent)
                }
                if self.syncedFromHelper, self.overclockOn, !s.config.wantsOverclock {
                    self.fansBeforeOverclock = (nil, nil); self.gpuMemoryBeforeOverclock = nil
                    self.logEvent(.change, "Sustained performance ended: " + s.lastEvent)
                }
                if !self.syncedFromHelper || self.config != s.config { self.config = s.config }
                // The helper switched off by itself (CLI, expired authorization): the display follows.
                if !self.config.enabled {
                    if self.optimizeOn { self.endOptimize() }
                    self.syncUserControls()
                    self.restoreManualSlidersIfNeeded()
                }
                if !self.syncedFromHelper { self.syncedFromHelper = true; self.restoreGPUMemoryAtLaunch() }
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
        overclockAsking = false
        if on { forgetOverclock() }                     // the newest choice wins: limits end Overclock
        config.enabled = on
        guard on else {
            endOptimize()
            // The fans are their own control: a fixed speed chosen by hand stays when the CPU and
            // GPU limits are switched off, and the panel keeps showing it. Fans → Auto gives them back.
            guard heldAlone, helperReachable, config.session != nil else {
                logEvent(.mode, "Turned off — PerfLimiter handed back everything it had changed."); releaseNow(); return
            }
            logEvent(.mode, "Limits turned off — CPU and GPU are back with macOS. What you set to Custom (\(fanCustom ? "fans" : "")\(fanCustom && gpuMemoryCustom ? ", " : "")\(gpuMemoryCustom ? "GPU memory" : "")) stays until you set it to Auto.")
            applyWork?.cancel(); applyWork = nil
            restoreUserControls(reason: "off")
            if !restoreManualSlidersIfNeeded() { applyNow() }
            return
        }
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
        let newList = c.excludedApps != config.excludedApps
        config = c
        if config.enabled { scheduleApply() } else { pushConfigQuietly() }
        if newList { apps.exclusionsChanged() }
    }

    /// Store preferences in the helper even while limits are off.
    func pushConfigQuietly() {
        guard helperReachable else { return }
        var c = config; c.enabled = false
        helper.apply(c) { [weak self] s in if let s { self?.helperStatus = s } }
    }

    func scheduleApply(immediate: Bool = false) {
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

    func releaseNow() {
        applyWork?.cancel(); applyWork = nil
        config.session = nil
        restoreUserControls(reason: "off")
        guard helperReachable else { return }
        applying = true
        releaseMacControls { [weak self] s in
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
        if overclockOn { return "Sustained performance is on" + (owned.isEmpty ? "" : " — PerfLimiter holds: " + owned.map(\.title).joined(separator: ", ")) }
        if st.applied { return owned.isEmpty ? "PerfLimiter is on — nothing changed yet" : "PerfLimiter manages: " + owned.map(\.title).joined(separator: ", ") }
        // Limits off, fans held by themselves.
        if !owned.isEmpty { return "PerfLimiter holds: " + owned.map(\.title).joined(separator: ", ") + " — CPU and GPU are managed by macOS" }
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
        // Before dimming: Extra brightness ends first, so the brightness to go back to is the person's own.
        if extraBrightness.on, let why = dimmingReason { extraBrightness.stop(why) }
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
    var dimmingReason: String? {
        BoostRule.dimmingReason(limitsOn: config.enabled, ceilingOn: brightnessCeilingOn, optimizeOn: optimizeOn, optimizeDims: optimizeBrightness != nil)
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
            self.helperOutdated = self.helperInstalled && !HelperInstaller.bundledHelperVersionMatches      // still true after "Cancel"
            self.helperUnreadable = 0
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
        guard apps.budgetCount == 0 else { calibrationMessage = "Release all app budgets first (Apps window): they would change the measurement."; return }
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
