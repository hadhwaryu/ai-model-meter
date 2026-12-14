import Combine
import SwiftUI
import WidgetKit

private struct LiveUsage: Decodable {
    let quotas: [Quota]?
    let buckets: [TokenBucket]?

    static func fetch() -> Self? {
        guard let script = Bundle.main.url(forResource: "check-usage", withExtension: "py") else { return nil }
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [script.path]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            return try JSONDecoder().decode(Self.self, from: data)
        } catch {
            return nil
        }
    }
}

@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var usage = UsageSnapshot.load()
    @Published private(set) var refreshing = false
    @Published private(set) var quotasFailed = false
    @Published private(set) var tokensFailed = false
    @Published private(set) var now = Date()

    init() {
        Task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(120))
            }
        }
    }

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let result = await Task.detached(priority: .utility) { LiveUsage.fetch() }.value
        NSLog("Codex Usage refresh completed: quotas=%d tokens=%d", result?.quotas != nil ? 1 : 0, result?.buckets != nil ? 1 : 0)
        now = Date()
        quotasFailed = result?.quotas == nil
        tokensFailed = result?.buckets == nil
        var latest = usage
        if let quotas = result?.quotas {
            latest.quotas = quotas
            latest.quotaRefresh = now
        }
        if let buckets = result?.buckets {
            latest.buckets = buckets
            latest.tokenRefresh = now
        }
        if !quotasFailed || !tokensFailed {
            latest.lastSuccess = now
            if let url = UsageSnapshot.cacheURL {
                do {
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                            withIntermediateDirectories: true)
                    try JSONEncoder().encode(latest).write(to: url, options: .atomic)
                    WidgetCenter.shared.reloadTimelines(ofKind: "CodexUsageWidget")
                } catch {
                    NSLog("Codex Usage could not save the widget snapshot.")
                }
            }
            usage = latest
        }
    }
}

@main
enum CodexUsage {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let controller = MenuBarController()
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }
}

@MainActor
final class MenuBarController: NSObject, NSApplicationDelegate {
    private let store = UsageStore()
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var observation: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let button = item.button else { return }
        button.target = self
        button.action = #selector(toggleDetail)
        button.imagePosition = .imageOnly
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: UsageDetail(store: store))
        updateButton()
        observation = store.objectWillChange.sink { [weak self] in
            Task { @MainActor in self?.updateButton() }
        }
    }

    private func updateButton() {
        guard let button = item.button else { return }
        if let quota = store.usage.weeklyQuota {
            let stale = store.quotasFailed || store.usage.quotaIsStale(at: store.now, for: [quota])
            let dark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let scheme: ColorScheme = dark ? .dark : .light
            let renderer = ImageRenderer(content: QuotaBadge(quota: quota)
                .environment(\.colorScheme, scheme))
            renderer.scale = button.window?.backingScaleFactor ?? 2
            let icon = renderer.nsImage
            icon?.isTemplate = false
            button.image = icon

            let description = ["Codex weekly allowance, \(quota.remaining)% remaining", quota.menuWarning, stale ? "Stale" : nil]
                .compactMap { $0 }.joined(separator: " · ")
            button.toolTip = description
            button.setAccessibilityLabel(description)
        } else {
            let description = store.refreshing ? "Codex usage loading" : "Codex weekly allowance unavailable"
            button.image = NSImage(systemSymbolName: "circle.dotted", accessibilityDescription: nil)
            button.toolTip = description
            button.setAccessibilityLabel(description)
        }
    }

    @objc private func toggleDetail() {
        guard let button = item.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }
}

private struct UsageDetail: View {
    @ObservedObject var store: UsageStore

    var body: some View {
        let now = store.now
        let usage = store.usage
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Codex usage").font(.headline)
                Spacer()
                Button(store.refreshing ? "Refreshing…" : "Refresh", systemImage: "arrow.clockwise") {
                    Task { await store.refresh() }
                }
                .disabled(store.refreshing)
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Allowance").font(.subheadline.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    if usage.quotas.isEmpty {
                        Text(store.refreshing ? "Loading quotas…" : "Quota unavailable")
                            .foregroundStyle(.secondary)
                        if store.quotasFailed && !store.refreshing {
                            Text("Check that the Codex CLI is signed in, then refresh.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    ForEach(Array(usage.quotas.enumerated()), id: \.offset) { _, quota in
                        quotaRow(quota, stale: store.quotasFailed || usage.quotaIsStale(at: now, for: [quota]))
                    }
                    Divider()
                    Text("Token usage").font(.subheadline.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    VStack(spacing: 5) {
                        tokenRow("Today", days: 1, now: now)
                        tokenRow("Last 7 days", days: 7, now: now)
                    }
                    if usage.tokenRefresh != nil,
                       store.tokensFailed || usage.isStale(since: usage.tokenRefresh, at: now) {
                        Label("Token counts are stale", systemImage: "clock")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.trailing, 4)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 380)
            Divider()
            HStack(alignment: .firstTextBaseline) {
                Text(usage.lastSuccess.map {
                    "Updated \($0.formatted(date: .abbreviated, time: .shortened))"
                } ?? "No successful refresh yet")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityLabel(usage.lastSuccess.map {
                    "Last successful refresh: \($0.formatted(date: .abbreviated, time: .shortened))"
                } ?? "No successful refresh yet")
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .accessibilityLabel("Quit Codex Usage")
            }
        }
        .padding(16)
        .frame(width: 350)
    }

    private func tokenRow(_ title: String, days: Int, now: Date) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(tokenValue(days: days, now: now))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func tokenValue(days: Int, now: Date) -> String {
        if let value = store.usage.menuTokens(days: days, ending: now) { return value }
        return store.refreshing && store.usage.tokenRefresh == nil ? "Loading…" : "Unavailable"
    }

    private func quotaRow(_ quota: Quota, stale: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(quota.title).fontWeight(.medium)
                Spacer(minLength: 8)
                Text("\(quota.remaining)% left").monospacedDigit().fixedSize()
            }
            ProgressView(value: Double(quota.remaining), total: 100)
                .tint(stale ? .secondary : quota.tint)
                .accessibilityHidden(true)
            Text(stale ? "Stale · \(quota.resetText)" : quota.resetText)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let warning = quota.warning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
