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
        case "Cursor": return "Open the connection panel and choose “Cursor sign-in for weekly limits…” for shared Grok limits. Google opens Brave for viewing only."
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
        if !enabled.contains("Codex") { totals.codex = nil; totals.codexLast = nil; totals.codexWindows = nil }
        if !enabled.contains("Claude") { totals.claude = nil; totals.claudeLast = nil; totals.claudeWindows = nil }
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
        if let midnight = Calendar.current.dateInterval(of: .day, for: now)?.end { dates.append(midnight) }
        if let monthEnd = UsageSnapshot.utc.dateInterval(of: .month, for: now)?.end { dates.append(monthEnd) }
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
        let controller = MenuBarController(store: UsageStore())
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }
}

@MainActor
final class MenuBarController: NSObject, NSApplicationDelegate {
    private let store: UsageStore
    private(set) var settingsWindow: NSWindow?

    init(store: UsageStore) {
        self.store = store
    }

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let popover = NSPopover()
    private var observation: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let button = item.button else { return }
        button.target = self
        button.action = #selector(toggleDetail)
        button.imagePosition = .imageOnly
        popover.behavior = .transient
        popover.animates = false
        popover.contentViewController = NSHostingController(rootView: UsageDetail(store: store) { [weak self] provider in
            self?.showSettings(provider)
        })
        updateButton()
        if store.needsSetup { DispatchQueue.main.async { self.showDetail() } }
        observation = store.objectWillChange.sink { [weak self] in
            Task { @MainActor in self?.updateButton() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showDetail()
        return false
    }

    static func isOverview(_ activity: NSUserActivity) -> Bool {
        activity.userInfo?[WidgetCenter.UserInfoKey.kind] as? String == "ProviderOverview"
    }

    func application(_ application: NSApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([NSUserActivityRestoring]) -> Void) -> Bool {
        guard Self.isOverview(userActivity) else { return false }
        DispatchQueue.main.async { self.showDetail() }
        return true
    }

    func showSettings(_ provider: String?) {
        popover.close()
        let window = settingsWindow ?? NSWindow(contentRect: .zero, styleMask: [.titled, .closable],
                                                backing: .buffered, defer: false)
        if !window.isVisible || provider != nil {
            let settings = MeterSettings(store: store, provider: provider) { [weak window] in
                window?.close()
            }
            let host = NSHostingController(rootView: settings)
            host.sizingOptions = [.preferredContentSize, .minSize, .maxSize]
            window.contentViewController = host
            window.setContentSize(host.view.fittingSize)
            window.title = "AI Model Meter Settings"
            window.isReleasedWhenClosed = false
            if settingsWindow == nil { window.center() }
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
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
        if popover.isShown { popover.close() }
        else { showDetail() }
    }

    private func showDetail() {
        if store.needsSetup {
            showSettings(nil)
            return
        }
        guard !popover.isShown, let button = item.button else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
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
                Circle().strokeBorder(.primary.opacity(0.3), lineWidth: 1.5)
                    .overlay {
                        Circle().trim(from: 0, to: CGFloat(quota.remaining) / 100)
                            .stroke(lineWidth: 1.5).rotationEffect(.degrees(-90)).padding(0.75)
                        Text("\(quota.remaining)")
                            .font(.system(size: quota.remaining == 100 ? 8 : 10, weight: .bold, design: .rounded))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8).frame(width: 15)
                    }.frame(width: 20, height: 20)
            } else {
                Image(systemName: "circle.dotted")
            }
        }.frame(height: 20)
    }
}

struct MeterSettings: View {
    @ObservedObject var store: UsageStore
    let done: () -> Void

