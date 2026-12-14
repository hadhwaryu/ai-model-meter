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
        let usage = UsageSnapshot(quotas: [weekly], buckets: buckets,
                                  quotaRefresh: now, tokenRefresh: now, lastSuccess: now)
        return UsageEntry(date: now, usage: usage, preview: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (UsageEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : UsageEntry(date: .now, usage: .load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<UsageEntry>) -> Void) {
        let now = Date()
        let usage = UsageSnapshot.load()
        let nextRefresh = now.addingTimeInterval(900)
        var transitions = [usage.quotaRefresh?.addingTimeInterval(600),
                           usage.tokenRefresh?.addingTimeInterval(600),
                           Calendar.current.dateInterval(of: .day, for: now)?.end]
        if let refreshed = usage.quotaRefresh {
            transitions.append(usage.weeklyQuota?.reset.flatMap { $0 > refreshed ? $0 : nil })
        }
        let dates = Set(transitions.compactMap { $0 }.filter { $0 > now && $0 < nextRefresh })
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
            if let quota = usage.weeklyQuota {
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

@main
struct CodexUsageWidgets: WidgetBundle {
    var body: some Widget { CodexUsageWidget() }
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
