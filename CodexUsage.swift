import Combine
import SwiftUI
import WidgetKit

private struct LiveUsage: Decodable {
    let providers: [ProviderReading]?
    let planType: String?
    let quotas: [Quota]?
    let buckets: [TokenBucket]?

    static func fetch() -> Self? {
        guard let script = Bundle.main.url(forResource: "check-usage", withExtension: "py") else { return nil }
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-I", "-S", script.path]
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
    @Published private(set) var usage = UsageSnapshot()
    @Published private(set) var refreshing = false
    @Published private(set) var tokensFailed = false
    @Published private(set) var now = Date()

    private var expiry: Task<Void, Never>?
    private var activity = ActivityHistory()
    @Published private(set) var pin = UserDefaults.standard.string(forKey: "pinnedProvider")
    var readings: [ProviderReading] { usage.readings(at: now) }
    var focus: ProviderReading? { activity.selected(readings, pin: pin, at: now) }

    func recent(_ name: String) -> Bool { activity.recent(name, at: now) }

    func select(_ name: String?) {
        now = Date()
        pin = name
        UserDefaults.standard.set(name, forKey: "pinnedProvider")
        publish()
    }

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
        tokensFailed = result?.buckets == nil
        usage = UsageSnapshot.refresh(quotas: result?.quotas, buckets: result?.buckets,
                                      planType: result?.planType, at: now)
        usage.attach(result?.providers ?? [], at: now)
        activity.observe(readings, at: now)
        scheduleExpiry()
        publish()
    }

    private func scheduleExpiry() {
        expiry?.cancel()
        var dates = readings.flatMap { $0.quotas.compactMap(\.reset) }
        dates += readings.compactMap { $0.observedAt.map { Date(timeIntervalSince1970: $0 + 600) } }
        if let checked = usage.lastSuccess { dates.append(checked.addingTimeInterval(600)) }
        guard let next = dates.filter({ $0 > now }).min() else { return }
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow)))
            guard !Task.isCancelled, let self else { return }
            now = Date()
            usage = usage.current(at: now)
            scheduleExpiry()
        }
    }

    private func publish() {
        usage.selectedName = focus?.name
        guard let url = UsageSnapshot.cacheURL else { return }
        do {
            try usage.save(to: url)
        } catch {
            NSLog("Codex Usage could not save the widget snapshot.")
        }
        WidgetCenter.shared.reloadAllTimelines()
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
        let focus = store.focus
        let name = focus?.name ?? "AI"
        let plan = focus?.plan.map { " · \($0) plan" } ?? ""
        let warning = store.readings.contains { row in
            row.quotas.contains { $0.menuWarning != nil && !(row.name == name && $0 == focus?.primary) }
        }
        let prefix = store.readings.count > 1 ? name + " " : ""
        button.imagePosition = .imageRight
        button.title = prefix + (warning ? "⚠ " : "")
        if let quota = focus?.primary {
            let dark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let scheme: ColorScheme = dark ? .dark : .light
            let renderer = ImageRenderer(content: QuotaBadge(quota: quota)
                .environment(\.colorScheme, scheme))
            renderer.scale = button.window?.backingScaleFactor ?? 2
            let icon = renderer.nsImage
            icon?.isTemplate = false
            button.image = icon

            let description = ["\(name) \(quota.title) allowance, \(quota.remaining)% remaining", quota.menuWarning, warning ? "Another allowance is low" : nil]
                .compactMap { $0 }.joined(separator: " · ")
            button.toolTip = description + plan
            button.setAccessibilityLabel(description + plan)
        } else {
            let description = store.refreshing ? "\(name) usage loading" : "\(name) allowance unavailable"
            button.image = NSImage(systemSymbolName: "circle.dotted", accessibilityDescription: nil)
            button.toolTip = description + plan
            button.setAccessibilityLabel(description + plan)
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
        let current = store.focus ?? ProviderReading(name: "AI usage")
        let isCodex = current.name == "Codex"
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(current.name).font(.headline)
                Text(current.plan.map { "\($0) plan" } ?? "Plan unavailable")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(store.refreshing ? "Refreshing…" : "Refresh", systemImage: "arrow.clockwise") {
                    Task { await store.refresh() }
                }
                .disabled(store.refreshing)
            }
            if store.readings.count > 1 || store.pin != nil {
                Picker("Menu and widgets", selection: Binding(
                    get: { store.pin ?? "" }, set: { store.select($0.isEmpty ? nil : $0) }
                )) {
                    Text("Automatic").tag("")
                    ForEach(store.readings, id: \.name) { Text($0.name).tag($0.name) }
                    if let pin = store.pin, !store.readings.contains(where: { $0.name == pin }) {
                        Text("\(pin) unavailable").tag(pin)
                    }
                }
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Allowance").font(.subheadline.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    if store.recent(current.name) {
                        Label("Recent usage", systemImage: "clock")
                            .font(.caption)
                    }
                    if current.quotas.isEmpty {
                        Text(store.refreshing ? "Loading quotas…" : "Allowance unavailable")
                            .foregroundStyle(.secondary)
                        if store.focus == nil {
                            Text("Install a supported CLI or open its app, then refresh.").font(.caption)
                        } else if current.name == "Cursor" {
                            Link("Check usage in Cursor", destination: URL(string: "https://cursor.com/settings")!)
                        } else {
                            Text(isCodex ? "Check the Codex CLI sign-in and refresh." :
                                 "Check Claude Code sign-in and the status line setup in the guide.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(Array(current.quotas.enumerated()), id: \.offset) { _, quota in
                        quotaRow(quota)
                    }
                    if isCodex {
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
                    ForEach(store.readings.filter { $0.name != current.name }, id: \.name) { row in
                        Divider()
                        Button { store.select(row.name) } label: {
                            HStack {
                                if let quota = row.primary {
                                    QuotaBadge(quota: quota, diameter: 42, showsPercent: true)
                                } else {
                                    Image(systemName: "circle.dotted").frame(width: 42)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(row.name + " · " + (row.plan ?? "Plan unavailable"))
                                    Text(row.primary?.title ?? "Allowance unavailable")
                                        .font(.caption).foregroundStyle(.secondary)
                                    if store.recent(row.name) { Text("Recent usage").font(.caption) }
                                    if let low = row.quotas.min(by: { $0.remaining < $1.remaining }),
                                       let warning = low.menuWarning {
                                        Text(low.title + " · " + warning).font(.caption.bold())
                                    }
                                }
                                Spacer()
                                Image(systemName: "pin")
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Pin " + row.name)
                    }
                }
                .padding(.trailing, 4)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 380)
            Divider()
            HStack(alignment: .firstTextBaseline) {
                Text(usage.lastSuccess.map {
                    "Checked \($0.formatted(date: .abbreviated, time: .shortened))"
                } ?? "No successful refresh yet")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityLabel(usage.lastSuccess.map {
                    "Last check: \($0.formatted(date: .abbreviated, time: .shortened))"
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

    private func quotaRow(_ quota: Quota) -> some View {
        HStack(spacing: 12) {
            QuotaBadge(quota: quota, diameter: 54, showsPercent: true)
            VStack(alignment: .leading, spacing: 3) {
                Text(quota.title).fontWeight(.medium)
                Text(quota.resetText).font(.caption).foregroundStyle(.secondary)
                if let warning = quota.warning {
                    Label(warning, systemImage: "exclamationmark.triangle").font(.caption.bold())
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(quota.title), \(quota.remaining)% remaining. \(quota.resetText). \(quota.warning ?? "")")
    }
}
