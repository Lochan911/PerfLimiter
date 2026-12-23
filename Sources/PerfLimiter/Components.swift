// Components.swift — small reusable views: sparkline, metric card, level slider, badges.
import SwiftUI
import PerfLimiterShared

/// Lighthouse: copper, deep teal and lamp light. What a color means (limited, free, warnings) stays as it was.
enum Palette {
    /// Behind white text. Links and icons use `link`, which is lighter on a dark window.
    static let accent = Color(red: 0.08, green: 0.48, blue: 0.52)
    static let link = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(srgbRed: 0.45, green: 0.80, blue: 0.82, alpha: 1) : NSColor(srgbRed: 0.05, green: 0.40, blue: 0.44, alpha: 1)
    })
    static let cpu = Color(red: 0.84, green: 0.47, blue: 0.22)
    static let gpu = Color(red: 0.10, green: 0.60, blue: 0.64)
    static let ane = Color(red: 0.86, green: 0.65, blue: 0.20)
    static let temp = Color(red: 0.93, green: 0.36, blue: 0.30)
    static let limited = Color(red: 1.0, green: 0.62, blue: 0.1)
    static let free = Color(red: 0.2, green: 0.78, blue: 0.4)
}

// Plain shapes, not a Canvas: one Canvas anywhere in the app costs about 260 MB of graphics
// memory for as long as it is on screen (measured on an M4 Max, macOS 27.3).

/// The curve of a sparkline, open (the line) or closed down to the baseline (the area under it).
private struct SparkShape: Shape {
    var values: [Double]
    var top: Double
    var capacity: Int
    var closed: Bool
    func path(in r: CGRect) -> Path {
        guard values.count > 1 else { return Path() }
        let step = r.width / CGFloat(max(capacity - 1, 1))
        let x0 = r.minX + CGFloat(capacity - values.count) * step
        var p = Path()
        for (i, v) in values.enumerated() {
            let q = CGPoint(x: x0 + CGFloat(i) * step, y: r.maxY - CGFloat(min(v / top, 1)) * (r.height - 2) - 1)
            if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
        }
        if closed {
            p.addLine(to: CGPoint(x: x0 + CGFloat(values.count - 1) * step, y: r.maxY))
            p.addLine(to: CGPoint(x: x0, y: r.maxY))
            p.closeSubpath()
        }
        return p
    }
}

private struct GuideShape: Shape {
    var fraction: Double
    func path(in r: CGRect) -> Path {
        let y = r.maxY - CGFloat(fraction) * (r.height - 2) - 1
        return Path { $0.move(to: CGPoint(x: r.minX, y: y)); $0.addLine(to: CGPoint(x: r.maxX, y: y)) }
    }
}

/// Area sparkline with a soft gradient fill. `maxValue` fixes the scale (e.g. 1 for usage).
struct Sparkline: View {
    var values: [Double]
    var color: Color
    var maxValue: Double? = nil
    var capacity: Int = 90
    var guide: Double? = nil      // optional horizontal guide (e.g. the GPU cap)

    var body: some View {
        let top = max(maxValue ?? (values.max() ?? 1), 0.0001) * (maxValue == nil ? 1.15 : 1)
        ZStack {
            if let g = guide, g > 0, g < top {
                GuideShape(fraction: g / top).stroke(Palette.limited.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            SparkShape(values: values, top: top, capacity: capacity, closed: true)
                .fill(LinearGradient(colors: [color.opacity(0.45), color.opacity(0.03)], startPoint: .top, endPoint: .bottom))
            SparkShape(values: values, top: top, capacity: capacity, closed: false)
                .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.background.opacity(0.55)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator.opacity(0.6), lineWidth: 0.5))
    }
}

/// A usage graph card: name, big percentage, sparkline, and a power line underneath.
struct MetricCard: View {
    var title: String
    var symbol: String
    var color: Color
    var usage: Double          // 0...1
    var history: [Double]
    var power: String
    var footnote: String? = nil
    var readOnly = false

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: symbol).foregroundStyle(color).font(.system(size: 11, weight: .semibold))
                    Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    if readOnly { Badge(text: "READ-ONLY", color: .gray) }
                    Spacer()
                    Text(power).font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(.secondary)
                }
                HStack(alignment: .bottom, spacing: 10) {
                    Text("\(Int((usage * 100).rounded()))%")
                        .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                        .frame(width: 64, alignment: .leading)
                    Sparkline(values: history, color: color, maxValue: 1).frame(height: 34)
                }
                if let footnote {
                    Text(footnote).font(.system(size: 10)).foregroundStyle(.tertiary).lineLimit(1)
                }
            }
        }
    }
}

struct Badge: View {
    var text: String
    var color: Color
    var body: some View {
        Text(text)
            .font(.system(size: 8.5, weight: .bold))
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .background(Capsule().fill(color.opacity(0.18)))
            .foregroundStyle(color)
    }
}

/// 0–100 % in 10 % steps, with a value label and tick marks.
struct LevelSlider: View {
    var title: String
    var symbol: String
    var color: Color
    var value: Int
    var subtitle: String
    var enabled: Bool
    var onChange: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: symbol).foregroundStyle(color).frame(width: 16)
                Text(title).font(.system(size: 12, weight: .medium))
                Spacer()
                Text(value >= 100 ? "No limit" : "\(value)%")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(value >= 100 ? Color.secondary : color)
                    .contentTransition(.numericText())
                    .animation(.spring(duration: 0.3), value: value)
            }
            Slider(value: Binding(get: { Double(value) }, set: { onChange(Int($0.rounded())) }), in: 0...100, step: 10)
                .controlSize(.small)
                .tint(color)
                .disabled(!enabled)
            HStack {
                Text(subtitle).font(.system(size: 10)).foregroundStyle(.secondary)
                Spacer()
            }
        }
        .opacity(enabled ? 1 : 0.55)
    }
}

struct MechanismRow: View {
    var m: MechanismStatus
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(m.active ? Palette.limited : Color.secondary.opacity(0.35)).frame(width: 6, height: 6)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(m.title).font(.system(size: 11, weight: .medium))
                    switch m.kind {
                    case .real: Badge(text: "REAL", color: Palette.free)
                    case .approximate: Badge(text: "APPROX", color: Palette.limited)
                    case .readOnly: Badge(text: "N/A", color: .gray)
                    }
                }
                Text(m.detail).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

extension Double {
    var watts: String { self >= 10 ? String(format: "%.0f W", self) : String(format: "%.1f W", self) }
    var mhz: String { self >= 1000 ? String(format: "%.2f GHz", self / 1000) : String(format: "%.0f MHz", self) }
}
