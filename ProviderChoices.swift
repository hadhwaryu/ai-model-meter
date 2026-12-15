import SwiftUI

struct ProviderChoices {
    static let names = ["Codex", "Claude", "Cursor"]
    private let url: URL?

    init(snapshotURL: URL?) {
        url = snapshotURL?.deletingLastPathComponent().appendingPathComponent("enabled-providers.json")
    }

    static func ordered(_ ids: Set<String>) -> [String] {
        names.filter(ids.contains)
    }

    static func detect(home: String = FileManager.default.homeDirectoryForCurrentUser.path,
                       exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> Set<String> {
        let support = home + "/Library/Application Support/Codex Usage Monitor/"
        let bins = ["/opt/homebrew/bin/", "/usr/local/bin/"]
        let agents = bins + [home + "/.local/bin/"]
        let paths = [
            "Codex": bins.map { $0 + "codex" } + [
                "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
                "/Applications/Codex.app", home + "/Applications/Codex.app"],
            "Claude": agents.map { $0 + "claude" } + [
                "/Applications/Claude.app", home + "/Applications/Claude.app",
                support + "claude-limits.json", support + "claude-dashboard.json"],
            "Cursor": agents.map { $0 + "cursor-agent" } + [
                "/Applications/Cursor.app", home + "/Applications/Cursor.app", support + "grok.json"]
        ]
        return Set(names.filter { paths[$0]?.contains(where: exists) == true })
    }

    private func check(_ path: URL, type: FileAttributeType, mode: Int) throws {
        let info = try FileManager.default.attributesOfItem(atPath: path.path)
        guard info[.type] as? FileAttributeType == type, info[.ownerAccountID] as? UInt32 == getuid(),
              info[.posixPermissions] as? Int == mode else { throw CocoaError(.fileWriteNoPermission) }
    }

    func load() -> [String]? {
        guard let url else { return nil }
        do {
            try check(url.deletingLastPathComponent(), type: .typeDirectory, mode: 0o700)
            try check(url, type: .typeRegular, mode: 0o600)
            let data = try Data(contentsOf: url)
            let names = try JSONDecoder().decode([String].self, from: data)
            guard names == Self.ordered(Set(names)) else { return nil }
            return names
        } catch { return nil }
    }

    func save(_ names: [String]) throws {
        guard let url else { throw CocoaError(.fileWriteNoPermission) }
        let folder = url.deletingLastPathComponent()
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        try check(folder, type: .typeDirectory, mode: 0o700)
        let temp = folder.appendingPathComponent(UUID().uuidString)
        try JSONEncoder().encode(names).write(to: temp, options: .withoutOverwriting)
        defer { try? files.removeItem(at: temp) }
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temp.path)
        guard rename(temp.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}

enum ConnectionState: String {
    case connected = "Connected"
    case checking = "Checking…"
    case setup = "Setup needed"
    case signedOut = "Sign-in required"
    case noLimits = "No limits reported"
    case retry = "Check failed · Retrying"
    case dashboard = "Check dashboard access"
    case stale = "Reading expired · Retrying"
}

struct ProviderChooser: View {
    @ObservedObject var store: UsageStore
    var connect: (String) -> Void
    var finish: () -> Void
    @State private var detected: Set<String>
    @State private var chosen: Set<String>
    @State private var failed = false
    @State private var scanned = false

    init(store: UsageStore, detected: Set<String> = ProviderChoices.detect(), connect: @escaping (String) -> Void = { _ in }, finish: @escaping () -> Void) {
        self.connect = connect
        self.store = store
        self.finish = finish
        _detected = State(initialValue: detected)
        let suggestions = detected.union(store.pin.map { [$0] } ?? [])
        _chosen = State(initialValue: store.needsSetup ? suggestions : Set(store.enabled))
    }

    private func status(_ name: String) -> String {
        if !store.needsSetup && store.enabled.contains(name) {
            return store.connection(name).rawValue
        }
        return detected.contains(name) ? "Detected on this Mac" : "Not detected"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(store.needsSetup ? "Which tools do you use?" : "Providers").font(.title3.bold())
            Text("Only selected tools are checked for usage. You can change this in Settings.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(ProviderChoices.names, id: \.self) { name in
                let title = name == "Cursor" ? "Cursor / Grok Build" : name == "Claude" ? "Claude Code" : name
                Toggle(isOn: Binding(get: { chosen.contains(name) }, set: { on in
                    if on { chosen.insert(name) } else { chosen.remove(name) }
                })) {
                    HStack(spacing: 10) {
                        ProviderMark(name: name, size: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                                .font(.body.weight(.medium))
                            Text(status(name)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }.toggleStyle(.switch)
                .accessibilityLabel(Text(title + ", " + status(name)))
                if chosen.contains(name), store.enabled.contains(name), !store.needsSetup {
                    Button("Manage " + title + "…") { connect(name) }
                        .font(.caption).buttonStyle(.link).padding(.leading, 32)
                        .disabled(chosen != Set(store.enabled))
                }
            }
            Divider()
            Button(scanned ? "Checked · Scan again" : "Check for new tools") {
                detected = ProviderChoices.detect()
                scanned = true
            }.buttonStyle(.link)
            if !store.needsSetup && !store.enabled.isEmpty {
                Button(store.refreshing ? "Checking…" : "Check connections") { Task { await store.refresh() } }
                    .disabled(store.refreshing || chosen != Set(store.enabled))
            }
            if failed {
                Text("Couldn’t save provider settings. Check the permissions on the app’s support folder.")
                    .foregroundStyle(.red).font(.caption).fixedSize(horizontal: false, vertical: true)
            } else if chosen.isEmpty {
                Text("Usage checks will be paused.").foregroundStyle(.secondary).font(.caption)
            }
            HStack {
                if store.needsSetup {
                    Button("Quit") { NSApp.terminate(nil) }
                } else {
                    Button("Cancel", action: finish).keyboardShortcut(.cancelAction)
                }
                Spacer()
                Button(store.needsSetup ? "Continue" : "Save") {
                    do {
                        try store.applyProviders(chosen)
                        finish()
                    } catch { failed = true }
                }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }.padding(16).frame(width: 302)
    }
}

enum BridgeSetup {
    case missing, incomplete, installed

    static let folder = "Library/Application Support/AI Usage/Grok Extension"

    static func detect(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Self {
        let paths = [folder, ".local/bin/ai-usage-grok",
                     "Library/Application Support/BraveSoftware/Brave-Browser/NativeMessagingHosts/local.ai_usage.grok.json"]
        let found = paths.filter { FileManager.default.fileExists(atPath: home.appendingPathComponent($0).path) }
        if found.isEmpty { return .missing }
        return found.count == paths.count ? .installed : .incomplete
    }
}

struct ConnectionDetail: View {
    @ObservedObject var store: UsageStore
    let name: String
    let done: () -> Void
    @State private var bridge = BridgeSetup.detect()
    @State private var installing = false
    @State private var installFailed = false
    @State private var confirmInstall = false

    private var title: String { name == "Cursor" ? "Grok Build" : name }
    private var state: ConnectionState { store.connection(name) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ProviderMark(name: name, size: 22)
                Text(title).font(.headline)
                Spacer()
                Button("Done", action: done).foregroundStyle(Color.accentColor)
            }
            Text(state.rawValue).fontWeight(.medium)
                .foregroundStyle(state == .connected ? Color.green : .secondary)
            if let reading = store.readings.first(where: { $0.name == name }), let quota = reading.primary {
                Text("\(quota.remaining)% left · \(quota.title)")
                if let source = reading.source { Text("Source · " + source).font(.caption) }
            } else if state == .retry || state == .stale {
                Text("Check your connection. The meter will retry automatically.").font(.callout)
            } else if state == .noLimits {
                Text("The provider returned no allowance window. Signing in again may not change this.").font(.callout)
            }
            Divider()
            if name == "Cursor" {
                Button("View dashboard in Brave") { store.cursorConnection.openBrowser() }.foregroundStyle(Color.accentColor)
                Button("Cursor sign-in for weekly limits…") { store.cursorConnection.show() }.foregroundStyle(Color.accentColor)
                Text("Use email to sync shared Grok limits. Sync resumes on launch until disabled or disconnected. Google opens Brave for viewing only.").font(.callout)
            } else if state != .connected && state != .noLimits {
                if name == "Codex" && state == .setup {
                    Text("Install the Codex CLI or ChatGPT with its bundled CLI, then check again.").font(.callout)
                } else if name == "Codex" || state == .signedOut || store.signingIn == name || store.loginFailure == name {
                    Button("Sign in to " + (name == "Codex" ? name : "Claude Code") + "…") {
                        Task { await store.signIn(name) }
                    }.foregroundStyle(Color.accentColor).disabled(store.signingIn != nil)
                    if store.signingIn == name {
                        Text("Finish signing in with your provider. The meter will check again.").font(.callout)
                    } else if store.loginFailure == name {
                        Text(name == "Codex" ? "Couldn’t sign in. Check the CLI and run codex login in Terminal."
                             : "Couldn’t sign in. Run claude auth login in Terminal.").font(.callout)
                    }
                }
                if name == "Claude" {
                    Text("Claude Code can report a plan without limits. Use the status line or connect Brave below.").font(.callout)
                    Link("Claude Code status line setup", destination: URL(string: "https://github.com/hadhwaryu/ai-model-meter/blob/main/docs/providers.md#optional-claude-code-limits")!)
                }
            }
            if name != "Codex" && (state != .connected || bridge == .installed) { dashboardSetup }
            Divider()
            Button(store.refreshing ? "Checking…" : "Check connection") {
                bridge = BridgeSetup.detect()
                Task { await store.refresh() }
            }.foregroundStyle(Color.accentColor).disabled(store.refreshing)
        }
        .buttonStyle(.plain)
        .tint(.accentColor)
        .fixedSize(horizontal: false, vertical: true)
        .padding(16).frame(width: 320)
    }

    @ViewBuilder private var dashboardSetup: some View {
        Divider()
        Text("Brave dashboard").font(.headline)
        if let brave = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.brave.Browser") {
            if bridge == .missing {
                Text("Use your signed-in Brave profile. One-time extension setup required.").font(.callout)
            }
            if bridge == .installed {
                Text("In brave://extensions, enable Developer mode and load the unpacked folder, or reload the extension. Sign in, then click the extension to refresh.").font(.callout)
                Button("Show extension folder") {
                    NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(BridgeSetup.folder))
                }
                .foregroundStyle(Color.accentColor)
                Button("Open " + title + " in Brave") {
                    let url = name == "Claude" ? URL(string: "https://claude.ai/new#settings/usage")! : dashboard
                    NSWorkspace.shared.open([url], withApplicationAt: brave, configuration: NSWorkspace.OpenConfiguration())
                }.foregroundStyle(Color.accentColor)
            }
            if bridge == .incomplete || installFailed {
                Text("Setup incomplete. Check the existing registration before reinstalling.").font(.callout)
                Link("Brave setup and repair", destination: URL(string: "https://github.com/hadhwaryu/ai-model-meter#optional-brave-dashboard-support")!)
            } else {
                Button(bridge == .installed ? "Update Brave integration…" : "Connect Brave…") {
                    confirmInstall = true
                }.foregroundStyle(Color.accentColor).disabled(installing)
                .alert("Set up Brave dashboard access?", isPresented: $confirmInstall) {
                    Button("Cancel", role: .cancel) {}
                    Button(bridge == .installed ? "Update" : "Install") {
                        installing = true
                        Task {
                            let args = bridge == .installed ? ["install", "--update"] : ["install"]
                            installFailed = !(await UsageReader.perform(args))
                            bridge = BridgeSetup.detect()
                            installing = false
                        }
                    }
                } message: {
                    Text("This registers the local helper and copies the extension. After you enable it, it opens selected Claude and Grok dashboards every five minutes and sends plans, limits and usage totals to this Mac. Browser accounts can differ from CLI accounts.")
                }
            }
        } else {
            Text("Brave is unavailable. Use the connection method above.").font(.callout)
        }
    }
}
