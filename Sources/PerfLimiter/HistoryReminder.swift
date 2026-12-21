// HistoryReminder.swift — connects the history store and the charge reminder to the app.
import Foundation
import AppKit
import UserNotifications
import PerfLimiterShared

extension AppModel {
    /// History is read-only in snapshot and developer test runs, so nothing simulated is ever saved
    /// and two copies of the app never write the same file.
    static let historyWritable = ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_DIR"] == nil && !devMode && !measureMode

    // MARK: history

    func loadHistory() {
        history.retentionDays = historyRetentionDays
        historyFiles.load(into: history, now: Date())
        lastEventSeen = Date()
    }
    func flushHistory() { if Self.historyWritable { historyFiles.flush(history) } }

    func record(_ s: TelemetrySample) {
        var v: [HistoryMetric: Double] = [.cpuUsage: s.cpuUsage * 100, .gpuUsage: s.gpuUsage * 100, .cpuPower: s.cpuPowerW, .gpuPower: s.gpuPowerW]
        // 0 means "this Mac did not report it" for these three — leave them out instead of storing a false zero.
        if s.systemPowerW > 0 { v[.systemPower] = s.systemPowerW }
        if s.memTotalGB > 0 { v[.memoryUsed] = s.memUsedGB }
        if s.socTempC > 0 { v[.temperature] = s.socTempC }
        if battery.facts.hasBattery, !battery.simulated, let p = battery.facts.chargePercent { v[.batteryCharge] = p }
        history.add(HistorySample(time: Date(), values: v))
    }

    func logEvent(_ kind: HistoryEvent.Kind, _ text: String, at time: Date = Date()) {
        history.log(HistoryEvent(time: time, kind: kind, text: text))
    }

    /// One note per slider adjustment (not one per step), so "What changed?" shows who moved a limit.
    func noteSliderChange() {
        sliderNoteWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.logEvent(.mode, "Sliders moved in PerfLimiter: CPU \(self.config.cpuLevel) %, GPU \(self.config.effectiveGPU) %" + (self.config.enabled ? "." : " (limits are off, so nothing was applied)."))
            }
        }
        sliderNoteWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }

    /// Called after every battery reading (about every 15 s): events, the daily health record, the reminder.
    func batteryChanged() {
        let b = battery
        if !b.simulated, b.facts.hasBattery {
            if let was = lastOnAC, was != b.onAC {
                let p = b.facts.chargePercent.map { " at \(Int($0.rounded())) %" } ?? ""
                logEvent(.charger, b.onAC ? "Power adapter connected\(p)." : "Running on battery\(p).")
            }
            lastOnAC = b.onAC
            if officialHealth != nil {
                let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
                if let note = history.recordBatteryDay(day: f.string(from: Date()), cycles: b.facts.cycleCount, maxCapacityPercent: b.facts.maxCapacityPercent) {
                    batteryNote = note; logEvent(.note, note)
                }
            }
        }
        let th = thermal
        if let was = lastThermal, was != th {
            logEvent(.thermal, th == .nominal ? "macOS reports normal thermal conditions again." : "macOS reports thermal pressure (\(th)). macOS manages cooling; PerfLimiter added no limit for it.")
        }
        lastThermal = th
        // What the writers reported since last time (applied, restored, "you changed …").
        let fresh = ((helperStatus?.events ?? []) + userCoreEvents).filter { $0.time > lastEventSeen }.sorted { $0.time < $1.time }
        // "Off (…)" from the writers repeats what the app or the helper already noted in plain words.
        for e in fresh where !e.text.hasPrefix("Off (") { logEvent(e.text.hasPrefix("You changed") ? .userOverride : .change, e.text, at: e.time) }
        if let last = fresh.last { lastEventSeen = last.time }
        evaluateReminder()
    }

    func setHistoryRetention(_ days: Int) {
        historyRetentionDays = days
        history.retentionDays = days
    }
    func purgeHistory() {
        if Self.historyWritable { historyFiles.purge(history) } else { history.purge() }
        historyRevision += 1
    }
    func exportHistory() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "PerfLimiter-history.csv"
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try history.exportCSV().write(to: url, atomically: true, encoding: .utf8); exportNote = "Saved \(url.lastPathComponent)." }
        catch { exportNote = "Could not save the file: \(error.localizedDescription)" }
    }
    var historyStorageLine: String {
        let kb = Double(historyFiles.bytesOnDisk) / 1024
        let size = kb < 1 ? "nothing" : kb < 1024 ? String(format: "%.0f KB", kb) : String(format: "%.1f MB", kb / 1024)
        return "\(history.storedMinutes) minutes kept · \(size) on disk"
    }

    // MARK: hardware

    func refreshFans() {
        let f = Fans.driver.all
        if f != fans { fans = f }
    }
    func refreshHardware() {
        refreshFans()
        hardware = HardwareInventory.scan(chip: chip, fans: fans)
    }
    /// nil = macOS manages the fans. Applies while PerfLimiter is on; saved otherwise.
    func setFanRPM(_ requested: Int?) {
        // Never ask for more or less than every fan can do.
        var rpm = requested
        if let r = requested, let lo = fans.map(\.minRPM).max(), let hi = fans.map(\.maxRPM).min(), hi > lo {
            rpm = Int(min(hi.rounded(.down), max(lo.rounded(.up), Double(r))))
        }
        guard rpm != config.fanRPM else { return }
        update { $0.fanRPM = rpm }
        // One note per adjustment, not one per slider step.
        sliderNoteWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.logEvent(.mode, self.config.fanRPM.map { "Fixed fan speed set to \($0) RPM" + (self.config.enabled ? "." : " (saved; applies when PerfLimiter is on).") } ?? "Fans handed back to macOS.")
            }
        }
        sliderNoteWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }

    // MARK: charge reminder

    var reminderConfig: ChargeReminderConfig { ChargeReminderConfig(enabled: chargeReminderOn, target: chargeReminderTarget) }

    /// Switched by the person in Settings. Turning it on asks macOS for permission to notify.
    func setChargeReminder(_ on: Bool) {
        chargeReminderOn = on
        if on { ReminderNotifier.shared.request { [weak self] s in self?.notificationStatus = s } }
        evaluateReminder()
    }
    func evaluateReminder() {
        var st = reminderState
        let text = ChargeReminder.evaluate(percent: battery.facts.hasBattery ? battery.facts.chargePercent : nil, onAC: battery.onAC,
                                           time: Date().timeIntervalSince1970, config: reminderConfig, state: &st)
        if st != reminderState { reminderState = st }
        if !st.showing, reminderText != nil { reminderText = nil }
        guard var text else { return }
        if battery.simulated { text = "TEST MODE (simulated level) — " + text }
        reminderText = text
        logEvent(.reminder, text)
        if Self.devMode { FileHandle.standardError.write(Data("DEV reminder fired: \(text)\n".utf8)) }
        if !battery.simulated { ReminderNotifier.shared.post(text) }
    }
    func snoozeReminder(_ minutes: Double = 30) {
        ChargeReminder.snooze(minutes: minutes, time: Date().timeIntervalSince1970, state: &reminderState)
        reminderText = nil
        logEvent(.reminder, "Charge reminder snoozed for \(Int(minutes)) minutes.")
    }
    func dismissReminder() {
        ChargeReminder.dismiss(state: &reminderState)
        reminderText = nil
    }
    var reminderStatusLine: String {
        ChargeReminder.status(percent: battery.facts.hasBattery ? battery.facts.chargePercent : nil, onAC: battery.onAC,
                              time: Date().timeIntervalSince1970, config: reminderConfig, state: reminderState)
    }
    func refreshNotificationStatus() { ReminderNotifier.shared.status { [weak self] s in self?.notificationStatus = s } }
}

