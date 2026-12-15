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
precondition(cursor.displayName == "Grok Build")
precondition(ProviderReading(name: "Cursor", cliPlan: "Pro").displayName == "Grok Build (Pro)")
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

precondition(Quota(usedPercent: 70, windowDurationMins: nil, resetsAt: nil).ringLevel == .low)
precondition(Quota(usedPercent: 69, windowDurationMins: nil, resetsAt: nil).ringLevel == .normal)
let missing = UsageSnapshot(lastSuccess: now, providers: [cursor], pinnedName: "Claude")
precondition(missing.focus(at: now)?.name == "Claude")
precondition(missing.current(at: now.addingTimeInterval(610)).focus(at: now)?.name == "Claude")


let boundary = ISO8601DateFormatter().date(from: "2026-12-31T23:59:55Z")!
var monthlyCheck = UsageSnapshot(lastSuccess: boundary)
monthlyCheck.monthly = MonthlyUsage(month: "2026-12", codex: 2_364_088_181, cursor: 70_488_186)
precondition(monthlyCheck.monthlyLabel(for: "Codex", at: boundary) != nil)
precondition(monthlyCheck.monthlyLabel(for: "Claude", at: boundary) == nil)
precondition(monthlyCheck.monthlyLabel(for: "Codex", at: boundary.addingTimeInterval(5)) == nil)
precondition(monthlyCheck.monthlyLabel(for: "Cursor", at: boundary) == nil, "Require fresh Cursor source")
monthlyCheck.providers = [ProviderReading(name: "Cursor", observedAt: boundary.timeIntervalSince1970 - 599, cursorTokens: 70_488_186)]
precondition(monthlyCheck.monthlyLabel(for: "Cursor", at: boundary) != nil)
precondition(monthlyCheck.monthlyLabel(for: "Cursor", at: boundary.addingTimeInterval(2)) == nil)
var tracking = ActivityHistory()
let tick = boundary.addingTimeInterval(-3)
tracking.observe([codex, cursor], at: tick)
tracking.observe([codex, cursor], at: boundary, monthly: MonthlyUsage(month: "2026-12", codex: 250, codexLast: tick.timeIntervalSince1970))
precondition(tracking.latest["Codex"] == tick)
precondition(tracking.selected([cursor, codex], pin: nil, at: boundary)?.name == "Codex")
let cursorNow = ProviderReading(name: "Cursor", quotas: [hourly], cursorTokens: 200, tokenMonth: "2026-12")
var cursorNext = cursorNow
cursorNext.cursorTokens = 220
tracking.observe([cursorNow], at: tick)
tracking.observe([cursorNext], at: boundary)
precondition(tracking.latest["Cursor"] == boundary)
var newMonth = cursorNext
newMonth.tokenMonth = "2027-01"
newMonth.cursorTokens = 300
tracking.observe([newMonth], at: boundary.addingTimeInterval(6))
precondition(tracking.latest["Cursor"] == boundary)

precondition(claude.displayName == "Claude (Pro)")
precondition(ProviderReading(name: "Cursor", cursorTokens: 1).displayName == "Grok Build")
precondition(ProviderReading(name: "Claude", source: "Brave", cliPlan: "Pro").displayName == "Claude")
var dashboardPlan = UsageSnapshot(lastSuccess: now)
dashboardPlan.providers = [ProviderReading(name: "Cursor", plan: "Super", observedAt: stamp - 590, cursorTokens: 5)]
precondition(dashboardPlan.readings(at: now).first?.displayName == "Grok Build (Super)")
precondition(dashboardPlan.readings(at: now.addingTimeInterval(11)).first?.displayName == "Grok Build")
dashboardPlan.providers = [ProviderReading(name: "Claude", plan: "Pro", observedAt: stamp - 590, source: "Brave", cliPlan: "Max")]
precondition(dashboardPlan.readings(at: now).first?.displayName == "Claude (Pro)")
precondition(dashboardPlan.readings(at: now.addingTimeInterval(11)).first?.displayName == "Claude")

var remoteActivity = ActivityHistory()
let oldLogs = MonthlyUsage(month: "2026-12", codex: 250, codexLast: tick.addingTimeInterval(-86400).timeIntervalSince1970)
let baseline = ProviderReading(name: "Codex", quotas: [Quota(usedPercent: 20, windowDurationMins: 300, resetsAt: nil)])
var increased = baseline
increased.quotas = [Quota(usedPercent: 30, windowDurationMins: 300, resetsAt: nil)]
remoteActivity.observe([baseline], at: tick, monthly: oldLogs)
precondition(!remoteActivity.recent("Codex", at: tick))
remoteActivity.observe([increased], at: boundary, monthly: oldLogs)
precondition(remoteActivity.latest["Codex"] == boundary, "Old local logs must not mask a fresh quota increase")

var recoveredLogs = ActivityHistory()
recoveredLogs.observe([baseline], at: tick)
recoveredLogs.observe([increased], at: boundary, monthly: oldLogs)
precondition(recoveredLogs.latest["Codex"] == boundary, "Recovered older logs must not mask a fresh increase")
precondition(ProviderReading(name: "Cursor", cursorTokens: 15, cliPlan: "Pro").displayName == "Grok Build")
precondition(ProviderReading(name: "Cursor", plan: "Super", cursorTokens: 15, cliPlan: "Pro").displayName == "Grok Build (Super)")

