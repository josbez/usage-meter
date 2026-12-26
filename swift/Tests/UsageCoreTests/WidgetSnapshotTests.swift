import Foundation
import XCTest
@testable import UsageCore

/// Taak 83: the widget's snapshot (no account data) and what it shows over time.
final class WidgetSnapshotTests: XCTestCase {
    let now = parseDate("2026-10-07T12:00:00Z")!
    let amsterdam = TimeZone(identifier: "Europe/Amsterdam")!
    func f(_ at: Date? = nil) -> UsageFormatter { UsageFormatter(strings: FixtureCase.strings, now: at ?? now, timeZone: amsterdam) }
    let settings = normalizeSettings(["seasonal_faces": false])

    /// Placeholder account data only (public repo).
    func claudeLimits(session: Double = 42, weekly: Double = 61) -> JSONObject {
        ["fetched_at": "2026-10-07T11:59:00+00:00",
         "account_email": "user@example.com", "account_name": "Test User", "account_org": "Example Org",
         "account_plan": "Max", "org_uuid": "00000000-0000-0000-0000-000000000000",
         "five_hour": ["utilization": session, "resets_at": "2026-10-07T14:40:00+00:00"],
         "seven_day": ["utilization": weekly, "resets_at": "2026-10-09T07:00:00+00:00"]]
    }

    func codex(session: Double = 18, weekly: Double = 9) -> SourceSnapshot {
        SourceSnapshot(
            source: UsageSource(id: codexSource, tool: "codex", accountLabel: "user@example.com"),
            windows: [UsageWindow(id: "primary", kind: .session, utilization: session, resetsAt: parseDate("2026-10-07T18:16:00Z")),
                      UsageWindow(id: "secondary", kind: .weekly, utilization: weekly, resetsAt: parseDate("2026-10-13T12:00:00Z"))],
            fetchedAt: parseDate("2026-10-07T11:58:00Z"), plan: "plus", resetCredits: nil,
            extras: ["origin": "app-server", "account_id": "acct-placeholder"])
    }

    func snapshot(session: Double = 42, others: [SourceSnapshot]? = nil, history: [String: [HistoryPoint]] = [:]) -> WidgetSnapshot {
        f().widgetSnapshot(limits: claudeLimits(session: session), settings: settings, state: AppState(), lang: "en",
                           others: others ?? [codex()], history: history)
    }

    // MARK: - Snapshot

    func testSnapshotHoldsNoAccountData() throws {
        let json = String(data: try snapshot().encoded(), encoding: .utf8)!
        for banned in ["user@example.com", "Test User", "Example Org", "00000000-", "acct-placeholder",
                       "account", "email", "org", "token", "plan"] {
            XCTAssertFalse(json.contains(banned), "snapshot contains \(banned)")
        }
    }

    func testSnapshotFollowsPopoverSourcesAndOrder() {
        let s = snapshot()
        XCTAssertEqual(s.sources.map(\.id), [claudeDesktopSource, codexSource])
        XCTAssertEqual(s.sources.map(\.name), ["Claude", "ChatGPT"])
        XCTAssertEqual(s.status, "ok")
        XCTAssertEqual(s.sources[0].main?.utilization, 42)
        XCTAssertEqual(s.sources[0].week?.resetsAt, parseDate("2026-10-09T07:00:00Z"))
        XCTAssertEqual(s.sources[0].weekStart, parseDate("2026-10-02T07:00:00Z"))
        // hidden source stays out
        let hidden = f().widgetSnapshot(limits: claudeLimits(), settings: normalizeSettings([hiddenSourcesKey: [codexSource]]),
                                        state: AppState(), lang: "en", others: [codex()], history: [:])
        XCTAssertEqual(hidden.sources.map(\.id), [claudeDesktopSource])
    }

    func testSnapshotStatusWithoutSources() {
        var state = AppState()
        XCTAssertEqual(f().widgetSnapshot(limits: [:], settings: settings, state: state, lang: "en", others: [], history: [:]).status, "none")
        state.loggedIn = false
        XCTAssertEqual(f().widgetSnapshot(limits: [:], settings: settings, state: state, lang: "en", others: [], history: [:]).status, "not_logged_in")
    }

    func testRoundTrip() throws {
        let s = snapshot()
        let back = WidgetSnapshot.decode(try s.encoded())
        XCTAssertEqual(back?.sources.map(\.id), s.sources.map(\.id))
        XCTAssertEqual(back?.sources[0].main?.resetsAt, s.sources[0].main?.resetsAt)
        XCTAssertNil(WidgetSnapshot.decode(Data("{\"version\": 99}".utf8)))
    }

