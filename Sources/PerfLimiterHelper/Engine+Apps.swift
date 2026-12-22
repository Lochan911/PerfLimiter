// Engine+Apps.swift: app budgets inside the root helper.
//
// The caller only names a running app (process number, start time, bundle identifier). Everything
// that decides what is really touched is looked up here: whose process it is, where its bundle
// lies, which parts belong to it, and whether it is protected. A list of processes, a path or a
// wildcard from the caller is not part of the interface.
//
// App names, paths and process numbers are not written to the log.
import Foundation
import PerfLimiterShared

/// What may be decided without waiting for the engine's queue, which can be busy for seconds while
/// a fan is being set: that a budget ends, and that the app has checked in.
final class AppGate {
    private let lock = NSLock()
    private var owner: RuleOwner?, session: UInt64 = 0, revision: UInt64 = 0, seen: Double?
    /// The newest list that has arrived but has not been taken yet. An older one still on its way
    /// may not bring back an app that this one leaves out.
    private var newest: (revision: UInt64, ids: Set<UUID>)?
    func update(_ b: AppRuleBook) {
        lock.lock(); defer { lock.unlock() }
        if session != b.session { newest = nil; seen = nil } else if let n = newest, n.revision <= b.revision { newest = nil }
        owner = b.owner; session = b.session; revision = b.revision
    }
    /// True when this list is newer than everything before it.
    func offer(_ r: AppRulesRequest, from o: RuleOwner) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard owner == o, session != 0, r.session == session, r.revision > max(revision, newest?.revision ?? 0) else { return false }
        newest = (r.revision, Set(r.rules.map(\.id))); return true
    }
    /// The list was refused: the one before it stays in force.
    func refused(_ r: AppRulesRequest) { lock.lock(); if r.session == session, newest?.revision == r.revision { newest = nil }; lock.unlock() }
    /// The owner's connection is gone: from now on nothing of this session may start.
    func shut(_ o: RuleOwner) -> Bool { lock.lock(); defer { lock.unlock() }; guard owner == o else { return false }; newest = (.max, []); return true }
    /// The only rules that may be held right now; nil when no newer list is waiting.
    var only: Set<UUID>? { lock.lock(); defer { lock.unlock() }; return newest?.ids }
    /// Only the owner's sign of life counts; other clients check in as well.
    func checkedIn(_ o: RuleOwner, _ t: Double) { lock.lock(); if owner == o { seen = t }; lock.unlock() }
    var lastSeen: (RuleOwner, Double)? { lock.lock(); defer { lock.unlock() }; if let owner, let seen { return (owner, seen) }; return nil }
}

extension Engine {
    static func uptime() -> Double { Double(ProcessTable.now()) / 1e9 }

    /// `automatic`: no person acted just now (a saved setting, or the app sorting itself out).
    func beginApps(_ o: RuleOwner, automatic: Bool = false, _ reply: @escaping (UInt64, String) -> Void) {
        let answer: (UInt64, String) = q.sync {
            if automatic, st.safeMode { return (0, "The helper restarted several times, so saved budgets do not start by themselves.") }
            defer { gate.update(book) }
            switch book.begin(o, consoleUID: consoleUser(), now: Self.uptime()) {
            case .success(let s): appJobs = [:]; pushAppsLocked(); if st.safeMode { st.safeMode = false; save() }; return (s, "")
            case .failure(let why): return (0, Self.text(why))
            }
        }
        reply(answer.0, answer.1)
    }

    /// Whoever left the caller's list runs freely at once: this does not wait behind a fan that is
    /// still being set, and does not disturb it. `setApps` with the same request follows.
    func endMissingApps(_ data: Data, from o: RuleOwner) {
        guard data.count <= AppRuleBook.maxBytes, let r = try? JSONDecoder().decode(AppRulesRequest.self, from: data), gate.offer(r, from: o) else { return }
        limiter.keepOnly(Set(r.rules.map(\.id)))
    }

    func setApps(_ data: Data, from o: RuleOwner) -> AppRulesStatus {
        guard data.count <= AppRuleBook.maxBytes, let r = try? JSONDecoder().decode(AppRulesRequest.self, from: data) else {
            var s = appsStatus(for: o); s.problem = "The request could not be read."; return s
        }
        return q.sync { [self] in
            defer { gate.update(book) }
            let result = book.submit(r, from: o, consoleUID: consoleUser(), logicalCPUs: ProcessInfo.processInfo.activeProcessorCount, now: Self.uptime())
            if case .failure(let why) = result { gate.refused(r); pushAppsLocked(); var s = appsStatusLocked(for: o); s.problem = Self.text(why); return s }
            let known = appJobs; appJobs = [:]; if let x = r.excluded { appExcluded = x }
            let never = Set(appExcluded)
            for l in book.live {
                let cores = l.rule.budget.cores(logicalCPUs: ProcessInfo.processInfo.activeProcessorCount)
                if var k = known[l.rule.id], k.main == l.rule.target.main, !never.contains((ProcessTable.path(k.main.pid) as NSString).lastPathComponent) { k.cap = cores; appJobs[l.rule.id] = k; continue }
                switch Self.resolve(l.rule.target, uid: o.uid, excluded: never) {
                case .success(let (main, path)): appJobs[l.rule.id] = ProcessLimiter.App(id: l.rule.id, main: main, uid: o.uid, bundlePath: path, cap: cores)
                case .failure(let e): book.end(l.rule.id, e.state, e.note)
                }
            }
            pushAppsLocked()
            Log.write("App budgets: \(appJobs.count) active")
            return appsStatusLocked(for: o)
        }
    }

