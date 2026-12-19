import Foundation
import XCTest
@testable import UsageCore

/// Taak 40: weeks, days and the mix from the usage history — only what was measured.
final class TrendsTests: XCTestCase {
    let amsterdam = TimeZone(identifier: "Europe/Amsterdam")!
    /// Weekly reset: Friday 23:00 Amsterdam (22:00 UTC in winter).
    func reset(_ day: Int) -> Date { parseDate(String(format: "2026-12-%02dT22:00:00Z", day))! }
    func at(_ day: Int, _ hour: Int, _ month: Int = 12) -> Date {
        parseDate(String(format: "2026-%02d-%02dT%02d:00:00Z", month, day, hour))!
    }
    func pt(_ ts: Date, week: Double, resets: Date, session: Double = 10, sessionResets: Date? = nil,
            extra: Int? = nil, mix: [MixShare]? = nil, mixStart: Date? = nil) -> HistoryPoint {
        HistoryPoint(ts: ts, account: "user@example.com", week: week, weekResets: resets, session: session,
                     sessionResets: sessionResets ?? ts.addingTimeInterval(3600), extraUsed: extra,
                     extraCurrency: extra == nil ? nil : "EUR", mix: mix, mixStart: mixStart)
    }

    // MARK: Weeks

    func testWeekFinalIsTheLastMeasurementAndGapsStayGaps() {
        let pts = [
            pt(at(1, 10, 11), week: 40, resets: parseDate("2026-11-06T22:00:00Z")!),
            pt(at(6, 20, 11), week: 86, resets: parseDate("2026-11-06T22:00:00Z")!),
            // 13 Nov week: nothing measured; reset jitters by an hour
            pt(at(2, 10), week: 12, resets: parseDate("2026-11-20T23:00:00Z")!),
            pt(at(4, 10), week: 30, resets: parseDate("2026-11-20T22:00:00Z")!),
        ]
        let w = weeklyTrends(pts, now: at(15, 12))
        XCTAssertEqual(w.map(\.pct), [86, nil, 30])
        XCTAssertEqual(w.map(\.current), [false, false, false])
        XCTAssertEqual(w[1].end, parseDate("2026-11-13T22:00:00Z"), "the gap week sits 7 days after the last one")
    }

    func testWeekShowsItsHighestPointWhenResetEarly() {
        // A reset credit mid-week: 71% drops to 3%; the week still used 71%
        let pts = [pt(at(7, 10), week: 71, resets: reset(11)), pt(at(8, 10), week: 3, resets: reset(11)),
                   pt(at(9, 10), week: 10, resets: reset(11))]
        XCTAssertEqual(weeklyTrends(pts, now: at(15, 12)).map(\.pct), [71])
        // and the day after the reset counts from 0 again
        let d = dailyTrends([pt(at(5, 0), week: 0, resets: reset(11))] + pts, now: at(9, 20), timeZone: amsterdam)
        XCTAssertEqual(d.suffix(3).map(\.gained), [71, 3, 7])
    }

    func testOnlyZeroSeenIsAGapNotAWeek() {
        // Codex moves its reset ahead every day until the first use: no phantom weeks
        let pts = [pt(at(1, 10), week: 0, resets: at(8, 10)), pt(at(2, 10), week: 0, resets: at(9, 10)),
                   pt(at(14, 10), week: 30, resets: reset(18))]
        XCTAssertEqual(weeklyTrends(pts, now: at(15, 12)).map(\.pct), [30])
    }

    func testRunningWeekAtZeroIsShown() {
        // The week just reset: 0% is measured; without it last week's "full" reads as now
        let pts = [pt(at(10, 10), week: 100, resets: reset(11)), pt(at(12, 10), week: 0, resets: reset(18))]
        let w = weeklyTrends(pts, now: at(12, 12))
        XCTAssertEqual(w.map(\.pct), [100, 0])
        XCTAssertEqual(w.map(\.current), [false, true])
        XCTAssertEqual(w.last?.end, reset(18))
    }

    func testFinishedWeekMeasuredAtZeroIsZeroNotAGap() {
        let pts = [pt(at(4, 10), week: 40, resets: reset(4)), pt(at(6, 10), week: 0, resets: reset(11)),
                   pt(at(10, 10), week: 0, resets: reset(11)), pt(at(14, 10), week: 30, resets: reset(18))]
        XCTAssertEqual(weeklyTrends(pts, now: at(15, 12)).map(\.pct), [40, 0, 30])
    }

