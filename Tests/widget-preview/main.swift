// Run from the repository root after creating build/.
// swiftc -D WIDGET_PREVIEW -parse-as-library UsageSnapshot.swift QuotaRing.swift UsageWidget.swift Tests/widget-preview/main.swift -o build/widget-tests && build/widget-tests
import SwiftUI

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
        try draw(entry, .overview, "overview")
        try draw(entry, .single, "single")
        let expired = UsageEntry(date: now.addingTimeInterval(91), usage: usage)
        precondition(expired.columns(for: .single).first?.name == "Codex")
        usage.pinnedName = "Claude"
        let pinned = UsageEntry(date: expired.date, usage: usage)
        precondition(pinned.columns(for: .detail).first?.name == "Claude")
        precondition(pinned.columns(for: .detail).first?.quota == nil)
        usage.pinnedName = nil
        usage.providers = [codex]
        let solo = UsageEntry(date: now, usage: usage)
        precondition(solo.columns(for: .overview).compactMap(\.quota) == [daily, weekly])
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
        print("Widget checks passed")
    }

    @MainActor
    static func draw(_ entry: UsageEntry, _ mode: RingMode, _ name: String) throws {
        let width: CGFloat = mode == .single ? 170 : 364
        let card = ProviderRings(entry: entry, mode: mode)
            .padding(16).frame(width: width, height: 170)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 22))
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 2
        guard let image = renderer.cgImage, image.width == Int(width * 2), image.height == 340,
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { fatalError("Failed to render \(name)") }
        try png.write(to: URL(fileURLWithPath: "build/widget-\(name).png"))
    }
}
