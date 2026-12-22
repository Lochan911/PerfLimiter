// AppBudgetPlanner.swift: ONE plan for every process PerfLimiter may slow down.
//
// Several app budgets and the Mac-wide limit are decided together, once per interval, before
// anything is paused. Each process is in exactly one group and gets exactly one run fraction,
// so a budget is never multiplied by the number of helpers and never applied twice.
//
//   want     = min(what the group would use if left alone, its own budget)
//   capacity = Mac-wide budget − everything that cannot be slowed down
//   target   = want, or want × capacity / Σ want when the Mac-wide budget is tighter
//
// A budget is an upper bound. It is not a reservation, and an idle app leaves its share to others.
import Foundation

public struct BudgetMember: Sendable, Equatable {
    public var id: ProcessIdentity
    /// Core equivalents over the last interval.
    public var use: Double
    /// May be paused. False for protected or excluded parts; their use still counts.
    public var controllable: Bool
    public init(id: ProcessIdentity, use: Double, controllable: Bool) { self.id = id; self.use = use; self.controllable = controllable }
}

public struct BudgetGroup: Sendable, Equatable {
    public var key: String
    /// The app's own budget in core equivalents; nil = only the Mac-wide limit applies.
    public var cap: Double?
    public var members: [BudgetMember]
    public init(key: String, cap: Double?, members: [BudgetMember]) { self.key = key; self.cap = cap; self.members = members }
}

public struct GroupPlan: Sendable, Equatable {
    public var key: String
    public var use: Double
    /// Estimate of what the group would use if it were left alone.
    public var demand: Double
    /// What it may use now: its own budget, or less when the Mac-wide limit is tighter.
    public var target: Double?
    public var limitedByMac: Bool
    /// The part of the time the controlled processes may run, 1 = not slowed down.
    public var fraction: Double
    public var controlled: [ProcessIdentity]
    /// The parts that cannot be paused already use more than the target.
    public var outOfReach: Bool
}

/// The busy processes under the Mac-wide limit. One joins when it uses a fair part of a core and
/// leaves after three quiet seconds. Efficiency-core confinement covers all of them for as long as
/// they are busy, whether or not they also have to be paused: a job that fits its budget only
/// because it is confined would otherwise jump back to full speed again and again.
public struct BusySet: Sendable {
    public static let joins = 0.15, quiet = 0.08, patience = 6
    private var calm: [ProcessIdentity: Int] = [:]
    public init() {}
    public var ids: Set<ProcessIdentity> { Set(calm.keys) }
    public var sorted: [ProcessIdentity] { calm.keys.sorted { $0.pid < $1.pid } }
    public mutating func clear() { calm = [:] }
    /// `use` holds every process the limit may slow down; `fraction` is the part of the time they had.
    public mutating func update(_ use: [ProcessIdentity: Double], fraction: Double) {
        for (id, n) in calm {
            guard let u = use[id] else { calm[id] = nil; continue }
            let q = u / max(fraction, AppBudgetPlanner.leastFraction) < Self.quiet ? n + 1 : 0
            calm[id] = q >= Self.patience ? nil : q
        }
        for (id, u) in use where calm[id] == nil && u >= Self.joins { calm[id] = 0 }
    }
}

public struct AppBudgetPlanner: Sendable {
    /// Even the tightest budget leaves this part of the time, so an app always moves on.
    public static let leastFraction = 0.03
    /// How far back a group is held to its average, in seconds.
    public static let window = 1.0

    private struct Memory: Sendable { var fraction = 1.0; var balance = 0.0; var demand = 0.0; var controlled: Set<ProcessIdentity> = []; var calm = 0 }
    private var memory: [String: Memory] = [:]
    public init() {}

    public mutating func forget(_ key: String) { memory[key] = nil }
    public mutating func forgetAll() { memory = [:] }

