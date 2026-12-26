import Foundation

// Widget (taak 83): the app writes a compact snapshot to the App Group after every
// fetch; the widget extension (sandboxed, never fetches) only reads it. Everything
// that changes with the clock (countdowns, a passed reset, stale) is derived from
// the snapshot at each timeline date, here, so app and widget agree and tests can
// pin the clock. No tokens, no account, no e-mail, no org: the snapshot holds
// numbers, reset times and source names only (WidgetSnapshotTests proves it).

/// File names in the App Group container.
public let widgetSnapshotFile = "widget-snapshot.json"
/// What the user did in the widget (WidgetState).
public let widgetStateFile = "widget-state.json"

/// Info.plist keys shared by app and extension (set by build-swift.sh).
public let appGroupInfoKey = "UMAppGroup"
public let urlSchemeInfoKey = "UMURLScheme"
public let appBundleInfoKey = "UMAppBundleID"

/// Darwin notification the widget's refresh button posts; the running app fetches.
public func widgetRefreshNotification(appBundleID: String) -> String { appBundleID + ".widget-refresh" }

public struct WidgetWindow: Codable, Equatable {
    public var utilization: Double
    public var resetsAt: Date?
    public init(utilization: Double, resetsAt: Date?) { self.utilization = utilization; self.resetsAt = resetsAt }
}

/// The session's limit is raised for now ("2x", RaisedLimits.swift).
public struct WidgetBoost: Codable, Equatable {
    /// "2", "1.5"
    public var rate: String
    /// Only part of the session is raised: "Up to 2x".
    public var upTo: Bool
    /// Where the usual limit lies in the raised one (%).
    public var usualPct: Double?
    /// The session's reset or the end of the raise, whichever is first.
    public var until: Date
}

/// Plan limit full and extra usage (Claude) or paid credits (Codex) being spent.
public struct WidgetExtra: Codable, Equatable {
    /// "extra" or "credits"
    public var kind: String
    /// Share of the extra usage cap spent (orange over the week bar); nil without a cap.
    public var pct: Double?
    public init(kind: String, pct: Double?) { self.kind = kind; self.pct = pct }
}

public struct WidgetTrendColumn: Codable, Equatable {
    /// Week: % of the weekly limit; day: % of the weekly limit gained that day. nil = no data (gap).
    public var pct: Int?
    public var full: Bool
    public var current: Bool
    public var extra: Bool
    /// "Oct 23" (week end) or "12" (day of the month)
    public var label: String
    public init(pct: Int?, full: Bool, current: Bool, extra: Bool, label: String) {
        self.pct = pct; self.full = full; self.current = current; self.extra = extra; self.label = label
    }
}

public struct WidgetTrend: Codable, Equatable {
    public var weeks: [WidgetTrendColumn]
    public var days: [WidgetTrendColumn]
    public init(weeks: [WidgetTrendColumn], days: [WidgetTrendColumn]) { self.weeks = weeks; self.days = days }
}

public struct WidgetSource: Codable, Equatable {
    public var id: String
    public var name: String
    /// "session", or "month" for a billing cycle (Cursor): what the ring counts.
    public var mainKind: String
    public var main: WidgetWindow?
    public var week: WidgetWindow?
    /// Start of the weekly window (Claude reports it; others: reset − 7 days).
    public var weekStart: Date?
    /// Start of the running session (Claude only: its length is known).
    public var sessionStart: Date?
    public var boost: WidgetBoost?
    public var fetchedAt: Date?
    public var extra: WidgetExtra?
    /// The app's own history (taak 40); nil when nothing was measured yet.
    public var trend: WidgetTrend?
}

public struct WidgetSnapshot: Codable, Equatable {
    public static let currentVersion = 1
    public var version: Int
    public var lang: String
    public var writtenAt: Date
    /// The app is fetching right now (the refresh icon turns).
    public var fetching: Bool
    /// False once the app quit normally (the refresh button then starts it).
    public var appRunning: Bool
    /// "ok", "not_logged_in" (Claude logged out and nothing else), "none" (no tool found yet)
    public var status: String
    public var staleAfterMinutes: Int
    public var seasonalFaces: Bool
    /// Visible sources with numbers, in popover order.
    public var sources: [WidgetSource]

