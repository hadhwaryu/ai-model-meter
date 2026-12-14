import SwiftUI
import WidgetKit

struct UsageEntry: TimelineEntry {
    let date: Date
    let usage: UsageSnapshot
    var preview = false
}

struct UsageTimeline: TimelineProvider {
    func placeholder(in context: Context) -> UsageEntry {
        let now = Date()
        let weekly = Quota(usedPercent: 82, windowDurationMins: 10080, resetsAt: now.addingTimeInterval(86400).timeIntervalSince1970)
        let buckets = (0..<7).compactMap { offset in
            Calendar.current.date(byAdding: .day, value: -offset, to: now).map {
                TokenBucket(startDate: UsageSnapshot.dayKey($0), tokens: 124_000)
            }
        }
        var usage = UsageSnapshot(quotas: [weekly], buckets: buckets,
                                  quotaRefresh: now, tokenRefresh: now, lastSuccess: now)
        let short = Quota(usedPercent: 44, windowDurationMins: 300, resetsAt: now.timeIntervalSince1970 + 7200)
        usage.providers = [
            ProviderReading(name: "Codex", plan: "Plus", quotas: [short, weekly]),
            ProviderReading(name: "Claude", plan: "Pro", quotas: [short])
        ]
        return UsageEntry(date: now, usage: usage, preview: true)
    }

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
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                let plan = entry.preview ? nil : entry.usage.planName(at: entry.date)
                Text(family == .systemSmall && plan != nil ? "Codex" : "Codex usage").font(.headline)
                if let plan {
                    Text(plan)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .accessibilityLabel("\(plan) plan")
                        .privacySensitive()
                }
                Spacer(minLength: 0)
                if entry.preview {
                    Text("Sample").font(.caption2).foregroundStyle(.secondary)
                }
            }
            if family == .systemSmall {
                VStack(alignment: .leading, spacing: 6) {
                    allowanceDetails
                    Divider()
                    tokenDetails
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    allowanceDetails.frame(maxWidth: .infinity, alignment: .leading)
                    Divider()
                    tokenDetails.frame(maxWidth: .infinity, alignment: .leading)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.caption2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private var allowanceDetails: some View {
        let usage = entry.usage
        return VStack(alignment: .leading, spacing: 3) {
            Text("Weekly allowance").fontWeight(.semibold)
            if let quota = usage.weeklyQuota, (quota.reset ?? .distantFuture) > entry.date {
                HStack(spacing: 7) {
                    QuotaBadge(quota: quota, diameter: family == .systemSmall ? 36 : 48, showsPercent: true)
                        .accessibilityLabel("\(quota.remaining)% remaining")
                    VStack(alignment: .leading, spacing: 2) {
                        if let reset = quota.reset {
                            Text("Resets \(reset.formatted(.dateTime.month(.abbreviated).day()))")
                            Text(reset.formatted(date: .omitted, time: .shortened))
                        } else {
                            Text("Reset time unavailable")
                        }
                        if usage.quotaIsStale(at: entry.date, for: [quota]) {
                            Text("Stale allowance")
                        }
                    }
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                }
            } else {
                Text("Allowance unavailable").foregroundStyle(.secondary)
            }
        }
    }

    private var tokenDetails: some View {
        let usage = entry.usage
        let stale = usage.isStale(since: usage.tokenRefresh, at: entry.date)
        return VStack(alignment: .leading, spacing: 3) {
            Text("7-day tokens").fontWeight(.semibold)
            if let summary = usage.reportedTokens(days: 7, ending: entry.date) {
                let compactTotal = summary.total.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(compactTotal)
                        .font(.headline.monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                        .accessibilityLabel("\(summary.total.formatted()) tokens")
                    if summary.reportedDays < 7 {
                        Text("\(summary.reportedDays)/7 days")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize()
                            .accessibilityLabel("\(summary.reportedDays) of 7 days reported")
                    }
                }
                if stale {
                    Text("Stale token data").foregroundStyle(.secondary)
                }
            } else {
                Text("Unavailable").foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

enum RingMode { case single, detail, overview }

struct RingColumn {
    let name: String
    let plan: String?
    let quota: Quota?
}

extension UsageEntry {
    var transitionDates: Set<Date> {
        var dates = [usage.quotaRefresh, usage.tokenRefresh, usage.lastSuccess]
            .compactMap { $0?.addingTimeInterval(600) }
        dates += usage.quotas.compactMap(\.reset)
        for provider in usage.providers ?? [] {
            if let stamp = provider.observedAt {
                dates.append(Date(timeIntervalSince1970: stamp).addingTimeInterval(600))
            }
            dates += provider.quotas.compactMap(\.reset)
        }
        if let midnight = Calendar.current.dateInterval(of: .day, for: date)?.end {
            dates.append(midnight)
        }
        return Set(dates)
    }

    func columns(for mode: RingMode) -> [RingColumn] {
        let providers = usage.readings(at: date)
        if mode == .overview, providers.count > 1 {
            return providers.prefix(3).map { RingColumn(name: $0.name, plan: $0.plan, quota: $0.primary) }
        }
        guard let focus = providers.first(where: { $0.name == usage.selectedName }) ?? providers.first
        else { return [] }
        let windows = focus.quotas.filter { $0.meter == nil || $0.meter == "Spend" }
        if mode != .single, windows.count > 1 {
            return windows.prefix(3).map { RingColumn(name: focus.name, plan: focus.plan, quota: $0) }
        }
        return [RingColumn(name: focus.name, plan: focus.plan, quota: focus.primary)]
    }
}

struct ProviderRings: View {
    let entry: UsageEntry
    let mode: RingMode

    var body: some View {
        let columns = entry.columns(for: mode)
        VStack(spacing: 5) {
            if let first = columns.first {
                let overview = mode == .overview && columns.count > 1 && first.name != columns.last?.name
                if !overview {
                    HStack(spacing: 5) {
                        Text(first.name).font(.headline)
                        plan(first.plan)
                        Spacer(minLength: 0)
                        if entry.preview { Text("Sample").foregroundStyle(.secondary) }
                    }
                } else if entry.preview {
                    Text("Sample").foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    ForEach(columns.indices, id: \.self) { index in
                        let column = columns[index]
                        VStack(spacing: 3) {
                            if overview {
                                HStack(spacing: 3) {
                                    Text(column.name).fontWeight(.semibold)
                                    plan(column.plan)
                                }
                            }
                            if let quota = column.quota {
                                QuotaBadge(quota: quota, diameter: overview && entry.preview ? 40 : 56, showsPercent: true)
                                    .accessibilityLabel("\(quota.remaining)% remaining")
                                Text(quota.title).fontWeight(.medium)
                                if let reset = quota.reset {
                                    Text("Resets \(reset.formatted(.dateTime.month(.abbreviated).day()))")
                                        .foregroundStyle(.secondary)
                                    Text(reset.formatted(date: .omitted, time: .shortened))
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text("Reset unknown").foregroundStyle(.secondary)
                                }
                            } else {
                                Image(systemName: "circle.dotted").font(.title)
                                    .frame(height: entry.preview ? 40 : 56)
                                Text("No quota data")
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .accessibilityElement(children: .combine)
                    }
                }
            } else {
                Text("Usage unavailable").font(.headline)
                Text("Open Codex Usage to refresh.").foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .font(.caption2)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .privacySensitive()
    }

    private func plan(_ name: String?) -> some View {
        Text(name ?? "Plan unknown").foregroundStyle(.secondary)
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
            ProviderRings(entry: entry, mode: mode)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName(title)
        .description(summary)
        .supportedFamilies(mode == .single ? [.systemSmall] : [.systemMedium])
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
    let summary = "Compare providers or see one provider’s allowance windows."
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
        .description("Weekly allowance, local reset time, and the past seven days of tokens.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
