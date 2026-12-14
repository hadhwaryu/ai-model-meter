import SwiftUI
import WidgetKit

struct UsageEntry: TimelineEntry {
    let date: Date
    let usage: UsageSnapshot
    var preview = false

    static func sample(at now: Date) -> UsageEntry {
        let stamp = now.timeIntervalSince1970
        let weekly = Quota(usedPercent: 57, windowDurationMins: 10080, resetsAt: stamp + 345600)
        let short = Quota(usedPercent: 14, windowDurationMins: 300, resetsAt: stamp + 7200)
        let claude = Quota(usedPercent: 0, windowDurationMins: 300, resetsAt: stamp + 10800)
        let cursor = Quota(usedPercent: 4, windowDurationMins: 10080, resetsAt: stamp + 432000)
        var usage = UsageSnapshot(quotas: [weekly, short], quotaRefresh: now, lastSuccess: now)
        usage.providers = [
            ProviderReading(name: "Codex", plan: "Pro", quotas: [weekly, short]),
            ProviderReading(name: "Claude", plan: "Pro", quotas: [claude]),
            ProviderReading(name: "Cursor", quotas: [cursor], cursorTokens: 70_400_000)
        ]
        usage.monthly = MonthlyUsage(month: UsageSnapshot.monthKey(now), codex: 8_432_100,
                                     claude: 3_211_000, cursor: 70_400_000)
        usage.lastActivity = ["Codex": now.addingTimeInterval(-80), "Cursor": now.addingTimeInterval(-30),
                              "Claude": now.addingTimeInterval(-720)]
        return UsageEntry(date: now, usage: usage, preview: true)
    }
}

struct UsageTimeline: TimelineProvider {
    func placeholder(in context: Context) -> UsageEntry { .sample(at: Date()) }

    func getSnapshot(in context: Context, completion: @escaping (UsageEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : UsageEntry(date: .now, usage: .load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<UsageEntry>) -> Void) {
        let now = Date()
        let usage = UsageSnapshot.load()
        let nextRefresh = now.addingTimeInterval(900)
        let transitions = UsageEntry(date: now, usage: usage).transitionDates
        let dates = transitions.filter { $0 > now && $0 < nextRefresh }
        let entries = ([now] + dates.sorted()).map { UsageEntry(date: $0, usage: usage.current(at: $0)) }
        completion(Timeline(entries: entries, policy: .after(nextRefresh)))
    }
}

struct UsageWidgetView: View {
    let entry: UsageEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        ProviderRings(entry: entry, mode: family == .systemSmall ? .single : .detail)
            .containerBackground(.fill.tertiary, for: .widget)
    }
}

enum RingMode {
    case single, detail, overview

    var families: [WidgetFamily] {
        switch self {
        case .single: [.systemSmall]
        case .detail: [.systemMedium]
        case .overview: [.systemMedium, .systemLarge]
        }
    }
}

struct RingColumn {
    let name: String
    let displayName: String
    let quota: Quota?
}

extension UsageEntry {
    var focusName: String? { usage.focus(at: date)?.name }

    var overviewCards: [RingColumn] { columns(for: .overview) }

    var recentCount: Int {
        usage.readings(at: date).filter { usage.recentUse($0.name, at: date) != nil }.count
    }

    var transitionDates: Set<Date> {
        var dates = [usage.quotaRefresh, usage.tokenRefresh, usage.lastSuccess]
            .compactMap { $0?.addingTimeInterval(600) }
        if let activity = usage.lastActivity {
            dates += activity.values.map { $0.addingTimeInterval(300) }
        }
        dates += usage.quotas.compactMap(\.reset)
        for provider in usage.providers ?? [] {
            if let stamp = provider.observedAt {
                dates.append(Date(timeIntervalSince1970: stamp).addingTimeInterval(600))
            }
            dates += provider.quotas.compactMap(\.reset)
        }
        if let monthEnd = UsageSnapshot.utc.dateInterval(of: .month, for: date)?.end {
            dates.append(monthEnd)
        }
        return Set(dates)
    }

    func columns(for mode: RingMode) -> [RingColumn] {
        let providers = usage.readings(at: date)
        if mode == .overview, providers.count > 1 || providers.first?.name != focusName {
            return providers.prefix(3).map { RingColumn(name: $0.name, displayName: $0.displayName, quota: $0.primary) }
        }
        guard let focus = usage.focus(at: date) else { return [] }
        var windows = focus.quotas.filter { $0.meter == nil || $0.meter == "Spend" }
        if mode == .detail, let primary = focus.primary, let index = windows.firstIndex(of: primary) {
            windows.insert(windows.remove(at: index), at: 0)
        }
        if mode != .single, windows.count > 1 {
            return windows.prefix(3).map { RingColumn(name: focus.name, displayName: focus.displayName, quota: $0) }
        }
        return [RingColumn(name: focus.name, displayName: focus.displayName, quota: focus.primary)]
    }
}

