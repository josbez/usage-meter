import Foundation

// Trends (taak 40): what the usage history says about past weeks and days.
// Only what was measured: a week or day without a measurement is a gap, never 0;
// nothing is estimated or extrapolated. Read from usage-history/ (History.swift).

/// One history line, as far as trends need it.
public struct HistoryPoint: Equatable {
    public let ts: Date
    public let account: String?
    public let week: Double?
    public let weekResets: Date?
    public let session: Double?
    public let sessionResets: Date?
    /// Extra usage spent this month, minor units (Claude only, only while switched on).
    public let extraUsed: Int?
    public let extraCurrency: String?
    public let mix: [MixShare]?
    public let mixStart: Date?

    public init(ts: Date, account: String? = nil, week: Double? = nil, weekResets: Date? = nil,
                session: Double? = nil, sessionResets: Date? = nil, extraUsed: Int? = nil,
                extraCurrency: String? = nil, mix: [MixShare]? = nil, mixStart: Date? = nil) {
        self.ts = ts; self.account = account; self.week = week; self.weekResets = weekResets
        self.session = session; self.sessionResets = sessionResets; self.extraUsed = extraUsed
        self.extraCurrency = extraCurrency; self.mix = mix; self.mixStart = mixStart
    }
}

/// One product's share of the week's use (Claude's breakdown rows).
public struct MixShare: Equatable {
    public let key: String
    public let name: String
    public let percent: Int
}

/// A history line as a point; nil without a usable timestamp.
public func historyPoint(_ o: JSONObject) -> HistoryPoint? {
    guard let ts = (o["ts"] as? String).flatMap(parseDate) else { return nil }
    let week = o["seven_day"] as? JSONObject, five = o["five_hour"] as? JSONObject
    let extra = o["extra_usage"] as? JSONObject
    let bd = o["breakdown"] as? JSONObject
    let mix: [MixShare]? = (bd?["rows"] as? [Any])?.compactMap { row in
        guard let r = row as? JSONObject, let key = r["key"] as? String, !key.isEmpty,
              let name = r["display_name"] as? String, !name.isEmpty,
              let pct = jsonNumber(r["percent"]) else { return nil }
        return MixShare(key: key, name: name, percent: pyInt(pct.rounded()))
    }
    return HistoryPoint(ts: ts, account: o["account"] as? String,
                        week: jsonNumber(week?["utilization"]),
                        weekResets: (week?["resets_at"] as? String).flatMap(parseDate),
                        session: jsonNumber(five?["utilization"]),
                        sessionResets: (five?["resets_at"] as? String).flatMap(parseDate),
                        extraUsed: jsonInt(extra?["used_credits"]),
                        extraCurrency: extra?["currency"] as? String,
                        mix: mix, mixStart: (bd?["window_started_at"] as? String).flatMap(parseDate))
}

/// The history of one source from its monthly files, oldest first. Only files from
/// `since`'s month on; unreadable lines are skipped. Points of other accounts are
/// dropped when `account` is given (Claude's history holds every account it saw).
public func readHistory(base: URL, since: Date, account: String? = nil) -> [HistoryPoint] {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 0)!
    let c = cal.dateComponents([.year, .month], from: since)
    let first = String(format: "%04d-%02d.jsonl", c.year!, c.month!)
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? [])
        .filter { $0.hasSuffix(".jsonl") && $0.count == first.count && $0 >= first }.sorted()
    var out: [HistoryPoint] = []
    for name in names {
        guard let text = try? String(contentsOf: base.appendingPathComponent(name), encoding: .utf8) else { continue }
        for line in text.split(separator: "\n") {
            guard let data = line.data(using: .utf8),
                  let o = (try? JSONSerialization.jsonObject(with: data)) as? JSONObject,
                  let p = historyPoint(o), p.ts >= since else { continue }
            if let account, !account.isEmpty, p.account != account { continue }
            out.append(p)
        }
    }
    return out.sorted { $0.ts < $1.ts }
}

let weekSeconds: TimeInterval = 7 * 86400
/// resets_at shifts by up to an hour between fetches: one window within this margin.
let resetTolerance: TimeInterval = 3 * 3600

/// One week window: the reset that closes it, and its measured points.
struct WeekWindow {
    var end: Date
    var points: [HistoryPoint]
}

