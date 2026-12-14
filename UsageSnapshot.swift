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

    static var cacheURL: URL? {
        guard let record = getpwuid(getuid())?.pointee, let home = record.pw_dir else { return nil }
        return URL(fileURLWithPath: String(cString: home), isDirectory: true)
            .appendingPathComponent("Library/Application Support/Codex Usage Monitor/usage.json")
    }

    static func load() -> Self {
        guard let url = cacheURL, let data = try? Data(contentsOf: url) else { return Self() }
        return (try? JSONDecoder().decode(Self.self, from: data)) ?? Self()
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
