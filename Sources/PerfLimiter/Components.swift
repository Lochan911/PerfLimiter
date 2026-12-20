// Components.swift — small reusable views: sparkline, metric card, level slider, badges.
import SwiftUI
import PerfLimiterShared

enum Palette {
    static let cpu = Color(red: 0.25, green: 0.56, blue: 1.0)
    static let gpu = Color(red: 0.73, green: 0.36, blue: 0.98)
    static let ane = Color(red: 0.13, green: 0.75, blue: 0.68)
    static let temp = Color(red: 1.0, green: 0.55, blue: 0.2)
    static let limited = Color(red: 1.0, green: 0.62, blue: 0.1)
    static let free = Color(red: 0.2, green: 0.78, blue: 0.4)
}

/// Area sparkline with a soft gradient fill. `maxValue` fixes the scale (e.g. 1 for usage).
struct Sparkline: View {
    var values: [Double]
    var color: Color
    var maxValue: Double? = nil
    var capacity: Int = 90
    var guide: Double? = nil      // optional horizontal guide (e.g. the GPU cap)

    var body: some View {
        Canvas { ctx, size in
            let top = max(maxValue ?? (values.max() ?? 1), 0.0001) * (maxValue == nil ? 1.15 : 1)
            let step = size.width / CGFloat(max(capacity - 1, 1))
            let offset = CGFloat(capacity - values.count) * step
            func pt(_ i: Int, _ v: Double) -> CGPoint {
                CGPoint(x: offset + CGFloat(i) * step, y: size.height - CGFloat(min(v / top, 1)) * (size.height - 2) - 1)
            }
            if let g = guide, g > 0, g < top {
                var p = Path()
                let y = size.height - CGFloat(g / top) * (size.height - 2) - 1
                p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(p, with: .color(Palette.limited.opacity(0.8)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            guard values.count > 1 else { return }
            var line = Path()
            line.move(to: pt(0, values[0]))
            for (i, v) in values.enumerated().dropFirst() { line.addLine(to: pt(i, v)) }
            var area = line
            area.addLine(to: CGPoint(x: pt(values.count - 1, 0).x, y: size.height))
            area.addLine(to: CGPoint(x: offset, y: size.height))
            area.closeSubpath()
            ctx.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.45), color.opacity(0.03)]),
                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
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
                        .contentTransition(.numericText())
                }
                HStack(alignment: .bottom, spacing: 10) {
                    Text("\(Int((usage * 100).rounded()))%")
                        .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                        .frame(width: 64, alignment: .leading)
                        .contentTransition(.numericText())
                        .animation(.easeOut(duration: 0.35), value: Int((usage * 100).rounded()))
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