    public init(version: Int = WidgetSnapshot.currentVersion, lang: String, writtenAt: Date, fetching: Bool,
                appRunning: Bool, status: String, staleAfterMinutes: Int, seasonalFaces: Bool, sources: [WidgetSource]) {
        self.version = version; self.lang = lang; self.writtenAt = writtenAt; self.fetching = fetching
        self.appRunning = appRunning; self.status = status; self.staleAfterMinutes = staleAfterMinutes
        self.seasonalFaces = seasonalFaces; self.sources = sources
    }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        e.keyEncodingStrategy = .convertToSnakeCase
        return try e.encode(self)
    }

    public static func decode(_ data: Data) -> WidgetSnapshot? {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        d.keyDecodingStrategy = .convertFromSnakeCase
        guard let s = try? d.decode(WidgetSnapshot.self, from: data), s.version == currentVersion else { return nil }
        return s
    }
}

// MARK: - Building the snapshot (app side)

extension UsageFormatter {
    /// The snapshot for the widget: the same sources, order and numbers as the popover
    /// (dashboardData), plus each source's trend from its history.
    /// `history`: points per source id, read by the app (only sources with a file).
    public func widgetSnapshot(limits: JSONObject, settings: JSONObject, state: AppState, lang: String,
                               others: [SourceSnapshot], history: [String: [HistoryPoint]],
                               appRunning: Bool = true) -> WidgetSnapshot {
        let hidden = hiddenSources(settings)
        let available = availableSources(claude: claudeSnapshot(limits: limits, now: now), others: others,
                                         now: now, hidden: hidden)
        let visible = visibleSources(available, hidden: hidden).filter { hasLimits($0) && !isPayPerUse($0) }
        let sources = visible.map { s -> WidgetSource in
            let main = mainWindow(s), weekly = s.window(.weekly)
            var weekStart: Date? = nil
            if usesClaudeFormat(s), let win = weekWindow(s.extras) { weekStart = win.start }
            else if let r = weekly?.resetsAt { weekStart = r - week }
            var extra: WidgetExtra? = nil
            if let active = weekBreakdown(s, lang: lang)?["active"] as? JSONObject, let kind = active["kind"] as? String {
                extra = WidgetExtra(kind: kind, pct: jsonNumber(active["pct"]))
            }
            var sessionStart: Date? = nil, boost: WidgetBoost? = nil
            if usesClaudeFormat(s) {
                if let r = main?.resetsAt, sessionProgress(main, now: now) != nil { sessionStart = r - sessionLength }
                boost = widgetBoost(s, limits: s.extras)
            }
            return WidgetSource(
                id: s.source.id, name: sourceName(s, lang),
                mainKind: main?.kind == .monthly ? "month" : "session",
                main: main.map { WidgetWindow(utilization: $0.utilization, resetsAt: $0.resetsAt) },
                week: weekly.map { WidgetWindow(utilization: $0.utilization, resetsAt: $0.resetsAt) },
                weekStart: weekStart, sessionStart: sessionStart, boost: boost, fetchedAt: s.fetchedAt, extra: extra,
                trend: history[s.source.id].flatMap { widgetTrend($0, lang: lang) })
        }
        var status = "ok"
        if sources.isEmpty { status = state.loggedIn ? "none" : "not_logged_in" }
        return WidgetSnapshot(lang: lang, writtenAt: now, fetching: state.fetching, appRunning: appRunning,
                              status: status, staleAfterMinutes: staleAfterMinutes(refresh: refreshMinutes(settings)),
                              seasonalFaces: settings["seasonal_faces"] as? Bool ?? true, sources: sources)
    }

    /// The widget's trend: the last 9 weeks and 10 days (what fits 364 pt), nil without any measurement.
    func widgetTrend(_ points: [HistoryPoint], lang: String) -> WidgetTrend? {
        let weeks = weeklyTrends(points, now: now).suffix(widgetTrendWeeks).map { w in
            WidgetTrendColumn(pct: w.pct, full: w.full, current: w.current, extra: w.extra != nil, label: dayMonth(w.end, lang))
        }
        let days = dailyTrends(points, now: now, timeZone: timeZone).suffix(widgetTrendDays).map { d in
            WidgetTrendColumn(pct: d.gained, full: false, current: d.current, extra: d.extra != nil,
                              label: "\(LocalParts(d.day, timeZone: timeZone).day)")
        }
        guard weeks.contains(where: { $0.pct != nil }) || days.contains(where: { $0.pct != nil }) else { return nil }
        return WidgetTrend(weeks: Array(weeks), days: Array(days))
    }
}

public let widgetTrendWeeks = 9
public let widgetTrendDays = 10

// MARK: - What the widget shows at one moment (widget side)

