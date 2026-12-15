import Foundation

struct Quota: Codable, Equatable {
    let usedPercent: Int
    let windowDurationMins: Int?
    let resetsAt: Double?
    var meter: String? = nil
    var period: String?
    var resetDay: String?

    var remaining: Int { 100 - min(100, max(0, usedPercent)) }
    var title: String {
        let duration: String
        switch windowDurationMins {
        case 10080: duration = "Weekly"
        case 1440: duration = "Daily"
        case let minutes? where minutes > 0 && minutes.isMultiple(of: 1440):
            duration = "\(minutes / 1440)-day"
        case let minutes? where minutes > 0 && minutes.isMultiple(of: 60):
            duration = "\(minutes / 60)-hour"
        case let minutes? where minutes > 0: duration = "\(minutes)-minute"
        default: duration = "Quota"
        }
        let label = ["daily": "Daily", "weekly": "Weekly", "monthly": "Monthly"][period ?? ""] ?? duration
        return meter.map { "\($0) · \(label)" } ?? label
    }
    var reset: Date? { resetsAt.map(Date.init(timeIntervalSince1970:)) }
    enum RingLevel { case normal, low, critical }
    var ringLevel: RingLevel { remaining < 10 ? .critical : remaining <= 30 ? .low : .normal }
    var menuWarning: String? {
        if remaining < 10 { return "Critical" }
        if remaining <= 25 { return "Low" }
        return nil
    }
    var warning: String? { menuWarning.map { "\($0) allowance" } }
}

struct TokenBucket: Codable {
    let startDate: String
    let tokens: Int64
}

struct UsageSnapshot: Codable {
    var quotas: [Quota] = []
    var buckets: [TokenBucket] = []
    var quotaRefresh: Date?
    var tokenRefresh: Date?
    var lastSuccess: Date?

    var planType: String?
    var providers: [ProviderReading]?
    var selectedName: String?
    var pinnedName: String?
    var lastActivity: [String: Date]?
    var monthly: MonthlyUsage?
    var enabledProviders: [String]? = nil

    private static let knownProviders = ["Codex", "Claude", "Cursor"]

    private var selectedProviders: [String]? {
        enabledProviders.map { names in Self.knownProviders.filter(names.contains) }
    }

    func recentUse(_ name: String, at date: Date) -> Date? {
        guard let last = lastActivity?[name], (0..<300).contains(date.timeIntervalSince(last)),
              readings(at: date).contains(where: { $0.name == name && ($0.primary != nil || monthlyLabel(for: name, at: date) != nil) }) else { return nil }
        return last
    }

    func focus(at date: Date) -> ProviderReading? {
        let rows = readings(at: date)
        if let pinnedName, (selectedProviders ?? Self.knownProviders).contains(pinnedName) {
            return rows.first { $0.name == pinnedName } ?? ProviderReading(name: pinnedName)
        }
        let selected = rows.first { $0.name == selectedName }
        if selected?.primary != nil { return selected }
        return rows.first { $0.primary != nil } ?? selected ?? rows.first
    }

    func planName(at now: Date) -> String? {
        guard let quotaRefresh, !isStale(since: quotaRefresh, at: now) else { return nil }
        switch planType {
        case "free": return "Free"
        case "go": return "Go"
        case "plus": return "Plus"
        case "pro": return "Pro"
        case "prolite": return "Pro Lite"
        case "promax": return "Pro Max"
        case "team": return "Team"
        case "business", "self_serve_business_prolite", "self_serve_business_usage_based": return "Business"
        case "enterprise", "enterprise_cbp_automation", "enterprise_cbp_usage_based": return "Enterprise"
        case "edu": return "Edu"
        case "edu_plus": return "Edu Plus"
        case "edu_pro": return "Edu Pro"
        case "sci": return "Sci"
        case "sci_plus": return "Sci Plus"
        default: return nil
        }
    }

