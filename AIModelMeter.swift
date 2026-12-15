import Combine
import SwiftUI
import WidgetKit

enum UsageReader {
    static func read<T: Decodable>(_ name: String) -> T? {
        guard let helper = Bundle.main.url(forAuxiliaryExecutable: "MeterHelper") else { return nil }
        let process = Process()
        let output = Pipe()
        process.executableURL = helper
        process.arguments = [name]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            return nil
        }
    }
}

@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var usage = UsageSnapshot()
    @Published private(set) var refreshing = false
    @Published private(set) var syncFailed = false
    private var url = UsageSnapshot.cacheURL
    private var reload: () -> Void = { WidgetCenter.shared.reloadAllTimelines() }
    private var defaults: UserDefaults? = .standard
    @Published private(set) var now = Date()

    private var expiry: Task<Void, Never>?
    private var activity = ActivityHistory()
    @Published private(set) var pin = UserDefaults.standard.string(forKey: "pinnedProvider")
    var readings: [ProviderReading] { usage.readings(at: now) }
    var focus: ProviderReading? { usage.focus(at: now) }

    lazy var cursorConnection = CursorConnection { [weak self] in self?.receiveCursor($0) }
    private var nativeCursor: ProviderReading?

    func receiveCursor(_ reading: ProviderReading?) {
        guard reading != nil || nativeCursor != nil else { return }
        nativeCursor = reading
        now = Date()
        usage = usage.current(at: now)
        var rows = (usage.providers ?? []).filter { $0.name != "Cursor" }
        if let reading {
            rows.append(reading)
            if usage.lastSuccess == nil { usage.lastSuccess = now }
        }
        usage.providers = rows
        usage.monthly?.cursor = nil
        scheduleExpiry()
        publish()
        if reading == nil, defaults != nil { Task { await refresh() } }
    }

    var setupHint: String? {
        guard !refreshing, !syncFailed, focus?.primary == nil else { return nil }
        switch focus?.name {
        case "Cursor": return "Choose Cursor usage for shared Grok limits. Google opens Brave for viewing only."
        case "Claude": return "Connect the Claude Code status line or the Claude dashboard in Brave to see limits."
        case "Codex": return "Check your Codex CLI sign-in, then choose Refresh. Some plans omit limits."
        default: return "Sign in to a supported provider, then choose Refresh. Select a provider for setup tips."
        }
    }

    #if SWITCH_TEST
    init(fixture: UsageSnapshot, url: URL, reload: @escaping () -> Void) {
        self.url = url
        self.reload = reload
        defaults = nil
        usage = fixture
    }
    #endif

    func select(_ name: String?) {
        now = Date()
        pin = name
        defaults?.set(name, forKey: "pinnedProvider")
        publish()
    }

    init() {
        usage.pinnedName = pin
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
        async let local = Task.detached(priority: .utility) { () -> MonthlyUsage? in
            return UsageReader.read("monthly")
        }.value
        let result: LiveUsage? = await Task.detached(priority: .utility) { UsageReader.read("check-usage") }.value
        let report = await local
        NSLog("AI Model Meter refresh completed: quotas=%d tokens=%d", result?.quotas != nil ? 1 : 0, result?.buckets != nil ? 1 : 0)
        now = Date()

        usage = UsageSnapshot.refresh(quotas: result?.quotas, buckets: result?.buckets,
                                      planType: result?.planType, at: now)
        var detected = result?.providers ?? []
        if let nativeCursor, let stamp = nativeCursor.observedAt,
           (0..<600).contains(now.timeIntervalSince1970 - stamp) {
            detected.removeAll { $0.name == "Cursor" }
            detected.append(nativeCursor)
        }
        usage.attach(detected, at: now)
        let month = UsageSnapshot.monthKey(now)
        var totals = report.flatMap { $0.month == month ? $0 : nil } ?? MonthlyUsage(month: month)
        totals.cursor = readings.first { $0.name == "Cursor" && $0.tokenMonth == month }?.cursorTokens
        usage.monthly = totals
        activity.observe(readings, at: now, monthly: totals)
        usage.lastActivity = activity.latest
        scheduleExpiry()
        publish()
    }

    private func scheduleExpiry() {
        expiry?.cancel()
        var dates = readings.flatMap { $0.quotas.compactMap(\.reset) }
        dates += readings.compactMap { $0.observedAt.map { Date(timeIntervalSince1970: $0 + 600) } }
        dates += activity.latest.values.map { $0.addingTimeInterval(300) }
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
        usage.pinnedName = pin
        usage.selectedName = activity.selected(readings, pin: nil, at: now)?.name
        guard let url else { syncFailed = true; return }
        do {
            try usage.save(to: url)
            syncFailed = false
        } catch {
            syncFailed = true
            NSLog("AI Model Meter could not save the widget snapshot.")
        }
        reload()
    }
}

