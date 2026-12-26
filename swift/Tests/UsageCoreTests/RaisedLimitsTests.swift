import Foundation
import XCTest
@testable import UsageCore

/// The "2x" mark and the position of "now", by claude.ai's own rules.
final class RaisedLimitsTests: XCTestCase {
    let now = parseDate("2026-12-25T08:49:00Z")!
    let config: JSONObject = ["rate": 2, "from": "2026-12-21T19:00:00Z", "to": "2027-01-04T00:00:00Z",
                              "resetGrantId": "grant-a"]

    func limits(session: Double = 16, sessionReset: Any = "2026-12-25T13:20:00+00:00", weekly: Double = 56,
                weekReset: String = "2026-12-25T17:00:00+00:00", grants: [JSONObject] = [],
                reason: String = "no_grant", config: Any? = nil) -> JSONObject {
        ["fetched_at": "2026-12-25T08:48:30+00:00", "org_id": "org-a",
         "five_hour": ["utilization": session, "resets_at": sessionReset] as JSONObject,
         "seven_day": ["utilization": weekly, "resets_at": weekReset] as JSONObject,
         "cedar_ember": ["grants": grants, "ineligible_reason": reason] as JSONObject,
         "raised_limits": config ?? self.config]
    }

    func card(_ l: JSONObject, now: Date? = nil, lang: String = "en") -> JSONObject {
        let at = now ?? self.now
        let f = UsageFormatter(strings: FixtureCase.strings, now: at, timeZone: TimeZone(identifier: "Europe/Amsterdam")!)
        return f.sourceCard(claudeSnapshot(limits: l, now: at), settings: normalizeSettings([:]), lang: lang, claudeLimits: l)
    }
    func text(_ c: JSONObject, _ key: String) -> String? { (c[key] as? JSONObject)?["text"] as? String }

    /// The situation on claude.ai's own page, 25-12-2026.
    func testMatchesClaudeAi() {
        let c = card(limits())
        XCTAssertEqual(text(c, "session_boost"), "2x")
        XCTAssertEqual(text(c, "weekly_boost"), "Up to 2x")
        XCTAssertEqual((c["session_boost"] as? JSONObject)?["tip"] as? String, "Higher limits until Mon Jan 4 01:00")
        XCTAssertEqual(c["session_usual"] as? Double, 50)
        XCTAssertEqual(c["session_now"] as? String, "Now: 29 min of 5 hr")
        XCTAssertEqual(c["session_elapsed"] as? Double, 9.7)
        XCTAssertEqual(c["week_now"] as? String, "Now: day 7 of 7")
        XCTAssertEqual(text(card(limits(), lang: "nl"), "weekly_boost"), "Tot 2x")
        XCTAssertEqual(card(limits(), now: now + 3600)["session_now"] as? String, "Now: 1 hr 29 min of 5 hr")
    }

    func testWeekThatBeganBeforeTheRaiseWaitsForItsReset() {
        XCTAssertNil(text(card(limits(grants: [["id": "grant-a", "resets_left": 1]])), "weekly_boost"))
        XCTAssertNil(text(card(limits(grants: [["id": "grant-a", "resets_left": 0, "claimable": true]])), "weekly_boost"))
        XCTAssertEqual(text(card(limits(grants: [["id": "grant-a", "resets_left": 0, "claimable": false]])), "weekly_boost"), "2x")
        XCTAssertNil(text(card(limits(reason: "unavailable")), "weekly_boost"))
        var plain = config; plain["resetGrantId"] = nil
        XCTAssertNil(text(card(limits(config: plain)), "weekly_boost"))
        plain["resetAt"] = "2026-12-22T00:00:00Z"   // everyone's week was reset then
        XCTAssertEqual(text(card(limits(config: plain)), "weekly_boost"), "2x")
    }

    func testWindowPastTheEndIsUpTo() {
        var short = config; short["to"] = "2026-12-25T10:00:00Z"
        let c = card(limits(config: short))
        XCTAssertEqual(text(c, "session_boost"), "Up to 2x")
        XCTAssertTrue(c["session_usual"] is NSNull)
    }

    func testNoMark() {
        XCTAssertNil(text(card(limits(), now: parseDate("2027-01-04T00:00:00Z")!), "session_boost"))
        XCTAssertNil(text(card(limits(session: 100)), "session_boost"))
        XCTAssertNil(text(card(limits(weekly: 100)), "session_boost"))
        for bad: Any in [NSNull(), ["rate": 1, "from": "2026-12-21T19:00:00Z", "to": "2027-01-04T00:00:00Z"] as JSONObject,
                         ["rate": 2, "from": "soon", "to": "later"] as JSONObject] {
            XCTAssertNil(text(card(limits(config: bad)), "session_boost"))
        }
    }

