import Foundation
import XCTest
@testable import UsageCore

/// Taak 36: the week strip's breakdown, only from what a source reports.
final class BreakdownTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_791_386_000)
    let amsterdam = TimeZone(identifier: "Europe/Amsterdam")!
    var f: UsageFormatter { UsageFormatter(strings: FixtureCase.strings, now: now, timeZone: amsterdam) }
    var future: String { isoString(now + 3 * 86400) }

    func claudeLimits(rows: Any?, opus: Any? = NSNull(), sonnet: Any? = NSNull(), weekly: Double = 60) -> JSONObject {
        var l: JSONObject = [
            "five_hour": ["utilization": 20, "resets_at": future],
            "seven_day": ["utilization": weekly, "resets_at": future],
            "seven_day_opus": opus as Any, "seven_day_sonnet": sonnet as Any,
        ]
        if let rows { l["seven_day_breakdown"] = ["rows": rows] }
        return l
    }

    func testSharesLargestFirstWithoutZero() {
        let s = claudeSnapshot(limits: claudeLimits(rows: [
            ["key": "claude_code", "display_name": "Claude Code", "percent": 8, "percent_of_limit": 5],
            ["key": "chat", "display_name": "Chats", "percent": 47, "percent_of_limit": 28],
            ["key": "cowork", "display_name": "Cowork", "percent": 45],
            ["key": "other", "display_name": "Other", "percent": 0],
        ]), now: now)
        let r = usageShares(s)
        XCTAssertEqual(r.unknown, [])
        XCTAssertEqual(r.shares.map(\.key), ["chat", "cowork", "claude_code"])
        XCTAssertEqual(r.shares.map(\.percentOfLimit), [28, 27, 5], "API value first, else share × week")
    }

    func testBrokenRowsAreSkippedAndReported() {
        let s = claudeSnapshot(limits: claudeLimits(rows: [["key": "chat", "percent": 10], "junk", [:],
                                                           ["key": "x", "display_name": "X", "percent": 3]]), now: now)
        let r = usageShares(s)
        XCTAssertEqual(r.shares.map(\.key), ["x"])
        XCTAssertEqual(r.unknown.count, 3)
    }

    func testNoRowsNoModelsNoBreakdown() {
        let s = claudeSnapshot(limits: claudeLimits(rows: nil), now: now)
        XCTAssertNil(f.weekBreakdown(s, lang: "en"))
        let empty = claudeSnapshot(limits: claudeLimits(rows: []), now: now)
        XCTAssertNil(f.weekBreakdown(empty, lang: "en"))
    }

    func testClaudeModelLimitsOnlyWhenReported() {
        let s = claudeSnapshot(limits: claudeLimits(rows: [], opus: ["utilization": 58, "resets_at": future]), now: now)
        XCTAssertEqual(modelLimits(s).map(\.name), ["Opus"])
        let bd = f.weekBreakdown(s, lang: "en")!
        let models = bd["models"] as! [JSONObject]
        XCTAssertEqual(models.first?["pct"] as? Int, 58)
        XCTAssertFalse(models.first?["reset"] is NSNull)
        XCTAssertEqual((bd["shares"] as! [JSONObject]).count, 0)
    }

    func testCodexExtraLimitIsAModel() {
        let byId: JSONObject = [
            "codex": ["limitId": "codex", "primary": ["usedPercent": 10, "windowDurationMins": 300, "resetsAt": 1_791_396_969],
                      "secondary": ["usedPercent": 20, "windowDurationMins": 10080, "resetsAt": 1_791_983_769]],
            "model-x": ["limitId": "model-x", "limitName": "Model X",
                        "primary": ["usedPercent": 5, "windowDurationMins": 300, "resetsAt": 1_791_396_969],
                        "secondary": ["usedPercent": 37, "windowDurationMins": 10080, "resetsAt": 1_791_983_769]],
            "nameless": ["limitId": "nameless", "primary": ["usedPercent": 1, "windowDurationMins": 300]],
        ]
        let parse = codexSnapshot(rateLimits: ["rateLimitsByLimitId": byId], fetchedAt: now, now: now)
        let s = parse.snapshot!
        XCTAssertEqual(parse.unknown, ["limit nameless without a name"])
        XCTAssertEqual(s.window(.session)?.utilization, 10, "the plan's own windows are unchanged")
        XCTAssertEqual(modelLimits(s), [ModelLimit(name: "Model X", utilization: 37, resetsAt: Date(timeIntervalSince1970: 1_791_983_769))])
        XCTAssertEqual(usageShares(s).shares, [], "shares are Claude's only")
        // Survives the snapshot file
        let back = snapshot(fromJSON: snapshotJSON(s, origin: "app-server"), sourceId: "codex")!
        XCTAssertEqual(modelLimits(back).map(\.name), ["Model X"])
        // A model window never becomes the card's session or week
        XCTAssertEqual(back.window(.weekly)?.utilization, 20)
    }

    func testCodexWithOnlyItsOwnLimitHasNoBreakdown() {
        let s = codexSnapshot(rateLimits: CodexTests.fixture, fetchedAt: now, now: now).snapshot!
        XCTAssertNil(f.weekBreakdown(s, lang: "en"))
    }

    func testCardCarriesBreakdownAndOpenState() {
        let s = claudeSnapshot(limits: claudeLimits(rows: [["key": "chat", "display_name": "Chats", "percent": 100]]), now: now)
        let closed = f.sourceCard(s, settings: [:], lang: "en", claudeLimits: s.extras)
        XCTAssertNotNil(closed["breakdown"] as? JSONObject)
        XCTAssertEqual(closed["breakdown_open"] as? Bool, false)
        let open = f.sourceCard(s, settings: [breakdownOpenKey: ["claude-desktop"]], lang: "en", claudeLimits: s.extras)
        XCTAssertEqual(open["breakdown_open"] as? Bool, true)
    }

    func testOpenSetting() {
        XCTAssertEqual(settingBreakdownOpen([], id: "codex", isOpen: true), ["codex"])
        XCTAssertEqual(settingBreakdownOpen(["codex", "claude-desktop"], id: "codex", isOpen: false), ["claude-desktop"])
    }

    func testStringsInBothLanguages() {
        for key in ["breakdown_show", "breakdown_models", "breakdown_share", "breakdown_of_limit", "breakdown_model_reset"] {
            for lang in ["en", "nl"] { XCTAssertNotEqual(FixtureCase.strings.t(key, lang), key, "\(lang) \(key)") }
        }
    }
}