    static var cacheURL: URL? {
        guard let record = getpwuid(getuid())?.pointee, let home = record.pw_dir else { return nil }
        return URL(fileURLWithPath: String(cString: home), isDirectory: true)
            .appendingPathComponent("Library/Application Support/Codex Usage Monitor/usage.json")
    }

    // Each fetch stands alone. There is no stable account identifier in the usage reply.
    static func refresh(quotas: [Quota]?, buckets: [TokenBucket]?, planType: String?, at now: Date) -> Self {
        Self(quotas: quotas ?? [], buckets: buckets ?? [],
             quotaRefresh: quotas == nil ? nil : now, tokenRefresh: buckets == nil ? nil : now,
             lastSuccess: quotas == nil && buckets == nil ? nil : now,
             planType: quotas == nil ? nil : planType)
    }

    func save(to url: URL) throws {
        let files = FileManager.default
        let directory = url.deletingLastPathComponent()
        try files.createDirectory(at: directory, withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        let info = try files.attributesOfItem(atPath: directory.path)
        guard info[.type] as? FileAttributeType == .typeDirectory,
              info[.ownerAccountID] as? UInt32 == getuid() else { throw CocoaError(.fileWriteNoPermission) }
        // A failed write should not leave the previous account's snapshot readable.
        var replaced = false
        defer { if !replaced { _ = unlink(url.path) } }
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let temp = directory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: temp) }
        try JSONEncoder().encode(self).write(to: temp, options: .withoutOverwriting)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temp.path)
        guard rename(temp.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        replaced = true
    }

    func current(at now: Date) -> Self {
        let result = filteredBySelection()
        guard let lastSuccess, lastSuccess <= now, !isStale(since: lastSuccess, at: now),
              (result.quotas.isEmpty && result.planType == nil) || result.quotaRefresh == lastSuccess,
              result.buckets.isEmpty || result.tokenRefresh == lastSuccess else {
            return Self(pinnedName: result.pinnedName, enabledProviders: result.enabledProviders)
        }
        return result
    }

    private func filteredBySelection() -> Self {
        guard let names = selectedProviders else { return self }
        var result = self
        result.enabledProviders = names
        result.providers = providers?.filter { names.contains($0.name) }
        result.pinnedName = pinnedName.flatMap { names.contains($0) ? $0 : nil }
        result.selectedName = selectedName.flatMap { names.contains($0) ? $0 : nil }
        result.lastActivity = lastActivity?.filter { names.contains($0.key) }
        if !names.contains("Codex") {
            result.quotas = []
            result.buckets = []
            result.quotaRefresh = nil
            result.tokenRefresh = nil
            result.planType = nil
            result.monthly?.codex = nil
            result.monthly?.codexLast = nil
            result.monthly?.codexWindows = nil
        }
        if !names.contains("Claude") {
            result.monthly?.claude = nil
            result.monthly?.claudeLast = nil
            result.monthly?.claudeWindows = nil
        }
        if !names.contains("Cursor") { result.monthly?.cursor = nil }
        return result
    }

    static func load(from url: URL? = cacheURL, at now: Date = Date()) -> Self {
        guard let url, let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return snapshot.current(at: now)
    }

    var tightest: Quota? { quotas.min { $0.remaining < $1.remaining } }

    var weeklyQuota: Quota? {
        quotas.filter { $0.meter == nil && $0.windowDurationMins == 10080 }.min { $0.remaining < $1.remaining }
    }

    func isStale(since refresh: Date?, at now: Date) -> Bool {
        refresh.map { now.timeIntervalSince($0) >= 600 } ?? false
    }

    func quotaIsStale(at now: Date, for windows: [Quota]? = nil) -> Bool {
        isStale(since: quotaRefresh, at: now) || (windows ?? quotas).contains {
            guard let reset = $0.reset, let quotaRefresh else { return false }
            return reset > quotaRefresh && reset <= now
        }
    }

    static func dayKey(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.dateFormat = "yyyy-MM-dd"
        return format.string(from: date)
    }

    func menuTokens(days: Int, ending now: Date) -> String? {
        guard let summary = reportedTokens(days: days, ending: now) else { return nil }
        let total = summary.total.formatted()
        return summary.reportedDays == days ? total : "\(total) · \(summary.reportedDays)/\(days) days"
    }

    func tokens(days: Int, ending now: Date) -> Int64? {
        guard let summary = reportedTokens(days: days, ending: now),
              summary.reportedDays == days else { return nil }
        return summary.total
    }

    func reportedTokens(days: Int, ending now: Date) -> (total: Int64, reportedDays: Int)? {
        guard days > 0 else { return nil }
        let byDay = Dictionary(buckets.map { ($0.startDate, $0.tokens) }, uniquingKeysWith: { _, latest in latest })
        let calendar = Calendar(identifier: .gregorian)
        var total: Int64 = 0
        var reportedDays = 0
        for offset in 0..<days {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: now),
                  let count = byDay[Self.dayKey(date)], count >= 0 else { continue }
            let (sum, overflow) = total.addingReportingOverflow(count)
            guard !overflow else { return nil }
            total = sum
            reportedDays += 1
        }
        return reportedDays > 0 ? (total, reportedDays) : nil
    }
}