    init(store: UsageStore, provider: String?, done: @escaping () -> Void) {
        self.store = store
        self.done = done
        _connecting = State(initialValue: provider)
    }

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
            }
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Button("Providers…") { editingProviders = true }
                Toggle("Show recent usage in menu", isOn: $showRecent)
                Text("Green means recent usage within five minutes. Today starts at local midnight. Last 7 days covers 168 hours. Monthly totals use UTC. A dash means the count is unavailable."
                     + (store.enabled.contains("Codex") ? " Codex includes local subagents." : "")
                     + (store.enabled.contains("Claude") ? " Claude Code excludes web chats." : ""))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Divider()
                HStack {
                    Text(version).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Done", action: done).keyboardShortcut(.defaultAction)
                }
            }.padding(16).frame(width: 320)
        }
    }
}

struct UsageDetail: View {
    @ObservedObject var store: UsageStore
    let showSettings: (String?) -> Void
    @AppStorage("showRecentUsage") private var showRecent = true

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
            if let quota = current.primary {
                Text(quota.title + " · " + quota.resetText)
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if store.enabled.isEmpty {
                Text("Usage checks paused").foregroundStyle(.secondary)
            } else if showRecent || current.primary == nil || store.syncFailed {
                HStack {
                    ActivityDot(last: last, unavailable: current.primary == nil || store.syncFailed)
                    if store.syncFailed { Text("Couldn’t update widgets") }
                    else if current.primary == nil { Text(store.refreshing ? "Refreshing…" : "Allowance unavailable") }
                    else if let last { Text("Used \(last, style: .relative) ago") }
                    else { Text("No recent usage detected") }
                }.foregroundStyle(.secondary).font(.caption)
            }
            if store.enabled.contains(current.name) {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Tokens").fontWeight(.semibold)
                        Spacer()
                        Text(store.usage.tokenSource(for: current.name)).foregroundStyle(.secondary).font(.caption)
                    }
                    ForEach(store.usage.tokenRows(for: current.name, at: store.now), id: \.period) { row in
                        HStack {
                            Text(row.period).foregroundStyle(.secondary)
                            Spacer()
                            Text(row.value).monospacedDigit()
                        }.accessibilityElement(children: .combine)
                    }
                }.font(.callout)
            }
            if store.enabled.count > 1 {
                Divider()
                choice(nil)
                ForEach(store.enabled, id: \.self) { choice($0) }
            } else if let name = store.missingConnections.first {
                recovery(name)
            }
            Divider()
            action(store.refreshing ? "Refreshing…" : "Refresh", "arrow.clockwise", "r") {
                Task { await store.refresh() }
            }.disabled(store.refreshing || store.enabled.isEmpty)
            action("Settings…", "gearshape", ",") { showSettings(nil) }
            action("Quit", "power", "q") { NSApp.terminate(nil) }
        }
        .buttonStyle(.plain).padding(14).frame(width: 264)
    }

    private func recovery(_ name: String) -> some View {
        Button { showSettings(name) } label: {
            HStack(spacing: 3) {
                Text(store.connection(name).rawValue.components(separatedBy: " · ").first ?? "Manage")
                Image(systemName: "chevron.right")
            }.font(.caption).foregroundStyle(Color.accentColor)
        }.help(name == store.focus?.name ? store.setupHint ?? "Manage connection" : "Manage connection")
        .accessibilityLabel("Manage " + ProviderReading(name: name).displayName + ", " + store.connection(name).rawValue)
    }

    private func choice(_ name: String?) -> some View {
        let reading = store.readings.first { $0.name == name }
        return HStack(spacing: 4) {
            Button { store.select(name) } label: {
                HStack(spacing: 9) {
                    Image(systemName: "checkmark").opacity(store.pin == name ? 1 : 0).frame(width: 14)
                    if let name { ProviderMark(name: name) }
                    else { Image(systemName: "shuffle").frame(width: 17) }
                    Text(name.map { ProviderReading(name: $0).displayName } ?? "Automatic").fixedSize()
                    Spacer()
                    if let quota = reading?.primary {
                        Text("\(quota.remaining)%").monospacedDigit().foregroundStyle(.secondary)
                    }
                }.frame(height: 21).contentShape(Rectangle())
            }.accessibilityAddTraits(store.pin == name ? .isSelected : [])
            if let name, reading?.primary == nil { recovery(name) }
        }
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