    func testTrendOnlyWithMeasurements() {
        let points = [HistoryPoint(ts: parseDate("2026-10-03T10:00:00Z")!, week: 20, weekResets: parseDate("2026-10-09T07:00:00Z")),
                      HistoryPoint(ts: parseDate("2026-10-07T10:00:00Z")!, week: 61, weekResets: parseDate("2026-10-09T07:00:00Z"))]
        let s = snapshot(history: [claudeDesktopSource: points])
        XCTAssertNotNil(s.sources[0].trend)
        XCTAssertEqual(s.sources[0].trend?.weeks.last?.pct, 61)
        XCTAssertEqual(s.sources[0].trend?.weeks.last?.current, true)
        XCTAssertNil(s.sources[1].trend)
        XCTAssertLessThanOrEqual(s.sources[0].trend!.days.count, widgetTrendDays)
    }

    // MARK: - Over time (W10)

    func testCountdownThenResetThenStale() {
        let s = snapshot()
        let v0 = f().widgetViews(s)[0]
        XCTAssertEqual(v0.pct, 42)
        XCTAssertEqual(v0.resetText, "in 2h 40m")
        XCTAssertNil(v0.resetAt)
        XCTAssertNil(v0.updated)
        XCTAssertEqual(f().widgetCaption(v0, lang: "en"), "session · resets in 2h 40m")

        let later = f(now + 3600)
        XCTAssertEqual(later.widgetViews(s)[0].resetText, "in 1h 40m")

        // 14:40 UTC passed: 0%, "reset at 16:40" (Amsterdam), no countdown
        let after = f(parseDate("2026-10-07T14:41:00Z")!)
        let v1 = after.widgetViews(s)[0]
        XCTAssertEqual(v1.pct, 0)
        XCTAssertNil(v1.resetText)
        XCTAssertEqual(v1.resetAt, "16:40")
        XCTAssertEqual(after.widgetCaption(v1, lang: "en"), "session · reset at 16:40")
        XCTAssertEqual(v1.face, faceIcon(0))
        XCTAssertNotNil(v1.updated, "2h41m old is stale")
        XCTAssertEqual(v1.weekPct, 61, "week keeps its number")
    }

    func testTimelineHasResetAndStaleEntries() {
        let s = snapshot()
        let dates = widgetTimelineDates(s, from: now)
        XCTAssertEqual(dates.first, now)
        // Both sources stale within a minute or so: the later moment of a close pair stays
        let stale = parseDate("2026-10-07T11:59:00Z")! + 15 * 60 + 1
        XCTAssertTrue(dates.contains { $0 >= stale && $0 < stale + 60 })
        XCTAssertEqual(dates, dates.sorted())
        XCTAssertTrue(dates.allSatisfy { $0 <= now + widgetCountdownHorizon })
        // The reset (14:40) is in the timeline that covers it
        XCTAssertTrue(widgetTimelineDates(s, from: now + 3600).contains(parseDate("2026-10-07T14:40:00Z")!))
        XCTAssertTrue(widgetTimelineDates(s, from: now + 3600, quick: true).contains(parseDate("2026-10-07T14:40:00Z")!))
    }

    /// Every entry costs about 0.1 s per placed size before a click shows (measured: 40 = 12 s).
    func testTimelineStaysShort() {
        XCTAssertLessThanOrEqual(widgetTimelineDates(snapshot(), from: now).count, 12)
        XCTAssertLessThanOrEqual(widgetTimelineDates(snapshot(), from: now, quick: true).count, 4)
    }

    // MARK: - Clicks

    func testStateKeepsOtherChoicesAndMarksClick() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertEqual(WidgetState.load(dir), WidgetState())
        // The file of the first β: only the view
        try Data(#"{"trend_view":"daily"}"#.utf8).write(to: dir.appendingPathComponent(widgetStateFile))
        XCTAssertEqual(WidgetState.load(dir).trendView, "daily")
        try WidgetState.click(dir, now: now) { $0.turns += 1 }
        try WidgetState.click(dir, now: now) { $0.trendSource = "codex"; $0.trendSourceFor = "auto" }
        let s = WidgetState.load(dir)
        XCTAssertEqual(s.trendView, "daily")
        XCTAssertEqual(s.turns, 1)
        XCTAssertTrue(s.justClicked(now: now + 5))
        XCTAssertFalse(s.justClicked(now: now + 60))
        XCTAssertEqual(s.trendPin(configured: nil), "codex")
        XCTAssertEqual(s.trendPin(configured: "claude-desktop"), "claude-desktop", "a later Edit Widget choice wins")
    }

