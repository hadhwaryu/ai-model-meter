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
        precondition(BridgeSetup.detect(home: dir) == .missing)
        let launcher = dir.appendingPathComponent(".local/bin/ai-usage-grok")
        try FileManager.default.createDirectory(at: launcher.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        try Data().write(to: launcher)
        precondition(BridgeSetup.detect(home: dir) == .incomplete)
        let partial = UsageStore(fixture: UsageSnapshot(lastSuccess: Date(), providers: [
            rows[0], ProviderReading(name: "Claude", plan: "Pro")], enabledProviders: names),
            url: url, reload: {})
        precondition(partial.connection("Codex") == .connected)
        precondition(partial.missingConnections == ["Claude", "Cursor"])
        let response = try JSONDecoder().decode(LiveUsage.self, from: Data(#"{"issues":{"Claude":"signedOut","Cursor":"retry"}}"#.utf8))
        precondition(response.issues?["Claude"] == .signedOut)
        precondition(response.issues?["Cursor"] == .retry)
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
        let recovery = ImageRenderer(content: ConnectionDetail(store: partial, name: "Claude", done: {})
            .background(Color.white).environment(\.colorScheme, .light))
        recovery.scale = 2
        let recoveryData = NSBitmapImageRep(cgImage: recovery.cgImage!).representation(using: .png, properties: [:])!
        try recoveryData.write(to: URL(fileURLWithPath: "build/claude-connect.png"))
        let preview = ImageRenderer(content: UsageDetail(store: empty).background(Color.white)
            .environment(\.colorScheme, .light))
        preview.scale = 2
        let setup = NSBitmapImageRep(cgImage: preview.cgImage!).representation(using: .png, properties: [:])!
        try setup.write(to: URL(fileURLWithPath: "build/menu-setup.png"))
        var images = [String: [CGFloat]]()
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
            // macOS uses the template alpha mask. Allow small antialiasing differences.
            let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
            var mask = [CGFloat]()
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    mask.append(bitmap.colorAt(x: x, y: y)!.alphaComponent)
                }
            }
            for (key, other) in images {
                let difference = zip(mask, other).reduce(CGFloat.zero) { $0 + abs($1.0 - $1.1) }
                precondition(mask.count == other.count && (key == expected ? difference < 10 : difference > 10))
            }
            images[expected] = mask
        }
        precondition(images.count == 3 && reloads == 4)
        let menu = ImageRenderer(content: UsageDetail(store: store)
            .background(Color(white: 0.12)).environment(\.colorScheme, .dark))
        menu.scale = 2
        let png = NSBitmapImageRep(cgImage: menu.cgImage!).representation(using: .png, properties: [:])!
        try png.write(to: URL(fileURLWithPath: "build/menu.png"))
        let preferences = ProviderChoices(snapshotURL: url)
        precondition(preferences.load() == nil)
        let found = ProviderChoices.detect(home: "/fixture") { path in
            ["/Applications/Cursor.app", "/fixture/.local/bin/claude"].contains(path)
        }
        precondition(found == ["Claude", "Cursor"])
        let picker = ImageRenderer(content: ProviderChooser(store: empty, detected: found, finish: {})
            .background(Color.white).environment(\.colorScheme, .light))
        picker.scale = 2
        let choices = NSBitmapImageRep(cgImage: picker.cgImage!).representation(using: .png, properties: [:])!
        try choices.write(to: URL(fileURLWithPath: "build/providers.png"))
        let selected = UsageStore(fixture: UsageSnapshot(lastSuccess: Date(), providers: rows), url: url, reload: {})
        selected.select("Codex")
        try selected.applyProviders(["Cursor"])
        precondition(preferences.load() == ["Cursor"] && selected.pin == nil)
        precondition(selected.focus?.name == "Cursor")
        selected.select("Claude")
        precondition(selected.pin == nil)
        let saved = UsageSnapshot.load(from: url)
        precondition(saved.providers?.contains(where: { $0.name != "Cursor" }) != true)
        precondition(saved.readings(at: Date()).map(\.name) == ["Cursor"])
        try selected.applyProviders(["Cursor", "Claude"])
        precondition(preferences.load() == ["Claude", "Cursor"])
        selected.receiveCursor(native)
        precondition(selected.seen.contains("Cursor"))
        precondition(selected.missingConnections == ["Claude"])
        try selected.applyProviders([])
        selected.receiveCursor(native)
        precondition(UsageSnapshot.load(from: url).providers?.isEmpty != false)
        precondition(selected.missingConnections.isEmpty)
        precondition(selected.readings.isEmpty && selected.focus == nil && preferences.load() == [])
        try preferences.save(["Cursor"])
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        precondition(preferences.load() == nil)
        let pending = UsageStore(fixture: UsageSnapshot(), url: url, onboarding: true, reload: {})
        pending.select(nil)
        precondition(ProviderChoices(snapshotURL: url).load() == nil)
        // Simulate a manual repair of the temporary fixture for the remaining tests.
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        try preferences.save(["Claude"])
        precondition(preferences.load() == ["Claude"])
        let prefURL = dir.appendingPathComponent("enabled-providers.json")
        try Data("[\"Unknown\"]".utf8).write(to: prefURL)
        precondition(preferences.load() == nil)
        print("Switching passed")
    }
}
