import Foundation

struct Quota: Codable, Equatable {
    let usedPercent: Int
    let windowDurationMins: Int?
    let resetsAt: Double?
    var meter: String? = nil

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
        return meter.map { "\($0) · \(duration)" } ?? duration
    }
    var reset: Date? { resetsAt.map(Date.init(timeIntervalSince1970:)) }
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
        guard let lastSuccess, lastSuccess <= now, !isStale(since: lastSuccess, at: now),
              (quotas.isEmpty && planType == nil) || quotaRefresh == lastSuccess,
              buckets.isEmpty || tokenRefresh == lastSuccess else { return Self() }
        return self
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