    func testTrendChoicesOnlyWithTwoSources() {
        let points = [HistoryPoint(ts: parseDate("2026-10-07T10:00:00Z")!, week: 61, weekResets: parseDate("2026-10-09T07:00:00Z"))]
        let both = f().widgetViews(snapshot(history: [claudeDesktopSource: points, codexSource: points]))
        XCTAssertEqual(widgetTrendChoices(both).map(\.id), [claudeDesktopSource, codexSource])
        XCTAssertTrue(widgetTrendChoices(both + both.prefix(1)).isEmpty, "three do not fit")
        let one = f().widgetViews(snapshot(history: [claudeDesktopSource: points]))
        XCTAssertTrue(widgetTrendChoices(one).isEmpty)
    }

    func testUpdatedLineNamesTheSourceWhenOthersAreFresh() {
        var s = snapshot()
        s.sources[0].fetchedAt = now; s.sources[1].fetchedAt = now
        XCTAssertNil(f().widgetUpdated(f().widgetViews(s)))
        s.sources[1].fetchedAt = now - 3 * 86400
        var views = f().widgetViews(s)
        XCTAssertEqual(f().widgetUpdated(views), views[1].name + " · " + views[1].updated!)
        for i in s.sources.indices { s.sources[i].fetchedAt = now - 3 * 86400 }
        views = f().widgetViews(s)
        XCTAssertEqual(f().widgetUpdated(views), views[0].updated)
    }

    /// One source with an expired sign-in must not turn refresh into "start the app".
    func testOneStaleSourceStillAsksTheApp() {
        var s = snapshot()
        s.sources[1].fetchedAt = now - 3 * 86400
        XCTAssertTrue(widgetAppAnswers(s, f().widgetViews(s)))
        s.sources[0].fetchedAt = now - 3600
        XCTAssertFalse(widgetAppAnswers(s, f().widgetViews(s)))
        s = snapshot(); s.appRunning = false
        XCTAssertFalse(widgetAppAnswers(s, f().widgetViews(s)))
    }

    func testWeekElapsed() {
        let v = f().widgetViews(snapshot())[0]
        // 2 Oct 07:00 → 7 Oct 12:00 = 5d5h of 7d
        XCTAssertEqual(v.weekElapsed, pyRound1((5 * 86400 + 5 * 3600) / (7 * 86400) * 100))
    }

    // MARK: - Which sources each size shows

    func testSmallPicksTightestOrPinned() {
        let views = f().widgetViews(snapshot(session: 10, others: [codex(session: 70)]))
        XCTAssertEqual(widgetSmallSource(views, pinned: nil)?.id, codexSource)
        XCTAssertEqual(widgetSmallSource(views, pinned: claudeDesktopSource)?.id, claudeDesktopSource)
        XCTAssertEqual(widgetSmallSource(views, pinned: "gone")?.id, codexSource)
    }

    func testMediumKeepsThreeTightestInOrder() {
        func v(_ id: String, _ p: Double) -> WidgetSourceView {
            WidgetSourceView(id: id, name: id, isMonth: false, pct: Int(p), face: "", resetText: nil, resetAt: nil, boost: nil, usualPct: nil,
                             sessionElapsed: nil, weekPct: nil,
                             weekReset: nil, weekElapsed: nil, extraText: nil, extraPct: nil, updated: nil, fetchedAt: nil,
                             pressure: p, hasTrend: false)
        }
        let r = widgetMediumRows([v("a", 18), v("b", 52), v("c", 91), v("d", 9)])
        XCTAssertEqual(r.rows.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(r.more, 1)
        XCTAssertEqual(widgetMediumRows([v("a", 1), v("b", 2)]).more, 0)
    }

    func testPressureMatchesMenuBar() {
        let s = snapshot(session: 10, others: [codex(session: 30)])
        let views = f().widgetViews(s)
        XCTAssertEqual(views[0].pressure, pressure(claudeSnapshot(limits: claudeLimits(session: 10), now: now), now: now))
        XCTAssertEqual(views[1].pressure, pressure(codex(session: 30), now: now))
    }

    // MARK: - Colours (same as the popover)

    func testStressColours() {
        XCTAssertTrue(stressColor(0) == (52, 199, 89))
        XCTAssertTrue(stressColor(50) == (255, 149, 0))
        XCTAssertTrue(stressColor(100) == (255, 59, 48))
        for pct in stride(from: 0, through: 100, by: 5) {
            for dark in [false, true] {
                for tint in [0, stressTint(dark: dark)] {
                    let bg = mixRGB(stressColor(pct), dark ? widgetCardDark : widgetCardLight, tint)
                    XCTAssertGreaterThanOrEqual(contrastRatio(readableStressColor(pct, dark: dark, tint: tint), bg), 4.5)
                }
            }
        }
    }
}