    func testMovingResetAtZeroGivesOnlyTheRunningWeek() {
        // Codex unused since the 1st, reset always 7 days ahead, measured every 2 hours
        let idle = stride(from: 0.0, to: 9 * 86400, by: 7200).map { s -> HistoryPoint in
            let ts = at(5, 0).addingTimeInterval(s)
            return pt(ts, week: 0, resets: ts.addingTimeInterval(7 * 86400))
        }
        let pts = [pt(at(1, 10), week: 30, resets: reset(4))] + idle
        let w = weeklyTrends(pts, now: at(14, 0))
        XCTAssertEqual(w.map(\.pct), [30, nil, 0])
        XCTAssertEqual(w.filter { $0.pct == 0 }.map(\.current), [true], "one running week, no phantoms")
    }

    func testRunningWeekIsCurrentAndFullIsFlagged() {
        let pts = [pt(at(8, 10), week: 100, resets: reset(11)), pt(at(11, 10), week: 100, resets: reset(11)),
                   pt(at(14, 10), week: 38, resets: reset(18))]
        let w = weeklyTrends(pts, now: at(15, 12))
        XCTAssertEqual(w.map(\.full), [true, false])
        XCTAssertEqual(w.map(\.current), [false, true])
    }

    func testExtraUsageSpentPerWeekAcrossTheMonthlyReset() {
        let pts = [
            pt(at(30, 10, 11), week: 90, resets: reset(4), extra: 3500),
            pt(at(30, 20, 11), week: 95, resets: reset(4), extra: 3900),   // +400
            pt(at(1, 8), week: 99, resets: reset(4), extra: 150),           // new month: +150
            pt(at(3, 8), week: 100, resets: reset(4), extra: 900),          // 2 days later: not counted
        ]
        let w = weeklyTrends(pts, now: at(15, 12))
        XCTAssertEqual(w.last?.extra, 550)
        XCTAssertEqual(w.last?.currency, "EUR")
    }

    func testNoExtraWhenNothingWasSpent() {
        let pts = [pt(at(8, 10), week: 20, resets: reset(11), extra: 500), pt(at(8, 12), week: 30, resets: reset(11), extra: 500)]
        XCTAssertNil(weeklyTrends(pts, now: at(9, 12)).last?.extra)
    }

    // MARK: Days

    func testDayGainIgnoresDipsAndUnknownStart() {
        let pts = [
            // Week to Dec 4: first seen Dec 3, long after its start: that 32% is not a day's use
            pt(at(3, 10), week: 32, resets: reset(4)),
            pt(at(4, 10), week: 32, resets: reset(4)),
            // Week to Dec 11, seen from its start
            pt(at(5, 9), week: 0, resets: reset(11)),
            pt(at(7, 10), week: 41, resets: reset(11)),
            pt(at(7, 15), week: 20, resets: reset(11)),   // dip
            pt(at(8, 10), week: 41, resets: reset(11)),   // back: not new use
            pt(at(9, 10), week: 77, resets: reset(11)),
        ]
        let d = dailyTrends(pts, now: at(9, 20), timeZone: amsterdam)
        XCTAssertEqual(d.map(\.gained), [0, 0, 0, nil, 41, 0, 36])
        XCTAssertEqual(d.last?.current, true)
    }

    func testDaysWithoutMeasurementAreGapsAndWeeksBracketThem() {
        let pts = [pt(at(1, 10), week: 5, resets: reset(4)), pt(at(6, 10), week: 10, resets: reset(11))]
        let d = dailyTrends(pts, now: at(6, 12), timeZone: amsterdam)
        // Dec 6's 10% is the first sight of a week that started 36 h earlier: not that day's use
        XCTAssertEqual(d.map(\.gained), [0, nil, nil, nil, nil, 0])
        // Fri Dec 4 (noon) still belongs to the week that resets that evening
        XCTAssertEqual(d.map(\.weekEnd), [reset(4), reset(4), reset(4), reset(4), reset(11), reset(11)])
    }

    func testFullSessionsCountOnceOnTheDayTheyFilled() {
        let s1 = at(7, 14)
        let pts = [pt(at(7, 10), week: 10, resets: reset(11), session: 100, sessionResets: s1),
                   pt(at(7, 11), week: 12, resets: reset(11), session: 100, sessionResets: s1.addingTimeInterval(60)),
                   pt(at(8, 10), week: 20, resets: reset(11), session: 100, sessionResets: at(8, 14))]
        let d = dailyTrends(pts, now: at(8, 12), timeZone: amsterdam)
        XCTAssertEqual(d.map(\.sessionsFull), [1, 1])
    }

