// AppsExample.swift: the Apps views with invented data, for documentation pictures and layout checks.
//
//   PERFLIMITER_SNAPSHOT_DIR=<dir> PERFLIMITER_APPS=example .build/release/PerfLimiter
//
// Nothing here is read from this Mac and nothing is sent to the helper (HelperClient.readOnly).
import SwiftUI
import AppKit
import PerfLimiterShared

@MainActor
enum AppsExample {
    private static func id(_ n: Int32) -> ProcessIdentity { ProcessIdentity(pid: n, startSec: 1000 + UInt64(n), startUsec: 0) }
    private static func app(_ n: Int32, _ name: String, _ cores: Double?, _ mb: Double, gpu: Double? = nil, members: Int = 1, lock: String? = nil, background: Bool = false) -> AppListItem {
        var i = AppListItem(id: id(n), name: name, bundleID: "org.example." + name.lowercased().replacingOccurrences(of: " ", with: "-"), path: "/Example/\(name).app")
        i.cores = cores; i.footprint = UInt64(mb * 1e6); i.gpu = gpu; i.members = members; i.measured = members; i.lock = lock; i.background = background; return i
    }
    /// A plain tile with a letter: no real app's icon is shown.
    private static func tile(_ name: String) -> NSImage {
        let hues: [Double] = [0.08, 0.33, 0.55, 0.62, 0.75, 0.92, 0.45], h = hues[name.unicodeScalars.reduce(0) { $0 + Int($1.value) } % hues.count]
        return NSImage(size: NSSize(width: 64, height: 64), flipped: false) { r in
            NSColor(hue: h, saturation: 0.45, brightness: 0.62, alpha: 1).setFill(); NSBezierPath(roundedRect: r.insetBy(dx: 5, dy: 5), xRadius: 13, yRadius: 13).fill()
            let t = NSAttributedString(string: String(name.prefix(1)), attributes: [.font: NSFont.systemFont(ofSize: 32, weight: .semibold), .foregroundColor: NSColor.white]), s = t.size()
            t.draw(at: NSPoint(x: (64 - s.width) / 2, y: (64 - s.height) / 2)); return true
        }
    }

    /// An invented minute: busier before the budget, then around the target, never perfectly flat.
    private static func trace(_ i: AppListItem, managed: Bool, end: Double) -> AppHistory {
        var x = AppHistory()
        for s in 0...60 {
            let k = Double(s), phase = Double(i.id.pid)
            let wobble: Double = sin(k * 1.7 + phase) * 0.06 + sin(k * 0.6) * 0.05
            let before: Double = !managed ? 1 : s < 26 ? 1.75 : s < 28 ? 1.25 : 1
            let cores: Double? = i.cores.map { max(0, $0 * before * (1 + wobble)) }
            let bytes: Double = Double(i.footprint ?? 0) * (0.93 + 0.07 * k / 60)
            x.add(.init(t: end - 60 + k, cores: cores, bytes: bytes))
        }
        return x
    }

    static func fill(_ apps: AppsModel, chosen: Int32?, warned: Bool = false, state: AppRuleState = .holding, note: String? = nil, rules: Bool = true) {
        let n = 16, t = 5000.0
        var chrome = app(1, "Browser", 1.42, warned ? 4120 : 3860, gpu: 38, members: 11), export = app(2, "Video Export", 0.49, 1210, gpu: 212, members: 2), code = app(6, "Code Editor", 0.31, 1940, members: 9)
        chrome.pinned = true; code.partial8()
        let items = [chrome, export, app(3, "Notes", 0.02, 145), app(4, "Music", 0.05, 310), app(5, "Mail", 0.01, 420, members: 3), code, app(7, "Photo Studio", 0.88, 2750, gpu: 95, members: 3),
                     app(8, "Terminal", 0.03, 190, lock: "Protected, because slowing it down could lock you out of the Mac or a running shell."), app(9, "Calendar", nil, 160),
                     app(10, "Finder", 0.01, 230, lock: "Part of macOS. It is shown, never slowed down."), app(11, "sync agent", 0.0, 24, lock: "A background process, not an app. It is shown for information.", background: true)]
        func budget(_ c: Double) -> CPUBudget { try! CPUBudget.make(c, .cores, logicalCPUs: n).get() }
        func managed(_ i: AppListItem, _ c: Double, _ alert: MemoryAlertRule?) -> ManagedApp {
            let target = AppTarget(main: i.id, bundleID: i.bundleID), r = AppRule(target: target, budget: budget(c)); var m = ManagedApp(target: target, name: i.name, path: i.path)
            m.rule = r; m.alert = alert; m.before = .init(); var s = AppRuleStatus(id: r.id, target: target, state: state); s.requestedCores = c; s.effectiveCores = state == .limitedByMac ? c * 0.6 : c; s.useCores = i.cores; s.useSeconds = 10; s.members = i.members; m.status = s; return m
        }
        var m = [chrome.id: managed(chrome, 1.5, MemoryAlertRule(threshold: .bytes(4_000_000_000))), export.id: managed(export, 0.5, nil)]
        if let note { m[chrome.id]!.last = m[chrome.id]!.rule; m[chrome.id]!.rule = nil; m[chrome.id]!.status = nil; m[chrome.id]!.note = note }
        if !rules { m = [:] }
        var h: [ProcessIdentity: AppHistory] = [:]
        for i in items { h[i.id] = trace(i, managed: m[i.id]?.rule != nil, end: t) }
        var shown = items; for k in shown.indices { shown[k].budget = m[shown[k].id]?.rule != nil; shown[k].alert = m[shown[k].id]?.alert != nil }
        for i in items { apps.icons[i.path] = tile(i.name) }
        typealias Part = (id: ProcessIdentity, name: String, cores: Double?, bytes: UInt64?, controllable: Bool)
        var parts: [Part] = []
        func part(_ name: String, _ cores: Double, _ mb: Int) { parts.append((id(100 + Int32(parts.count)), name, cores, UInt64(mb) * 1_000_000, true)) }
        if chosen == 1 {
            part("Browser", 0.21, 640); part("Browser Helper (GPU)", 0.17, 410)
            let use: [Double] = [0.42, 0.24, 0.16, 0.11, 0.05, 0.02, 0.01, 0]
            for (k, u) in use.enumerated() { part("Browser Helper (Renderer)", u, 480 - 38 * k) }
            part("Browser Helper", 0.03, 60)
        }
        apps.fill(items: shown, managed: m, warnings: warned ? [MemoryWarning(id: chrome.id, name: chrome.name, limit: 4_000_000_000, bytes: 4_120_000_000)] : [], history: h,
                  parts: parts, now: t, selected: chosen.map(id))
    }

