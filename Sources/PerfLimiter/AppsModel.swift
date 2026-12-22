// AppsModel.swift: the running apps, what they use, and the budgets and alerts set for them.
//
// Reading needs no helper and no special permission: it uses the numbers macOS gives to every
// program of the same user. It reads only while the list is on screen or an alert is on.
// CPU budgets are requests to the helper (Engine+Apps.swift). What the helper accepted and what
// was measured afterwards are kept apart and shown apart.
//
// Nothing here leaves the Mac, and no app name goes into a log.
import SwiftUI
import AppKit
import Security
import PerfLimiterShared

struct ManagedApp: Equatable {
    var target: AppTarget
    var name: String
    var path: String
    var rule: AppRule?
    /// The helper's last word on this rule.
    var status: AppRuleStatus?
    var sending = false
    /// Why the last request did not work, or why the budget ended.
    var note: String?
    /// The rule that ended or was refused, so it can be tried again.
    var last: AppRule?
    var seconds: Double?
    var alert: MemoryAlertRule?
    var alertEnds: Double?
    var alertState = MemoryAlertState()
    /// What was in force before the last Apply.
    var before: Before?
    struct Before: Equatable { var budget: CPUBudget?; var alert: MemoryAlertRule?; var seconds: Double? }
    /// The rule the helper last took. After a refusal this one is still in force.
    var accepted: AppRule?
    var hasBudget: Bool { rule != nil }
    /// Asked for, but the helper cannot hold it at the moment.
    var isFailing: Bool { rule != nil && status?.state == .failed }
}

struct MemoryWarning: Identifiable, Equatable { var id: ProcessIdentity; var name: String; var limit: UInt64; var bytes: UInt64 }

/// Kept between launches: a preference, never a live rule. No process numbers in it.
struct SavedApp: Codable, Equatable {
    var bundleID: String, name: String, path: String
    /// The app's own signing requirement. Only a signed app can be recognised again for sure.
    var requirement: String?
    var budget: CPUBudget?, alert: MemoryAlertRule?, seconds: Double?
    var automatic = false
}

@MainActor
final class AppsModel: ObservableObject {
    unowned let app: AppModel
    // what is shown
    @Published private(set) var items: [AppListItem] = []
    @Published private(set) var windowOrder: [ProcessIdentity] = []
    @Published private(set) var menuOrder: [ProcessIdentity] = []
    @Published private(set) var managed: [ProcessIdentity: ManagedApp] = [:]
    @Published private(set) var warnings: [MemoryWarning] = []
    @Published var filter = AppFilter.running { didSet { if filter != oldValue { reorder(); look() } } }
    @Published var sort = AppSort.cpu { didSet { reorder() } }
    @Published var search = "" { didSet { if search != oldValue { reorder() } } }
    @Published private(set) var selected: ProcessIdentity?
    @Published var draft = AppDraft()
    @Published var showProcesses = false
    @Published private(set) var parts: [(id: ProcessIdentity, name: String, cores: Double?, bytes: UInt64?, controllable: Bool)] = []
    @Published private(set) var history: [ProcessIdentity: AppHistory] = [:]
    @Published private(set) var ruleChangedAt: [ProcessIdentity: Double] = [:]
    @Published private(set) var pinned = Set(UserDefaults.standard.stringArray(forKey: "apps.pinned") ?? [])
    @Published private(set) var saved: [String: SavedApp] = [:]
    @Published var searchWanted = 0
    @Published private(set) var now = 0.0
    var menuVisible = false { didSet { if menuVisible != oldValue { visibilityChanged(menuVisible) } } }
    var windowVisible = false { didSet { if windowVisible != oldValue { visibilityChanged(windowVisible) } } }
    /// The pointer is over a list: rows stay where they are.
    var hovering = false

    let logicalCPUs = ProcessInfo.processInfo.activeProcessorCount
    let installed = ProcessInfo.processInfo.physicalMemory
    /// Example data for pictures: nothing real is read and nothing is sent.
    let example: Bool
    var icons: [String: NSImage] = [:]