/// Points grouped by the weekly reset they count towards, oldest first.
func weekWindows(_ points: [HistoryPoint], now: Date) -> [WeekWindow] {
    var windows: [WeekWindow] = []
    for p in points where p.week != nil {
        guard let r = p.weekResets else { continue }
        if let i = windows.lastIndex(where: { abs($0.end.timeIntervalSince(r)) <= resetTolerance }) {
            windows[i].points.append(p)
            windows[i].end = r            // the latest value wins: it is what the source says now
        } else {
            windows.append(WeekWindow(end: r, points: [p]))
        }
    }
    var kept = windows.filter { $0.points.contains { ($0.week ?? 0) > 0 } }
    guard !kept.isEmpty else { return [] }
    // Only 0% seen. True for the running week (what the source says now) and for a week whose
    // reset stood still while it was measured. Not for a window that never started: Codex
    // moves the reset ahead until the first use; that would give phantom weeks. Never a week
    // that overlaps another one.
    let latest = points.last { $0.week != nil && $0.weekResets != nil }
    for w in windows where !w.points.contains(where: { ($0.week ?? 0) > 0 }) {
        let running = w.end > now && latest.map { w.points.contains($0) } ?? false
        guard running || resetStoodStill(w),
              !kept.contains(where: { abs($0.end.timeIntervalSince(w.end)) < weekSeconds - resetTolerance }) else { continue }
        kept.append(w)
    }
    return kept.sorted { $0.end < $1.end }
}

/// Measured for longer than the margin, while the reset moved less than that.
func resetStoodStill(_ w: WeekWindow) -> Bool {
    let ts = w.points.map(\.ts), resets = w.points.compactMap(\.weekResets)
    guard let t0 = ts.min(), let t1 = ts.max(), let r0 = resets.min(), let r1 = resets.max() else { return false }
    return t1.timeIntervalSince(t0) > resetTolerance && r1.timeIntervalSince(r0) <= resetTolerance
}

/// A drop to near 0 within a window is a reset (e.g. a reset credit used), not a dip.
func isMidWeekReset(from high: Double, to v: Double) -> Bool { v <= 5 && high - v >= 20 }

/// Extra usage spent between two consecutive points: the counter is monthly, so a
/// drop means a new month started (count from 0). Only across short gaps (≤ 24 h):
/// over a longer gap we don't know which day or week the money went to.
func extraSpent(_ a: HistoryPoint, _ b: HistoryPoint) -> Int? {
    guard let x = a.extraUsed, let y = b.extraUsed, b.ts.timeIntervalSince(a.ts) <= 86400 else { return nil }
    return y >= x ? y - x : y
}

public struct WeekTrend: Equatable {
    /// The reset that closes the week.
    public let end: Date
    /// Highest measured weekly % that week (the % only drops at a reset); nil = gap.
    public let pct: Int?
    /// The weekly limit was full at some point this week.
    public let full: Bool
    /// Extra usage spent this week (minor units); nil when none was measured.
    public let extra: Int?
    public let currency: String?
    /// The running week: the reset is still ahead.
    public let current: Bool
}

/// Every week from the first measured one to now; weeks without a measurement as gaps.
public func weeklyTrends(_ points: [HistoryPoint], now: Date) -> [WeekTrend] {
    var out: [WeekTrend] = []
    for w in weekWindows(points, now: now) {
        if let prev = out.last {
            // Missing weeks between two measured ones (the reset can move a little)
            let missing = Int((w.end.timeIntervalSince(prev.end) / weekSeconds).rounded()) - 1
            if missing > 0 {
                for k in 1...missing {
                    out.append(WeekTrend(end: prev.end.addingTimeInterval(Double(k) * weekSeconds), pct: nil,
                                         full: false, extra: nil, currency: nil, current: false))
                }
            }
        }
        let pts = w.points.sorted { $0.ts < $1.ts }
        var spent = 0, measured = false
        for (a, b) in zip(pts, pts.dropFirst()) {
            if let s = extraSpent(a, b) { measured = true; spent += s }
        }
        out.append(WeekTrend(end: w.end, pct: clampPct(pts.compactMap(\.week).max()!),
                             full: pts.contains { ($0.week ?? 0) >= 100 },
                             extra: measured && spent > 0 ? spent : nil,
                             currency: pts.last { $0.extraCurrency != nil }?.extraCurrency,
                             current: w.end > now))
    }
    return out
}

func clampPct(_ x: Double) -> Int { min(max(pyInt(x.rounded()), 0), 100) }

public struct DayTrend: Equatable {
    /// Local midnight of the day.
    public let day: Date
    /// Share of the weekly limit used that day; nil = no measurement that day.
    public let gained: Int?
    /// 5-hour sessions that filled up that day.
    public let sessionsFull: Int
    public let extra: Int?
    public let currency: String?
    /// Today (still running).
    public let current: Bool
    /// The reset that closes this day's week.
    public let weekEnd: Date
}

