// ModelReference.swift — Apple's battery cycle reference per Mac laptop model, bundled so it
// works offline. Built from Apple's own tables; nothing here is downloaded at runtime.
//
// Matching is by exact model identifier (e.g. "Mac16,5"), never by chip name or memory size.
// A Mac that is not in the table gets NO reference count — never a guessed one.
import Foundation

public struct ModelEntry: Codable, Equatable, Sendable {
    public var identifiers: [String]
    public var label: String
    public var family: String          // "MacBook Pro" / "MacBook Air"
    public var cycleReference: Int
}

public struct ModelReferenceTable: Codable, Sendable {
    public var schema: Int
    public var cycleSource: String
    public var cycleSourcePublished: String
    public var identifierSources: [String]
    public var reviewed: String
    public var verification: String
    public var models: [ModelEntry]

    public func lookup(_ identifier: String) -> ModelEntry? {
        models.first { $0.identifiers.contains(identifier) }
    }
    public static let bundled: ModelReferenceTable = {
        try! JSONDecoder().decode(ModelReferenceTable.self, from: Data(json.utf8))
    }()

    // Cycle counts: support.apple.com/102888, published 5 Nov 2026, read 20 Dec 2026 — one shared
    // table row gives 1000 for every MacBook Pro below, another gives 1000 for every MacBook Air.
    // Identifiers: support.apple.com/108052 (Pro, published 5 Nov 2026) and /102869 (Air, 14 Sep 2026).
    // "MacBook Neo" is in the cycle table (1000) but its identifier was not verified, so it is not listed.
    static let json = #"""
    {"schema":1,
     "cycleSource":"https://support.apple.com/en-us/102888","cycleSourcePublished":"2026-11-05",
     "identifierSources":["https://support.apple.com/en-us/108052","https://support.apple.com/en-us/102869"],
     "reviewed":"2026-12-20","verification":"labels and identifiers read from Apple's pages; cycle counts from the shared table rows",
     "models":[
      {"identifiers":["Mac18,1"],"label":"MacBook Pro (14-inch, M6)","family":"MacBook Pro","cycleReference":1000},
      {"identifiers":["Mac17,11","Mac17,13"],"label":"MacBook Pro (14-inch PROLED XDR, M5 Pro or M5 Max)","family":"MacBook Pro","cycleReference":1000},
      {"identifiers":["Mac17,10","Mac17,12"],"label":"MacBook Pro (16-inch PROLED XDR, M5 Pro or M5 Max)","family":"MacBook Pro","cycleReference":1000},
      {"identifiers":["Mac17,7","Mac17,9"],"label":"MacBook Pro (14-inch, M5 Pro or M5 Max)","family":"MacBook Pro","cycleReference":1000},
      {"identifiers":["Mac17,6","Mac17,8"],"label":"MacBook Pro (16-inch, M5 Pro or M5 Max)","family":"MacBook Pro","cycleReference":1000},
      {"identifiers":["Mac17,2"],"label":"MacBook Pro (14-inch, M5)","family":"MacBook Pro","cycleReference":1000},
      {"identifiers":["Mac16,1","Mac16,6","Mac16,8"],"label":"MacBook Pro (14-inch, 2024)","family":"MacBook Pro","cycleReference":1000},
      {"identifiers":["Mac16,7","Mac16,5"],"label":"MacBook Pro (16-inch, 2024)","family":"MacBook Pro","cycleReference":1000},
      {"identifiers":["Mac15,3","Mac15,6","Mac15,8","Mac15,10"],"label":"MacBook Pro (14-inch, Nov 2023)","family":"MacBook Pro","cycleReference":1000},
      {"identifiers":["Mac15,7","Mac15,9","Mac15,11"],"label":"MacBook Pro (16-inch, Nov 2023)","family":"MacBook Pro","cycleReference":1000},
      {"identifiers":["Mac14,5","Mac14,9"],"label":"MacBook Pro (14-inch, 2023)","family":"MacBook Pro","cycleReference":1000},
      {"identifiers":["Mac14,6","Mac14,10"],"label":"MacBook Pro (16-inch, 2023)","family":"MacBook Pro","cycleReference":1000},
      {"identifiers":["Mac14,7"],"label":"MacBook Pro (13-inch, M2, 2022)","family":"MacBook Pro","cycleReference":1000},
      {"identifiers":["MacBookPro18,3","MacBookPro18,4"],"label":"MacBook Pro (14-inch, 2021)","family":"MacBook Pro","cycleReference":1000},
      {"identifiers":["MacBookPro18,1","MacBookPro18,2"],"label":"MacBook Pro (16-inch, 2021)","family":"MacBook Pro","cycleReference":1000},
      {"identifiers":["MacBookPro17,1"],"label":"MacBook Pro (13-inch, M1, 2020)","family":"MacBook Pro","cycleReference":1000},
      {"identifiers":["Mac17,4"],"label":"MacBook Air (15-inch, M5)","family":"MacBook Air","cycleReference":1000},
      {"identifiers":["Mac17,3"],"label":"MacBook Air (13-inch, M5)","family":"MacBook Air","cycleReference":1000},
      {"identifiers":["Mac16,13"],"label":"MacBook Air (15-inch, M4, 2025)","family":"MacBook Air","cycleReference":1000},
      {"identifiers":["Mac16,12"],"label":"MacBook Air (13-inch, M4, 2025)","family":"MacBook Air","cycleReference":1000},
      {"identifiers":["Mac15,13"],"label":"MacBook Air (15-inch, M3, 2024)","family":"MacBook Air","cycleReference":1000},
      {"identifiers":["Mac15,12"],"label":"MacBook Air (13-inch, M3, 2024)","family":"MacBook Air","cycleReference":1000},
      {"identifiers":["Mac14,15"],"label":"MacBook Air (15-inch, M2, 2023)","family":"MacBook Air","cycleReference":1000},
      {"identifiers":["Mac14,2"],"label":"MacBook Air (M2, 2022)","family":"MacBook Air","cycleReference":1000},
      {"identifiers":["MacBookAir10,1"],"label":"MacBook Air (M1, 2020)","family":"MacBook Air","cycleReference":1000}
     ]}
    """#
}

// MARK: - Battery advice

public enum BatteryCondition: String, Codable, Sendable { case normal, serviceRecommended, unknown }

/// The four separate battery facts. Charge and health never share a label.
public struct BatteryFacts: Equatable, Sendable {
    public var hasBattery: Bool
    public var modelIdentifier: String
    public var chargePercent: Double?
    public var maxCapacityPercent: Double?
    public var cycleCount: Int?
    public var condition: BatteryCondition
    /// Seconds since the reading was taken.
    public var age: TimeInterval
    public init(hasBattery: Bool = true, modelIdentifier: String, chargePercent: Double? = nil, maxCapacityPercent: Double? = nil,
                cycleCount: Int? = nil, condition: BatteryCondition = .unknown, age: TimeInterval = 0) {
        self.hasBattery = hasBattery; self.modelIdentifier = modelIdentifier; self.chargePercent = chargePercent
        self.maxCapacityPercent = maxCapacityPercent; self.cycleCount = cycleCount; self.condition = condition; self.age = age
    }
}

public struct BatteryAdvice: Equatable, Sendable {
    public enum Kind: String, Sendable { case noBattery, serviceRecommended, reachedReference, lowCapacity, normal, unknown }
    public var kind: Kind
    public var headline: String
    public var detail: String
    /// "388 cycles to Apple's reference count" — only with a verified model match.
    public var cycleLine: String?
    public var showServiceLink: Bool
    public static let serviceURL = "https://getsupport.apple.com/"
    public static let cycleLookupURL = "https://support.apple.com/en-us/102888"
}

public enum BatteryAdvisor {
    public static let staleAfter: TimeInterval = 15 * 60

    public static func advise(_ f: BatteryFacts, table: ModelReferenceTable = .bundled) -> BatteryAdvice {
        guard f.hasBattery else {
            return .init(kind: .noBattery, headline: "This Mac has no battery.", detail: "Battery features do not apply to desktop Macs.", cycleLine: nil, showServiceLink: false)
        }
        let entry = table.lookup(f.modelIdentifier)
        var cycleLine: String?
        if let c = f.cycleCount {
            if let ref = entry?.cycleReference {
                cycleLine = c >= ref ? "\(c) cycles — at or past Apple's reference count of \(ref) for \(entry!.label)."
                                     : "\(c) cycles — \(ref - c) cycles to Apple's reference count of \(ref) for \(entry!.label)."
            } else {
                cycleLine = "\(c) cycles. This model is not in PerfLimiter's table, so no reference count is shown — look it up at Apple."
            }
        }
        // macOS's own verdict always comes first, even at a low cycle count.
        if f.condition == .serviceRecommended {
            return .init(kind: .serviceRecommended, headline: "macOS reports: Service Recommended.",
                         detail: "macOS says the battery holds less charge than when it was new or is not working normally. You can keep using the Mac; check Battery Health in System Settings and consider having Apple look at it.",
                         cycleLine: cycleLine, showServiceLink: true)
        }
        if f.age > staleAfter || (f.condition == .unknown && f.cycleCount == nil && f.maxCapacityPercent == nil) {
            return .init(kind: .unknown, headline: "Battery health could not be read just now.",
                         detail: "Check System Settings → Battery → Battery Health. PerfLimiter does not guess replacement dates, cost or remaining life.",
                         cycleLine: cycleLine, showServiceLink: false)
        }
        if let c = f.cycleCount, let ref = entry?.cycleReference, c >= ref {
            return .init(kind: .reachedReference, headline: "The battery has reached Apple's reference cycle count.",
                         detail: "Apple recommends replacing the battery at this count for best performance. You can keep using it — this is not a sign that it is about to fail. A service review is a reasonable next step.",
                         cycleLine: cycleLine, showServiceLink: true)
        }
        if let cap = f.maxCapacityPercent, cap < 80 {
            return .init(kind: .lowCapacity, headline: "Capacity is \(Int(cap)) % of new; macOS reports the battery as \(f.condition == .normal ? "Normal" : "unknown").",
                         detail: "These are two separate facts. If runtime has become too short, check your service options; eligibility and cost depend on your coverage and on Apple's assessment.",
                         cycleLine: cycleLine, showServiceLink: true)
        }
        if f.condition == .normal {
            return .init(kind: .normal, headline: "The battery is working normally, according to macOS.",
                         detail: f.maxCapacityPercent.map { "Capacity is \(Int($0)) % of new. That alone is not a reason to replace it." } ?? "",
                         cycleLine: cycleLine, showServiceLink: false)
        }
        return .init(kind: .unknown, headline: "macOS did not report a battery condition.",
                     detail: "Check System Settings → Battery → Battery Health.", cycleLine: cycleLine, showServiceLink: false)
    }
}

// MARK: - "Make it to 5 PM"

public struct GoalEstimate: Equatable, Sendable {
    public var averageWatts: Double
    public var note: String
}
public enum GoalPlanner {
    /// Average whole-system power that would reach the goal. This is information for the person —
    /// it is never applied as a GPU cap. Returns nil unless the inputs are credible.
    public static func budget(usableWh: Double, reserveWh: Double = 0, hoursRemaining: Double) -> GoalEstimate? {
        guard usableWh > reserveWh, usableWh < 200, hoursRemaining > 0.05, hoursRemaining < 48 else { return nil }
        return GoalEstimate(averageWatts: (usableWh - reserveWh) / hoursRemaining,
                            note: "Average whole-Mac power needed to get there. An estimate from current battery energy; real drain varies.")
    }
}

/// Apple's own Charge Limit. PerfLimiter only says where it is: there is no public way for an app to set it.
/// Source: https://support.apple.com/en-us/102338 (read 22 December 2026).
public enum AppleChargeLimit {
    public static let helpURL = "https://support.apple.com/en-us/102338"
    /// Apple silicon laptops with macOS Tahoe 26.4 or later.
    public static func offered(major: Int, minor: Int) -> Bool { major > 26 || major == 26 && minor >= 4 }
    public static func text(major: Int, minor: Int) -> String {
        offered(major: major, minor: minor)
            ? "macOS has its own charge limit on this Mac: Open Battery Settings, click the info button next to Charging and choose 80 to 100 %. macOS keeps it, also when PerfLimiter is closed. Lower than 80 % isn’t offered. The reminder below can tell you earlier, but it doesn’t stop charging."
            : "Apple’s own charge limit (80 to 100 %) needs macOS Tahoe 26.4 or later. On this macOS you can use the reminder below and unplug yourself, and leave Optimized Battery Charging on."
    }
}
