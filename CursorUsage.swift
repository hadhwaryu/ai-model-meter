import Cocoa
import WebKit

let dashboard = URL(string: "https://grok.com/dashboard/usage?filter=product&filterValues=cursor")!
@MainActor func quota(_ web: WKWebView, now: Date = Date()) async throws -> Quota? {
    guard isDashboard(web.url) else { return nil }
    let script = #"""
    (() => {
      if (location.origin !== 'https://grok.com' || location.pathname !== '/dashboard/usage') return null;
      const text = document.body.innerText.replace(/\s+/g, ' ');
      const weekly = text.split(/Weekly included usage/i)[1]?.split(/Additional usage/i)[0];
      const reset = weekly?.match(/Resets\s*([A-Z][a-z]{2} \d{1,2}, \d{4})\s*\(UTC\)/);
      const meter = document.querySelector('[aria-label="Weekly included usage"][aria-valuenow]');
      const value = meter?.getAttribute('aria-valuenow') ?? weekly?.match(/^\s*(\d+(?:\.\d+)?)\s*%\s*used/i)?.[1];
      if (!reset || !/^\d{1,3}(?:\.\d+)?$/.test(value) || Number(value) > 100) return null;
      return [String(Math.round(Number(value))), reset[1]];
    })()
    """#
    guard let pair = try await withCheckedThrowingContinuation({ continuation in
        web.evaluateJavaScript(script, in: nil, in: .defaultClient) { continuation.resume(with: $0) }
    }) as? [String],
          pair.count == 2, let used = Int(pair[0]), (0...100).contains(used), isDashboard(web.url) else { return nil }
    let date = DateFormatter()
    date.locale = Locale(identifier: "en_US_POSIX")
    date.timeZone = TimeZone(secondsFromGMT: 0)
    date.dateFormat = "MMM d, yyyy"
    guard let reset = date.date(from: pair[1]), reset > now.addingTimeInterval(-86400),
          reset <= now.addingTimeInterval(8 * 86400) else { return nil }
    return Quota(usedPercent: used, windowDurationMins: 10080, resetsAt: nil,
                 meter: "Grok shared", resetDay: pair[1] + " UTC")
}

func isDashboard(_ url: URL?) -> Bool {
    url?.scheme == "https" && url?.host == "grok.com" && (url?.port ?? 443) == 443
        && url?.path == "/dashboard/usage"
}

let cursorUsage = URL(string: "https://cursor.com/dashboard?tab=usage")!

// Navigation only. Quota extraction still requires the Grok usage page.
// https://docs.grok.com/x-subscription/sign-in-domains
func allowsCursorNavigation(_ url: URL) -> Bool {
    guard url.scheme == "https", (url.port ?? 443) == 443,
          url.user == nil, url.password == nil else { return false }
    return ["grok.com", "accounts.x.ai", "accounts.spacexsi.com", "auth.grok.com",
            "auth.grokusercontent.com", "auth.grokipedia.com"].contains(url.host ?? "")
}

func googleLogin(_ url: URL) -> Bool {
    url.scheme == "https" && url.host == "accounts.google.com" &&
        (url.port ?? 443) == 443
}

@MainActor
final class CursorConnection: NSObject, WKNavigationDelegate, NSWindowDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 720),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    private let web: WKWebView
    private let status = NSTextField(labelWithString: "Sign in for shared weekly usage")
    private let receive: (ProviderReading?) -> Void
    private var poll: Task<Void, Never>?
    var onSessionEnd: (() -> Void)?
    private var connected = false
    private var clearing = false
    private var retryDelay: Duration = .seconds(300)
    private var requestDashboard: (WKWebView) -> Void = { view in
        view.load(URLRequest(url: dashboard, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
    }

    init(receive: @escaping (ProviderReading?) -> Void) {
        self.receive = receive
        let configuration = WKWebViewConfiguration()
        // Keep this connection separate from other WebKit features and browser sessions.
        #if SWITCH_TEST
        configuration.websiteDataStore = .nonPersistent()
        #else
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: UUID(uuidString: "C2BDEBCB-65AB-4930-8BAE-A21CF376DC4A")!)
        #endif
        web = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        window.title = "Cursor usage"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minSize = NSSize(width: 740, height: 520)
        web.navigationDelegate = self
        let bar = NSStackView(views: [status, NSView(),
            NSButton(title: "Retry", target: self, action: #selector(load)),
            NSButton(title: "Disconnect", target: self, action: #selector(disconnect))])
        bar.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)
        guard let content = window.contentView else { return }
        for view in [bar, web] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
            view.leadingAnchor.constraint(equalTo: content.leadingAnchor).isActive = true
            view.trailingAnchor.constraint(equalTo: content.trailingAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: content.topAnchor),
            bar.heightAnchor.constraint(equalToConstant: 54),
            web.topAnchor.constraint(equalTo: bar.bottomAnchor),
            web.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])
        window.center()
    }

    #if SWITCH_TEST
    var readyForSignIn: Bool {
        window.contentView?.layoutSubtreeIfNeeded()
        return web.navigationDelegate === self && web.url == nil && !web.isLoading &&
            web.frame.width >= 700 && web.frame.height >= 450
    }
    func simulateResume(_ request: @escaping (WKWebView) -> Void) {
        retryDelay = .milliseconds(75)
        requestDashboard = request
        resume()
    }

    func simulateOfflineStart(_ request: @escaping (WKWebView) -> Void) {
        retryDelay = .milliseconds(75)
        requestDashboard = request
        show()
        webView(web, didStartProvisionalNavigation: nil)
        webView(web, didFailProvisionalNavigation: nil, withError: URLError(.notConnectedToInternet))
    }

    func endTest() {
        disconnect()
        window.close()
    }
    #endif

    // Only invoked for a previously successful, still-enabled session.
    func resume() {
        guard !clearing, !connected, !window.isVisible else { return }
        connected = true
        load()
    }

    func show() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if !connected && !web.isLoading { load() }
    }

    func windowWillClose(_ notification: Notification) {
        if !connected { stop() }
    }

    func pause() {
        window.orderOut(nil)
        stop()
    }

    private func stop() {
        poll?.cancel()
        web.stopLoading()
        connected = false
        receive(nil)
    }

    @objc private func disconnect() {
        guard !clearing else { return }
        onSessionEnd?()
        clearing = true
        stop()
        web.loadHTMLString("", baseURL: nil)
        status.stringValue = "Clearing in-app sign-in…"
        web.configuration.websiteDataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                                       modifiedSince: .distantPast) { [weak self] in
            Task { @MainActor in
                self?.clearing = false
                self?.status.stringValue = "Disconnected · Retry to sign in"
            }
        }
    }

    @objc private func load() {
        guard !clearing else { return }
        poll?.cancel()
        status.stringValue = "Checking shared weekly usage…"
        requestDashboard(web)
        schedule()
    }

    private func schedule() {
        poll?.cancel()
        poll = Task { [weak self, retryDelay] in
            try? await Task.sleep(for: retryDelay)
            guard !Task.isCancelled, let self, self.connected || self.window.isVisible else { return }
            self.load()
        }
    }

    private func failed(_ error: Error) {
        guard !clearing, connected || window.isVisible,
              (error as? URLError)?.code != .cancelled else { return }
        status.stringValue = "Couldn’t load usage · Retrying in 5 minutes"
        schedule()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) { failed(error) }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!,
                 withError error: Error) { failed(error) }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !clearing, web.url?.scheme == "https", connected || window.isVisible else { return }
        window.title = "Cursor usage · " + (web.url?.host ?? "")
        guard isDashboard(web.url) else {
            onSessionEnd?()
            stop()
            status.stringValue = "Choose Login with email · Google opens Brave for viewing only"
            return
        }
        poll?.cancel()
        poll = Task {
            for _ in 0..<20 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                let result = try? await quota(web)
                guard !Task.isCancelled else { return }
                if let result {
                    connected = true
                    receive(ProviderReading(name: "Cursor", quotas: [result],
                                            observedAt: Date().timeIntervalSince1970, source: "WebKit"))
                    status.stringValue = "\(result.remaining)% left · Shared weekly quota · Updates every 5 min"
                    schedule()
                    return
                }
            }
            receive(nil)
            status.stringValue = "Weekly quota unavailable · Retrying in 5 minutes"
            schedule()
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if !clearing && (connected || window.isVisible) {
            poll?.cancel()
            if connected { schedule() }
        }
    }

    private func allow(_ url: URL?) -> Bool {
        guard let url else { return false }
        if url.absoluteString == "about:blank" { return true }
        guard !clearing else { return false }
        if googleLogin(url) {
            onSessionEnd?()
            stop()
            status.stringValue = "Click Retry and choose Login with email for in-app sync"
            if window.isVisible { openBrowser() }
            return false
        }
        guard allowsCursorNavigation(url) else {
            status.stringValue = "Unsupported sign-in · Try email or view in Brave"
            return false
        }
        return true
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.targetFrame?.isMainFrame != false else { decisionHandler(.allow); return }
        let allowed = allow(action.request.url)
        if allowed && action.targetFrame == nil {
            decisionHandler(.cancel)
            web.load(action.request)
        } else { decisionHandler(allowed ? .allow : .cancel) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(!response.isForMainFrame || allow(response.response.url) ? .allow : .cancel)
    }

    func openBrowser() {
        guard let brave = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.brave.Browser") else {
            let alert = NSAlert()
            alert.messageText = "Brave is unavailable"
            alert.informativeText = "Use Cursor sign-in in AI Model Meter for shared weekly usage."
            alert.runModal()
            return
        }
        NSWorkspace.shared.open([cursorUsage], withApplicationAt: brave, configuration: NSWorkspace.OpenConfiguration())
    }
}
