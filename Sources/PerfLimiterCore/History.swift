// History.swift — one bounded, timestamped sample stream for every chart and "What changed?".
//
// Rules this file keeps (brief §08):
//   • Nothing is invented. A minute with no readings is a gap; it is never filled in.
//   • Energy (Wh) is power added up over observed seconds only — never across sleep or a gap.
//   • Short spikes survive: every bucket keeps its minimum and maximum, not only its average.
//   • Bounded memory and disk: 15 minutes of 1-second readings in memory, one small line per
//     minute on disk, dropped after the retention period the person chose.
//   • Only numbers and PerfLimiter's own event sentences are stored. No app names, window titles,
//     URLs, serial numbers or other identifiers.
import Foundation

public enum HistoryMetric: String, CaseIterable, Codable, Sendable {
    case systemPower, cpuPower, gpuPower, cpuUsage, gpuUsage, memoryUsed, batteryCharge, temperature

    public var title: String {
        switch self {
        case .systemPower: return "Whole Mac power"
        case .cpuPower: return "CPU power"
        case .gpuPower: return "GPU power"
        case .cpuUsage: return "CPU use"
        case .gpuUsage: return "GPU use"
        case .memoryUsed: return "Memory used"
        case .batteryCharge: return "Battery charge"
        case .temperature: return "Chip temperature"
        }
    }
    public var unit: String {
        switch self {
        case .systemPower, .cpuPower, .gpuPower: return "W"
        case .cpuUsage, .gpuUsage, .batteryCharge: return "%"
        case .memoryUsed: return "GB"
        case .temperature: return "°C"
        }
    }
    /// True for metrics measured in watts, where energy (Wh) can be added up.
    public var isPower: Bool { self == .systemPower || self == .cpuPower || self == .gpuPower }
}

/// One reading. A metric that was not available at that moment is simply absent.
public struct HistorySample: Sendable, Equatable {
    public var time: Date
    public var values: [HistoryMetric: Double]
    public init(time: Date, values: [HistoryMetric: Double]) { self.time = time; self.values = values }
}

public struct Stat: Codable, Sendable, Equatable {
    public var min: Double, max: Double, sum: Double, n: Int
    public var mean: Double { n > 0 ? sum / Double(n) : 0 }
    public init(_ v: Double) { min = v; max = v; sum = v; n = 1 }
    public mutating func add(_ v: Double) { min = Swift.min(min, v); max = Swift.max(max, v); sum += v; n += 1 }
    public mutating func merge(_ o: Stat) { min = Swift.min(min, o.min); max = Swift.max(max, o.max); sum += o.sum; n += o.n }

    // Saved compactly as [min, max, sum, n], rounded to 0.01 — about a third of the keyed form.
    private enum Keys: String, CodingKey { case min, max, sum, n }
    private static func r(_ v: Double) -> Double { (v * 100).rounded() / 100 }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(Self.r(min)); try c.encode(Self.r(max)); try c.encode(Self.r(sum)); try c.encode(n)
    }
    public init(from decoder: Decoder) throws {
        if var c = try? decoder.unkeyedContainer() {
            min = try c.decode(Double.self); max = try c.decode(Double.self); sum = try c.decode(Double.self); n = try c.decode(Int.self)
        } else {
            let c = try decoder.container(keyedBy: Keys.self)       // lines written by an earlier build
            min = try c.decode(Double.self, forKey: .min); max = try c.decode(Double.self, forKey: .max)
            sum = try c.decode(Double.self, forKey: .sum); n = try c.decode(Int.self, forKey: .n)
        }
    }
}