    private let queue = DispatchQueue(label: "apps.sample", qos: .utility)
    private let sampler = Sampler()
    private var catalog: [Entry] = [], catalogAt = -Double.infinity
    private var looking = false, lookNumber = 0, sortedAt = -Double.infinity, tokens: [NSObjectProtocol] = []
    private var session: UInt64 = 0, revision: UInt64 = 0, beginning = false
    /// An answer was lost: what the helper still holds is not known until a new session has replaced it.
    private var unsure = false
    /// Since when an answer is overdue, and whether that is long enough to say so.
    private var waitingSince: Double?
    @Published private(set) var silent = false
    /// The helper answers signs of life at once, also while a fan keeps it busy for many seconds.
    /// Only when those stay away as well is it called silent.
    private var aliveAt = -Double.infinity
    static let patience = 6.0, longestSilence = 10.0
    func helperAnswered() { aliveAt = Self.clock() }
    private var baseDraft = AppDraft()
    private var window: NSWindow?
    private var ticks = 0

    struct Entry { var instance: AppInstance; var name: String; var bundleID: String; var background: Bool; var lock: String? }

    init(app: AppModel, example: Bool = HelperClient.readOnly && ProcessInfo.processInfo.environment["PERFLIMITER_APPS"] == "example") {
        self.app = app; self.example = example
        if example { return }
        if let d = UserDefaults.standard.data(forKey: "apps.saved"), let s = try? JSONDecoder().decode([String: SavedApp].self, from: d) { saved = s }
        let c = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            tokens.append(c.addObserver(forName: n, object: nil, queue: .main) { [weak self] note in
                let started = n == NSWorkspace.didLaunchApplicationNotification ? (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier : nil
                MainActor.assumeIsolated { self?.catalogAt = -.infinity; if let started { self?.launched(started) } }
            })
        }
        tokens.append(c.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { guard let self else { return }; for k in self.managed.keys { self.managed[k]!.alertState.interrupt() } }
        })
    }

    static func clock() -> Double { Double(ProcessTable.now()) / 1e9 }

    // MARK: what is true right now

    var budgetCount: Int { managed.values.filter(\.hasBudget).count }
    var alertCount: Int { managed.values.filter { $0.alert != nil }.count }
    var failingCount: Int { managed.values.filter(\.isFailing).count }
    /// The device check and the GPU calibration need a Mac nobody else is slowing down.
    private var measuring: Bool { app.checking || app.calibrating }
    var helperCanBudget: Bool { app.helperReachable && app.helperStatus?.appBudgets != nil && !silent && !measuring && !listTooLong }
    private var listTooLong: Bool { AppRuleBook.sendable(app.config.excludedApps) == nil }
    /// Why no budget can be set at the moment, or nil.
    var helperNote: String? {
        if helperCanBudget { return nil }
        if measuring { return "PerfLimiter is measuring this Mac. Set the budget when that is done." }
        if silent { return "The helper is not answering." }
        if listTooLong { return AppRuleBook.excludedTooLong + " Shorten it in Settings → Limits." }
        return app.helperInstalled ? (app.helperReachable ? "Update helper to apply app budgets." : "The helper is not answering.") : "Install the helper to apply app budgets."
    }
    /// "Mac limits off · 2 app budgets", or nil when no app is managed.
    func summary(macLimited: Bool) -> String? {
        guard budgetCount > 0 else { return nil }
        return "Mac limits \(macLimited ? "on" : "off") · " + AppText.count(budgetCount, "app budget", "app budgets") + (silent ? ", helper not answering" : failingCount > 0 ? ", \(failingCount) not working" : "")
    }
    func item(_ id: ProcessIdentity?) -> AppListItem? { id.flatMap { i in items.first { $0.id == i } } }
    var selectedItem: AppListItem? { item(selected) }
    var isDirty: Bool { draft != baseDraft }

    /// Numbers only: for the read-only measuring run.
    var countsForTest: String {
        let r = items.filter { !$0.background }
        return "apps window \(windowVisible ? "open" : "closed"), \(items.count) entries, \(r.count) running apps, \(r.filter { $0.cores != nil }.count) with CPU, \(r.filter { $0.footprint != nil }.count) with memory, \(r.filter { $0.gpu != nil }.count) with GPU time, \(items.filter(\.partial).count) partial, \(r.filter { $0.lock != nil }.count) protected, \(items.reduce(0) { $0 + $1.members }) processes"
    }

    // MARK: looking

    /// Once a second from the app's own timer.
    func tick() {
        ticks += 1; if example { return }
        let visible = menuVisible || windowVisible
        if visible { look() } else if alertCount > 0, ticks % 2 == 0 { look() }
        if session != 0, managed.values.contains(where: { $0.rule != nil }), ticks % (visible ? 1 : 3) == 0 { askHelper() }
        let late = Self.clock() - aliveAt > Self.longestSilence && (waitingSince.map { Self.clock() - $0 > Self.patience } ?? false)
        if late != silent { silent = late; app.appsChanged() }
        if unsure, !beginning, session == 0, app.helperReachable, ticks % 5 == 0 { push(automatic: true) }
        for (id, m) in managed { if let e = m.alertEnds, Self.clock() >= e { managed[id]!.alert = nil; managed[id]!.alertEnds = nil; clearWarning(id); drop(id) } }
    }

    private func visibilityChanged(_ on: Bool) {
        if on {
            look(); sortedAt = -.infinity
            // A second look soon after the first, so the first numbers appear at once.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in MainActor.assumeIsolated { self?.look() } }
        } else if !menuVisible, !windowVisible {
            history = history.filter { managed[$0.key]?.alert != nil }; parts = []
        }
    }

    private func refreshCatalog() {
        let t = Self.clock(); guard t - catalogAt > 10 else { return }
        catalogAt = t
        let excluded = Set(app.config.excludedApps), uid = getuid()
        var list: [Entry] = []
        for a in NSWorkspace.shared.runningApplications where a.processIdentifier > 0 && !a.isTerminated {
            guard let id = ProcessTable.identity(of: a.processIdentifier) else { continue }
            let exe = ProcessTable.path(a.processIdentifier), root = AppGrouping.bundlePath(ofMainExecutable: exe), name = a.localizedName ?? (exe as NSString).lastPathComponent
            var lock = Protected.reason(path: exe, name: (exe as NSString).lastPathComponent, bundleID: a.bundleIdentifier ?? "", excluded: excluded)
            if lock == nil, root == nil || a.bundleIdentifier == nil { lock = "This program is not packaged as a normal app, so its parts cannot be told apart safely." }
            list.append(Entry(instance: AppInstance(main: id, uid: uid, bundlePath: root ?? a.bundleURL?.path ?? exe), name: name, bundleID: a.bundleIdentifier ?? "",
                              background: a.activationPolicy != .regular, lock: lock))
        }
        // A helper app inside another app's bundle is part of that app, not one of its own.
        let roots = Set(list.map(\.instance.bundlePath))
        catalog = list.filter { e in !roots.contains { e.instance.bundlePath != $0 && e.instance.bundlePath.hasPrefix($0 + "/") } }
        let alive = Set(catalog.map(\.instance.main))
        for id in managed.keys where !alive.contains(id) { forget(id) }
        if let s = selected, !alive.contains(s) { selected = nil }
        history = history.filter { alive.contains($0.key) }
        let used = Set(catalog.map(\.instance.bundlePath)); icons = icons.filter { used.contains($0.key) }
    }

    func icon(_ path: String) -> NSImage {
        if let i = icons[path] { return i }
        let i = NSWorkspace.shared.icon(forFile: path); i.size = NSSize(width: 32, height: 32); icons[path] = i; return i
    }

    private func look() {
        guard !example, !looking else { return }
        refreshCatalog(); looking = true; lookNumber += 1
        let number = lookNumber, entries = catalog, wanted = selected, excluded = Protected.names.union(app.config.excludedApps), background = windowVisible && filter == .background
        let sampler = sampler
        queue.async { [weak self] in
            let r = sampler.look(entries.map(\.instance), detail: wanted, excluded: excluded, loose: background)
            DispatchQueue.main.async { MainActor.assumeIsolated { guard let self, number == self.lookNumber else { return }; self.looking = false; self.take(r, entries) } }
        }
    }

    private func take(_ r: Sampler.Result, _ entries: [Entry]) {
        now = r.at
        var copies: [String: Int] = [:], next: [AppListItem] = []
        for e in entries.sorted(by: { $0.instance.main.startedNoLaterThan($1.instance.main) && $0.instance.main != $1.instance.main }) {
            let id = e.instance.main, u = r.use[id], m = managed[id]
            guard let u, u.members > 0 else { continue }
            var i = AppListItem(id: id, name: e.name, bundleID: e.bundleID, path: e.instance.bundlePath)
            copies[e.bundleID + e.name, default: 0] += 1
            if let n = copies[e.bundleID + e.name], n > 1 { i.name += " (copy \(n))" }
            i.background = e.background; i.lock = e.lock; i.cores = u.cores; i.footprint = u.footprint; i.gpu = u.gpuMsPerSec
            i.members = u.members; i.measured = u.measured; i.unresolved = r.unresolved[id] ?? 0
            i.pinned = pinned.contains(e.bundleID); i.budget = m?.rule != nil; i.alert = m?.alert != nil; i.saved = saved[e.bundleID] != nil
            next.append(i)
            if let a = m?.alert {
                if managed[id]!.alertState.add(u.footprint.map { MemoryReading(bytes: $0, partial: i.partial) }, rule: a, installed: installed, now: r.at) { warn(id, u.footprint ?? 0) }
                if !managed[id]!.alertState.isWarning, warnings.contains(where: { $0.id == id }) { clearWarning(id) }
            }
            if menuVisible || windowVisible || m?.alert != nil { history[id, default: AppHistory()].add(.init(t: r.at, cores: u.cores, bytes: u.footprint.map(Double.init))) }
        }
        next += r.loose
        items = next; parts = r.parts
        let settled = next.contains { $0.cores != nil }
        // The order is renewed only while nobody points at or has chosen a row, and not all the time.
        if settled, !hovering, selected == nil, r.at - sortedAt > 5 { sortedAt = r.at; reorder() } else { windowOrder = AppList.keep(windowOrder, shown(), by: sort); updateMenu(fresh: menuOrder.isEmpty && settled) }
    }

    private func shown() -> [AppListItem] { items.filter { AppList.matches($0, filter, search) } }
    private func reorder() { windowOrder = AppList.order(shown(), by: sort); updateMenu(fresh: !hovering && items.contains { $0.cores != nil }) }

    /// Three rows for the menu: managed apps, then pinned ones, then the busiest.
    private func updateMenu(fresh: Bool) {
        let c = items.filter { !$0.background || $0.budget || $0.alert }, alive = Set(c.map(\.id))
        if !fresh { menuOrder = menuOrder.filter(alive.contains); if menuOrder.count >= min(3, c.count) { return } }
        let rank = { (i: AppListItem) in i.budget ? 0 : i.alert ? 1 : i.pinned ? 2 : 3 }
        let order = AppList.order(c, by: .cpu), by = Dictionary(uniqueKeysWithValues: c.map { ($0.id, rank($0)) })
        let best = order.enumerated().sorted { (by[$0.element]!, $0.offset) < (by[$1.element]!, $1.offset) }.map(\.element)
        menuOrder = fresh ? Array(best.prefix(3)) : Array((menuOrder + best.filter { !menuOrder.contains($0) }).prefix(3))
    }

    // MARK: choosing and editing

    func select(_ id: ProcessIdentity?) {
        guard id != selected else { return }
        selected = id; parts = []; loadDraft(); if id != nil { look() }
    }
    private func loadDraft() {
        guard let id = selected else { baseDraft = AppDraft(); draft = baseDraft; return }
        let m = managed[id]
        baseDraft = AppDraft(budget: m?.rule?.budget, alert: m?.alert, seconds: m?.seconds)
        if m?.alert == nil, let f = item(id)?.footprint {                     // a sensible number to start from; still switched off
            baseDraft.memoryText = AppText.number(max(500, (Double(f) * 1.5 / 5e8).rounded(.up) * 500))
        }
        draft = baseDraft
    }
    func cancelEdit() { draft = baseDraft }
    func togglePin(_ i: AppListItem) {
        guard !i.bundleID.isEmpty else { return }
        if pinned.remove(i.bundleID) == nil { pinned.insert(i.bundleID) }
        if !example { UserDefaults.standard.set(Array(pinned), forKey: "apps.pinned") }
        for k in items.indices { items[k].pinned = pinned.contains(items[k].bundleID) }
        reorder()
    }

    /// Applies what is in the editor to the chosen app.
    func apply() {
        guard let i = selectedItem, case .success(let c) = draft.check(logicalCPUs: logicalCPUs, installed: installed) else { return }
        if c.budget != nil, i.lock != nil || !helperCanBudget { return }
        guard set(i, budget: c.budget, alert: c.alert, seconds: draft.seconds) else { return }     // the editor keeps what was not applied
        baseDraft = draft
        if c.budget != nil { UserDefaults.standard.set(true, forKey: "apps.warned") }
    }

    /// False when nothing was changed.
    @discardableResult private func set(_ i: AppListItem, budget: CPUBudget?, alert: MemoryAlertRule?, seconds: Double?, undoable: Bool = true, automatic: Bool = false) -> Bool {
        if example { return false }
        var m = managed[i.id] ?? ManagedApp(target: AppTarget(main: i.id, bundleID: i.bundleID), name: i.name, path: i.path)
        if budget != nil, m.rule == nil, budgetCount >= AppRuleBook.maxRules { m.note = Self.full; managed[i.id] = m; mark(); return false }
        m.before = undoable ? .init(budget: m.rule?.budget, alert: m.alert, seconds: m.seconds) : nil
        m.note = nil; m.last = nil; m.seconds = seconds
        let had = m.rule
        if let budget {
            // A new choice gets a new id, so its time starts now and a late answer to the old one cannot be mistaken for it.
            if had?.budget != budget || had?.seconds != seconds || m.status?.state.isLive == false { m.rule = AppRule(target: m.target, budget: budget, seconds: seconds); m.status = nil; m.sending = true }
        } else { m.rule = nil; m.status = nil; m.sending = had != nil }
        if m.alert != alert {
            if let alert, m.alert != nil { m.alertState.thresholdChanged(to: alert, installed: installed, current: i.footprint) } else { m.alertState = MemoryAlertState() }
        }
        m.alert = alert; m.alertEnds = alert != nil ? seconds.map { Self.clock() + $0 } : nil
        managed[i.id] = m
        if alert == nil || !m.alertState.isWarning { clearWarning(i.id) }
        if alert != nil { ReminderNotifier.shared.request { [weak self] s in self?.app.notificationStatus = s } }
        ruleChangedAt[i.id] = Self.clock(); mark()
        if had != m.rule { push(automatic: automatic) } else { drop(i.id) }
        return true
    }
    private static let full = "At most \(AppRuleBook.maxRules) apps can have a budget at the same time. Release one first. Nothing was applied."
    func undo(_ id: ProcessIdentity) { if let b = managed[id]?.before, let i = item(id), b.budget == nil || b.budget == managed[id]?.rule?.budget || helperCanBudget { set(i, budget: b.budget, alert: b.alert, seconds: b.seconds, undoable: false); if selected == id { loadDraft() } } }
    func retry(_ id: ProcessIdentity) {
        guard let i = item(id), i.lock == nil, helperCanBudget, let r = managed[id]?.last ?? managed[id]?.rule else { return }
        if managed[id]!.rule == nil, budgetCount >= AppRuleBook.maxRules { managed[id]!.note = Self.full; mark(); return }
        managed[id]!.rule = AppRule(target: r.target, budget: r.budget, seconds: r.seconds); managed[id]!.sending = true; managed[id]!.note = nil; managed[id]!.last = nil; managed[id]!.status = nil
        ruleChangedAt[id] = Self.clock(); mark(); push(); if selected == id { loadDraft() }
    }
    /// Ends the budget of one app; its alert and every other app stay.
    func release(_ id: ProcessIdentity) {
        guard managed[id]?.rule != nil else { return }
        managed[id]!.rule = nil; managed[id]!.status = nil; managed[id]!.sending = true; managed[id]!.note = nil; managed[id]!.before = nil
        mark(); push(); if selected == id { loadDraft() }
    }
    func releaseAllBudgets() {
        for id in managed.keys where managed[id]!.rule != nil { managed[id]!.rule = nil; managed[id]!.status = nil; managed[id]!.sending = true; managed[id]!.note = nil }
        mark(); push(); if selected != nil { loadDraft() }
    }
    func turnOffAllAlerts() { for id in managed.keys { managed[id]!.alert = nil; managed[id]!.alertEnds = nil; clearWarning(id); drop(id) }; mark(); if selected != nil { loadDraft() } }

    private func mark() {
        for k in items.indices { let m = managed[items[k].id]; items[k].budget = m?.rule != nil; items[k].alert = m?.alert != nil; items[k].saved = saved[items[k].bundleID] != nil }
        windowOrder = AppList.keep(windowOrder, shown(), by: sort); updateMenu(fresh: !hovering); app.appsChanged()
    }
    private func drop(_ id: ProcessIdentity) { if let m = managed[id], m.rule == nil, m.alert == nil, !m.sending, m.note == nil, m.before == nil { managed[id] = nil }; mark() }
    /// The app quit: its alert ends here, its budget has already ended in the helper.
    private func forget(_ id: ProcessIdentity) { let had = managed[id]?.rule != nil; clearWarning(id); managed[id] = nil; ruleChangedAt[id] = nil; app.appsChanged(); if had { push() } }

    // MARK: the helper

    /// Sends the whole list. The newest list always wins; an answer to an older one changes nothing.
    private func push(automatic: Bool = false) {
        if example || beginning { return }
        let rules = managed.values.compactMap(\.rule)
        if session == 0 {
            if rules.isEmpty, !unsure { settle(); return }
            beginning = true; wait()
            app.helper.beginAppRules(automatic: automatic) { [weak self] s, why in
                guard let self, self.beginning else { return }
                self.beginning = false; self.heard()
                if s == 0 { self.failAll(why.isEmpty ? "The helper did not answer." : why); return }
                // A new session starts empty in the helper, whatever it held before.
                self.session = s; self.revision = 0; self.unsure = false; for id in self.managed.keys { self.managed[id]!.accepted = nil }
                self.push()
            }
            return
        }
        revision += 1; let mine = revision
        let r = AppRulesRequest(session: session, revision: mine, rules: rules, excluded: AppRuleBook.sendable(app.config.excludedApps))
        wait()
        app.helper.setAppRules(r) { [weak self] s in
            guard let self, self.session == r.session else { return }
            // What the helper took counts, also when a newer list is already on its way.
            if let s, s.session == r.session, s.problem == nil { for id in self.managed.keys { self.managed[id]!.accepted = r.rules.first { $0.target.main == id } } }
            guard mine == self.revision else { return }
            self.heard()
            guard let s else { self.session = 0; self.unsure = true; self.failAll("The helper did not answer, so this budget is being ended."); return }
            if s.session != r.session { self.session = 0; self.failAll(s.problem ?? "All app budgets were released outside this window."); return }
            if let p = s.problem { self.revision = s.revision; self.refused(p); self.adopt(s); return }     // both sides count from the list still in force
            self.settle(); self.adopt(s)
        }
    }
    private func wait() { if waitingSince == nil { waitingSince = Self.clock() } }
    private func heard() { waitingSince = nil; if silent { silent = false; app.appsChanged() } }
    /// The helper takes the whole list or nothing: after a refusal the earlier budgets are still in force.
    private func refused(_ why: String) {
        for id in managed.keys where managed[id]!.sending || managed[id]!.rule != managed[id]!.accepted {
            managed[id]!.sending = false; managed[id]!.note = why
            if managed[id]!.rule != managed[id]!.accepted { managed[id]!.last = managed[id]!.rule; managed[id]!.rule = managed[id]!.accepted; managed[id]!.status = nil }
        }
        mark(); if selected != nil, !isDirty { loadDraft() }
    }
    private func settle() { for id in managed.keys where managed[id]!.sending { managed[id]!.sending = false; drop(id) } }
    private func failAll(_ why: String) { for id in managed.keys where managed[id]!.sending || managed[id]!.rule != nil { managed[id]!.sending = false; managed[id]!.note = why; managed[id]!.last = managed[id]!.rule; managed[id]!.rule = nil; managed[id]!.accepted = nil; managed[id]!.status = nil }; mark() }

    private func askHelper() {
        guard waitingSince == nil else { return }                       // one question at a time
        let s0 = session, r0 = revision; wait()
        app.helper.appRules { [weak self] s in guard let self, self.session == s0, self.revision == r0, !self.beginning else { return }; self.heard(); guard let s else { return }; self.adopt(s)
            // Never expected: the helper holds a budget this window does not show. The own list is sent again.
            if self.session == s.session, s.rules.contains(where: { r in r.state.isLive && !self.managed.values.contains { $0.rule?.id == r.id } }) { self.push(automatic: true) }
        }
    }
    private func adopt(_ s: AppRulesStatus) {
        guard s.session == session, s.session != 0 else {
            if session != 0 { session = 0; failAll("All app budgets were released outside this window.") }
            return
        }
        guard s.revision == revision else { return }
        for id in managed.keys {
            guard let r = managed[id]!.rule else { continue }
            let st = s.rules.first { $0.id == r.id } ?? { var x = AppRuleStatus(id: r.id, target: r.target, state: .refused); x.note = "The helper no longer holds this budget."; return x }()
            if st.state.isLive || st.state == .failed { if managed[id]!.status != st { managed[id]!.status = st } }
            else { managed[id]!.last = r; managed[id]!.rule = nil; managed[id]!.accepted = nil; managed[id]!.status = nil; managed[id]!.note = st.note; mark(); if selected == id, !isDirty { loadDraft() } }
        }
    }
    /// The connection is gone, and with it every budget: the helper ends them when it closes.
    func helperGone() { heard(); unsure = false; guard session != 0 || beginning else { return }; session = 0; beginning = false; failAll("The connection to the helper was lost, so the budget ended.") }
    /// The person changed the list of apps that are never slowed down.
    func exclusionsChanged() { catalogAt = -.infinity; if session != 0 { push() } }

    // MARK: memory alerts

    private func warn(_ id: ProcessIdentity, _ bytes: UInt64) {
        guard let m = managed[id], let a = m.alert else { return }
        let w = MemoryWarning(id: id, name: m.name, limit: a.threshold.bytes(installed: installed), bytes: bytes)
        warnings.removeAll { $0.id == id }; warnings.append(w); app.appsChanged()
        ReminderNotifier.shared.postMemory(w)
    }
    private func clearWarning(_ id: ProcessIdentity) { if warnings.contains(where: { $0.id == id }) { warnings.removeAll { $0.id == id }; app.appsChanged() } }
    func dismissWarning(_ id: ProcessIdentity) { clearWarning(id) }
    func snooze(_ id: ProcessIdentity, minutes: Double = 30) {
        guard managed[id] != nil else { return }
        managed[id]!.alertState = MemoryAlertState(); managed[id]!.alertState.snooze(until: Self.clock() + minutes * 60); clearWarning(id)
    }
    func warnedID(_ key: String) -> ProcessIdentity? { managed.keys.first { $0.description == key } }

    // MARK: saved settings

    func isSaved(_ i: AppListItem) -> SavedApp? { saved[i.bundleID] }
    func save(_ i: AppListItem) {
        guard !i.bundleID.isEmpty, case .success(let c) = draft.check(logicalCPUs: logicalCPUs, installed: installed), c.budget != nil || c.alert != nil else { return }
        let old = saved[i.bundleID], req = example ? "x" : Self.requirement(of: i.id.pid)
        saved[i.bundleID] = SavedApp(bundleID: i.bundleID, name: i.name, path: i.path, requirement: req, budget: c.budget, alert: c.alert, seconds: draft.seconds, automatic: old?.requirement == req && req != nil && old?.automatic == true)
        store()
    }
    func removeSaved(_ bundleID: String) { saved[bundleID] = nil; store() }
    func setAutomatic(_ bundleID: String, _ on: Bool) { guard saved[bundleID]?.requirement != nil || !on else { return }; saved[bundleID]?.automatic = on; store() }
    func loadSaved(_ i: AppListItem) { if let s = saved[i.bundleID] { draft = AppDraft(budget: s.budget, alert: s.alert, seconds: s.seconds) } }
    private func store() { if !example, let d = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(d, forKey: "apps.saved") }; mark() }

    /// A just started app with a saved setting that the person allowed to be used automatically.
    /// Only a real launch counts: PerfLimiter starting, a restart or a crash never applies anything.
    private func launched(_ pid: pid_t) {
        if measuring { DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in MainActor.assumeIsolated { self?.launched(pid) } }; return }
        guard !example, let a = NSRunningApplication(processIdentifier: pid), let b = a.bundleIdentifier, let s = saved[b], s.automatic, let need = s.requirement, let id = ProcessTable.identity(of: pid) else { return }
        queue.asyncAfter(deadline: .now() + 2) { [weak self] in
            let same = Self.satisfies(pid, need) && ProcessTable.look(id) != .gone
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard same, let self, self.managed[id] == nil, let now = self.saved[b], now.automatic else { return }
                self.catalogAt = -.infinity; self.refreshCatalog()
                guard let e = self.catalog.first(where: { $0.instance.main == id }), e.instance.bundlePath == now.path else { return }
                var i = AppListItem(id: id, name: e.name, bundleID: b, path: e.instance.bundlePath); i.lock = e.lock
                let budget = i.lock == nil && self.helperCanBudget && self.budgetCount < AppRuleBook.maxRules ? now.budget : nil
                if budget != nil || now.alert != nil { self.set(i, budget: budget, alert: now.alert, seconds: now.seconds, undoable: false, automatic: true) }
            } }
        }
    }
    nonisolated private static func code(_ pid: pid_t) -> SecCode? { var c: SecCode?; return SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &c) == errSecSuccess ? c : nil }
    /// The designated requirement of an app signed by a known team; nil for everything else.
    private static func requirement(of pid: pid_t) -> String? {
        var s: SecStaticCode?, info: CFDictionary?, r: SecRequirement?, t: CFString?
        guard let c = code(pid), SecCodeCopyStaticCode(c, [], &s) == errSecSuccess, let s, SecCodeCopySigningInformation(s, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] is String, SecCodeCopyDesignatedRequirement(s, [], &r) == errSecSuccess, let r, SecRequirementCopyString(r, [], &t) == errSecSuccess else { return nil }
        return t as String?
    }
    nonisolated private static func satisfies(_ pid: pid_t, _ text: String) -> Bool {
        var r: SecRequirement?; guard let c = code(pid), SecRequirementCreateWithString(text as CFString, [], &r) == errSecSuccess, let r else { return false }
        return SecCodeCheckValidity(c, [], r) == errSecSuccess
    }

    // MARK: the window

    func openWindow(_ id: ProcessIdentity? = nil) {
        if let id { filter = .running; search = ""; if item(id)?.background == true { filter = .background }; select(id) }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 560), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
            w.title = "Apps"; w.isReleasedWhenClosed = false; w.isRestorable = false; w.contentMinSize = NSSize(width: 400, height: 420); w.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
            w.contentViewController = NSHostingController(rootView: AppsWindow(apps: self)); w.setContentSize(NSSize(width: 860, height: 560)); w.center(); w.setFrameAutosaveName("apps")
            window = w
        }
        NSApp.activate(ignoringOtherApps: true); window!.makeKeyAndOrderFront(nil)
    }

    /// Used only for pictures and view tests.
    func fill(items: [AppListItem], managed: [ProcessIdentity: ManagedApp], warnings: [MemoryWarning], history: [ProcessIdentity: AppHistory], parts: [(id: ProcessIdentity, name: String, cores: Double?, bytes: UInt64?, controllable: Bool)], now: Double, selected: ProcessIdentity?) {
        precondition(example); self.items = items; self.managed = managed; self.warnings = warnings; self.history = history; self.parts = parts; self.now = now
        self.selected = selected; loadDraft(); reorder(); for (k, _) in managed { ruleChangedAt[k] = now - 34 }
    }
}