    func testDaysAreLimitedToTheRecentPast() {
        let pts = [pt(at(1, 10, 10), week: 5, resets: parseDate("2026-10-02T22:00:00Z")!),
                   pt(at(15, 10), week: 10, resets: reset(18))]
        XCTAssertEqual(dailyTrends(pts, now: at(15, 12), timeZone: amsterdam, days: 35).count, 35)
    }

    // MARK: Mix

    func testMixComparesWithLastWeeksFinal() {
        let last = [MixShare(key: "cowork", name: "Cowork", percent: 58), MixShare(key: "chat", name: "Chats", percent: 20)]
        let now = [MixShare(key: "chat", name: "Chats", percent: 41), MixShare(key: "cowork", name: "Cowork", percent: 51),
                   MixShare(key: "claude_code", name: "Claude Code", percent: 8), MixShare(key: "other", name: "Other", percent: 0)]
        let pts = [pt(at(10, 10), week: 90, resets: reset(11), mix: last, mixStart: reset(4)),
                   pt(at(14, 10), week: 40, resets: reset(18), mix: now, mixStart: reset(11))]
        let m = mixVsLastWeek(pts)
        XCTAssertEqual(m.map(\.name), ["Cowork", "Chats", "Claude Code"])
        XCTAssertEqual(m.map(\.lastWeek), [58, 20, nil])
    }

    func testNoMixWithoutLastWeek() {
        let pts = [pt(at(14, 10), week: 40, resets: reset(18), mix: [MixShare(key: "chat", name: "Chats", percent: 100)],
                      mixStart: reset(11))]
        XCTAssertEqual(mixVsLastWeek(pts), [])
    }

    // MARK: Reading and payload

    func testReadHistoryFiltersAccountAndSkipsJunk() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("trends-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lines = [
            #"{"ts":"2026-12-14T10:00:00Z","account":"user@example.com","seven_day":{"utilization":40,"resets_at":"2026-12-18T22:00:00Z"}}"#,
            #"{"ts":"2026-12-14T11:00:00Z","account":"other@example.com","seven_day":{"utilization":90,"resets_at":"2026-12-18T22:00:00Z"}}"#,
            "not json",
            #"{"ts":"2026-11-30T10:00:00Z","account":"user@example.com","seven_day":{"utilization":10,"resets_at":"2026-12-04T22:00:00Z"}}"#,
        ]
        try lines.joined(separator: "\n").write(to: dir.appendingPathComponent("2026-12.jsonl"), atomically: true, encoding: .utf8)
        try "".write(to: dir.appendingPathComponent("2026-10.jsonl"), atomically: true, encoding: .utf8)
        let pts = readHistory(base: dir, since: at(1, 0), account: "user@example.com")
        XCTAssertEqual(pts.map(\.week), [40], "other account, junk and lines before `since` are left out")
    }

    func testPayloadLabelsAndMoney() {
        let f = UsageFormatter(strings: FixtureCase.strings, now: at(15, 12), timeZone: amsterdam)
        let pts = [pt(at(10, 10), week: 90, resets: reset(11), extra: 1000),
                   pt(at(10, 12), week: 100, resets: reset(11), extra: 4600),
                   pt(at(14, 10), week: 38, resets: reset(18), extra: 4620)]
        let p = f.trends(pts, view: "daily", lang: "en")
        XCTAssertEqual(p["view"] as? String, "daily")
        let weeks = p["weeks"] as! [JSONObject]
        XCTAssertEqual(weeks.map { $0["extra"] as? String }, ["€36", nil])
        XCTAssertEqual(weeks.map { $0["month"] as? String }, ["Dec", ""])
        XCTAssertEqual(weeks[0]["tip"] as? String, "Week to Dec 11: 100% · weekly limit full · €36 extra usage")
        XCTAssertEqual(p["currency_symbol"] as? String, "€")
        let groups = p["day_weeks"] as! [JSONObject]
        XCTAssertEqual(groups.map { $0["label"] as? String }, ["Week to Dec 11 · 100%", "This week · 38% so far"])
        // A reset that jitters by an hour must not split a week's bracket
        let jitter = [pt(at(9, 10), week: 10, resets: reset(11)), pt(at(10, 10), week: 20, resets: reset(11).addingTimeInterval(3600))]
        XCTAssertEqual((f.trends(jitter, view: "daily", lang: "en")["day_weeks"] as! [JSONObject]).count, 2,
                       "Dec 9–11 one bracket, Dec 12–15 the next")
        XCTAssertEqual(f.compactMoney(20, "EUR", "en"), "<€1")
        XCTAssertEqual(f.trends(pts, view: "x", lang: "nl")["view"] as? String, "weekly")
    }
}