    func appsStatus(for o: RuleOwner) -> AppRulesStatus { q.sync { appsStatusLocked(for: o) } }
    func appsHeartbeat(_ o: RuleOwner) { gate.checkedIn(o, Self.uptime()) }
    func appsOwnerGone(_ o: RuleOwner) {
        if gate.shut(o) { limiter.keepOnly([]) }
        q.async { [self] in
            let any = !book.live.isEmpty
            if book.connectionEnded(o) { appJobs = [:]; pushAppsLocked(); gate.update(book); if any { event("PerfLimiter closed: app budgets ended.") } }
        }
    }

    /// Off, Quit, stop: the session ends too, so a request sent earlier is refused.
    func endAppsLocked() { book.endAll(); gate.update(book); appJobs = [:]; appTimer?.cancel(); appTimer = nil }

    // MARK: inside the queue

    struct Refused: Error { var state: AppRuleState; var note: String }

    /// The caller's word is checked against the running system.
    static func resolve(_ t: AppTarget, uid: UInt32, excluded: Set<String>) -> Result<(ProcessIdentity, String), Refused> {
        guard ProcessTable.look(t.main) != .gone, let r = ProcessTable().read(uid: uid).first(where: { $0.id == t.main }) else {
            return .failure(Refused(state: .appQuit, note: "The app is no longer running."))
        }
        guard let bundle = AppGrouping.bundlePath(ofMainExecutable: r.path),
              let info = NSDictionary(contentsOfFile: bundle + "/Contents/Info.plist"), info["CFBundleIdentifier"] as? String == t.bundleID else {
            return .failure(Refused(state: .refused, note: "The running program could not be matched to this app."))
        }
        if let why = Protected.reason(path: r.path, name: r.name, bundleID: t.bundleID, excluded: excluded) { return .failure(Refused(state: .refused, note: why)) }
        guard ProcessTable.look(t.main) != .gone else { return .failure(Refused(state: .appQuit, note: "The app is no longer running.")) }
        return .success((t.main, bundle))
    }

    private func pushAppsLocked() {
        let only = gate.only
        limiter.setApps(book.live.compactMap { appJobs[$0.rule.id] }.filter { only?.contains($0.id) ?? true }, excluded: appExcluded)
        if let now = gate.only { limiter.keepOnly(now) }                     // a newer list may have arrived in between
        if book.live.isEmpty { appTimer?.cancel(); appTimer = nil; return }
        guard appTimer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(100))
        t.setEventHandler { [weak self] in self?.appsTick() }
        t.resume(); appTimer = t
    }

    /// Once a second while budgets are live: time limits, apps that quit, the lease, who is at the Mac.
    private func appsTick() {
        let before = book.live.count
        if let (o, t) = gate.lastSeen { book.heartbeat(o, now: t) }
        defer { gate.update(book) }
        let why = book.tick(consoleUID: consoleUser(), now: Self.uptime())
        for l in book.live where ProcessTable.look(l.rule.target.main) == .gone { book.end(l.rule.id, .appQuit, "The app quit, so its budget ended.") }
        guard book.live.count != before else { return }
        appJobs = appJobs.filter { j in book.live.contains { $0.rule.id == j.key } }
        pushAppsLocked()
        if let why { event("App budgets ended: \(why)."); save() }
    }

    private func appsStatusLocked(for o: RuleOwner) -> AppRulesStatus {
        var s = AppRulesStatus()
        guard book.owner == o else { return s }                     // nobody else learns which apps these are
        s.session = book.session; s.revision = book.revision
        let now = Self.uptime(), broken = limiter.failure
        s.rules = book.live.map { l in
            var r = AppRuleStatus(id: l.rule.id, target: l.rule.target, state: .waiting)
            r.requestedCores = l.rule.budget.cores(logicalCPUs: ProcessInfo.processInfo.activeProcessorCount)
            r.secondsLeft = l.endsAt.map { max(0, $0 - now) }
            if let p = limiter.report(l.rule.id) {
                r.members = p.members; r.protectedMembers = p.protected; r.effectiveCores = p.target
                if p.measured { r.useCores = p.use; r.useSeconds = p.seconds }
                r.state = p.outOfReach ? .outOfReach : p.limitedByMac ? .limitedByMac : p.holding ? .holding : .waiting
            }
            if let broken { r.state = .failed; r.note = broken }
            return r
        } + book.ended
        return s
    }

    static func text(_ r: AppRuleBook.Refusal) -> String {
        switch r {
        case .otherOwner: return "Another copy of PerfLimiter already manages app budgets."
        case .notConsoleUser: return "Only the person logged in at this Mac can set app budgets."
        case .stale: return "App budgets were released after this request was made."
        case .old: return "A newer request was already taken."
        case .tooMany: return "At most \(AppRuleBook.maxRules) apps can have a budget at the same time."
        case .invalid(let why): return why
        }
    }
}