struct ProviderReading: Codable {
    let name: String
    var plan: String?
    var quotas: [Quota] = []
    var observedAt: Double?
    var cursorTokens: Int64?
    var tokenMonth: String?
    var buildTokens: Int64?
    var dashboardUnavailable: Bool?
    var source: String?

    var cliPlan: String?

    var displayName: String {
        // Keep the original identifier for saved pins, activity and dashboard snapshots.
        let name = self.name == "Cursor" ? "Grok Build" : self.name
        if let plan, !plan.isEmpty { return "\(name) (\(plan))" }
        if source != "Brave", cursorTokens == nil, let cliPlan, !cliPlan.isEmpty { return "\(name) (\(cliPlan))" }
        return name
    }

    var primary: Quota? {
        let general = quotas.filter { $0.meter == nil }
        if name == "Codex", let weekly = UsageSnapshot(quotas: general).weeklyQuota { return weekly }
        return (general.isEmpty ? quotas : general).min { $0.remaining < $1.remaining }
    }
}

extension UsageSnapshot {
    func readings(at date: Date) -> [ProviderReading] {
        guard let lastSuccess, lastSuccess <= date, !isStale(since: lastSuccess, at: date) else {
            return selectedProviders?.map { ProviderReading(name: $0) } ?? []
        }
        let timestamp = date.timeIntervalSince1970
        let rows = selectedProviders?.map { name in
            providers?.first { $0.name == name } ?? ProviderReading(name: name)
        } ?? providers ?? []
        return rows.map { source in
            var reading = source
            let age = timestamp - (source.observedAt ?? lastSuccess.timeIntervalSince1970)
            if (source.cursorTokens != nil || source.source == "Brave") && !(0..<600).contains(age) {
                reading.plan = nil
                reading.cliPlan = nil
                reading.cursorTokens = nil
                reading.buildTokens = nil
                reading.dashboardUnavailable = true
                reading.source = nil
            }
            reading.quotas = source.quotas.filter {
                age >= 0 && age < 600 && (0...100).contains($0.usedPercent)
                    && ($0.resetsAt ?? .infinity) > timestamp
            }
            return reading
        }
    }
}

// Count observed increases, never foreground time or inferred session counts.
struct ActivityHistory {
    private var previous: [ProviderReading] = []
    private var events: [String: [Date]] = [:]