public struct WidgetSourceView: Equatable {
    public let id: String
    public let name: String
    public let isMonth: Bool
    /// Ring percentage now (0 once the reset passed); nil without a window.
    public let pct: Int?
    public let face: String
    /// "in 2h 40m", "Thu 09:00" or a month's end date; nil once passed or unknown.
    public let resetText: String?
    /// The reset passed after the last fetch: "reset at 14:52" (no fetch, timeline entry).
    public let resetAt: String?
    /// "2x" or "Up to 2x" while the session's limit is raised.
    public let boost: String?
    /// Where the usual limit lies on the ring (%), while all of the session is raised.
    public let usualPct: Double?
    /// Elapsed share of the session, 0–100 (the "now" mark on the ring).
    public let sessionElapsed: Double?
    public let weekPct: Int?
    public let weekReset: String?
    /// Elapsed share of the week, 0–100 (the time fill and tick in the week bar).
    public let weekElapsed: Double?
    /// "Extra usage now active" / "Using credits now", while a plan limit is full.
    public let extraText: String?
    /// Orange over the week bar (extra usage with a cap).
    public let extraPct: Double?
    /// "Updated 14:20" only when the numbers are stale.
    public let updated: String?
    public let fetchedAt: Date?
    public let pressure: Double
    public let hasTrend: Bool
}

extension UsageFormatter {
    /// Every source as the widget draws it at `now` (the timeline entry's date).
    public func widgetViews(_ snap: WidgetSnapshot) -> [WidgetSourceView] {
        let lang = snap.lang
        let theme = snap.seasonalFaces ? activeFaceTheme(now, timeZone: timeZone, region: region) : nil
        return snap.sources.map { s in
            let isMonth = s.mainKind == "month"
            let pct = s.main.map { pyInt(currentWidgetUtilization($0)) }
            var resetText: String? = nil, resetAt: String? = nil
            if let r = s.main?.resetsAt {
                if r > now {
                    resetText = isMonth ? shortDate(isoString(r), lang) : resetTime(isoString(r), lang)
                } else if let f = s.fetchedAt, r > f {
                    resetAt = LocalParts(r, timeZone: timeZone).hhmm
                }
            }
            let boost = s.boost.flatMap { $0.until > now ? $0 : nil }
            var sessionElapsed: Double? = nil
            if let start = s.sessionStart, let r = s.main?.resetsAt, r > now, start < r {
                sessionElapsed = pyRound1(max(now.timeIntervalSince(start), 0) / r.timeIntervalSince(start) * 100)
            }
            let weekPct = s.week.map { pyInt(currentWidgetUtilization($0)) }
            var weekReset: String? = nil, elapsed: Double? = nil
            if let w = s.week, let r = w.resetsAt, r > now {
                weekReset = resetTime(isoString(r), lang)
                let start = s.weekStart ?? (r - week)
                let total = r.timeIntervalSince(start)
                if total > 0 { elapsed = pyRound1(min(max(now.timeIntervalSince(start), 0), total) / total * 100) }
            }
            // A passed reset ends the full limit: no extra usage line any more
            let full = [s.main, s.week].compactMap { $0 }.contains { currentWidgetUtilization($0) >= 100 }
            let extraText = s.extra.flatMap { x -> String? in
                guard full else { return nil }
                return strings.t(x.kind == "extra" ? "extra_active" : "credits_active", lang)
            }
            var updated: String? = nil
            if let f = s.fetchedAt, now.timeIntervalSince(f) / 60 > Double(snap.staleAfterMinutes) {
                updated = strings.t("card_updated", lang, ["when": ageText(f, lang)])
            }
            let session = isMonth ? 0 : s.main.map(currentWidgetUtilization) ?? 0
            let long = [s.week, isMonth ? s.main : nil].compactMap { $0 }.map(currentWidgetUtilization).max() ?? 0
            let pressure = long >= Double(weeklyThresholds.min() ?? 90) ? max(session, long) : session
            return WidgetSourceView(
                id: s.id, name: s.name, isMonth: isMonth, pct: pct, face: faceIcon(pct ?? 0, theme: theme),
                resetText: resetText, resetAt: resetAt,
                boost: boost.map { strings.t($0.upTo ? "boost_up_to" : "boost", lang, ["rate": $0.rate]) },
                usualPct: boost?.usualPct, sessionElapsed: sessionElapsed, weekPct: weekPct, weekReset: weekReset, weekElapsed: elapsed,
                extraText: extraText, extraPct: extraText != nil && s.extra?.kind == "extra" ? s.extra?.pct : nil,
                updated: updated, fetchedAt: s.fetchedAt, pressure: pressure, hasTrend: s.trend != nil)
        }
    }