struct OverviewMetrics {
    let expanded: Bool
    let recent: Bool

    var inset: CGFloat { recent ? 0 : 7 }
    var ring: CGFloat { expanded ? (recent ? 64 : 49) : (recent ? 51 : 36) }
    var tokenSize: CGFloat { expanded ? (recent ? 23 : 18) : (recent ? 17 : 14) }
}

struct ProviderRings: View {
    let entry: UsageEntry
    let mode: RingMode
    var expanded = false

    var body: some View {
        let columns = entry.columns(for: mode)
        VStack(spacing: 4) {
            if let first = columns.first {
                if mode == .overview && (expanded || columns.last?.name != first.name || entry.focusName != first.name) {
                    overview
                } else {
                    header(first)
                    if mode == .single {
                        badge(first, size: 64)
                        Text(first.quota.map { $0.title + " remaining" } ?? "Unavailable").font(.caption.bold())
                        reset(first.quota)
                    } else {
                        Divider()
                        HStack(spacing: 6) {
                            ForEach(columns.indices, id: \.self) { index in
                                if index > 0 { Divider() }
                                let column = columns[index]
                                let layout = columns.count > 2 ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 7))
                                layout {
                                    badge(column, size: columns.count > 2 ? 40 : 55)
                                    VStack(alignment: columns.count > 2 ? .center : .leading, spacing: 3) {
                                        Text(column.quota?.title ?? "Unavailable").font(.caption.bold())
                                        reset(column.quota)
                                    }
                                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                        footer(first.name)
                    }
                }
            } else {
                Text("Usage unavailable").font(.headline)
                Text("Open AI Usage to refresh.").foregroundStyle(.secondary)
            }
        }
        .font(.caption2).lineLimit(1).minimumScaleFactor(0.72)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .privacySensitive()
    }

    private func dot(_ column: RingColumn) -> some View {
        let last = entry.usage.recentUse(column.name, at: entry.date)
        return ActivityDot(last: last, unavailable: column.quota == nil && last == nil)
    }

    private func header(_ column: RingColumn) -> some View {
        HStack(spacing: 5) {
            ProviderMark(name: column.name)
            Text(column.displayName).font(.headline)
            Spacer(minLength: 0)
            if entry.preview { Text("Sample") }
            else {
                dot(column)
                if mode != .single, let last = entry.usage.recentUse(column.name, at: entry.date) {
                    Text("Used \(last, style: .relative) ago").foregroundStyle(.secondary)
                }
            }
        }
    }

    private var overview: some View {
        VStack(spacing: expanded ? 8 : 4) {
            HStack {
                Text(entry.preview ? "AI Usage · Sample" : "AI Usage").font(.headline)
                Spacer(minLength: 4)
            }
            let layout = expanded ? AnyLayout(VStackLayout(spacing: 7)) : AnyLayout(HStackLayout(spacing: 5))
            layout {
                let cards = entry.overviewCards
                ForEach(cards.indices, id: \.self) { index in
                    let column = cards[index]
                    let recent = entry.usage.recentUse(column.name, at: entry.date) != nil
                    let selected = entry.focusName == column.name
                    let metrics = OverviewMetrics(expanded: expanded, recent: recent)
                    overviewCell(column, metrics: metrics)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            let card = RoundedRectangle(cornerRadius: expanded ? 14 : 11, style: .continuous)
                            card.fill(recent ? Color.green.opacity(0.16) : Color.primary.opacity(0.035))
                            if selected { card.strokeBorder(.primary.opacity(0.3), lineWidth: 1) }
                        }
                        .padding(.vertical, metrics.inset)
                        .padding(.horizontal, recent ? 0 : (expanded ? 6 : 3))
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            if expanded {
                HStack {
                    Text("\(entry.recentCount) recently active").fontWeight(.medium)
                    Spacer()
                    if let updated = entry.usage.lastSuccess {
                        Text("Updated \(updated, style: .relative) ago").foregroundStyle(.secondary)
                    }
                }.font(.caption)
            }
        }
    }

    @ViewBuilder private func overviewCell(_ column: RingColumn, metrics: OverviewMetrics) -> some View {
        let recent = metrics.recent
        let name = column.name
        let title = HStack(spacing: 4) {
            ProviderMark(name: name, size: expanded ? 17 : 14)
            Text(column.displayName).font(expanded ? .headline : .caption.bold())
        }
        let status = HStack(spacing: 4) {
            dot(column)
            if expanded, let last = entry.usage.lastActivity?[name], last <= entry.date {
                Text("Used \(last, style: .relative) ago")
            } else {
                Text(recent ? "Recent" : column.quota == nil ? "No quota" : "Idle")
            }
        }.foregroundStyle(.secondary)
        let tokens = Text(entry.usage.monthlyLabel(for: name, at: entry.date) ?? "—")
            .font(.system(size: metrics.tokenSize, weight: .bold, design: .rounded))
        let source = Text(entry.usage.monthlySource(for: name, at: entry.date)).foregroundStyle(.secondary)
        if expanded {
            HStack(spacing: 10) {
                badge(column, size: metrics.ring)
                VStack(alignment: .leading, spacing: 3) {
                    title
                    status
                    if let quota = column.quota {
                        Text(quota.title).fontWeight(.medium)
                        reset(quota)
                    }
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    tokens
                    source
                }
            }.padding(.horizontal, 11)
        } else {
            GeometryReader { bounds in
                VStack(spacing: 1) {
                    title
                    badge(column, size: max(30, min(metrics.ring, bounds.size.height - 70)))
                    Text(column.quota?.title ?? "Unavailable").foregroundStyle(.secondary)
                    HStack(spacing: 3) {
                        tokens
                        source
                    }.frame(height: 18)
                    status
                }
                .padding(.horizontal, 3)
                .frame(width: bounds.size.width, height: bounds.size.height)
            }
        }
    }

    private func footer(_ name: String) -> some View {
        HStack {
            let count = entry.usage.monthlyLabel(for: name, at: entry.date) ?? "—"
            Text(count).font(.headline.monospacedDigit())
            Text("tokens this month")
            Spacer(minLength: 0)
            Text(entry.usage.monthlySource(for: name, at: entry.date)).foregroundStyle(.secondary)
        }.font(.caption)
    }

    @ViewBuilder private func badge(_ column: RingColumn, size: CGFloat) -> some View {
        if let quota = column.quota {
            QuotaBadge(quota: quota, diameter: size, showsPercent: true)
                .accessibilityLabel("\(quota.remaining)% remaining")
        } else {
            Image(systemName: "circle.dotted").resizable().foregroundStyle(.secondary)
                .frame(width: size, height: size)
        }
    }

    private func reset(_ quota: Quota?) -> some View {
        let text = quota?.reset.map {
            "Resets " + $0.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        } ?? quota?.resetText ?? "No quota data"
        return Text(text).foregroundStyle(.secondary).accessibilityLabel(quota?.resetText ?? text)
    }
}

private struct RingContent: View {
    let entry: UsageEntry
    let mode: RingMode
    @Environment(\.widgetFamily) private var family

    var body: some View {
        ProviderRings(entry: entry, mode: mode, expanded: family == .systemLarge)
            .containerBackground(.fill.tertiary, for: .widget)
    }
}

private protocol RingWidget: Widget {
    var mode: RingMode { get }
    var kind: String { get }
    var title: String { get }
    var summary: String { get }
}

extension RingWidget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: UsageTimeline()) { entry in
            RingContent(entry: entry, mode: mode)
        }
        .configurationDisplayName(title)
        .description(summary)
        .supportedFamilies(mode.families)
    }
}

private struct SingleWidget: RingWidget {
    let mode = RingMode.single
    let kind = "ProviderSingle"
    let title = "Single"
    let summary = "The menu bar provider’s primary allowance and reset."
}

private struct DetailWidget: RingWidget {
    let mode = RingMode.detail
    let kind = "ProviderDetail"
    let title = "Detailed"
    let summary = "Compare up to three allowance windows for the menu bar provider."
}

private struct OverviewWidget: RingWidget {
    let mode = RingMode.overview
    let kind = "ProviderOverview"
    let title = "Overview"
    let summary = "Compare monthly tokens, recent usage and remaining allowances. Expand for resets."
}

#if !WIDGET_PREVIEW
@main
#endif
struct CodexUsageWidgets: WidgetBundle {
    var body: some Widget {
        CodexUsageWidget()
        SingleWidget()
        DetailWidget()
        OverviewWidget()
    }
}

struct CodexUsageWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CodexUsageWidget", provider: UsageTimeline()) { entry in
            UsageWidgetView(entry: entry)
        }
        .configurationDisplayName("Codex Usage")
        .description("Follow the menu selection in a small or detailed widget.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