    mutating func observe(_ readings: [ProviderReading], at now: Date, monthly: MonthlyUsage? = nil) {
        events = events.mapValues { $0.filter { now.timeIntervalSince($0) < 7 * 86400 } }
        for reading in readings {
            let name = reading.name
            let prior = previous.first { $0.name == name && $0.plan == reading.plan }
            if prior == nil { events[name] = nil }
            var latest: Date?
            if let monthly, monthly.month == UsageSnapshot.monthKey(now),
               let timestamp = name == "Codex" ? monthly.codexLast : name == "Claude" ? monthly.claudeLast : nil {
                let recorded = Date(timeIntervalSince1970: timestamp)
                if (0..<604800).contains(now.timeIntervalSince(recorded)) { latest = recorded }
            }
            if let prior {
                let tokenIncrease = reading.tokenMonth == UsageSnapshot.monthKey(now)
                    && reading.tokenMonth == prior.tokenMonth && prior.cursorTokens != nil
                    && (reading.cursorTokens ?? 0) > (prior.cursorTokens ?? 0)
                let quotaIncrease = reading.quotas.contains { quota in
                    prior.quotas.contains {
                        $0.meter == quota.meter && $0.period == quota.period &&
                        $0.windowDurationMins == quota.windowDurationMins &&
                        $0.resetsAt == quota.resetsAt && $0.resetDay == quota.resetDay &&
                        $0.usedPercent < quota.usedPercent
                    }
                }
                // Shared Grok pool movement alone cannot identify Cursor activity.
                if tokenIncrease || (name != "Cursor" && quotaIncrease && reading.cursorTokens == nil) {
                    let observed = reading.observedAt.map(Date.init(timeIntervalSince1970:)) ?? now
                    latest = max(latest ?? .distantPast, min(now, observed))
                }
            }
            if let latest, latest > (events[name]?.last ?? .distantPast), latest <= now {
                events[name, default: []].append(latest)
            }
        }
        previous = readings
    }

    var latest: [String: Date] { events.compactMapValues { $0.last } }

    func recent(_ name: String, at now: Date) -> Bool {
        guard let last = events[name]?.last else { return false }
        return (0..<300).contains(now.timeIntervalSince(last))
    }

    func selected(_ readings: [ProviderReading], pin: String?, at now: Date) -> ProviderReading? {
        if let pinned = readings.first(where: { $0.name == pin }) { return pinned }
        func score(_ reading: ProviderReading) -> (Int, Date, Int, Date) {
            let history = events[reading.name] ?? []
            let last = history.last ?? .distantPast
            return (reading.primary != nil ? 2 : reading.plan != nil ? 1 : 0,
                    recent(reading.name, at: now) ? last : .distantPast, history.count, last)
        }
        return readings.max { score($0) < score($1) }
    }
}

extension UsageSnapshot {
    mutating func attach(_ detected: [ProviderReading], at now: Date) {
        var rows = detected.filter { ["Claude", "Cursor"].contains($0.name) }
        if lastSuccess != nil || detected.contains(where: { $0.name == "Codex" }) {
            rows.insert(ProviderReading(name: "Codex", plan: planName(at: now), quotas: quotas,
                                        observedAt: quotaRefresh?.timeIntervalSince1970), at: 0)
        }
        providers = rows
        if !rows.isEmpty { lastSuccess = now }
    }
}

enum ConnectionIssue: String, Decodable {
    case setup, signedOut, noLimits, retry, dashboard
}

struct LiveUsage: Decodable {
    let issues: [String: ConnectionIssue]?
    let providers: [ProviderReading]?
    let planType: String?
    let quotas: [Quota]?
    let buckets: [TokenBucket]?

    // Decode independent feeds separately so a malformed Codex window cannot
    // erase a successful plan lookup for another provider.
    private enum Keys: CodingKey { case providers, planType, quotas, buckets, issues }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Keys.self)
        issues = try? fields.decode([String: ConnectionIssue].self, forKey: .issues)
        if var rows = try? fields.nestedUnkeyedContainer(forKey: .providers) {
            var valid: [ProviderReading] = []
            while !rows.isAtEnd {
                let row = try rows.superDecoder()
                if let reading = try? ProviderReading(from: row) { valid.append(reading) }
            }
            providers = valid
        } else {
            providers = nil
        }
        quotas = try? fields.decode([Quota].self, forKey: .quotas)
        planType = try? fields.decode(String.self, forKey: .planType)
        buckets = try? fields.decode([TokenBucket].self, forKey: .buckets)
    }
}