/// One minute of readings, summarised.
public struct HistoryBucket: Codable, Sendable, Equatable {
    /// Start of the minute, seconds since 1970.
    public var t: Int
    /// Seconds actually observed inside this minute (0…60).
    public var seconds: Double
    public var stats: [String: Stat]
    /// Watt-seconds added up over observed seconds, per power metric.
    public var joules: [String: Double]
    /// The same minute with numbers rounded for saving.
    var rounded: HistoryBucket {
        var b = self
        b.seconds = (seconds * 10).rounded() / 10
        b.joules = joules.mapValues { ($0 * 10).rounded() / 10 }
        return b
    }
}

public struct HistoryEvent: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable { case charger, mode, change, userOverride, thermal, reminder, note }
    public var time: Date
    public var kind: Kind
    public var text: String
    public var id: String { "\(time.timeIntervalSince1970)-\(text)" }
    public init(time: Date, kind: Kind, text: String) { self.time = time; self.kind = kind; self.text = text }
}

/// One day's battery-health reading (for the long trend). `segment` changes when the battery
/// appears to be a different pack, so two packs are never drawn as one curve.
public struct BatteryDay: Codable, Sendable, Equatable {
    public var day: String            // yyyy-MM-dd, local
    public var cycles: Int?
    public var maxCapacityPercent: Double?
    public var segment: Int
}

public enum HistoryRange: String, CaseIterable, Sendable {
    case minute = "1 min", quarter = "15 min", hour = "1 h", day = "24 h", week = "7 days"
    public var seconds: TimeInterval {
        switch self { case .minute: return 60; case .quarter: return 900; case .hour: return 3600; case .day: return 86400; case .week: return 604800 }
    }
    /// Width of one drawn point, in seconds.
    public var step: TimeInterval {
        switch self { case .minute: return 1; case .quarter: return 5; case .hour: return 60; case .day: return 600; case .week: return 3600 }
    }
}

/// One drawn point. `stat == nil` means nothing was observed there: a gap, drawn as a gap.
public struct HistoryPoint: Sendable, Equatable {
    public var start: Date
    public var stat: Stat?
}

public struct HistoryView: Sendable {
    public var metric: HistoryMetric
    public var range: HistoryRange
    public var points: [HistoryPoint]
    /// Seconds that were really observed inside the range.
    public var observedSeconds: Double
    public var min: Double?, mean: Double?, peak: Double?
    /// Energy in watt-hours over the observed seconds only; nil for non-power metrics.
    public var wattHours: Double?
    public var events: [HistoryEvent]

    public var coverageText: String {
        func words(_ s: Double) -> String {
            if s < 90 { return "\(Int(s.rounded())) s" }
            if s < 5400 { return "\(Int((s / 60).rounded())) min" }
            if s < 172800 { return String(format: "%.1f h", s / 3600) }
            return String(format: "%.1f days", s / 86400)
        }
        if observedSeconds <= 0 { return "No readings in the last \(range.rawValue)." }
        return "Readings cover \(words(observedSeconds)) of the last \(range.rawValue). Gaps (sleep, app closed) are left empty."
    }
}

public final class HistoryStore: @unchecked Sendable {
    public static let rawSeconds: TimeInterval = 900
    public static let maxEvents = 400
    /// A reading stands for at most this many seconds. Longer silences are gaps.
    public static let maxStep: TimeInterval = 5

    private let lock = NSLock()
    private var raw: [HistorySample] = []
    private var buckets: [HistoryBucket] = []          // finished minutes, oldest first
    private var open: HistoryBucket?
    private var lastTime: Date?
    private var unsaved: [HistoryBucket] = []
    private var unsavedEvents: [HistoryEvent] = []
    public private(set) var events: [HistoryEvent] = []
    public private(set) var batteryDays: [BatteryDay] = []
    public var retentionDays: Int

    public init(retentionDays: Int = 7) { self.retentionDays = Swift.max(1, retentionDays) }

    // MARK: writing

