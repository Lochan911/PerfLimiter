// HistoryViews.swift — the History page: one metric over a chosen time range, what changed in
// that time, and what is stored.
import SwiftUI
import PerfLimiterShared

private func number(_ v: Double, _ unit: String) -> String {
    (abs(v) < 10 ? String(format: "%.1f", v) : String(format: "%.0f", v)) + " " + unit
}

struct HistoryTab: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let v = model.history.view(model.historyMetric, model.historyRange, now: Date())
        let scale = self.scale(v)
        Form {
            Section {
                Picker("Show", selection: $model.historyMetric) {
                    ForEach(HistoryMetric.allCases, id: \.self) { Text("\($0.title) (\($0.unit))").tag($0) }
                }
                Picker("Time range", selection: $model.historyRange) {
                    ForEach(HistoryRange.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top, spacing: 6) {
                        VStack(alignment: .trailing) {
                            Text(number(scale.hi, v.metric.unit)); Spacer(); Text(number(scale.lo, v.metric.unit))
                        }
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
                        HistoryChart(view: v, lo: scale.lo, hi: scale.hi, color: color(v.metric), hover: $model.historyHover)
                    }
                    .frame(height: 130)
                    HStack {
                        Text(time(v.points.first?.start ?? Date(), v.range)); Spacer(); Text("now")
                    }
                    .font(.caption2).foregroundStyle(.secondary).padding(.leading, 58)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Chart of \(v.metric.title) over the last \(v.range.rawValue)")
                .accessibilityValue(summary(v))

                Text(hoverLine(v) ?? summary(v)).font(.callout.monospacedDigit())
                if let wh = v.wattHours {
                    Text("Energy over the observed time: \(wh < 10 ? String(format: "%.2f", wh) : String(format: "%.0f", wh)) Wh. Watts are a rate; watt-hours are what was used.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text(v.coverageText).font(.caption).foregroundStyle(.secondary)
            } header: { Text("History") }

            Section {
                if v.events.isEmpty {
                    Text("No changes were recorded in this time.").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(v.events.suffix(8).reversed()) { e in
                    HStack(alignment: .top) {
                        Text(time(e.time, v.range)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Text(e.text).font(.caption)
                    }
                }
            } header: { Text("What changed?") }

            Section {
                DisclosureGroup("Readings as a table") {
                    let rows = v.points.filter { $0.stat != nil }.suffix(12).reversed()
                    if rows.isEmpty { Text("No readings.").font(.caption).foregroundStyle(.secondary) }
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, p in
                        HStack {
                            Text(time(p.start, v.range)); Spacer()
                            Text("min \(number(p.stat!.min, v.metric.unit)) · mean \(number(p.stat!.mean, v.metric.unit)) · peak \(number(p.stat!.max, v.metric.unit))")
                        }
                        .font(.caption.monospacedDigit())
                    }
                }
            }

            Section {
                Picker("Keep history for", selection: Binding(get: { model.historyRetentionDays }, set: { model.setHistoryRetention($0) })) {
                    Text("1 day").tag(1); Text("7 days").tag(7); Text("30 days").tag(30)
                }
                Text(model.historyStorageLine + ". Kept on this Mac only. It holds measurements and PerfLimiter's own notes — no app names, window titles, addresses or identifiers.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Export CSV…") { model.exportHistory() }
                    Button("Delete history…", role: .destructive) { model.confirmPurgeHistory = true }
                    if let n = model.exportNote { Text(n).font(.caption).foregroundStyle(.secondary) }
                }
                .controlSize(.small)
                .confirmationDialog("Delete all recorded history?", isPresented: $model.confirmPurgeHistory) {
                    Button("Delete history", role: .destructive) { model.purgeHistory() }
                } message: { Text("This removes the recorded measurements, notes and the battery-health trend from this Mac. It cannot be undone. Your settings stay.") }
            } header: { Text("Storage") }
        }
        .formStyle(.grouped)
        .id(model.historyRevision)
    }

    private func scale(_ v: HistoryView) -> (lo: Double, hi: Double) {
        switch v.metric {
        case .cpuUsage, .gpuUsage, .batteryCharge: return (0, 100)
        case .memoryUsed: return (0, max(model.sample.memTotalGB, v.peak ?? 1))
        case .temperature: return (floor((v.min ?? 30) - 3), ceil((v.peak ?? 60) + 3))
        case .systemPower, .cpuPower, .gpuPower:
            let p = max(v.peak ?? 1, 1)
            let stepSize: Double = p <= 10 ? 2 : p <= 50 ? 10 : 25
            return (0, ceil(p / stepSize) * stepSize)
        }
    }
    private func color(_ m: HistoryMetric) -> Color {
        switch m {
        case .cpuPower, .cpuUsage: return Palette.cpu
        case .gpuPower, .gpuUsage: return Palette.gpu
        case .temperature: return Palette.temp
        case .batteryCharge: return Palette.free
        case .memoryUsed: return Palette.ane
        case .systemPower: return Palette.limited
        }
    }
    private func time(_ d: Date, _ r: HistoryRange) -> String {
        switch r {
        case .minute, .quarter: return d.formatted(date: .omitted, time: .standard)
        case .hour, .day: return d.formatted(date: .omitted, time: .shortened)
        case .week: return d.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        }
    }
    private func summary(_ v: HistoryView) -> String {
        guard let lo = v.min, let mean = v.mean, let peak = v.peak else { return "No readings in this time." }
        return "Min \(number(lo, v.metric.unit)) · Mean \(number(mean, v.metric.unit)) · Peak \(number(peak, v.metric.unit))"
    }
    private func hoverLine(_ v: HistoryView) -> String? {
        guard let h = model.historyHover, h >= 0, h < v.points.count else { return nil }
        let p = v.points[h]
        guard let s = p.stat else { return "\(time(p.start, v.range)) — no reading (gap)" }
        if s.n == 1 { return "\(time(p.start, v.range)) — \(number(s.mean, v.metric.unit))" }
        return "\(time(p.start, v.range)) — min \(number(s.min, v.metric.unit)) · mean \(number(s.mean, v.metric.unit)) · peak \(number(s.max, v.metric.unit))"
    }
}

/// Mean as a line, minimum-to-maximum as a band. Where nothing was observed, nothing is drawn.
struct HistoryChart: View {
    let view: HistoryView
    let lo: Double, hi: Double
    let color: Color
    @Binding var hover: Int?

    var body: some View {
        GeometryReader { geo in
            let n = view.points.count
            let d = drawing(geo.size)
            ZStack {
                d.grid.stroke(.secondary.opacity(0.2), lineWidth: 0.5)
                d.events.stroke(Palette.limited.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                d.ticks.stroke(color.opacity(0.5), lineWidth: max(geo.size.width / CGFloat(max(n, 1)), 1.5))
                d.dots.fill(color)
                d.band.fill(color.opacity(0.22))
                d.band.stroke(color.opacity(0.35), lineWidth: 0.5)
                d.line.stroke(color, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                if let h = hover, h >= 0, h < n {
                    let hx = (CGFloat(h) + 0.5) * geo.size.width / CGFloat(max(n, 1))
                    Path { $0.move(to: CGPoint(x: hx, y: 0)); $0.addLine(to: CGPoint(x: hx, y: geo.size.height)) }
                        .stroke(.primary.opacity(0.6), lineWidth: 1)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.04)))
            .onContinuousHover { phase in
                switch phase {
                case .active(let p): hover = min(n - 1, max(0, Int(p.x / max(geo.size.width, 1) * CGFloat(n))))
                case .ended: hover = nil
                }
            }
        }
    }

    // Plain shapes, not a Canvas: one Canvas anywhere in the app costs about 260 MB of graphics
    // memory for as long as it is on screen (measured on an M4 Max, macOS 27.3).
    private struct Drawing { var grid = Path(), events = Path(), ticks = Path(), dots = Path(), band = Path(), line = Path() }

    private func drawing(_ size: CGSize) -> Drawing {
        var d = Drawing()
        let n = view.points.count
        let w = size.width / CGFloat(max(n, 1))
        func y(_ v: Double) -> CGFloat { size.height * (1 - CGFloat((min(max(v, lo), hi) - lo) / max(hi - lo, 0.0001))) }
        func x(_ k: Int) -> CGFloat { (CGFloat(k) + 0.5) * w }
        for f in [0.0, 0.5, 1.0] { d.grid.move(to: CGPoint(x: 0, y: size.height * f)); d.grid.addLine(to: CGPoint(x: size.width, y: size.height * f)) }
        if let first = view.points.first?.start {
            for e in view.events {
                let ex = CGFloat(e.time.timeIntervalSince(first) / view.range.seconds) * size.width
                d.events.move(to: CGPoint(x: ex, y: 0)); d.events.addLine(to: CGPoint(x: ex, y: size.height))
            }
        }
        var i = 0
        while i < n {
            guard view.points[i].stat != nil else { i += 1; continue }
            var j = i
            while j + 1 < n, view.points[j + 1].stat != nil { j += 1 }
            if i == j {
                let s = view.points[i].stat!
                d.ticks.move(to: CGPoint(x: x(i), y: y(s.max))); d.ticks.addLine(to: CGPoint(x: x(i), y: y(s.min)))
                d.dots.addEllipse(in: CGRect(x: x(i) - 1.5, y: y(s.mean) - 1.5, width: 3, height: 3))
            } else {
                for k in i...j {
                    let s = view.points[k].stat!
                    if k == i { d.band.move(to: CGPoint(x: x(k), y: y(s.max))); d.line.move(to: CGPoint(x: x(k), y: y(s.mean))) }
                    else { d.band.addLine(to: CGPoint(x: x(k), y: y(s.max))); d.line.addLine(to: CGPoint(x: x(k), y: y(s.mean))) }
                }
                for k in stride(from: j, through: i, by: -1) { d.band.addLine(to: CGPoint(x: x(k), y: y(view.points[k].stat!.min))) }
                d.band.closeSubpath()
            }
            i = j + 1
        }
        return d
    }
}

/// The charge-reminder controls on the Battery page.
struct ChargeReminderSection: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let cfg = model.reminderConfig
        Section {
            Toggle("Remind me when the battery reaches \(Int(model.chargeReminderTarget)) %",
                   isOn: Binding(get: { model.chargeReminderOn }, set: { model.setChargeReminder($0) }))
            Stepper("Reminder level: \(Int(model.chargeReminderTarget)) %", value: $model.chargeReminderTarget, in: 50...95, step: 5)
            if model.chargeReminderOn {
                VStack(alignment: .leading, spacing: 2) {
                    Text(cfg.label).font(.callout.weight(.medium))
                    Text(model.reminderStatusLine).font(.caption).foregroundStyle(.secondary)
                    Text(notificationLine).font(.caption).foregroundStyle(model.notificationStatus == "allowed" ? Color.secondary : Color.orange)
                }
            }
            if let t = model.reminderText { ReminderBanner(text: t) }
            Text("This is a reminder, not a charge limit: PerfLimiter does not stop charging and never drains the battery. You are reminded once, and again only after the charge has dropped to \(Int(cfg.rearmAt)) % or lower. While the Mac sleeps or the lid is closed no reminder is sent — PerfLimiter does not keep the Mac awake for it — so you get it at the next wake if the level was passed. To have macOS itself hold the charge, use Apple's Charge Limit (80–100 %) in System Settings → Battery → Charging, if your macOS offers it.")
                .font(.caption).foregroundStyle(.secondary)
        } header: { Text("Charge reminder") }
    }
    private var notificationLine: String {
        switch model.notificationStatus {
        case "allowed": return "macOS notifications are allowed for PerfLimiter."
        case "off": return "Notifications are off for PerfLimiter, so the reminder shows only in the menu-bar panel. Turn them on in System Settings → Notifications → PerfLimiter."
        case "unavailable": return "Notifications are not available in this build; the reminder shows in the menu-bar panel."
        default: return "macOS has not been asked for notification permission yet; until you allow it the reminder shows only in the menu-bar panel."
        }
    }
}

struct ReminderBanner: View {
    @EnvironmentObject var model: AppModel
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(text, systemImage: "bell.badge").font(.caption.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Snooze 30 min") { model.snoozeReminder() }
                Button("Dismiss") { model.dismissReminder() }
            }
            .controlSize(.small)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.free.opacity(0.15)))
    }
}