#if !SWITCH_TEST
@main
#endif
enum AIModelMeter {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: {
               $0.processIdentifier != getpid() && !$0.isTerminated
           }) { return }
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
        let name = focus?.displayName ?? "AI"
        button.title = ""
        button.image = StatusMark.image(for: focus, scale: button.window?.backingScaleFactor ?? 2)
        let detail = focus?.primary.map { "\($0.title), \($0.remaining)% remaining" } ?? "Allowance unavailable"
        let warning = store.readings.flatMap(\.quotas).contains { $0.menuWarning != nil && $0 != focus?.primary }
        button.toolTip = name + " · " + detail + (warning ? " · Another allowance is low" : "")
        button.setAccessibilityLabel(button.toolTip)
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

struct StatusMark: View {
    let provider: ProviderReading?

    @MainActor static func image(for provider: ProviderReading?, scale: CGFloat) -> NSImage? {
        let renderer = ImageRenderer(content: StatusMark(provider: provider))
        renderer.scale = scale
        let image = renderer.nsImage
        image?.isTemplate = true
        return image
    }

    var body: some View {
        HStack(spacing: 4) {
            ProviderMark(name: provider?.name ?? "", size: 17, monochrome: true)
            if let quota = provider?.primary {
                Circle().strokeBorder(.primary.opacity(0.3), lineWidth: 2)
                    .overlay {
                        Circle().trim(from: 0, to: CGFloat(quota.remaining) / 100)
                            .stroke(lineWidth: 2).rotationEffect(.degrees(-90)).padding(1)
                    }.frame(width: 16, height: 16)
            } else {
                Image(systemName: "circle.dotted")
            }
        }.frame(height: 19)
    }
}

struct UsageDetail: View {
    @ObservedObject var store: UsageStore
    @State private var settings = false
    @AppStorage("showRecentUsage") private var showRecent = true

    private var version: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "Version \(version) (Build \(build))"
    }

    var body: some View {
        let current = store.focus ?? ProviderReading(name: "AI Model Meter")
        let last = store.usage.recentUse(current.name, at: store.now)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                ProviderMark(name: current.name, size: 25)
                Text(current.displayName).font(.headline)
                Spacer()
                if let quota = current.primary {
                    Text("\(quota.remaining)% left").fontWeight(.semibold).foregroundStyle(quota.tint)
                        .help(quota.title + " · " + quota.resetText)
                }
            }
            if showRecent || current.primary == nil || store.syncFailed {
                HStack {
                    ActivityDot(last: last, unavailable: current.primary == nil || store.syncFailed)
                    if store.syncFailed { Text("Couldn’t update widgets") }
                    else if current.primary == nil { Text(store.refreshing ? "Refreshing…" : "Allowance unavailable") }
                    else if let last { Text("Used \(last, style: .relative) ago") }
                    else { Text("No recent usage detected") }
                }.foregroundStyle(.secondary).font(.caption)
            }
            if let hint = store.setupHint, !settings {
                Text(hint).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Link("Provider setup", destination: URL(string: "https://github.com/hadhwaryu/ai-model-meter/blob/main/docs/providers.md")!)
                    .font(.caption).foregroundStyle(Color.accentColor).underline()
            }
            Divider()
            if settings {
                Toggle("Show recent usage in menu", isOn: $showRecent)
                Text("Green means recent usage within five minutes. Monthly totals use UTC. Codex includes local subagents. Claude Code excludes web chats. A dash means the count is unavailable.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Done") { settings = false }.keyboardShortcut(",", modifiers: .command)
            } else {
                choice(nil)
                ForEach(["Codex", "Claude", "Cursor"], id: \.self) { choice($0) }
                Divider()
                if store.pin == "Cursor" || store.focus?.name == "Cursor" {
                    Menu("Cursor usage…") {
                        Button("View dashboard in Brave") { store.cursorConnection.openBrowser() }
                        Button("Cursor sign-in for weekly limits…") { store.cursorConnection.show() }
                    }
                }
                action(store.refreshing ? "Refreshing…" : "Refresh", "arrow.clockwise", "r") {
                    Task { await store.refresh() }
                }.disabled(store.refreshing)
                action("Settings…", "gearshape", ",") { settings = true }
                action("Quit", "power", "q") { NSApp.terminate(nil) }
            }
            Divider()
            Text(version).font(.caption).foregroundStyle(.secondary)
        }
        .buttonStyle(.plain).padding(14).frame(width: 264)
    }

    private func choice(_ name: String?) -> some View {
        Button { store.select(name) } label: {
            HStack(spacing: 9) {
                Image(systemName: "checkmark").opacity(store.pin == name ? 1 : 0).frame(width: 14)
                if let name { ProviderMark(name: name) }
                else { Image(systemName: "shuffle").frame(width: 17) }
                Text(store.readings.first { $0.name == name }?.displayName ?? name.map { ProviderReading(name: $0).displayName } ?? "Automatic")
                Spacer()
            }.frame(height: 21).contentShape(Rectangle())
        }.accessibilityAddTraits(store.pin == name ? .isSelected : [])
    }

    private func action(_ title: String, _ symbol: String, _ key: KeyEquivalent,
                        run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 9) {
                Image(systemName: symbol).frame(width: 17)
                Text(title)
                Spacer()
                Text("⌘" + String(key.character).uppercased()).foregroundStyle(.secondary)
            }.frame(height: 21).contentShape(Rectangle())
        }.keyboardShortcut(key, modifiers: .command)
    }
}