    public func add(_ s: HistorySample) {
        lock.lock(); defer { lock.unlock() }
        // Time going backwards (clock change) starts fresh rather than corrupting a bucket.
        let dt: Double
        if let l = lastTime { let d = s.time.timeIntervalSince(l); dt = d <= 0 ? 0 : Swift.min(d, Self.maxStep) } else { dt = 1 }
        let gap = lastTime.map { s.time.timeIntervalSince($0) > Self.maxStep } ?? false
        lastTime = s.time
        raw.append(s)
        let cutoff = s.time.addingTimeInterval(-Self.rawSeconds)
        if let first = raw.first, first.time < cutoff { raw.removeAll { $0.time < cutoff } }

        let minute = Int(s.time.timeIntervalSince1970 / 60) * 60
        if let o = open, o.t != minute { finishLocked(o); open = nil }
        var b = open ?? HistoryBucket(t: minute, seconds: 0, stats: [:], joules: [:])
        // After a gap the first reading counts for one second, not for the whole silence.
        let weight = gap ? 1 : dt
        b.seconds = Swift.min(60, b.seconds + weight)
        for (m, v) in s.values where v.isFinite {
            if var st = b.stats[m.rawValue] { st.add(v); b.stats[m.rawValue] = st } else { b.stats[m.rawValue] = Stat(v) }
            if m.isPower { b.joules[m.rawValue, default: 0] += v * weight }
        }
        open = b
    }

    private func finishLocked(_ b: HistoryBucket) {
        buckets.append(b); unsaved.append(b)
        let cutoff = b.t - retentionDays * 86400
        if let first = buckets.first, first.t < cutoff { buckets.removeAll { $0.t < cutoff } }
    }

    public func log(_ e: HistoryEvent) {
        lock.lock(); defer { lock.unlock() }
        events.append(e); unsavedEvents.append(e)
        if events.count > Self.maxEvents { events.removeFirst(events.count - Self.maxEvents) }
    }

    /// Records today's battery-health reading. Returns a sentence when the battery looks like a
    /// different pack (cycle count went down), so the app can say so instead of drawing one curve.
    @discardableResult
    public func recordBatteryDay(day: String, cycles: Int?, maxCapacityPercent: Double?) -> String? {
        lock.lock(); defer { lock.unlock() }
        var segment = batteryDays.last?.segment ?? 0
        var note: String?
        if let c = cycles, let last = batteryDays.last(where: { $0.cycles != nil })?.cycles, c < last {
            segment += 1
            note = "The cycle count went down from \(last) to \(c). The battery may have been replaced, so its trend starts fresh from today."
        }
        let rec = BatteryDay(day: day, cycles: cycles, maxCapacityPercent: maxCapacityPercent, segment: segment)
        if let i = batteryDays.firstIndex(where: { $0.day == day }) {
            if batteryDays[i] == rec { return nil }
            batteryDays[i] = rec
        } else { batteryDays.append(rec) }
        if batteryDays.count > 1500 { batteryDays.removeFirst(batteryDays.count - 1500) }
        batteryDirty = true
        return note
    }
    private var batteryDirty = false

    public func purge() {
        lock.lock(); defer { lock.unlock() }
        raw = []; buckets = []; open = nil; lastTime = nil; unsaved = []; unsavedEvents = []; events = []; batteryDays = []; batteryDirty = false
    }

    // MARK: reading

