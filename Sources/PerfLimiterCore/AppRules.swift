// AppRules.swift: requests for app budgets, who owns them, and when they end.
//
// The app sends its whole list of rules with a session number and a revision. The helper keeps
// it only in memory, for the one connection that sent it. It ends by itself when that connection
// goes away, when nobody checks in, when the app it names quits, when its time is up, and at
// Quit, `plctl off`, a helper stop or a different person at the Mac. Nothing here is ever
// written to disk, so nothing can come back by itself.
import Foundation

public struct AppTarget: Hashable, Codable, Sendable {
    /// The running copy that was chosen. The helper finds the bundle and the other parts itself.
    public var main: ProcessIdentity
    public var bundleID: String
    public init(main: ProcessIdentity, bundleID: String) { self.main = main; self.bundleID = bundleID }
}

public struct AppRule: Hashable, Codable, Sendable {
    /// A new choice gets a new id; the time limit counts from the moment the helper first saw it.
    public var id: UUID
    public var target: AppTarget
    public var budget: CPUBudget
    public var seconds: Double?
    public init(id: UUID = UUID(), target: AppTarget, budget: CPUBudget, seconds: Double? = nil) { self.id = id; self.target = target; self.budget = budget; self.seconds = seconds }
}

public struct AppRulesRequest: Codable, Sendable, Equatable {
    public var session: UInt64
    /// Goes up with every change; an older one that arrives late is ignored.
    public var revision: UInt64
    public var rules: [AppRule]
    /// Names that must never be paused, as chosen in Settings.
    public var excluded: [String]?
    public init(session: UInt64, revision: UInt64, rules: [AppRule], excluded: [String]? = []) { self.session = session; self.revision = revision; self.rules = rules; self.excluded = excluded }
}

public enum AppRuleState: String, Codable, Sendable {
    case waiting            // accepted; the app uses less than its budget, or was not measured yet
    case holding            // being slowed down
    case limitedByMac       // the Mac-wide limit is tighter than this budget
    case outOfReach         // protected parts alone use more than the budget
    case expired, appQuit, refused, failed
    public var isLive: Bool { switch self { case .waiting, .holding, .limitedByMac, .outOfReach: return true; default: return false } }
}

public struct AppRuleStatus: Codable, Sendable, Equatable {
    public var id: UUID
    public var target: AppTarget
    public var state: AppRuleState
    public var note = ""
    public var requestedCores = 0.0
    public var effectiveCores: Double?
    /// Mean over the last seconds, measured by the helper.
    public var useCores: Double?
    public var useSeconds = 0.0
    public var members = 0
    public var protectedMembers = 0
    public var secondsLeft: Double?
    public init(id: UUID, target: AppTarget, state: AppRuleState) { self.id = id; self.target = target; self.state = state }
}

public struct AppRulesStatus: Codable, Sendable, Equatable {
    public var session: UInt64 = 0
    /// The newest revision the helper accepted.
    public var revision: UInt64 = 0
    public var rules: [AppRuleStatus] = []
    /// Why the last request was not taken, if it was not.
    public var problem: String?
    public init() {}
    public func json() -> Data { (try? JSONEncoder().encode(self)) ?? Data() }
}

/// Who is on the other end of a connection. Made by the helper from the connection itself.
public struct RuleOwner: Hashable, Sendable {
    public var connection: UInt64
    public var uid: UInt32
    public init(connection: UInt64, uid: UInt32) { self.connection = connection; self.uid = uid }
}

/// The helper's list of live rules. Not thread-safe: use it from one queue.
public struct AppRuleBook {
    public static let maxRules = 16, lease = 15.0, maxSeconds = 86_400.0, maxBytes = 65_536, maxExcluded = 256
    public static let excludedTooLong = "The list of apps that are never slowed down is too long (at most 256 names)."
    /// The exclusions as they can be sent; nil when there are too many.
    public static func sendable(_ names: [String]) -> [String]? { names.count <= maxExcluded && names.reduce(0, { $0 + $1.utf8.count }) <= maxBytes / 4 ? names : nil }
    public struct Live: Sendable, Equatable { public var rule: AppRule; public var endsAt: Double? }

    public private(set) var owner: RuleOwner?
    public private(set) var session: UInt64 = 0
    public private(set) var revision: UInt64 = 0
    public private(set) var live: [Live] = []
    /// Rules that ended by themselves, so the app can say why. Kept until its next request.
    public private(set) var ended: [AppRuleStatus] = []
    private var goodUntil = 0.0
    private var counter: UInt64 = 0
    public init(firstSession: UInt64 = UInt64.random(in: 1...UInt64(UInt32.max))) { counter = firstSession }

