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
                // Grok mark from https://grok.com/build, centered from its 34 × 32 viewBox.
                Path { path in
                    path.move(to: CGPoint(x: 9.440, y: 15.205))
                    path.addLine(to: CGPoint(x: 17.263, y: 9.424))
                    path.addCurve(to: CGPoint(x: 18.377, y: 9.691),
                                  control1: CGPoint(x: 17.646, y: 9.141), control2: CGPoint(x: 18.194, y: 9.251))
                    path.addCurve(to: CGPoint(x: 16.996, y: 16.719),
                                  control1: CGPoint(x: 19.339, y: 12.013), control2: CGPoint(x: 18.909, y: 14.803))
                    path.addCurve(to: CGPoint(x: 9.987, y: 18.098),
                                  control1: CGPoint(x: 15.082, y: 18.635), control2: CGPoint(x: 12.420, y: 19.055))
                    path.addLine(to: CGPoint(x: 7.328, y: 19.330))
                    path.addCurve(to: CGPoint(x: 18.664, y: 18.395),
                                  control1: CGPoint(x: 11.141, y: 21.939), control2: CGPoint(x: 15.771, y: 21.294))
                    path.addCurve(to: CGPoint(x: 21.005, y: 10.142),
                                  control1: CGPoint(x: 20.959, y: 16.098), control2: CGPoint(x: 21.670, y: 12.966))
                    path.addLine(to: CGPoint(x: 21.011, y: 10.148))
                    path.addCurve(to: CGPoint(x: 23.708, y: 0.949),
                                  control1: CGPoint(x: 20.047, y: 5.999), control2: CGPoint(x: 21.248, y: 4.340))
                    path.addCurve(to: CGPoint(x: 23.882, y: 0.706),
                                  control1: CGPoint(x: 23.766, y: 0.869), control2: CGPoint(x: 23.824, y: 0.788))
                    path.addLine(to: CGPoint(x: 20.646, y: 3.946))
                    path.addLine(to: CGPoint(x: 20.646, y: 3.936))
                    path.addLine(to: CGPoint(x: 9.438, y: 15.207))
                    path.closeSubpath()
                    path.move(to: CGPoint(x: 7.826, y: 16.610))
                    path.addCurve(to: CGPoint(x: 7.896, y: 7.607),
                                  control1: CGPoint(x: 5.089, y: 13.993), control2: CGPoint(x: 5.561, y: 9.942))
                    path.addCurve(to: CGPoint(x: 14.921, y: 6.210),
                                  control1: CGPoint(x: 9.623, y: 5.878), control2: CGPoint(x: 12.452, y: 5.172))
                    path.addLine(to: CGPoint(x: 17.574, y: 4.983))
                    path.addCurve(to: CGPoint(x: 15.781, y: 4.004),
                                  control1: CGPoint(x: 17.096, y: 4.638), control2: CGPoint(x: 16.483, y: 4.266))
                    path.addCurve(to: CGPoint(x: 6.220, y: 5.930),
                                  control1: CGPoint(x: 12.604, y: 2.696), control2: CGPoint(x: 8.802, y: 3.347))
                    path.addCurve(to: CGPoint(x: 4.296, y: 15.503),
                                  control1: CGPoint(x: 3.736, y: 8.417), control2: CGPoint(x: 2.955, y: 12.240))
                    path.addCurve(to: CGPoint(x: 2.001, y: 21.407),
                                  control1: CGPoint(x: 5.298, y: 17.941), control2: CGPoint(x: 3.656, y: 19.666))
                    path.addCurve(to: CGPoint(x: 0.353, y: 23.294),
                                  control1: CGPoint(x: 1.415, y: 22.024), control2: CGPoint(x: 0.827, y: 22.641))
                    path.addLine(to: CGPoint(x: 7.824, y: 16.612))
                    path.closeSubpath()
                }.fill()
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
