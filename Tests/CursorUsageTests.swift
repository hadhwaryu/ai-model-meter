import Cocoa
import WebKit

@main class Tests {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        precondition(googleLogin(URL(string: "https://accounts.google.com/o/oauth2/auth")!))
        precondition(!googleLogin(URL(string: "https://accounts.google.com.example.org/")!))
        precondition(!googleLogin(URL(string: "http://accounts.google.com/")!))
        precondition(cursorUsage.absoluteString == "https://cursor.com/dashboard?tab=usage")
        for host in ["accounts.x.ai", "accounts.spacexsi.com", "auth.grok.com",
                     "auth.grokusercontent.com", "auth.grokipedia.com", "grok.com"] {
            let url = URL(string: "https://\(host)/")!
            precondition(allowsCursorNavigation(url))
            precondition(!isDashboard(url))
        }
        for address in ["http://auth.grokusercontent.com", "https://auth.grokusercontent.com:8443",
                        "https://auth.grokusercontent.com.example.org", "https://other.grokusercontent.com",
                        "https://user@auth.grokusercontent.com", "https://accounts.google.com"] {
            precondition(!allowsCursorNavigation(URL(string: address)!))
        }
        let connection = CursorConnection { _ in }
        precondition(connection.readyForSignIn)
        var resumed = 0
        connection.simulateResume { _ in resumed += 1 }
        precondition(resumed == 1, "An opted-in connection should resume without a window")
        connection.pause()
        try await Task.sleep(for: .milliseconds(180))
        precondition(resumed == 1, "Pausing must prevent background retries")
        var attempts = 0
        connection.simulateOfflineStart { _ in attempts += 1 }
        for _ in 0..<50 where attempts < 2 { try await Task.sleep(for: .milliseconds(20)) }
        precondition(attempts >= 2, "Offline startup should retry")
        connection.endTest()
        let finalCount = attempts
        try await Task.sleep(for: .milliseconds(200))
        precondition(attempts == finalCount, "Disconnect must cancel retries")
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let sample = """
        <section>Weekly included usage
        <div aria-label="Weekly included usage" aria-valuenow="6.26"></div>
        Resets Jan 21, 2027 (UTC)</section>Additional usage 99% used
        """
        func read(_ html: String, _ url: URL = dashboard) async throws -> Quota? {
            web.loadHTMLString(html, baseURL: url)
            for _ in 0..<100 {
                try await Task.sleep(for: .milliseconds(50))
                if !web.isLoading { break }
            }
            return try await quota(web, now: now)
        }
        let good = try await read(sample)
        precondition(good?.remaining == 94 && good?.meter == "Grok shared" && good?.resetDay == "Jan 21, 2027 UTC", "Missing Cursor-only quota")
        for html in ["Sign in", sample.replacingOccurrences(of: "6.26", with: "101"),
                     sample.replacingOccurrences(of: "Jan 21", with: "Jan 12"),
                     sample.replacingOccurrences(of: "Weekly included usage", with: "Other usage")] {
            let bad = try await read(html)
            precondition(bad == nil)
        }
        let wrong = try await read(sample, URL(string: "https://grok.com.example.org/dashboard/usage")!)
        precondition(wrong == nil)
        print("Cursor-only WebKit and invalid dashboard checks passed")
    }
}
