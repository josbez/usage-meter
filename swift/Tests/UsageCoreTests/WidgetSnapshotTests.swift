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
        XCTAssertTrue(dates.contains(parseDate("2026-10-07T14:40:00Z")!))
        XCTAssertTrue(dates.contains(parseDate("2026-10-07T11:59:00Z")! + 15 * 60 + 1))
        XCTAssertEqual(dates, dates.sorted())
        XCTAssertLessThan(dates.count, 60)
        XCTAssertTrue(dates.allSatisfy { $0 <= now + 24 * 3600 })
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
            WidgetSourceView(id: id, name: id, isMonth: false, pct: Int(p), face: "", resetText: nil, resetAt: nil, weekPct: nil,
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
        XCTAssertTrue(stressColor(0) == (47, 168, 74))
        XCTAssertTrue(stressColor(50) == (255, 149, 0))
        XCTAssertTrue(stressColor(100) == (255, 59, 48))
        for pct in stride(from: 0, through: 100, by: 5) {
            for dark in [false, true] {
                for tint in [0, stressTint] {
                    let bg = mixRGB(stressColor(pct), dark ? widgetCardDark : widgetCardLight, tint)
                    XCTAssertGreaterThanOrEqual(contrastRatio(readableStressColor(pct, dark: dark, tint: tint), bg), 4.5)
                }
            }
        }
    }
}