    func currentWidgetUtilization(_ w: WidgetWindow) -> Double {
        if let r = w.resetsAt, r <= now { return 0 }
        return w.utilization
    }

    /// "session · resets in 2h 40m", "session · reset at 14:52", "month · resets Jan 3".
    public func widgetCaption(_ v: WidgetSourceView, lang: String) -> String {
        let plain = strings.t(v.isMonth ? "card_month_plain" : "card_session_plain", lang)
        if let at = v.resetAt { return plain + " · " + strings.t("widget_reset_at", lang, ["when": at]) }
        if let r = v.resetText { return strings.t(v.isMonth ? "card_month" : "card_session", lang, ["when": r]) }
        return plain
    }

    /// The "Updated …" line for a group of sources: the oldest stale one, nil when all are fresh.
    /// With fresh ones beside it the line names the source: it does not hold for the others.
    public func widgetUpdated(_ views: [WidgetSourceView]) -> String? {
        let stale = views.filter { $0.updated != nil }
        guard let oldest = stale.min(by: { ($0.fetchedAt ?? .distantPast) < ($1.fetchedAt ?? .distantPast) }),
              let text = oldest.updated else { return nil }
        return stale.count < views.count ? "\(oldest.name) · \(text)" : text
    }
}

/// Small widget: the pinned source while it is there, else the one closest to a
/// limit (the menu bar's choice: fresh numbers before old ones; first on a tie).
public func widgetSmallSource(_ views: [WidgetSourceView], pinned: String?) -> WidgetSourceView? {
    if let p = pinned, let v = views.first(where: { $0.id == p }) { return v }
    var best: WidgetSourceView? = nil
    let fresh = views.filter { $0.updated == nil }
    for v in fresh.isEmpty ? views : fresh where best == nil || v.pressure > best!.pressure { best = v }
    return best
}

/// Medium widget: room for three rows. With more sources the three closest to a
/// limit, still in popover order, and how many were left out ("+N more").
public func widgetMediumRows(_ views: [WidgetSourceView], room: Int = 3) -> (rows: [WidgetSourceView], more: Int) {
    guard views.count > room else { return (views, 0) }
    let keep = Set(views.enumerated().sorted { a, b in
        a.element.pressure != b.element.pressure ? a.element.pressure > b.element.pressure : a.offset < b.offset
    }.prefix(room).map(\.offset))
    return (views.enumerated().filter { keep.contains($0.offset) }.map(\.element), views.count - room)
}

/// Large widget's trend: the pinned source when it has history, else the source
/// closest to a limit that has history.
public func widgetTrendSource(_ views: [WidgetSourceView], pinned: String?) -> WidgetSourceView? {
    let withTrend = views.filter(\.hasTrend)
    if let p = pinned, let v = withTrend.first(where: { $0.id == p }) { return v }
    return widgetSmallSource(withTrend, pinned: nil)
}

/// When the widget must look different without a new snapshot: each reset, the moment a
/// source goes stale, and the countdown (every 5 minutes while fresh, then every half
/// hour up to `widgetCountdownHorizon`). Few on purpose: macOS draws every entry of every
/// placed size before it shows the first (about 0.1 s each; 40 entries made a click take
/// 12 s). `quick`, right after a click, leaves the countdown out.
/// Sorted, starting at `from`; moments within a minute of each other share the later one.
public func widgetTimelineDates(_ snap: WidgetSnapshot, from: Date, quick: Bool = false) -> [Date] {
    let end = from + widgetCountdownHorizon
    var dates: [Date] = []
    if !quick { dates = [5, 10, 15, 45, 75, 105].map { from + Double($0) * 60 } }
    for s in snap.sources {
        dates += [s.main?.resetsAt, s.week?.resetsAt, s.boost?.until].compactMap { $0 }
        if let f = s.fetchedAt { dates.append(f + Double(snap.staleAfterMinutes) * 60 + 1) }
    }
    var out: [Date] = []
    for d in dates.filter({ $0 > from && $0 <= end }).sorted() {
        if let last = out.last, d.timeIntervalSince(last) < 60 { out[out.count - 1] = d } else { out.append(d) }
    }
    return [from] + out
}

/// How far one timeline reaches; after it the widget asks for a new one (also without the app).
public let widgetCountdownHorizon: TimeInterval = 2 * 3600

