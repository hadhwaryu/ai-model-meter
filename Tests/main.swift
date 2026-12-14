import Foundation

let weekly = Quota(usedPercent: 82, windowDurationMins: 10080, resetsAt: 1)
let hourly = Quota(usedPercent: 75, windowDurationMins: 300, resetsAt: nil)
let now = Date()
let snapshot = UsageSnapshot(quotas: [hourly, weekly], buckets: [], quotaRefresh: now, tokenRefresh: now, lastSuccess: now)
precondition(snapshot.tightest?.title == "Weekly")
precondition(weekly.remaining == 18 && hourly.title == "5-hour")
precondition(hourly.warning == "Low allowance")
precondition(Quota(usedPercent: 91, windowDurationMins: nil, resetsAt: nil).warning == "Critical allowance")
precondition(snapshot.tokens(days: 1, ending: now) == nil)
let dates = (0..<7).map { Calendar.current.date(byAdding: .day, value: -$0, to: now)! }
var history = snapshot
history.buckets = dates.map { TokenBucket(startDate: UsageSnapshot.dayKey($0), tokens: 5) }
precondition(history.tokens(days: 7, ending: now) == 35)
precondition(history.tokens(days: 1, ending: now) == 5)
precondition(history.isStale(since: now, at: now.addingTimeInterval(601)))
precondition(weekly.menuWarning == "Low")
for (used, expected) in [(74, nil), (75, "Low"), (90, "Low"), (91, "Critical")] as [(Int, String?)] {
    precondition(Quota(usedPercent: used, windowDurationMins: nil, resetsAt: nil).menuWarning == expected)
}
for used in [0, 3, 74] {
    precondition(Quota(usedPercent: used, windowDurationMins: nil, resetsAt: nil).menuWarning == nil)
}

let namedWeekly = Quota(usedPercent: 95, windowDurationMins: 10080, resetsAt: nil, meter: "Other")
precondition(snapshot.weeklyQuota == weekly)
precondition(UsageSnapshot(quotas: [namedWeekly, hourly, weekly]).weeklyQuota == weekly)
precondition(UsageSnapshot(quotas: [namedWeekly, hourly]).weeklyQuota == nil)
let lowerWeekly = Quota(usedPercent: 90, windowDurationMins: 10080, resetsAt: nil)
precondition(UsageSnapshot(quotas: [weekly, lowerWeekly]).weeklyQuota == lowerWeekly)
precondition(snapshot.tokens(days: 7, ending: now) == nil)
var incompleteWeek = snapshot
incompleteWeek.buckets = [TokenBucket(startDate: UsageSnapshot.dayKey(dates[1]), tokens: 42)]
precondition(incompleteWeek.tokens(days: 1, ending: now) == nil)
precondition(incompleteWeek.tokens(days: 7, ending: now) == nil)
let freshDaily = Quota(usedPercent: 10, windowDurationMins: 1440,
                       resetsAt: now.addingTimeInterval(60).timeIntervalSince1970)
let resetWeekly = Quota(usedPercent: 50, windowDurationMins: 10080,
                        resetsAt: now.addingTimeInterval(10).timeIntervalSince1970)
let freshness = UsageSnapshot(quotas: [freshDaily, resetWeekly], quotaRefresh: now)
let afterWeeklyReset = now.addingTimeInterval(20)
precondition(freshness.quotaIsStale(at: afterWeeklyReset))
precondition(!freshness.quotaIsStale(at: afterWeeklyReset, for: [freshDaily]))
precondition(freshness.quotaIsStale(at: afterWeeklyReset, for: [resetWeekly]))
precondition(freshness.quotaIsStale(at: now.addingTimeInterval(600), for: [freshDaily]))
precondition(snapshot.reportedTokens(days: 7, ending: now) == nil)
precondition(incompleteWeek.reportedTokens(days: 7, ending: now)?.total == 42)
precondition(incompleteWeek.reportedTokens(days: 7, ending: now)?.reportedDays == 1)
precondition(history.reportedTokens(days: 7, ending: now)?.reportedDays == 7)