/// The last `days` days (up to today) from the first measured day on.
/// A day's gain counts only the rise of the weekly % above its highest value so far
/// in that week: the % sometimes dips and comes back, which must not count twice.
/// A week's first measurement only counts from 0 when it lies within a day of the
/// reset; later than that we don't know on which days that use happened.
public func dailyTrends(_ points: [HistoryPoint], now: Date, timeZone: TimeZone, days: Int = 35) -> [DayTrend] {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = timeZone
    guard let firstPoint = points.first else { return [] }
    let today = cal.startOfDay(for: now)
    guard let earliest = cal.date(byAdding: .day, value: -(days - 1), to: today) else { return [] }
    let start = max(cal.startOfDay(for: firstPoint.ts), earliest)

    var gained: [Date: Int] = [:], measuredDays: Set<Date> = []
    var full: [Date: Int] = [:], extra: [Date: Int] = [:], currency: String?
    let windows = weekWindows(points, now: now)
    for w in windows {
        let pts = w.points.sorted { $0.ts < $1.ts }
        var high = 0.0
        if let first = pts.first, first.ts.timeIntervalSince(w.end.addingTimeInterval(-weekSeconds)) > 86400 {
            high = first.week ?? 0     // start of this week not seen: its first value is unknown history
        }
        for p in pts {
            let d = cal.startOfDay(for: p.ts)
            measuredDays.insert(d)
            let v = p.week ?? high
            if isMidWeekReset(from: high, to: v) { high = 0 }
            if v > high { gained[d, default: 0] += pyInt((v - high).rounded()); high = v }
        }
    }
    for p in points { measuredDays.insert(cal.startOfDay(for: p.ts)) }
    // A session counts on the day it first reached 100%
    var seenFull: [Date] = []
    for p in points where (p.session ?? 0) >= 100 {
        guard let r = p.sessionResets, !seenFull.contains(where: { abs($0.timeIntervalSince(r)) <= 1800 }) else { continue }
        seenFull.append(r)
        full[cal.startOfDay(for: p.ts), default: 0] += 1
    }
    for (a, b) in zip(points, points.dropFirst()) {
        if let s = extraSpent(a, b), s > 0 { extra[cal.startOfDay(for: b.ts), default: 0] += s }
        if b.extraCurrency != nil { currency = b.extraCurrency }
    }

    let weekEnds = weeklyTrends(points, now: now).map(\.end)
    var out: [DayTrend] = []
    var d = start
    while d <= today {
        let noon = d.addingTimeInterval(12 * 3600)
        out.append(DayTrend(day: d, gained: measuredDays.contains(d) ? (gained[d] ?? 0) : nil,
                            sessionsFull: full[d] ?? 0, extra: extra[d], currency: currency,
                            current: d == today, weekEnd: weekEnd(for: noon, ends: weekEnds)))
        guard let next = cal.date(byAdding: .day, value: 1, to: d) else { break }
        d = next
    }
    return out
}

/// The reset that closes the week containing `date`, stepping by 7 days from the
/// nearest known reset when the date lies outside the measured weeks.
func weekEnd(for date: Date, ends: [Date]) -> Date {
    guard let near = ends.min(by: { abs($0.timeIntervalSince(date)) < abs($1.timeIntervalSince(date)) }) else {
        return date
    }
    let steps = (date.timeIntervalSince(near) / weekSeconds).rounded(.up)
    var e = near.addingTimeInterval(steps * weekSeconds)
    if e.addingTimeInterval(-weekSeconds) >= date { e = e.addingTimeInterval(-weekSeconds) }
    return e
}

public struct MixTrend: Equatable {
    public let name: String
    public let percent: Int
    /// The same product's share at the end of last week; nil when it had none.
    public let lastWeek: Int?
}

/// This week's mix (latest breakdown) next to last week's final one. Empty without
/// a breakdown for both weeks: there is nothing to compare.
public func mixVsLastWeek(_ points: [HistoryPoint]) -> [MixTrend] {
    let withMix = points.filter { $0.mix != nil && $0.mixStart != nil }
    guard let latest = withMix.last, let start = latest.mixStart,
          let previous = withMix.last(where: { $0.mixStart!.timeIntervalSince(start) < -resetTolerance }) else { return [] }
    let last = Dictionary(previous.mix!.map { ($0.key, $0.percent) }, uniquingKeysWith: { a, _ in a })
    return latest.mix!.filter { $0.percent > 0 }.sorted { $0.percent > $1.percent }
        .map { MixTrend(name: $0.name, percent: $0.percent, lastWeek: last[$0.key]) }
}

// MARK: - Popover payload