/// macOS notifications for the reminder. Permission is asked only when the person switches the
/// reminder on. Without permission the reminder still appears inside PerfLimiter's menu-bar panel.
final class ReminderNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ReminderNotifier()
    /// The notification system needs a real app bundle; a bare test binary has none.
    static let available = Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.hasSuffix(".app")
        && ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_DIR"] == nil && !AppModel.measureMode

    func setUp() {
        guard Self.available else { return }
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        let snooze = UNNotificationAction(identifier: "snooze", title: "Snooze 30 min", options: [])
        c.setNotificationCategories([UNNotificationCategory(identifier: "charge", actions: [snooze], intentIdentifiers: [], options: [])])
    }
    private static func words(_ s: UNAuthorizationStatus) -> String {
        switch s {
        case .authorized, .provisional: return "allowed"
        case .denied: return "off"
        default: return "notAsked"
        }
    }
    func status(_ done: @escaping @MainActor (String) -> Void) {
        guard Self.available else { DispatchQueue.main.async { MainActor.assumeIsolated { done("unavailable") } }; return }
        UNUserNotificationCenter.current().getNotificationSettings { s in
            let w = Self.words(s.authorizationStatus)
            DispatchQueue.main.async { MainActor.assumeIsolated { done(w) } }
        }
    }
    func request(_ done: @escaping @MainActor (String) -> Void) {
        guard Self.available else { status(done); return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in self.status(done) }
    }
    func post(_ text: String) {
        guard Self.available else { return }
        let c = UNUserNotificationCenter.current()
        c.getNotificationSettings { s in
            guard s.authorizationStatus == .authorized || s.authorizationStatus == .provisional else { return }
            let content = UNMutableNotificationContent()
            content.title = "Charge reminder"
            content.body = text
            content.categoryIdentifier = "charge"
            c.add(UNNotificationRequest(identifier: "charge-reminder", content: content, trigger: nil))
        }
    }
    // Show the banner even while PerfLimiter's own panel is open.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let snooze = response.actionIdentifier == "snooze"
        DispatchQueue.main.async { MainActor.assumeIsolated { if snooze { Shared.model.snoozeReminder() } else { Shared.model.dismissReminder() } } }
        completionHandler()
    }
}