var sparseWeek = snapshot
sparseWeek.buckets = [
    TokenBucket(startDate: UsageSnapshot.dayKey(dates[1]), tokens: 99),
    TokenBucket(startDate: UsageSnapshot.dayKey(dates[1]), tokens: 0),
    TokenBucket(startDate: UsageSnapshot.dayKey(dates[2]), tokens: 15),
    TokenBucket(startDate: UsageSnapshot.dayKey(dates[3]), tokens: -1),
    TokenBucket(startDate: UsageSnapshot.dayKey(Calendar.current.date(byAdding: .day, value: -7, to: now)!), tokens: 1000),
]
precondition(sparseWeek.reportedTokens(days: 7, ending: now)?.total == 15)
precondition(sparseWeek.reportedTokens(days: 7, ending: now)?.reportedDays == 2)

let oneDay = UsageSnapshot(buckets: [TokenBucket(startDate: UsageSnapshot.dayKey(now), tokens: 42)])
precondition(oneDay.menuTokens(days: 7, ending: now) == "42 · 1/7 days")
precondition(oneDay.menuTokens(days: 1, ending: now) == "42")
precondition(snapshot.menuTokens(days: 7, ending: now) == nil)

let oldCache = try JSONDecoder().decode(UsageSnapshot.self, from: Data(#"{"quotas":[],"buckets":[]}"#.utf8))
precondition(oldCache.planName(at: now) == nil)
var plan = history
plan.planType = "plus"
let roundTrip = try JSONDecoder().decode(UsageSnapshot.self, from: JSONEncoder().encode(plan))
precondition(roundTrip.planName(at: now) == "Plus")
precondition(plan.planName(at: now.addingTimeInterval(600)) == nil)
plan.planType = "enterprise_cbp_usage_based"
precondition(plan.planName(at: now) == "Enterprise")
plan.planType = "arbitrary text"
precondition(plan.planName(at: now) == nil)

let partial = UsageSnapshot.refresh(quotas: nil, buckets: oneDay.buckets, planType: "plus", at: now)
precondition(partial.quotas.isEmpty && partial.planType == nil && partial.tokenRefresh == now)
let onlyQuota = UsageSnapshot.refresh(quotas: [weekly], buckets: nil, planType: "pro", at: now)
precondition(onlyQuota.buckets.isEmpty && onlyQuota.tokenRefresh == nil)
let signedOut = UsageSnapshot.refresh(quotas: nil, buckets: nil, planType: nil, at: now)
precondition(signedOut.lastSuccess == nil && signedOut.quotas.isEmpty && signedOut.buckets.isEmpty)
let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: folder) }
let file = folder.appendingPathComponent("usage.json")
try onlyQuota.save(to: file)
let permissions = try FileManager.default.attributesOfItem(atPath: file.path)
precondition(permissions[.posixPermissions] as? Int == 0o600)
precondition(UsageSnapshot.load(from: file, at: now).planType == "pro")
precondition(UsageSnapshot.load(from: file, at: now.addingTimeInterval(600)).quotas.isEmpty)
try signedOut.save(to: file)
precondition(UsageSnapshot.load(from: file, at: now).quotas.isEmpty)
var mixed = onlyQuota
mixed.tokenRefresh = now.addingTimeInterval(-120)
mixed.buckets = oneDay.buckets
precondition(mixed.current(at: now).buckets.isEmpty, "Reject legacy mixed snapshots")
try onlyQuota.save(to: file)
var invalid = onlyQuota
invalid.quotas = [Quota(usedPercent: 20, windowDurationMins: 10080, resetsAt: .nan)]
do {
    try invalid.save(to: file)
    preconditionFailure("Invalid snapshot should fail encoding")
} catch EncodingError.invalidValue { }
precondition(!FileManager.default.fileExists(atPath: file.path), "Failed replacement must invalidate prior data")