struct TokenWindows: Codable {
    let dayStart: TimeInterval
    let today: Int64
    let week: Int64
}

struct MonthlyUsage: Codable {
    let month: String
    var codex: Int64?
    var claude: Int64?
    var cursor: Int64?
    var codexLast: Double?
    var claudeLast: Double?
    var codexWindows: TokenWindows?
    var claudeWindows: TokenWindows?
}

extension UsageSnapshot {
    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    static func monthKey(_ date: Date) -> String {
        let parts = utc.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year!, parts.month!)
    }

    func monthlyLabel(for name: String, at date: Date) -> String? {
        guard enabledProviders?.contains(name) != false, let monthly, monthly.month == Self.monthKey(date),
              let lastSuccess, lastSuccess <= date, !isStale(since: lastSuccess, at: date) else { return nil }
        let count: Int64?
        switch name {
        case "Codex": count = monthly.codex
        case "Claude": count = monthly.claude
        case "Cursor":
            guard let row = readings(at: date).first(where: { $0.name == name }),
                  row.cursorTokens == monthly.cursor else { return nil }
            count = monthly.cursor
        default: return nil
        }
        guard let count, count >= 0 else { return nil }
        return Self.tokenText(count)
    }

    private static func tokenText(_ count: Int64) -> String {
        guard count >= 1_000 else { return String(count) }

        // Round before choosing the final suffix so 999.995K becomes 1.00M.
        for (unit, suffix): (Int64, String) in [(1_000, "K"), (1_000_000, "M"), (1_000_000_000, "B")] {
            let step = unit / 100
            let hundredths = count / step + (count % step >= step / 2 ? 1 : 0)
            if hundredths < 100_000 || suffix == "B" {
                return String(format: "%lld.%02lld", hundredths / 100, hundredths % 100) + suffix
            }
        }
        return String(count)
    }

    private func windows(for name: String, at date: Date) -> TokenWindows? {
        guard enabledProviders?.contains(name) != false, let lastSuccess,
              lastSuccess <= date, !isStale(since: lastSuccess, at: date) else { return nil }
        switch name {
        case "Codex": return monthly?.codexWindows
        case "Claude": return monthly?.claudeWindows
        default: return nil
        }
    }

    func widgetTokens(for name: String, at date: Date) -> String? {
        if name == "Cursor" { return monthlyLabel(for: name, at: date) }
        guard let totals = windows(for: name, at: date), totals.today >= 0,
              totals.dayStart == Calendar.current.startOfDay(for: date).timeIntervalSince1970 else { return nil }
        return Self.tokenText(totals.today)
    }

    func tokenRows(for name: String, at date: Date) -> [(period: String, value: String)] {
        let month = monthlyLabel(for: name, at: date) ?? "—"
        if name == "Cursor" { return [("This month", month)] }
        let week = windows(for: name, at: date)?.week
        return [("Today", widgetTokens(for: name, at: date) ?? "—"),
                ("Last 7 days", week.flatMap { $0 >= 0 ? Self.tokenText($0) : nil } ?? "—"),
                ("This month", month)]
    }

    func tokenSource(for name: String) -> String {
        switch name {
        case "Codex": return "This Mac"
        case "Claude": return "Code only"
        default: return "Dashboard"
        }
    }
}

func widgetAge(_ timestamp: Date, at now: Date) -> String {
    let minutes = Int(max(0, now.timeIntervalSince(timestamp)) / 60)
    if minutes == 0 { return "just now" }
    if minutes < 60 { return "\(minutes)m ago" }
    return "\(minutes / 60)h \(minutes % 60)m ago"
}

func widgetReset(_ timestamp: Date) -> String {
    "Resets on " + timestamp.formatted(.dateTime.month(.abbreviated).day().hour().minute())
}
