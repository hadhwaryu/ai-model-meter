import Combine
import SwiftUI
import WidgetKit

enum UsageReader {
    static func perform(_ arguments: [String]) async -> Bool {
        await Task.detached {
            guard let helper = Bundle.main.url(forAuxiliaryExecutable: "MeterHelper") else { return false }
            let task = Process()
            task.executableURL = helper
            task.arguments = arguments
            task.standardInput = FileHandle.nullDevice
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            do {
                try task.run()
                task.waitUntilExit()
                return task.terminationStatus == 0
            } catch { return false }
        }.value
    }

    static func read<T: Decodable>(_ name: String) -> T? {
        guard let helper = Bundle.main.url(forAuxiliaryExecutable: "MeterHelper") else { return nil }
        let process = Process()
        let output = Pipe()
        process.executableURL = helper
        process.arguments = [name, "--selected"]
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
    @Published private(set) var enabled = ProviderChoices.names
    @Published private(set) var needsSetup = false
    private(set) var seen = Set<String>()
    private var revision = 0

    var readings: [ProviderReading] { usage.readings(at: now) }
    var focus: ProviderReading? { usage.focus(at: now) }

    private var activeConnection: CursorConnection?
    var cursorConnection: CursorConnection {
        if let activeConnection { return activeConnection }
        let connection = CursorConnection { [weak self] in self?.receiveCursor($0) }
        connection.onSessionEnd = { [weak self] in
            self?.defaults?.removeObject(forKey: "resumeCursorUsage")
            self?.cursorNeedsSignIn = true
        }
        activeConnection = connection
        return connection
    }
    @Published private var cursorNeedsSignIn = false
    private var nativeCursor: ProviderReading?

    func receiveCursor(_ reading: ProviderReading?) {
        guard enabled.contains("Cursor"), !needsSetup else { return }
        guard reading != nil || nativeCursor != nil else { return }
        nativeCursor = reading
        now = Date()
        usage = usage.current(at: now)
        var rows = (usage.providers ?? []).filter { $0.name != "Cursor" }
        if let reading {
            cursorNeedsSignIn = false
            defaults?.set(true, forKey: "resumeCursorUsage")
            seen.insert("Cursor")
            rows.append(reading)
            if usage.lastSuccess == nil { usage.lastSuccess = now }
        }
        usage.providers = rows
        usage.monthly?.cursor = nil
        scheduleExpiry()
        publish()
        if reading == nil, defaults != nil { Task { await refresh() } }
    }

    @Published private(set) var signingIn: String?
    @Published private(set) var loginFailure: String?

    func signIn(_ name: String) async {
        guard enabled.contains(name), ["Claude", "Codex"].contains(name), signingIn == nil else { return }
        signingIn = name
        loginFailure = nil
        let ok = await UsageReader.perform(["check-usage", "--sign-in", name])
        signingIn = nil
        guard enabled.contains(name) else { return }
        if !ok { loginFailure = name }
        await refresh()
    }

    private var issues: [String: ConnectionIssue] = [:]

    var missingConnections: [String] {
        guard !needsSetup else { return [] }
        return enabled.filter { connection($0) != .connected }
    }

    func connection(_ name: String) -> ConnectionState {
        if readings.first(where: { $0.name == name })?.primary != nil { return .connected }
        if refreshing { return .checking }
        if name == "Cursor" && cursorNeedsSignIn { return .signedOut }
        switch issues[name] {
        case .signedOut: return .signedOut
        case .noLimits: return .noLimits
        case .retry: return .retry
        case .dashboard: return .dashboard
        default: return seen.contains(name) ? .stale : .setup
        }
    }

    var setupHint: String? {
        guard !refreshing, !syncFailed, focus?.primary == nil else { return nil }
        if enabled.isEmpty { return nil }
        if let name = focus?.name, seen.contains(name) {
            return "Retry with Refresh. If usage stays unavailable, reconnect this provider."
        }
        switch focus?.name {
        case "Cursor": return "Choose Cursor usage for shared Grok limits. Google opens Brave for viewing only."
        case "Claude": return "Connect the Claude Code status line or the Claude dashboard in Brave to see limits."
        case "Codex": return "Check your Codex CLI sign-in, then choose Refresh. Some plans omit limits."
        default: return "Sign in to a supported provider, then choose Refresh. Select a provider for setup tips."
        }
    }

    #if SWITCH_TEST
    init(fixture: UsageSnapshot, url: URL, onboarding: Bool = false, reload: @escaping () -> Void) {
        self.url = url
        self.reload = reload
        defaults = nil
        usage = fixture
        needsSetup = onboarding
        pin = fixture.pinnedName
        enabled = fixture.enabledProviders ?? ProviderChoices.names
    }
    #endif

    func applyProviders(_ chosen: Set<String>) throws {
        let names = ProviderChoices.ordered(chosen)
        try ProviderChoices(snapshotURL: url).save(names)
        revision += 1
        expiry?.cancel()
        now = Date()
        enabled = names
        needsSetup = false
        if !chosen.contains("Cursor") {
            defaults?.removeObject(forKey: "resumeCursorUsage")
            cursorNeedsSignIn = false
            nativeCursor = nil
            activeConnection?.pause()
            activeConnection = nil
        }
        loginFailure = nil
        issues = [:]
        seen.formIntersection(chosen)
        activity = ActivityHistory()
        if let pin, !names.contains(pin) {
            self.pin = nil
            defaults?.removeObject(forKey: "pinnedProvider")
        }
        // Drop previous readings before any new helper response reaches the widget.
        usage = UsageSnapshot(enabledProviders: names)
        publish()
        if defaults != nil && !refreshing { Task { await refresh() } }
    }

    func select(_ name: String?) {
        if let name, !enabled.contains(name) { return }
        now = Date()
        pin = name
        defaults?.set(name, forKey: "pinnedProvider")
        publish()
    }

    init() {
        let saved = ProviderChoices(snapshotURL: url).load()
        enabled = saved ?? []
        needsSetup = saved == nil
        if let pin, saved != nil, !enabled.contains(pin) {
            self.pin = nil
            defaults?.removeObject(forKey: "pinnedProvider")
        }
        usage.enabledProviders = enabled
        publish()
        Task {
            if enabled.contains("Cursor"), defaults?.bool(forKey: "resumeCursorUsage") == true {
                cursorConnection.resume()
            }
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(120))
            }
        }
    }

    func refresh() async {
        guard !refreshing, !needsSetup, !enabled.isEmpty else { return }
        let started = revision
        refreshing = true
        defer {
            refreshing = false
            if revision != started { Task { await refresh() } }
        }
        async let local = Task.detached(priority: .utility) { () -> MonthlyUsage? in
            return UsageReader.read("monthly")
        }.value
        let result: LiveUsage? = await Task.detached(priority: .utility) { UsageReader.read("check-usage") }.value
        let report = await local
        guard started == revision else { return }
        NSLog("AI Model Meter refresh completed: quotas=%d tokens=%d", result?.quotas != nil ? 1 : 0, result?.buckets != nil ? 1 : 0)
        now = Date()

        issues = result?.issues ?? (result == nil ? Dictionary(uniqueKeysWithValues: enabled.map { ($0, .retry) }) : [:])
        let codex = enabled.contains("Codex") ? result : nil
        usage = UsageSnapshot.refresh(quotas: codex?.quotas, buckets: codex?.buckets,
                                      planType: codex?.planType, at: now)
        usage.enabledProviders = enabled
        var detected = result?.providers ?? []
        if let nativeCursor, let stamp = nativeCursor.observedAt,
           (0..<600).contains(now.timeIntervalSince1970 - stamp) {
            detected.removeAll { $0.name == "Cursor" }
            detected.append(nativeCursor)
        }
        usage.attach(detected.filter { enabled.contains($0.name) }, at: now)
        if let loginFailure, connection(loginFailure) == .connected { self.loginFailure = nil }
        seen.formUnion(readings.filter { $0.primary != nil }.map(\.name))
        let month = UsageSnapshot.monthKey(now)
        var totals = report.flatMap { $0.month == month ? $0 : nil } ?? MonthlyUsage(month: month)
        if !enabled.contains("Codex") { totals.codex = nil; totals.codexLast = nil }
        if !enabled.contains("Claude") { totals.claude = nil; totals.claudeLast = nil }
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
        // Leave widget storage untouched until the provider picker has been confirmed.
        guard !needsSetup else { return }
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
        if store.needsSetup { DispatchQueue.main.async { self.toggleDetail() } }
        observation = store.objectWillChange.sink { [weak self] in
            Task { @MainActor in self?.updateButton() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !popover.isShown { toggleDetail() }
        return false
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
    @State private var editingProviders = false
    @State private var connecting: String?
    @AppStorage("showRecentUsage") private var showRecent = true

    private var version: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "Version \(version) (Build \(build))"
    }

    var body: some View {
        if let connecting, store.enabled.contains(connecting) {
            ConnectionDetail(store: store, name: connecting) { self.connecting = nil }
        } else if store.needsSetup || editingProviders {
            ProviderChooser(store: store, connect: { connecting = $0 }) {
                editingProviders = false
                settings = false
            }
        } else {
            detail
        }
    }

    @ViewBuilder private var detail: some View {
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
            if store.enabled.isEmpty {
                Text("Usage checks paused").foregroundStyle(.secondary)
                Button("Choose providers…") { editingProviders = true }.buttonStyle(.link)
            } else if showRecent || current.primary == nil || store.syncFailed {
                HStack {
                    ActivityDot(last: last, unavailable: current.primary == nil || store.syncFailed)
                    if store.syncFailed { Text("Couldn’t update widgets") }
                    else if current.primary == nil { Text(store.refreshing ? "Refreshing…" : "Allowance unavailable") }
                    else if let last { Text("Used \(last, style: .relative) ago") }
                    else { Text("No recent usage detected") }
                }.foregroundStyle(.secondary).font(.caption)
            }
            if !settings {
                ForEach(store.missingConnections, id: \.self) { name in
                    Button { connecting = name } label: {
                        HStack {
                            Text(name == "Cursor" ? "Grok Build" : name)
                            Spacer()
                            Text(store.connection(name).rawValue).foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                        }.font(.caption).contentShape(Rectangle())
                            .help(name == current.name ? store.setupHint ?? "Manage connection" : "Manage connection")
                    }
                }
            }
            Divider()
            if settings {
                Button("Providers…") { editingProviders = true }.buttonStyle(.link)
                Toggle("Show recent usage in menu", isOn: $showRecent)
                Text("Green means recent usage within five minutes. Monthly totals use UTC. A dash means the count is unavailable."
                     + (store.enabled.contains("Codex") ? " Codex includes local subagents." : "")
                     + (store.enabled.contains("Claude") ? " Claude Code excludes web chats." : ""))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Done") { settings = false }.keyboardShortcut(",", modifiers: .command)
            } else {
                if store.enabled.count > 1 {
                    choice(nil)
                    ForEach(store.enabled, id: \.self) { choice($0) }
                    Divider()
                }
                if store.pin == "Cursor" || store.focus?.name == "Cursor" {
                    Menu("Cursor usage…") {
                        Button("View dashboard in Brave") { store.cursorConnection.openBrowser() }
                        Button("Cursor sign-in for weekly limits…") { store.cursorConnection.show() }
                    }
                }
                action(store.refreshing ? "Refreshing…" : "Refresh", "arrow.clockwise", "r") {
                    Task { await store.refresh() }
                }.disabled(store.refreshing || store.enabled.isEmpty)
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