    /// `outside` is the use of everything in no group, `macBudget` the Mac-wide limit (nil = off).
    public mutating func plan(_ groups: [BudgetGroup], macBudget: Double?, outside: Double, dt: Double) -> [GroupPlan] {
        guard dt > 0, dt.isFinite else { return [] }
        struct Draft { var g: BudgetGroup; var m: Memory; var use = 0.0, fixed = 0.0, demand = 0.0, want = 0.0 }
        var drafts: [Draft] = []
        for g in groups {
            var d = Draft(g: g, m: memory[g.key] ?? Memory())
            for x in g.members where x.use.isFinite && x.use > 0 {
                d.use += x.use
                let slowed = d.m.controlled.contains(x.id) && x.controllable
                if !x.controllable { d.fixed += x.use }
                // Work held back shows again when the pause ends: divide by the time it had.
                d.demand += slowed ? x.use / max(d.m.fraction, Self.leastFraction) : x.use
            }
            // One interval is noisy (short bursts, a pause that starts late): move half way.
            d.demand = d.m.demand > 0 ? (d.demand + d.m.demand) / 2 : d.demand
            d.want = g.cap.map { min(d.demand, max($0, 0)) } ?? d.demand
            drafts.append(d)
        }
        var scale = 1.0
        if let macBudget {
            let fixed = drafts.reduce(0) { $0 + min($1.fixed, $1.want) }, want = drafts.reduce(0) { $0 + $1.want }
            let left = max(macBudget - max(outside, 0), 0), movable = want - fixed
            if want > left, movable > 0 { scale = max(left - fixed, 0) / movable }
        }
        var out: [GroupPlan] = []; var next: [String: Memory] = [:]
        for var d in drafts {
            let fixed = min(d.fixed, d.want), share = scale < 1 ? fixed + (d.want - fixed) * scale : d.want
            let byMac = scale < 1 && share < (d.g.cap ?? .infinity) - 1e-9
            let target: Double? = byMac ? share : d.g.cap
            var fraction = 1.0, controlled: Set<ProcessIdentity> = [], outOfReach = false
            if let target {
                // Time over or under the target in the last second is made good; idle time is not saved up.
                d.m.balance = min(max(d.m.balance + (target - d.use) * dt, -target * Self.window - 0.1), target * 0.25)
                let aim = max(target + d.m.balance / Self.window, 0)
                let excess = d.demand - target
                outOfReach = d.fixed > target * 1.1 + 0.02
                let wasSlowed = d.m.fraction < 0.995
                if excess > 0.01 || (wasSlowed && d.m.balance < 0) {
                    d.m.calm = 0
                    controlled = Self.choose(d.g.members, excess: max(excess, 0), keep: d.m.controlled, fraction: d.m.fraction)
                    let free = d.g.members.filter { !controlled.contains($0.id) }.reduce(0) { $0 + max($1.use, 0) }
                    let held = max(d.demand - free, 0.001)
                    fraction = min(max((aim - free) / held, Self.leastFraction), 1)
                    if wasSlowed { fraction = 0.5 * fraction + 0.5 * d.m.fraction }
                    if controlled.isEmpty { fraction = 1 }
                } else {
                    // Quiet again: stay ready for a moment, then let everything go.
                    d.m.calm += 1
                    if d.m.calm < 3 { controlled = d.m.controlled.intersection(d.g.members.map(\.id)) }
                }
            } else { d.m.balance = 0 }
            d.m.fraction = fraction; d.m.controlled = controlled; d.m.demand = d.demand
            next[d.g.key] = d.m
            out.append(GroupPlan(key: d.g.key, use: d.use, demand: d.demand, target: target, limitedByMac: byMac, fraction: fraction,
                                 controlled: d.g.members.map(\.id).filter(controlled.contains), outOfReach: outOfReach))
        }
        memory = next
        return out
    }

    /// The busiest parts first, until slowing them is enough. Ten small helpers over the budget
    /// together are all chosen; a window that sleeps next to one busy worker is left alone.
    static func choose(_ members: [BudgetMember], excess: Double, keep: Set<ProcessIdentity>, fraction: Double) -> Set<ProcessIdentity> {
        var able: [(id: ProcessIdentity, demand: Double)] = []
        for m in members where m.controllable && m.use > 0.002 {
            let demand: Double = keep.contains(m.id) ? m.use / max(fraction, leastFraction) : m.use
            able.append((id: m.id, demand: demand))
        }
        able.sort { a, b in a.demand != b.demand ? a.demand > b.demand : a.id.pid < b.id.pid }
        var chosen: Set<ProcessIdentity> = [], sum = 0.0
        for (id, demand) in able {
            // Slowed parts must be able to give up the excess with some room to spare.
            if sum * 0.8 >= excess && !(keep.contains(id) && demand > 0.05) { continue }
            chosen.insert(id); sum += demand
        }
        return chosen
    }
}