    func testNoRunningSession() {
        let c = card(limits(session: 0, sessionReset: NSNull()))
        XCTAssertEqual(text(c, "session_boost"), "2x")
        XCTAssertTrue(c["session_now"] is NSNull)
        XCTAssertTrue(c["session_elapsed"] is NSNull)
    }

    func testConfigFromStartUpResponse() {
        XCTAssertEqual(featureKey(raisedLimitsFeature), "1580652513")
        func response(_ feature: Any?) -> JSONObject {
            ["org_growthbook": ["features": feature.map { [featureKey(raisedLimitsFeature): $0] } ?? [:]] as JSONObject]
        }
        func rate(_ r: JSONObject??) -> Int? { (r ?? nil)?["rate"] as? Int }
        XCTAssertEqual(rate(raisedLimitsConfig(appStart: response(["defaultValue": config]))), 2)
        var three = config; three["rate"] = 3
        XCTAssertEqual(rate(raisedLimitsConfig(appStart: response(["defaultValue": config, "rules": [["force": three]]]))), 3)
        // Known: nothing raised. Unknown: not a start-up response.
        for none in [response(nil), response(["defaultValue": NSNull()])] {
            guard case .some(.none) = raisedLimitsConfig(appStart: none) else { return XCTFail("should be 'none'") }
        }
        guard case .none = raisedLimitsConfig(appStart: ["error": "x"]) else { return XCTFail("should be unknown") }
    }

    func testConfigIsCarriedForTheSameOrgAndRefreshedHourly() {
        var old = limits(); old["raised_limits_checked_at"] = "2026-12-25T08:00:00+00:00"
        let same = carryingRaisedLimits(from: old, into: ["org_id": "org-a"])
        XCTAssertNotNil(same["raised_limits"])
        XCTAssertFalse(raisedLimitsDue(same, now: now))
        XCTAssertTrue(raisedLimitsDue(same, now: now + 3600))
        let other = carryingRaisedLimits(from: old, into: ["org_id": "org-b"])
        XCTAssertNil(other["raised_limits"])
        XCTAssertTrue(raisedLimitsDue(other, now: now))
    }

    func f(_ at: Date? = nil) -> UsageFormatter {
        UsageFormatter(strings: FixtureCase.strings, now: at ?? now, timeZone: TimeZone(identifier: "Europe/Amsterdam")!)
    }

    /// The mark stays out of the menu bar and the closed notch: not clear enough there.
    func testMenuBarAndClosedNotchStayPlain() {
        let settings: JSONObject = ["menubar_style": "full", "seasonal_faces": false]
        XCTAssertEqual(f().menubarTitle(limits: limits(), others: [], settings: settings, lang: "en").title, "🚀 16% / 56% · 4h31m")
        XCTAssertEqual(f().notchContent(limits: limits(), others: [], settings: settings, lang: "en").main, "16%")
    }

    func testWidget() throws {
        func snap(_ l: JSONObject) -> WidgetSnapshot {
            f().widgetSnapshot(limits: l, settings: ["seasonal_faces": false], state: AppState(), lang: "en", others: [], history: [:])
        }
        let s = try XCTUnwrap(WidgetSnapshot.decode(snap(limits()).encoded()))
        let v = f().widgetViews(s)[0]
        XCTAssertEqual(v.boost, "2x")
        XCTAssertEqual(v.usualPct, 50)
        XCTAssertEqual(v.sessionElapsed, 9.7)
        XCTAssertEqual(f(now + 3600).widgetViews(s)[0].sessionElapsed, 29.7)
        // After the reset, without a fetch, the snapshot says nothing about the next session
        let later = f(parseDate("2026-12-25T13:20:01Z")!).widgetViews(s)[0]
        XCTAssertNil(later.boost); XCTAssertNil(later.usualPct); XCTAssertNil(later.sessionElapsed)
        // Raise ends during the session: "Up to 2x" until then, and an entry at that moment
        var short = config; short["to"] = "2026-12-25T10:00:00Z"
        let part = snap(limits(config: short)), end = parseDate("2026-12-25T10:00:00Z")!
        XCTAssertEqual(f().widgetViews(part)[0].boost, "Up to 2x")
        XCTAssertNil(f(end).widgetViews(part)[0].boost)
        XCTAssertTrue(widgetTimelineDates(part, from: now, quick: true).contains(end))
        XCTAssertNil(f().widgetViews(snap(limits(config: NSNull())))[0].boost)
    }
}