/// What the user last did in the widget, shared by every placed widget (App Group).
public struct WidgetState: Codable, Equatable {
    public var trendView = "weekly"
    /// Trend source picked with the button in the large widget, valid for the "Edit Widget"
    /// choice it was made under: changing that choice later wins again.
    public var trendSource: String?
    public var trendSourceFor: String?
    /// Whole turns of the refresh icon: one more per click.
    public var turns = 0
    /// The last click: its timeline must be quick.
    public var clickedAt: Date?

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trendView = try c.decodeIfPresent(String.self, forKey: .trendView) == "daily" ? "daily" : "weekly"
        trendSource = try c.decodeIfPresent(String.self, forKey: .trendSource)
        trendSourceFor = try c.decodeIfPresent(String.self, forKey: .trendSourceFor)
        turns = try c.decodeIfPresent(Int.self, forKey: .turns) ?? 0
        clickedAt = try c.decodeIfPresent(Date.self, forKey: .clickedAt)
    }

    public static func load(_ dir: URL) -> WidgetState {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(widgetStateFile)) else { return WidgetState() }
        return (try? d.decode(WidgetState.self, from: data)) ?? WidgetState()
    }

    /// Reads, changes and writes the state, and marks the click.
    public static func click(_ dir: URL, now: Date = Date(), _ change: (inout WidgetState) -> Void) throws {
        var s = load(dir)
        change(&s)
        s.clickedAt = now
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        try e.encode(s).write(to: dir.appendingPathComponent(widgetStateFile), options: .atomic)
    }

    public func justClicked(now: Date) -> Bool {
        clickedAt.map { abs(now.timeIntervalSince($0)) < 15 } ?? false
    }

    /// The large widget's trend source: the button's choice, else the configured one.
    public func trendPin(configured: String?) -> String? {
        trendSource != nil && trendSourceFor == (configured ?? "auto") ? trendSource : configured
    }
}

/// After a refresh click the app holds its own reloads this long (a reload 0.6-1 s, then the
/// turn of 1 s): another reload halfway would cut the turn short.
public let widgetTurnHold: TimeInterval = 2.2

/// The sources to choose from in the large widget's trend header: exactly two with history
/// stand next to each other. One leaves nothing to choose, more do not fit; then "Edit Widget" decides.
public func widgetTrendChoices(_ views: [WidgetSourceView]) -> [WidgetSourceView] {
    let has = views.filter(\.hasTrend)
    return has.count == 2 ? has : []
}

/// Ask the app through the notification, or start it with the link? One source whose
/// numbers are old says nothing (its sign-in may have expired); only when every source
/// is stale the app may be gone.
public func widgetAppAnswers(_ snap: WidgetSnapshot, _ views: [WidgetSourceView]) -> Bool {
    snap.appRunning && views.contains { $0.updated == nil }
}

// MARK: - Stress colours (ramp in StressColor.swift; readableStressColor mirrors dev/dashboard.html)

/// --card-bg, light and dark
public let widgetCardLight: RGB = (255, 255, 255)
public let widgetCardDark: RGB = (44, 44, 46)
/// --stress-tint: the small widget's card is tinted like a source card
public func stressTint(dark: Bool) -> Double { dark ? 0.10 : 0.14 }

/// `p` of `a` over `b`.
public func mixRGB(_ a: RGB, _ b: RGB, _ p: Double) -> RGB {
    func m(_ x: Int, _ y: Int) -> Int { Int((Double(x) * p + Double(y) * (1 - p)).rounded()) }
    return (m(a.r, b.r), m(a.g, b.g), m(a.b, b.b))
}

func relativeLuminance(_ c: RGB) -> Double {
    func ch(_ v: Int) -> Double { let x = Double(v) / 255; return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
    return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b)
}

public func contrastRatio(_ a: RGB, _ b: RGB) -> Double {
    let (x, y) = (relativeLuminance(a), relativeLuminance(b))
    return (max(x, y) + 0.05) / (min(x, y) + 0.05)
}

/// The stress colour as text on a card tinted `tint` with it: darkened (light) or
/// lightened (dark) in 5% steps until it reaches 4.6:1, as readableStressColor().
public func readableStressColor(_ pct: Int, dark: Bool, tint: Double) -> RGB {
    let stress = stressColor(pct)
    let card = dark ? widgetCardDark : widgetCardLight
    let bg = mixRGB(stress, card, tint)
    let target: RGB = dark ? (255, 255, 255) : (0, 0, 0)
    for step in 0...20 {
        let c = mixRGB(target, stress, Double(step) * 0.05)
        if contrastRatio(c, bg) >= 4.6 { return c }
    }
    return target
}
