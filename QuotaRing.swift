import SwiftUI

extension Quota {
    var tint: Color {
        if remaining < 10 { return .red }
        if remaining <= 30 { return .orange }
        return .green
    }

    var resetText: String {
        if let resetDay { return "Resets " + resetDay }
        return reset.map { "Resets \($0.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))" }
            ?? "Reset time unavailable"
    }
}

struct QuotaRing: View {
    let quota: Quota
    let width: CGFloat

    var body: some View {
        Circle().stroke(.secondary.opacity(0.24), lineWidth: width)
            .overlay {
                Circle()
                    .trim(from: 0, to: CGFloat(quota.remaining) / 100)
                    .stroke(quota.tint, style: StrokeStyle(lineWidth: width, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .padding(width / 2)
            .accessibilityHidden(true)
    }
}

struct QuotaBadge: View {
    let quota: Quota
    var diameter: CGFloat = 20
    var showsPercent = false

    @Environment(\.colorScheme) private var colorScheme

    private var color: Color {
        switch quota.ringLevel {
        case .critical:
            colorScheme == .dark
                ? Color(red: 0.91, green: 0.36, blue: 0.34)
                : Color(red: 0.66, green: 0.13, blue: 0.13)
        case .low:
            colorScheme == .dark
                ? Color(red: 0.95, green: 0.62, blue: 0.29)
                : Color(red: 0.68, green: 0.33, blue: 0.06)
        default:
            colorScheme == .dark
                ? Color(red: 0.38, green: 0.92, blue: 0.74)
                : Color(red: 0.12, green: 0.48, blue: 0.21)
        }
    }

    var body: some View {
        let strokeWidth = diameter / 11
        let number = quota.remaining.formatted(.number.grouping(.never))
        let fontScale = showsPercent ? 0.32 : quota.remaining == 100 ? 0.35 : 0.45
        Circle()
            .strokeBorder(quota.remaining == 0 ? color : Color.secondary.opacity(0.25), lineWidth: strokeWidth)
            .overlay {
                Circle()
                    .trim(from: 0, to: CGFloat(quota.remaining) / 100)
                    .stroke(color, style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(strokeWidth / 2)
            }
            .overlay {
                Text(number + (showsPercent ? "%" : ""))
                    .font(.system(size: diameter * fontScale, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(diameter / 12)
                    .foregroundStyle(showsPercent ? Color.primary : color)
            }
            .frame(width: diameter, height: diameter)
    }
}

struct ProviderMark: View {
    let name: String
    var size: CGFloat = 17
    var monochrome = false

    var body: some View {
        Group {
            switch name {
            case "Codex":
                ZStack {
                    ForEach(0..<6) { i in
                        Path { path in
                            path.move(to: CGPoint(x: 12, y: 16))
                            path.addLine(to: CGPoint(x: 5, y: 12))
                            path.addCurve(to: CGPoint(x: 14, y: 3), control1: CGPoint(x: 2, y: 5),
                                          control2: CGPoint(x: 9, y: -1))
                            path.addLine(to: CGPoint(x: 15.5, y: 4))
                            path.addLine(to: CGPoint(x: 8.5, y: 8))
                            path.addLine(to: CGPoint(x: 8.5, y: 14))
                        }
                        .stroke(style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                        .rotationEffect(.degrees(Double(i) * 60))
                    }
                }
            case "Claude":
                ZStack {
                    ForEach(0..<12) { i in
                        Capsule().frame(width: 2.4, height: i.isMultiple(of: 2) ? 12 : 10)
                            .offset(y: -5).rotationEffect(.degrees(Double(i) * 30))
                    }
                }.foregroundStyle(monochrome ? Color.primary : .orange)
            case "Cursor":
                Path { path in
                    path.move(to: CGPoint(x: 12, y: 1))
                    for point in [CGPoint(x: 22, y: 6), CGPoint(x: 22, y: 18), CGPoint(x: 12, y: 23),
                                  CGPoint(x: 2, y: 18), CGPoint(x: 2, y: 6)] { path.addLine(to: point) }
                    path.closeSubpath()
                    path.move(to: CGPoint(x: 2, y: 6))
                    path.addLine(to: CGPoint(x: 12, y: 12))
                    path.addLine(to: CGPoint(x: 22, y: 6))
                    path.addLine(to: CGPoint(x: 12, y: 23))
                    path.addLine(to: CGPoint(x: 12, y: 12))
                }.stroke(style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            default:
                Image(systemName: "chart.pie").font(.title2)
            }
        }
        .frame(width: 24, height: 24)
        .scaleEffect(size / 24)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct ActivityDot: View {
    let last: Date?
    let unavailable: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "circle.fill")
            .font(.system(size: 7))
            .foregroundStyle(unavailable ? Color.red : last == nil ? .gray : .green)
            .symbolEffect(.pulse, options: .repeating, isActive: last != nil && !reduceMotion && !unavailable)
            .frame(width: 7, height: 7)
            .accessibilityLabel(unavailable ? "Allowance unavailable" : last == nil ? "No recent usage detected" : "Recent usage")
    }
}
