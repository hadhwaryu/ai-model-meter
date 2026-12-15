import SwiftUI

@main
enum SwitchingChecks {
    @MainActor static func main() throws {
        precondition(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") != nil,
                     "The menu preview needs the actual app version")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("usage.json")
        let names = ["Codex", "Claude", "Cursor"]
        let rows = names.map { ProviderReading(name: $0, quotas: [
            Quota(usedPercent: 28, windowDurationMins: 10080, resetsAt: nil)
        ]) }
        var reloads = 0
        let store = UsageStore(fixture: UsageSnapshot(lastSuccess: Date(), providers: rows), url: url) {
            reloads += 1
        }
        precondition(store.setupHint == nil)
        let empty = UsageStore(fixture: UsageSnapshot(), url: url, reload: {})
        precondition(empty.setupHint?.contains("Refresh") == true)
        empty.select("Cursor")
        precondition(empty.setupHint?.contains("Grok") == true)
        let native = ProviderReading(name: "Cursor", quotas: [Quota(usedPercent: 6, windowDurationMins: 10080, resetsAt: nil, meter: "Grok shared")], observedAt: Date().timeIntervalSince1970, source: "WebKit")
        empty.receiveCursor(native)
        precondition(empty.focus?.primary?.remaining == 94)
        precondition(UsageSnapshot.load(from: url).focus(at: Date())?.primary?.remaining == 94)
        precondition(empty.usage.focus(at: Date().addingTimeInterval(601))?.primary == nil)
        empty.receiveCursor(nil)
        precondition(UsageSnapshot.load(from: url).focus(at: Date())?.primary == nil)
        let preview = ImageRenderer(content: UsageDetail(store: empty).background(Color.white)
            .environment(\.colorScheme, .light))
        preview.scale = 2
        let setup = NSBitmapImageRep(cgImage: preview.cgImage!).representation(using: .png, properties: [:])!
        try setup.write(to: URL(fileURLWithPath: "build/menu-setup.png"))
        var images = Set<Data>()
        for name in names + ["Automatic"] {
            store.select(name == "Automatic" ? nil : name)
            let expected = name == "Automatic" ? "Codex" : name
            precondition(store.focus?.name == expected)
            let entry = UsageEntry(date: Date(), usage: .load(from: url))
            for mode in [RingMode.single, .detail] {
                precondition(entry.columns(for: mode).first?.name == expected)
            }
            precondition(entry.columns(for: .overview).map(\.name) == names)
            precondition(entry.focusName == expected)
            let image = StatusMark.image(for: store.focus, scale: 2)!
            images.insert(image.tiffRepresentation!)
        }
        precondition(images.count == 3 && reloads == 4)
        let menu = ImageRenderer(content: UsageDetail(store: store)
            .background(Color(white: 0.12)).environment(\.colorScheme, .dark))
        menu.scale = 2
        let png = NSBitmapImageRep(cgImage: menu.cgImage!).representation(using: .png, properties: [:])!
        try png.write(to: URL(fileURLWithPath: "build/menu.png"))
        print("Switching passed")
    }
}