/// Runs on one background queue.
private final class Sampler: @unchecked Sendable {
    struct Result { var at = 0.0, use: [ProcessIdentity: AppUse] = [:], unresolved: [ProcessIdentity: Int] = [:], loose: [AppListItem] = []; var parts: [(id: ProcessIdentity, name: String, cores: Double?, bytes: UInt64?, controllable: Bool)] = [] }
    private let table = ProcessTable()
    private var meter = UseMeter()

    func look(_ apps: [AppInstance], detail: ProcessIdentity?, excluded: Set<String>, loose: Bool) -> Result {
        let records = table.read(uid: getuid(), gpu: true), t = ProcessTable.now(), a = AppGrouping.assign(records, to: apps)
        let taken = Set(a.members.values.joined().map(\.id)); var groups = a.members
        for r in records where !taken.contains(r.id) { groups[r.id] = [r] }                       // measured too, so switching to the background list shows numbers at once
        var out = Result(); out.at = Double(t) / 1e9; out.use = meter.add(groups, at: t); out.unresolved = a.unresolved
        if let d = detail, let m = a.members[d] {
            let per = out.use[d]?.perProcess ?? [:]
            out.parts = m.map { ($0.id, $0.name, per[$0.id], $0.footprint, !excluded.contains($0.name) && !ProcessTable.isSystemPath($0.path)) }.sorted { ($0.0 == d ? 0 : 1, -($0.2 ?? 0), $0.0.pid) < ($1.0 == d ? 0 : 1, -($1.2 ?? 0), $1.0.pid) }
        }
        if loose {
            out.loose = records.filter { !taken.contains($0.id) }.map { r in
                var i = AppListItem(id: r.id, name: r.name, bundleID: "", path: r.path); i.background = true; i.cores = out.use[r.id]?.cores; i.footprint = r.footprint; i.members = 1; i.measured = r.cpuNanos == nil ? 0 : 1
                i.lock = "A background process, not an app. It is shown for information."; return i
            }
        }
        return out
    }
}
