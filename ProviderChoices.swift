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

struct ProviderChooser: View {
    @ObservedObject var store: UsageStore
    var finish: () -> Void
    @State private var detected: Set<String>
    @State private var chosen: Set<String>
    @State private var failed = false
    @State private var scanned = false

    init(store: UsageStore, detected: Set<String> = ProviderChoices.detect(), finish: @escaping () -> Void) {
        self.store = store
        self.finish = finish
        _detected = State(initialValue: detected)
        let suggestions = detected.union(store.pin.map { [$0] } ?? [])
        _chosen = State(initialValue: store.needsSetup ? suggestions : Set(store.enabled))
    }

    private func status(_ name: String) -> String {
        if store.readings.first(where: { $0.name == name })?.primary != nil { return "Connected" }
        if !store.needsSetup && store.enabled.contains(name) {
            if store.refreshing { return "Checking…" }
            return store.seen.contains(name) ? "Reconnect or retry" : "Setup needed"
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
            }
            Divider()
            Button(scanned ? "Checked · Scan again" : "Check for new tools") {
                detected = ProviderChoices.detect()
                scanned = true
            }.buttonStyle(.link)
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