    public func view(_ metric: HistoryMetric, _ range: HistoryRange, now: Date) -> HistoryView {
        lock.lock(); defer { lock.unlock() }
        let from = now.addingTimeInterval(-range.seconds)
        let step = range.step
        let count = Int(range.seconds / step)
        var slots = [Stat?](repeating: nil, count: count)
        var observed = 0.0
        var joules = 0.0
        func slot(_ t: TimeInterval) -> Int? {
            let i = Int((t - from.timeIntervalSince1970) / step)
            return i >= 0 && i < count ? i : nil
        }
        if range == .minute || range == .quarter {
            var prev: Date?
            for s in raw where s.time > from && s.time <= now {
                let d = prev.map { s.time.timeIntervalSince($0) } ?? 1
                let w = d > Self.maxStep || d <= 0 ? 1 : d
                prev = s.time
                guard let v = s.values[metric], let i = slot(s.time.timeIntervalSince1970) else { continue }
                observed += w
                if metric.isPower { joules += v * w }
                if var st = slots[i] { st.add(v); slots[i] = st } else { slots[i] = Stat(v) }
            }
        } else {
            let all = open.map { buckets + [$0] } ?? buckets
            let lo = Int(from.timeIntervalSince1970)
            for b in all where b.t + 60 > lo && Double(b.t) <= now.timeIntervalSince1970 {
                // Placed by its start; a minute that straddles the left edge goes in the first slot.
                guard let st = b.stats[metric.rawValue], let i = slot(Swift.max(Double(b.t), from.timeIntervalSince1970)) else { continue }
                observed += b.seconds
                joules += b.joules[metric.rawValue] ?? 0
                if var cur = slots[i] { cur.merge(st); slots[i] = cur } else { slots[i] = st }
            }
        }
        var total: Stat?
        for case let st? in slots { if var t = total { t.merge(st); total = t } else { total = st } }
        let points = slots.enumerated().map { HistoryPoint(start: from.addingTimeInterval(Double($0.offset) * step), stat: $0.element) }
        return HistoryView(metric: metric, range: range, points: points, observedSeconds: Swift.min(observed, range.seconds),
                           min: total?.min, mean: total?.mean, peak: total?.max,
                           wattHours: metric.isPower && observed > 0 ? joules / 3600 : nil,
                           events: events.filter { $0.time > from && $0.time <= now })
    }

    public var storedMinutes: Int { lock.lock(); defer { lock.unlock() }; return buckets.count }

    // MARK: saving (one small line per minute; the caller decides when to write)

    private struct Line: Codable { var b: HistoryBucket?; var e: HistoryEvent? }

    /// Lines not yet written to disk. Calling this marks them as written.
    public func takeUnsavedLines() -> [String] {
        lock.lock(); defer { lock.unlock() }
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970
        var out: [String] = []
        for b in unsaved { if let d = try? enc.encode(Line(b: b.rounded, e: nil)), let s = String(data: d, encoding: .utf8) { out.append(s) } }
        for e in unsavedEvents { if let d = try? enc.encode(Line(b: nil, e: e)), let s = String(data: d, encoding: .utf8) { out.append(s) } }
        unsaved = []; unsavedEvents = []
        return out
    }