extension UsageFormatter {
    /// Whole currency units: "€36"; a spend below one unit is "<€1".
    func compactMoney(_ minor: Int, _ currency: String, _ lang: String) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.locale = Locale(identifier: lang == "nl" ? "nl_NL" : "en_US")
        f.currencyCode = currency
        f.maximumFractionDigits = 0
        f.minimumFractionDigits = 0
        let units = Double(minor) / 100
        if units < 1 { return "<" + (f.string(from: 1) ?? "1") }
        return f.string(from: NSNumber(value: units.rounded())) ?? "\(Int(units.rounded()))"
    }

    func dayMonth(_ d: Date, _ lang: String) -> String {
        let p = LocalParts(d, timeZone: timeZone)
        let mon = strings.monthNames(lang)[p.month - 1]
        return lang == "nl" ? "\(p.day) \(mon)" : "\(mon) \(p.day)"
    }

    /// The source screen's "Your usage": weeks, days and this week's mix, ready to draw.
    public func trends(_ points: [HistoryPoint], view: String, lang: String) -> JSONObject {
        let weeks = weeklyTrends(points, now: now)
        var prevMonth = -1
        let weekRows: [JSONObject] = weeks.map { w in
            let p = LocalParts(w.end, timeZone: timeZone)
            let month = p.month != prevMonth ? strings.monthNames(lang)[p.month - 1] : ""
            prevMonth = p.month
            let extra = w.extra.flatMap { e in w.currency.map { compactMoney(e, $0, lang) } }
            var tip: String
            if let pct = w.pct {
                tip = w.current ? strings.t("trends_tip_now", lang, ["pct": pct])
                                : strings.t("trends_tip_week", lang, ["date": dayMonth(w.end, lang), "pct": pct])
                if w.full { tip += strings.t("trends_tip_full", lang) }
                if let extra { tip += strings.t("trends_tip_extra", lang, ["money": extra]) }
            } else {
                tip = strings.t("trends_tip_gap", lang, ["date": dayMonth(w.end, lang)])
            }
            return ["pct": w.pct.map { $0 as Any } ?? NSNull(), "full": w.full, "current": w.current,
                    "extra": extra ?? NSNull(), "day": "\(p.day)", "month": month, "tip": tip]
        }

        let days = dailyTrends(points, now: now, timeZone: timeZone)
        let dayRows: [JSONObject] = days.map { d in
            let p = LocalParts(d.day, timeZone: timeZone)
            let extra = d.extra.flatMap { e in d.currency.map { compactMoney(e, $0, lang) } }
            var tip: String
            if let g = d.gained {
                tip = strings.t(d.current ? "trends_tip_today" : "trends_tip_day", lang,
                                ["date": dayMonth(d.day, lang), "pct": g])
                if d.sessionsFull > 0 { tip += strings.t("trends_tip_sessions", lang, ["n": d.sessionsFull]) }
                if let extra { tip += strings.t("trends_tip_extra", lang, ["money": extra]) }
            } else {
                tip = strings.t("trends_tip_day_gap", lang, ["date": dayMonth(d.day, lang)])
            }
            return ["pct": d.gained.map { $0 as Any } ?? NSNull(), "hits": d.sessionsFull,
                    "extra": extra ?? NSNull(), "current": d.current, "day": "\(p.day)", "tip": tip]
        }
        // Brackets: runs of days in the same week, labelled with that week's result
        var groups: [JSONObject] = []
        var i = 0
        while i < days.count {
            var j = i
            while j + 1 < days.count && abs(days[j + 1].weekEnd.timeIntervalSince(days[i].weekEnd)) <= resetTolerance { j += 1 }
            let end = days[i].weekEnd
            let week = weeks.first { abs($0.end.timeIntervalSince(end)) <= resetTolerance }
            let label: String
            if let w = week, let pct = w.pct {
                label = w.current ? strings.t("trends_week_now", lang, ["pct": pct])
                                  : strings.t("trends_week_done", lang, ["date": dayMonth(end, lang), "pct": pct])
            } else {
                label = strings.t("trends_week_gap", lang, ["date": dayMonth(end, lang)])
            }
            groups.append(["from": i, "to": j, "label": label])
            i = j + 1
        }

        let mix: [JSONObject] = mixVsLastWeek(points).map {
            ["name": $0.name, "pct": $0.percent, "last": $0.lastWeek.map { $0 as Any } ?? NSNull()]
        }
        let currency = (weeks.last { $0.currency != nil }?.currency) ?? (days.last { $0.currency != nil }?.currency)
        return ["view": view == "daily" ? "daily" : "weekly", "weeks": weekRows, "days": dayRows,
                "day_weeks": groups, "mix": mix,
                "currency_symbol": currency.map { currencySymbol($0, lang) } ?? NSNull()]
    }

    func currencySymbol(_ code: String, _ lang: String) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.locale = Locale(identifier: lang == "nl" ? "nl_NL" : "en_US")
        f.currencyCode = code
        return f.currencySymbol ?? code
    }
}

/// Setting: which view "Your usage" opens in (weekly or daily), remembered.
public let trendsViewKey = "trends_view"
public func trendsView(_ settings: JSONObject) -> String {
    settings[trendsViewKey] as? String == "daily" ? "daily" : "weekly"
}