    public enum Refusal: Error, Equatable, Sendable { case otherOwner, notConsoleUser, stale, old, tooMany, invalid(String) }

    /// A person's explicit act in the app. nil console = nobody is logged in at the screen.
    public mutating func begin(_ o: RuleOwner, consoleUID: UInt32?, now: Double) -> Result<UInt64, Refusal> {
        guard let consoleUID, consoleUID == o.uid else { return .failure(.notConsoleUser) }
        if let owner, owner != o, !live.isEmpty { return .failure(.otherOwner) }
        // Beginning again always starts empty: a caller that lost an answer knows nothing about its old rules.
        counter += 1; owner = o; session = counter; revision = 0; live = []; ended = []; goodUntil = now + Self.lease
        return .success(session)
    }

    /// Takes the whole list or nothing.
    public mutating func submit(_ r: AppRulesRequest, from o: RuleOwner, consoleUID: UInt32?, logicalCPUs: Int, now: Double) -> Result<Void, Refusal> {
        guard owner == o, session != 0, r.session == session else { return .failure(.stale) }
        guard consoleUID == o.uid else { return .failure(.notConsoleUser) }
        guard r.revision > revision else { return .failure(.old) }
        guard r.rules.count <= Self.maxRules else { return .failure(.tooMany) }
        guard (r.excluded?.count ?? 0) <= Self.maxExcluded else { return .failure(.invalid(Self.excludedTooLong)) }
        // Without a list of exclusions the earlier one stays, and budgets can only end: that is always possible.
        if r.excluded == nil {
            let known = live.map(\.rule), over = Set(ended.map(\.id))
            guard r.rules.allSatisfy({ x in known.contains(x) || over.contains(x.id) }) else { return .failure(.invalid(Self.excludedTooLong)) }
        }
        guard Set(r.rules.map(\.id)).count == r.rules.count, Set(r.rules.map(\.target.main)).count == r.rules.count else { return .failure(.invalid("The same app is listed twice.")) }
        for x in r.rules {
            guard x.budget.isValid(logicalCPUs: logicalCPUs) else { return .failure(.invalid("A CPU budget is outside the possible range.")) }
            guard x.target.main.pid > 1, !x.target.bundleID.isEmpty, x.target.bundleID.utf8.count <= 255 else { return .failure(.invalid("An app could not be identified.")) }
            if let s = x.seconds, !(s.isFinite && s >= 1 && s <= Self.maxSeconds) { return .failure(.invalid("A time limit is outside the possible range.")) }
        }
        let was = Dictionary(uniqueKeysWithValues: live.map { ($0.rule.id, $0) }), done = Set(ended.map(\.id))
        ended = ended.filter { e in r.rules.contains { $0.id == e.id } }
        // An id that already ended does not start again: it takes a new choice, with a new id.
        live = r.rules.filter { !done.contains($0.id) }.map { x in Live(rule: x, endsAt: was[x.id].map { $0.rule.seconds == x.seconds ? $0.endsAt : x.seconds.map { now + $0 } } ?? x.seconds.map { now + $0 }) }
        revision = r.revision; goodUntil = now + Self.lease
        return .success(())
    }

    public mutating func heartbeat(_ o: RuleOwner, now: Double) { if owner == o { goodUntil = max(goodUntil, now + Self.lease) } }

    /// Ends one rule and remembers why.
    public mutating func end(_ id: UUID, _ state: AppRuleState, _ note: String) {
        guard let i = live.firstIndex(where: { $0.rule.id == id }) else { return }
        var s = AppRuleStatus(id: id, target: live[i].rule.target, state: state); s.note = note
        ended.append(s); live.remove(at: i)
    }

    /// Time limits, the lease and the person at the screen. Returns why everything ended, if it did.
    public mutating func tick(consoleUID: UInt32?, now: Double) -> String? {
        for l in live { if let e = l.endsAt, now >= e { end(l.rule.id, .expired, "The time you chose is over.") } }
        guard let o = owner, session != 0 else { return nil }
        if consoleUID != o.uid { endAll(); return "a different person is at the Mac" }
        if now > goodUntil { endAll(); return "PerfLimiter stopped checking in" }
        return nil
    }

    /// After waking: nothing counts as authorized until its owner checks in again.
    public mutating func holdUntilNextHeartbeat(now: Double) { goodUntil = min(goodUntil, now + Self.lease) }
    public mutating func connectionEnded(_ o: RuleOwner) -> Bool { guard owner == o else { return false }; endAll(); return true }
    /// Ends the session as well: a request sent before this is refused after it.
    public mutating func endAll() { owner = nil; session = 0; revision = 0; live = []; ended = [] }
}
