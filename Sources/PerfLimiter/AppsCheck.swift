// AppsCheck.swift — developer self-test of app budgets and memory alerts with the installed helper.
//
// Started only with PERFLIMITER_APPSCHECK=<log file>. It fills in the editor and calls what its
// buttons call, in the order a person would. It only ever chooses the throwaway apps LabA and LabB
// from scripts/lab, never another app, and never switches Mac-wide limits on. It writes what the app
// shows; scripts/lab/installed.py writes what the test apps really got.
// PERFLIMITER_APPSCHECK_END=hold leaves two budgets set, so the caller can check a quit, a crash or plctl.
import AppKit
import UserNotifications
import PerfLimiterShared

@MainActor
enum AppsCheck {
    private static let logPath = ProcessInfo.processInfo.environment["PERFLIMITER_APPSCHECK"]
    private static let hold = ProcessInfo.processInfo.environment["PERFLIMITER_APPSCHECK_END"] == "hold"
    private static let clock: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f }()

    private static func write(_ line: String) {
        guard let logPath, let data = "\(clock.string(from: Date())) \(line)\n".data(using: .utf8) else { return }
        if let h = FileHandle(forWritingAtPath: logPath) { h.seekToEndOfFile(); h.write(data); try? h.close() }
        else { FileManager.default.createFile(atPath: logPath, contents: data) }
    }
    private static func lab(_ a: AppsModel, _ n: String) -> AppListItem? { a.items.first { $0.bundleID == "com.perflimiter.lab.\(n)" } }
    private static func note(_ m: AppModel, _ label: String) {
        func one(_ n: String) -> String {
            guard let i = lab(m.apps, n) else { return "\(n.uppercased()) not running" }
            let x = m.apps.managed[i.id], s = x?.status
            return "\(n.uppercased()) budget \(x?.rule.map { String($0.budget.value) } ?? "-") state \(s?.state.rawValue ?? "-") measured \(s?.useCores.map { String(format: "%.2f", $0) } ?? "-") members \(s?.members ?? 0) memory \(i.footprint.map { "\($0 / 1_000_000) MB" } ?? "-") note “\(x?.note ?? "")”"
        }
        write("\(label): \(one("a")) | \(one("b")) | \(m.apps.budgetCount) budgets, \(m.apps.alertCount) alerts, \(m.apps.warnings.count) warnings, Mac limits \(m.config.enabled ? "on" : "off"), “\(m.apps.summary(macLimited: m.config.enabled) ?? "")”")
    }
    /// The editor, filled in and applied.
    private static func apply(_ m: AppModel, _ n: String, cores: String?, alertMB: String? = nil, seconds: Double? = nil) {
        guard let i = lab(m.apps, n) else { write("\(n) is not in the list"); return }
        m.apps.select(i.id)
        m.apps.draft.cpuOn = cores != nil; if let cores { m.apps.draft.cpuUnit = .cores; m.apps.draft.cpuText = cores }
        m.apps.draft.memoryOn = alertMB != nil; if let alertMB { m.apps.draft.memoryUnit = .megabytes; m.apps.draft.memoryText = alertMB; m.apps.draft.hold = 5 }
        m.apps.draft.seconds = seconds
        m.apps.apply()
    }

    static func start(_ m: AppModel) {
        guard logPath != nil, !HelperClient.readOnly else { return }
        Task { @MainActor in
            func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
            let warned = UserDefaults.standard.object(forKey: "apps.warned")
            defer { if warned == nil { UserDefaults.standard.removeObject(forKey: "apps.warned") } }
            await pause(4); m.apps.openWindow(); await pause(5)
            guard m.apps.helperCanBudget, !m.config.enabled, m.apps.managed.isEmpty, lab(m.apps, "a") != nil, lab(m.apps, "b") != nil else {
                write("NOT RUN: needs the new helper, Mac limits off, no app managed, and LabA and LabB running. \(m.apps.helperNote ?? "")"); write("DONE"); return
            }
            if hold { apply(m, "a", cores: "0.5"); apply(m, "b", cores: "0.5"); await pause(9); note(m, "two budgets"); write("HOLDING"); return }
            note(m, "start")
            apply(m, "a", cores: "1.5"); write("STEP A 1.5"); await pause(13); note(m, "A 1.5")
            apply(m, "b", cores: "0.5", alertMB: "200"); write("STEP B 0.5 and alert at 200 MB"); await pause(13); note(m, "B 0.5")
            if let i = lab(m.apps, "a") { m.apps.release(i.id) }; write("STEP release A"); await pause(9); note(m, "A released, B stays")
            apply(m, "a", cores: "1.0", seconds: 10); write("STEP A 1.0 for 10 seconds"); await pause(8); note(m, "A 1.0, timed"); await pause(9); note(m, "after the 10 seconds")
            write("STEP wait for the memory alert"); var left = 90.0
            while m.apps.warnings.isEmpty, left > 0 { await pause(0.5); left -= 0.5 }
            note(m, "memory alert"); await pause(2)
            let c = UNUserNotificationCenter.current(), allowed = await c.notificationSettings().authorizationStatus.rawValue
            let mine = await c.deliveredNotifications().filter { $0.request.content.categoryIdentifier == "memory" }
            write("notification permission \(allowed) (2 = allowed), delivered by macOS: \(mine.map { "“\($0.request.content.title): \($0.request.content.body)”" })")
            m.apps.releaseAllBudgets(); m.apps.turnOffAllAlerts(); write("STEP release all"); await pause(8); note(m, "everything released")
            c.removeDeliveredNotifications(withIdentifiers: mine.map(\.request.identifier))
            write("DONE")
        }
    }
}