    /// Loads saved lines, dropping anything older than the retention period and any line that
    /// cannot be read. Returns true when lines were dropped (the caller then rewrites the file).
    @discardableResult
    public func load(lines: [String], now: Date) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        let cutoff = now.timeIntervalSince1970 - Double(retentionDays) * 86400
        var dropped = false
        var bs: [HistoryBucket] = [], es: [HistoryEvent] = []
        for l in lines where !l.isEmpty {
            guard let d = l.data(using: .utf8), let line = try? dec.decode(Line.self, from: d) else { dropped = true; continue }
            if let b = line.b { if Double(b.t) >= cutoff { bs.append(b) } else { dropped = true } }
            if let e = line.e { if e.time.timeIntervalSince1970 >= cutoff { es.append(e) } else { dropped = true } }
        }
        // Two lines for the same minute (two copies of the app ran): keep the fuller one.
        var byMinute: [Int: HistoryBucket] = [:]
        for b in bs { if let cur = byMinute[b.t] { if b.seconds > cur.seconds { byMinute[b.t] = b }; dropped = true } else { byMinute[b.t] = b } }
        buckets = byMinute.values.sorted { $0.t < $1.t }
        events = Array(es.sorted { $0.time < $1.time }.suffix(Self.maxEvents))
        if es.count > Self.maxEvents { dropped = true }
        return dropped
    }

    /// Everything currently kept, as lines (used to rewrite the file after old lines were dropped).
    public func allLines() -> [String] {
        lock.lock(); defer { lock.unlock() }
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970
        return buckets.compactMap { (try? enc.encode(Line(b: $0.rounded, e: nil))).flatMap { String(data: $0, encoding: .utf8) } }
             + events.compactMap { (try? enc.encode(Line(b: nil, e: $0))).flatMap { String(data: $0, encoding: .utf8) } }
    }

    public func takeBatteryDaysIfChanged() -> Data? {
        lock.lock(); defer { lock.unlock() }
        guard batteryDirty else { return nil }
        batteryDirty = false
        return try? JSONEncoder().encode(batteryDays)
    }
    public func loadBatteryDays(_ d: Data) {
        lock.lock(); defer { lock.unlock() }
        if let v = try? JSONDecoder().decode([BatteryDay].self, from: d) { batteryDays = v }
    }

    // MARK: export (only when the person asks)

    /// Per-minute table as CSV. Numbers and times only — nothing that identifies the Mac or its user.
    public func exportCSV() -> String {
        lock.lock(); defer { lock.unlock() }
        let f = ISO8601DateFormatter()
        var out = "minute_start_utc,observed_seconds"
        for m in HistoryMetric.allCases { out += ",\(m.rawValue)_min_\(m.unit),\(m.rawValue)_mean_\(m.unit),\(m.rawValue)_max_\(m.unit)" }
        out += "\n"
        let all = open.map { buckets + [$0] } ?? buckets
        for b in all {
            out += "\(f.string(from: Date(timeIntervalSince1970: Double(b.t)))),\(Int(b.seconds.rounded()))"
            for m in HistoryMetric.allCases {
                if let s = b.stats[m.rawValue] { out += String(format: ",%.2f,%.2f,%.2f", s.min, s.mean, s.max) } else { out += ",,," }
            }
            out += "\n"
        }
        return out
    }
}

/// Reads and writes the history files. Appends are small; a full rewrite happens only when old
/// lines were dropped at launch or the person purges.
public struct HistoryFiles {
    public var directory: String
    public init(directory: String) { self.directory = directory }
    var log: String { directory + "/history.jsonl" }
    var days: String { directory + "/battery-days.json" }

    public func load(into store: HistoryStore, now: Date) {
        if let text = try? String(contentsOfFile: log, encoding: .utf8) {
            if store.load(lines: text.split(separator: "\n").map(String.init), now: now) { rewrite(from: store) }
        }
        if let d = FileManager.default.contents(atPath: days) { store.loadBatteryDays(d) }
    }
    public func flush(_ store: HistoryStore) {
        let lines = store.takeUnsavedLines()
        if !lines.isEmpty, let data = (lines.joined(separator: "\n") + "\n").data(using: .utf8) {
            if !FileManager.default.fileExists(atPath: log) { FileManager.default.createFile(atPath: log, contents: nil, attributes: [.posixPermissions: 0o600]) }
            if let h = FileHandle(forWritingAtPath: log) { defer { try? h.close() }; _ = try? h.seekToEnd(); try? h.write(contentsOf: data) }
        }
        if let d = store.takeBatteryDaysIfChanged() { try? d.write(to: URL(fileURLWithPath: days), options: .atomic) }
    }
    public func rewrite(from store: HistoryStore) {
        _ = store.takeUnsavedLines()
        let text = store.allLines().joined(separator: "\n") + "\n"
        try? text.data(using: .utf8)?.write(to: URL(fileURLWithPath: log), options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: log)
    }
    public func purge(_ store: HistoryStore) {
        store.purge()
        try? FileManager.default.removeItem(atPath: log)
        try? FileManager.default.removeItem(atPath: days)
    }
    public var bytesOnDisk: Int {
        [log, days].reduce(0) { $0 + (((try? FileManager.default.attributesOfItem(atPath: $1))?[.size] as? Int) ?? 0) }
    }
}