    static func run(_ model: AppModel, into dir: String, _ render: (AnyView, String, Bool) -> Void) {
        let apps = model.apps
        func mac(helper: Bool) {
            var s = TelemetrySample(); s.cpuUsage = 0.21; s.gpuUsage = 0.24; s.totalCores = 16; s.onlineCores = 16; s.cpuPowerW = 7.8; s.gpuPowerW = 6.1; s.socPowerW = 14.6; s.systemPowerW = 24; s.pClusterMHz = 2900; s.eClusterMHz = 1700; s.gpuMHz = 720; s.socTempC = 49
            s.memUsedGB = 24; s.memTotalGB = 48; s.dramPowerW = 0.7; s.fanRPM = [0, 0]; s.batteryPercent = 0.8; s.onAC = true
            model.sample = s; model.cpuHistory = History(); model.gpuHistory = History(); model.aneHistory = History()
            for x in 0..<90 { let v: Double = 0.2 + 0.08 * sin(Double(x) * 0.35); model.cpuHistory.push(v); model.gpuHistory.push(v + 0.03); model.aneHistory.push(0) }
            model.config = LimitConfig(); model.helperInstalled = helper; model.helperReachable = helper; model.helperOutdated = false; model.reminderText = nil
            var st = HelperStatus(); st.appBudgets = 1; st.overclockAvailable = true; model.helperStatus = helper ? st : nil
        }
        func window(_ name: String, _ w: CGFloat = 860, _ h: CGFloat = 640, dark: Bool = true, size: DynamicTypeSize = .large) { render(AnyView(AppsWindow(apps: apps).frame(width: w, height: h).dynamicTypeSize(size)), name, dark) }
        for dark in [true, false] {
            let t = dark ? "dark" : "light"
            mac(helper: true); fill(apps, chosen: nil); render(AnyView(PopoverView().environmentObject(model)), "apps-menu-\(t)", dark)
            fill(apps, chosen: 1); window("apps-editor-\(t)", 860, 1040, dark: dark)
            fill(apps, chosen: nil); window("apps-list-\(t)", dark: dark)
        }
        mac(helper: true); fill(apps, chosen: nil, warned: true); render(AnyView(PopoverView().environmentObject(model)), "apps-menu-alert", true)
        fill(apps, chosen: 1, warned: true); window("apps-alert")
        fill(apps, chosen: 8); window("apps-protected")
        fill(apps, chosen: 1, state: .limitedByMac); window("apps-mac-limit"); fill(apps, chosen: 1, note: "The time you chose is over."); window("apps-ended")
        fill(apps, chosen: 7); apps.draft.cpuOn = true; apps.draft.cpuText = "0.05"; apps.draft.memoryOn = true; apps.draft.memoryText = "4"; window("apps-mistakes", 860, 1000)
        fill(apps, chosen: nil); window("apps-narrow-list", 400, 560); fill(apps, chosen: 1); window("apps-narrow-detail", 400, 700)
        mac(helper: false); fill(apps, chosen: 7, rules: false); render(AnyView(AppsWindow(apps: apps).frame(width: 860, height: 640)), "apps-no-helper", true)
        render(AnyView(PopoverView().environmentObject(model)), "apps-menu-no-helper", true)
    }
}
private extension AppListItem { mutating func partial8() { measured = 8 } }