let stamp = now.timeIntervalSince1970
let claude = ProviderReading(name: "Claude", plan: "Pro", quotas: [freshDaily, resetWeekly], observedAt: stamp)
var dashboard = UsageSnapshot(lastSuccess: now, providers: [claude])
precondition(dashboard.readings(at: afterWeeklyReset).first?.quotas == [freshDaily])
precondition(dashboard.readings(at: now.addingTimeInterval(600)).isEmpty)
let month = Quota(usedPercent: 44, windowDurationMins: nil, resetsAt: nil, meter: "Spend", period: "monthly")
precondition(month.title == "Spend · Monthly")
precondition(Quota(usedPercent: 44, windowDurationMins: 43200, resetsAt: nil).title == "30-day")

let codex = ProviderReading(name: "Codex", quotas: [hourly, resetWeekly], observedAt: stamp)
let cursor = ProviderReading(name: "Cursor")
var activity = ActivityHistory()
activity.observe([codex, claude, cursor], at: now)
precondition(activity.selected([codex, claude, cursor], pin: nil, at: now)?.name == "Codex")
var busy = claude
busy.quotas[0] = Quota(usedPercent: 15, windowDurationMins: 1440, resetsAt: freshDaily.resetsAt)
activity.observe([codex, busy, cursor], at: now)
precondition(activity.selected([codex, busy, cursor], pin: nil, at: now)?.name == "Claude")
precondition(activity.selected([codex, busy, cursor], pin: "Cursor", at: now)?.primary == nil)
precondition(activity.recent("Claude", at: now))
precondition(!activity.recent("Claude", at: now.addingTimeInterval(600)))

var multi = signedOut
multi.attach([cursor, claude], at: now)
precondition(multi.current(at: now).readings(at: now).count == 2)
precondition(multi.quotas.isEmpty && multi.planType == nil)
var withCodex = onlyQuota
withCodex.attach([cursor], at: now)
precondition(withCodex.readings(at: now).first?.plan == "Pro")
precondition(withCodex.readings(at: now).first?.primary == nil)
precondition(activity.selected([codex, busy], pin: nil, at: now.addingTimeInterval(301))?.name == "Claude")
activity.observe([codex, cursor], at: now)
precondition(activity.selected([codex, cursor], pin: "Claude", at: now)?.name == "Codex")
try multi.save(to: file)
precondition(UsageSnapshot.load(from: file, at: now).readings(at: now).last?.plan == "Pro")

let malformed = Data(#"{"planType":"plus","quotas":[{"usedPercent":"bad"}],"buckets":[{}],"providers":[{"name":"Claude","plan":"Max","quotas":[]}]}"#.utf8)
let decoded = try JSONDecoder().decode(LiveUsage.self, from: malformed)
precondition(decoded.providers?.first?.plan == "Max" && decoded.quotas == nil && decoded.buckets == nil)

for badQuota in [true, false] {
    let quotaJSON = badQuota ? #"{"usedPercent":"bad"}"# : #"{"usedPercent":44,"windowDurationMins":10080}"#
    let tokenJSON = badQuota ? #"{"startDate":"\#(UsageSnapshot.dayKey(now))","tokens":19}"# : #"{"tokens":"bad"}"#
    let payload = Data(#"{"planType":"plus","quotas":[\#(quotaJSON)],"buckets":[\#(tokenJSON)]}"#.utf8)
    let live = try JSONDecoder().decode(LiveUsage.self, from: payload)
    var fresh = UsageSnapshot.refresh(quotas: live.quotas, buckets: live.buckets, planType: live.planType, at: now)
    fresh.attach([], at: now)
    try fresh.save(to: file)
    let cached = UsageSnapshot.load(from: file, at: now)
    precondition(cached.menuTokens(days: 1, ending: now) == (badQuota ? "19" : nil))
    precondition(cached.focus(at: now)?.primary?.remaining == (badQuota ? nil : 56))
    precondition(cached.planName(at: now) == (badQuota ? nil : "Plus"))
}
print("Usage model checks passed")
