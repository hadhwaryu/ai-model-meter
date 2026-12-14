import Foundation

struct Quota: Codable, Equatable {
    let usedPercent: Int
    let windowDurationMins: Int?
    let resetsAt: Double?
    var meter: String? = nil
    var period: String?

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

    func focus(at date: Date) -> ProviderReading? {
        let rows = readings(at: date)
        if let pinned = rows.first(where: { $0.name == pinnedName }) { return pinned }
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

struct ProviderReading: Codable {
    let name: String
    var plan: String?
    var quotas: [Quota] = []
    var observedAt: Double?

    var primary: Quota? {
        let general = quotas.filter { $0.meter == nil }
        if name == "Codex", let weekly = UsageSnapshot(quotas: general).weeklyQuota { return weekly }
        return (general.isEmpty ? quotas : general).min { $0.remaining < $1.remaining }
    }
}

extension UsageSnapshot {
    func readings(at date: Date) -> [ProviderReading] {
        guard let lastSuccess, lastSuccess <= date, !isStale(since: lastSuccess, at: date) else { return [] }
        let timestamp = date.timeIntervalSince1970
        return (providers ?? []).map { source in
            var reading = source
            let age = timestamp - (source.observedAt ?? lastSuccess.timeIntervalSince1970)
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

    mutating func observe(_ readings: [ProviderReading], at now: Date) {
        events = events.mapValues { $0.filter { now.timeIntervalSince($0) < 7 * 86400 } }
        for reading in readings {
            guard let prior = previous.first(where: { $0.name == reading.name }),
                  prior.plan == reading.plan else {
                events[reading.name] = nil
                continue
            }
            let increased = reading.quotas.contains { quota in
                prior.quotas.contains {
                    $0.meter == quota.meter && $0.period == quota.period &&
                    $0.windowDurationMins == quota.windowDurationMins &&
                    $0.resetsAt == quota.resetsAt && $0.usedPercent < quota.usedPercent
                }
            }
            if increased { events[reading.name, default: []].append(now) }
        }
        previous = readings
    }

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

struct LiveUsage: Decodable {
    let providers: [ProviderReading]?
    let planType: String?
    let quotas: [Quota]?
    let buckets: [TokenBucket]?

    // Decode independent feeds separately so a malformed Codex window cannot
    // erase a successful plan lookup for another provider.
    private enum Keys: CodingKey { case providers, planType, quotas, buckets }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Keys.self)
        providers = try? fields.decode([ProviderReading].self, forKey: .providers)
        quotas = try? fields.decode([Quota].self, forKey: .quotas)
        planType = try? fields.decode(String.self, forKey: .planType)
        buckets = try? fields.decode([TokenBucket].self, forKey: .buckets)
    }
}