var sharedOnly = ActivityHistory()
for used in [6, 7] {
    let shared = Quota(usedPercent: used, windowDurationMins: 10080, resetsAt: nil, meter: "Grok shared")
    sharedOnly.observe([ProviderReading(name: "Cursor", quotas: [shared], source: "WebKit")],
                       at: boundary.addingTimeInterval(Double(used)))
}
precondition(sharedOnly.latest["Cursor"] == nil, "Shared Grok movement is not desktop activity")
precondition(widgetAge(now.addingTimeInterval(-59), at: now) == "just now")
precondition(widgetAge(now.addingTimeInterval(-119), at: now) == "1m ago")
precondition(widgetAge(now.addingTimeInterval(-3739), at: now) == "1h 2m ago")
precondition(widgetReset(now) == "Resets on " + now.formatted(.dateTime.month(.abbreviated).day().hour().minute()))

var choice = UsageSnapshot(lastSuccess: now, providers: [baseline], selectedName: "Codex",
                           pinnedName: "Codex", lastActivity: ["Codex": now],
                           monthly: MonthlyUsage(month: UsageSnapshot.monthKey(now), codex: 100))
var payload = try JSONSerialization.jsonObject(with: JSONEncoder().encode(choice)) as! [String: Any]
payload["enabledProviders"] = ["Cursor", "Claude", "Cursor", "unknown"]
choice = try JSONDecoder().decode(UsageSnapshot.self, from: JSONSerialization.data(withJSONObject: payload))
precondition(choice.readings(at: now).map(\.name) == ["Claude", "Cursor"], "Show only selected providers, including missing rows")
precondition(choice.focus(at: now)?.name == "Claude")
precondition(choice.recentUse("Codex", at: now) == nil)
precondition(choice.monthlyLabel(for: "Codex", at: now) == nil)
choice.providers = [baseline, ProviderReading(name: "Claude", quotas: [hourly])]
let filtered = choice.current(at: now)
precondition(filtered.providers?.map(\.name) == ["Claude"])
precondition(filtered.pinnedName == nil && filtered.selectedName == nil && filtered.lastActivity?["Codex"] == nil)
let later = now.addingTimeInterval(600)
let expiredChoice = choice.current(at: later)
precondition(expiredChoice.readings(at: later).map(\.name) == ["Claude", "Cursor"])
precondition(expiredChoice.readings(at: later).allSatisfy { $0.primary == nil })
precondition(choice.readings(at: later).map(\.name) == ["Claude", "Cursor"])
choice.enabledProviders = []
precondition(choice.readings(at: now).isEmpty && choice.focus(at: now) == nil)
choice.enabledProviders = ["Claude"]
choice.quotas = [hourly]
precondition(choice.current(at: now).focus(at: now)?.primary == hourly,
             "Invalid disabled Codex data cannot invalidate a selected Claude reading")

let midnight = Calendar.current.startOfDay(for: now)
var daily = UsageSnapshot(lastSuccess: midnight.addingTimeInterval(-1))
daily.monthly = MonthlyUsage(month: UsageSnapshot.monthKey(midnight), codex: 3_456_789_012)
let justBefore = midnight.addingTimeInterval(-1)
precondition(daily.widgetTokens(for: "Codex", at: justBefore) == nil)
daily.monthly?.codexWindows = TokenWindows(dayStart: Calendar.current.startOfDay(for: justBefore).timeIntervalSince1970,
                                          today: 1_234_567_890, week: 2_345_678_901)
precondition(daily.widgetTokens(for: "Codex", at: justBefore) == "1.23B")
precondition(daily.widgetTokens(for: "Codex", at: midnight) == nil)
precondition(daily.tokenRows(for: "Codex", at: midnight).map(\.value) == ["—", "2.35B", "3.46B"])
precondition(daily.widgetTokens(for: "Claude", at: midnight) == nil)
precondition(daily.widgetTokens(for: "Codex", at: midnight.addingTimeInterval(601)) == nil)
precondition(monthlyCheck.tokenRows(for: "Cursor", at: boundary).map(\.value) == ["70.49M"])
daily.enabledProviders = ["Claude"]
precondition(daily.current(at: justBefore).monthly?.codexWindows == nil)
precondition(daily.widgetTokens(for: "Codex", at: justBefore) == nil)

for (tokens, expected): (Int64, String) in [
    (0, "0"), (999, "999"), (1_000, "1.00K"), (125_400, "125.40K"),
    (999_994, "999.99K"), (999_995, "1.00M"), (1_000_000, "1.00M"),
    (22_561_881, "22.56M"), (999_995_000, "1.00B"), (2_315_760_430, "2.32B")
] {
    let windows = TokenWindows(dayStart: midnight.timeIntervalSince1970, today: tokens, week: tokens)
    let totals = MonthlyUsage(month: UsageSnapshot.monthKey(midnight), claude: tokens, claudeWindows: windows)
    let snapshot = UsageSnapshot(lastSuccess: midnight, monthly: totals)
    precondition(snapshot.widgetTokens(for: "Claude", at: midnight) == expected)
    precondition(snapshot.tokenRows(for: "Claude", at: midnight).map(\.value) == Array(repeating: expected, count: 3))
}
print("Usage model checks passed")
