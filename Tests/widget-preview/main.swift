// Run from the repository root after creating build/.
// swiftc -D WIDGET_PREVIEW -parse-as-library UsageSnapshot.swift QuotaRing.swift UsageWidget.swift Tests/widget-preview/main.swift -o build/widget-tests && build/widget-tests
import SwiftUI
import WidgetKit

@main
enum WidgetChecks {
    @MainActor
    static func main() throws {
        let now = Date()
        let stamp = now.timeIntervalSince1970
        let weekly = Quota(usedPercent: 44, windowDurationMins: 10080, resetsAt: stamp + 86400)
        let daily = Quota(usedPercent: 82, windowDurationMins: 1440, resetsAt: stamp + 3600)
        let short = Quota(usedPercent: 92, windowDurationMins: 300, resetsAt: stamp + 90)
        let codex = ProviderReading(name: "Codex", plan: "Business", quotas: [daily, weekly], observedAt: stamp)
        let claude = ProviderReading(name: "Claude", plan: "Max", quotas: [short], observedAt: stamp - 180)
        let cursor = ProviderReading(name: "Cursor", plan: "Pro")
        var usage = UsageSnapshot(quotas: [daily, weekly], quotaRefresh: now, lastSuccess: now)
        usage.providers = [codex, claude, cursor]
        usage.selectedName = "Claude"
        let entry = UsageEntry(date: now, usage: usage)
        precondition(entry.columns(for: .single).map(\.name) == ["Claude"])
        precondition(entry.columns(for: .overview).map(\.name) == ["Codex", "Claude", "Cursor"])
        precondition(entry.columns(for: .overview).last?.quota == nil)
        precondition(entry.transitionDates.contains(short.reset!))
        precondition(entry.transitionDates.contains(Date(timeIntervalSince1970: stamp - 180).addingTimeInterval(600)))
        precondition(entry.overviewCards.first?.allowanceLabel == "Weekly remaining")
        precondition(entry.overviewCards.last?.allowanceLabel == "Quota unavailable")
        try draw(entry, .overview, "overview")
        try draw(entry, .single, "single")
        var demo = usage
        demo.lastActivity = ["Codex": now.addingTimeInterval(-120)]
        demo.pinnedName = "Codex"
        demo.buckets = [TokenBucket(startDate: UsageSnapshot.dayKey(now), tokens: 184000)]
        demo.tokenRefresh = now
        let sample = UsageEntry(date: now, usage: demo)
        precondition(sample.transitionDates.contains(now.addingTimeInterval(180)))
        precondition(demo.recentUse("Codex", at: now) != nil)
        precondition(demo.recentUse("Codex", at: now.addingTimeInterval(180)) == nil)
        try draw(sample, .overview, "overview-dark", dark: true)
        var missing = demo
        missing.providers = [codex, ProviderReading(name: "Claude", plan: "Pro"), ProviderReading(name: "Cursor")]
        missing.monthly = MonthlyUsage(month: UsageSnapshot.monthKey(now), codex: 3440000000, claude: 22560000)
        missing.monthly?.codexWindows = TokenWindows(dayStart: Calendar.current.startOfDay(for: now).timeIntervalSince1970,
                                                     today: 1_234_567_890, week: 3_440_000_000)
        try draw(UsageEntry(date: now, usage: missing), .overview, "billions", narrow: true)
        missing.lastActivity?["Claude"] = now.addingTimeInterval(-14280)
        try draw(UsageEntry(date: now, usage: missing), .overview, "recovery", dark: true, large: true)
        try draw(sample, .single, "single-dark", dark: true)
        try draw(sample, .detail, "detail-dark", dark: true)
        let monthEnd = ISO8601DateFormatter().date(from: "2027-01-01T00:00:00Z")!
        let before = UsageEntry(date: monthEnd.addingTimeInterval(-30), usage: usage)
        precondition(before.transitionDates.contains(monthEnd))
        precondition(before.transitionDates.contains(Calendar.current.dateInterval(of: .day, for: before.date)!.end))
        precondition(RingMode.overview.families == [.systemMedium, .systemLarge])
        precondition(RingMode.detail.families == [.systemMedium])
        let showcase = UsageEntry.sample(at: now)
        precondition(showcase.overviewCards.map(\.displayName) == ["Codex (Pro Lite)", "Claude (Pro)", "Grok Build (Super)"], "Gallery plan labels")
        try draw(showcase, .overview, "gallery-compact", narrow: true)
        try draw(showcase, .overview, "gallery-expanded", large: true)
        precondition(showcase.recentCount == 2)
        precondition(UsageEntry(date: now.addingTimeInterval(300), usage: showcase.usage).recentCount == 0)
        precondition(showcase.usage.monthlyLabel(for: "Codex", at: now) != nil)
        for expanded in [false, true] {
            let active = OverviewMetrics(expanded: expanded, recent: true)
            let idle = OverviewMetrics(expanded: expanded, recent: false)
            precondition(active.ring > idle.ring && active.tokenSize > idle.tokenSize)
            precondition(active.tokenSize == (expanded ? 19 : 17) && idle.tokenSize == (expanded ? 16 : 14))
            precondition(active.tokenWeight == (expanded ? .semibold : .bold) && idle.tokenWeight == active.tokenWeight)
            precondition(active.inset == 0 && idle.inset > 0)
        }
        var labeled = showcase.usage
        labeled.providers?[0].plan = "Pro Lite"
        labeled.providers?[1].plan = "Pro"
        labeled.providers?[1].cliPlan = "Max"
        labeled.providers?[2].plan = "Super"
        let labels = UsageEntry(date: now, usage: labeled)
        precondition(labels.columns(for: .overview).map(\.displayName) == ["Codex (Pro Lite)", "Claude (Pro)", "Grok Build (Super)"])
        try draw(labels, .overview, "plans", narrow: true)
        try draw(labels, .single, "plans-single")
        var one = showcase.usage
        one.lastActivity = ["Codex": now.addingTimeInterval(-20)]
        let singleActive = UsageEntry(date: now, usage: one)
        precondition(singleActive.recentCount == 1)
        try draw(singleActive, .overview, "compact-one", narrow: true)
        try draw(singleActive, .overview, "expanded-one", large: true)
        let example = UsageEntry(date: now, usage: showcase.usage)
        for dark in [false, true] {
            let suffix = dark ? "-dark" : "-light"
            try draw(example, .overview, "compact" + suffix, dark: dark)
            try draw(example, .overview, "expanded" + suffix, dark: dark, large: true)
            try draw(example, .detail, "detailed" + suffix, dark: dark)
            try draw(example, .single, "small" + suffix, dark: dark)
        }
        try draw(sample, .overview, "partial", large: true)
        try draw(example, .overview, "compact-narrow", narrow: true)
        try draw(example, .overview, "expanded-narrow", large: true, narrow: true)
        let expired = UsageEntry(date: now.addingTimeInterval(91), usage: usage)
        precondition(expired.columns(for: .single).first?.name == "Codex")
        usage.pinnedName = "Claude"
        let pinned = UsageEntry(date: expired.date, usage: usage)
        precondition(pinned.columns(for: .detail).first?.name == "Claude")
        precondition(pinned.columns(for: .detail).first?.quota == nil)
        usage.pinnedName = nil
        usage.providers = [codex]
        let solo = UsageEntry(date: now, usage: usage)
        var absentPin = usage
        absentPin.pinnedName = "Claude"
        let independent = UsageEntry(date: now, usage: absentPin)
        precondition(independent.overviewCards.map(\.quota) == [daily, weekly], "Overview follows detected providers even when a pin is missing")
        precondition(solo.columns(for: .overview).compactMap(\.quota) == [daily, weekly])
        precondition(solo.overviewCards.map(\.quota) == [daily, weekly])
        try draw(solo, .overview, "solo-expanded", large: true)
        try draw(solo, .detail, "detail")
        let monthly = Quota(usedPercent: 25, windowDurationMins: nil, resetsAt: stamp + 864000,
                            meter: "Spend", period: "monthly")
        usage.providers = [ProviderReading(name: "Claude", plan: "Max", quotas: [short, weekly, monthly])]
        let spending = UsageEntry(date: now, usage: usage)
        precondition(spending.columns(for: .detail).last?.quota == monthly)
        try draw(spending, .detail, "monthly")
        let empty = UsageEntry(date: now, usage: UsageSnapshot())
        precondition(empty.columns(for: .overview).isEmpty)
        try draw(empty, .overview, "empty")
        for names in [[], ["Codex"], ["Claude", "Cursor"], ["Codex", "Claude", "Cursor"]] {
            var chosen = showcase.usage
            chosen.enabledProviders = names
            chosen.pinnedName = "Codex"
            let preview = UsageEntry(date: now, usage: chosen)
            precondition(preview.overviewCards.map(\.name) == names, "One card per selected provider")
            precondition(preview.recentCount == names.filter { $0 != "Claude" }.count)
            if names == ["Codex"] {
                precondition(preview.overviewCards.first?.quota?.title == "Weekly")
            }
            try draw(preview, .overview, "chosen-\(names.count)", narrow: true)
            try draw(preview, .overview, "chosen-large-\(names.count)", dark: true, large: true)
        }
        print("Widget checks passed")
    }

    @MainActor
    static func draw(_ entry: UsageEntry, _ mode: RingMode, _ name: String, dark: Bool = false, large: Bool = false, narrow: Bool = false) throws {
        let width: CGFloat = mode == .single ? 170 : narrow ? 329 : 364
        let height: CGFloat = large ? width : narrow ? 155 : 170
        let card = ProviderRings(entry: entry, mode: mode, expanded: large)
            .padding(16).frame(width: width, height: height)
            .background(dark ? Color(white: 0.13) : Color.white, in: RoundedRectangle(cornerRadius: 22))
            .environment(\.colorScheme, dark ? .dark : .light)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 2
        guard let image = renderer.cgImage, image.width == Int(width * 2), image.height == Int(height * 2),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { fatalError("Failed to render \(name)") }
        try png.write(to: URL(fileURLWithPath: "build/widget-\(name).png"))
    }
}
