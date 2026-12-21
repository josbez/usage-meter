import Foundation
import XCTest
@testable import UsageCore

/// Taak 84: `ClaudeUsage --status` shows what the popover shows, from the stored files only.
final class StatusTests: XCTestCase {
    let now = parseDate("2026-10-07T12:00:00Z")!
    let amsterdam = TimeZone(identifier: "Europe/Amsterdam")!
    var f: UsageFormatter { UsageFormatter(strings: FixtureCase.strings, now: now, timeZone: amsterdam) }
    let settings = normalizeSettings(["seasonal_faces": false])

    /// Placeholder account data only (public repo).
    func desktop(session: Double = 42, fetched: String = "2026-10-07T11:59:00+00:00",
                 org: String = "org-desktop") -> JSONObject {
        ["fetched_at": fetched, "org_id": org,
         "account_email": "user@example.com", "account_name": "Test User", "account_plan": "Max",
         "five_hour": ["utilization": session, "resets_at": "2026-10-07T14:40:00+00:00"],
         "seven_day": ["utilization": 61, "resets_at": "2026-10-09T07:00:00+00:00"]]
    }

    func codexFile(fetched: String = "2026-10-07T11:58:00Z") -> JSONObject {
        ["source": codexSource, "tool": "codex", "origin": "app-server", "fetched_at": fetched, "plan": "plus",
         "windows": [["id": "primary", "kind": "session", "utilization": 18, "resets_at": "2026-10-07T11:30:00Z"],
                     ["id": "secondary", "kind": "weekly", "utilization": 9, "resets_at": "2026-10-13T12:00:00Z"]]]
    }

    func cursorFile() -> JSONObject {
        ["source": cursorSource, "tool": "cursor", "fetched_at": "2026-10-07T11:57:00Z", "plan": NSNull(),
         "windows": [["id": "plan", "kind": "monthly", "utilization": 30, "resets_at": "2026-11-01T00:00:00Z"]]]
    }

    func claudeCodeFile() -> JSONObject {
        ["source": claudeCodeSource, "fetched_at": "2026-10-07T11:59:00+00:00", "plan": "pro",
         "five_hour": ["utilization": 7, "resets_at": "2026-10-07T15:00:00+00:00"]]
    }

    func ids(_ s: [SourceSnapshot]) -> [String] { s.map(\.source.id) }

    // MARK: - Which sources

    func testSourcesInPopoverOrder() {
        let files = [cursorSource: cursorFile(), codexSource: codexFile(), claudeDesktopSource: desktop()]
        let r = statusSources(snapshotFiles: files, claudeCodeConfig: [:], settings: settings, now: now)
        XCTAssertEqual(ids(r.visible), [claudeDesktopSource, codexSource, cursorSource])
    }

    func testHiddenSourceOnlyInAvailable() {
        var s = settings
        s[hiddenSourcesKey] = [codexSource]
        let r = statusSources(snapshotFiles: [claudeDesktopSource: desktop(), codexSource: codexFile()],
                              claudeCodeConfig: [:], settings: s, now: now)
        XCTAssertEqual(ids(r.visible), [claudeDesktopSource])
        XCTAssertEqual(ids(r.available), [claudeDesktopSource, codexSource])
    }

    func testClaudeCodeOnlyWithAnotherAccount() {
        let files = [claudeDesktopSource: desktop(), claudeCodeSource: claudeCodeFile()]
        let same = ["oauthAccount": ["organizationUuid": "org-desktop"]]
        let other = ["oauthAccount": ["organizationUuid": "org-other"]]
        XCTAssertEqual(ids(statusSources(snapshotFiles: files, claudeCodeConfig: same, settings: settings, now: now).visible),
                       [claudeDesktopSource])
        XCTAssertEqual(ids(statusSources(snapshotFiles: files, claudeCodeConfig: other, settings: settings, now: now).visible),
                       [claudeDesktopSource, claudeCodeSource])
        // Not signed in to Claude Code any more: its old file doesn't count
        XCTAssertEqual(ids(statusSources(snapshotFiles: files, claudeCodeConfig: [:], settings: settings, now: now).visible),
                       [claudeDesktopSource])
    }

    func testSourceUnusedForAWeekIsGone() {
        let r = statusSources(snapshotFiles: [codexSource: codexFile(fetched: "2026-09-29T12:00:00Z")],
                              claudeCodeConfig: [:], settings: settings, now: now)
        XCTAssertTrue(r.visible.isEmpty)
    }

    // MARK: - Output

    func report(_ files: [String: JSONObject], lang: String = "en") -> StatusReport {
        let s = statusSources(snapshotFiles: files, claudeCodeConfig: [:], settings: settings, now: now).visible
        return f.statusReport(s, settings: settings, lang: lang)
    }

    func testTextMatchesTheCards() {
        let r = report([claudeDesktopSource: desktop(), codexSource: codexFile(), cursorSource: cursorFile()])
        XCTAssertEqual(r.exit, .ok)
        let card = f.sourceCard(claudeSnapshot(limits: desktop(), now: now), settings: settings, lang: "en")
        let lines = r.text.components(separatedBy: "\n")
        XCTAssertEqual(lines[0], "Claude · Max")
        XCTAssertEqual(lines[1], "   42%  session · resets \(card["session_reset"] as! String)")
        XCTAssertEqual(lines[2], "   61%  week · resets \(card["weekly_reset"] as! String)")
        XCTAssertEqual(lines[3], "ChatGPT · Plus")
        // The session reset has passed: 0%, as in the popover, and no reset time
        XCTAssertEqual(lines[4], "    0%  session")
        XCTAssertTrue(lines[5].hasPrefix("    9%  week · resets "))
        XCTAssertEqual(lines[6], "Cursor")
        XCTAssertTrue(lines[7].hasPrefix("   30%  month · resets "))
        XCTAssertEqual(lines.count, 8)
    }

    func testDutch() {
        let r = report([claudeDesktopSource: desktop()], lang: "nl")
        XCTAssertNotEqual(r.text, report([claudeDesktopSource: desktop()]).text)
        XCTAssertTrue(r.text.hasPrefix("Claude · Max\n"))
    }

    func testStaleNumbersSaySoAndExitTwo() {
        let r = report([claudeDesktopSource: desktop(fetched: "2026-10-07T10:00:00+00:00")])
        XCTAssertEqual(r.exit, .stale)
        XCTAssertEqual(r.json["stale"] as? Bool, true)
        XCTAssertTrue(r.text.hasPrefix("Claude · Max · Updated "))
        // One fresh source is enough
        let mixed = report([claudeDesktopSource: desktop(fetched: "2026-10-07T10:00:00+00:00"), codexSource: codexFile()])
        XCTAssertEqual(mixed.exit, .ok)
        XCTAssertEqual((mixed.json["sources"] as! [JSONObject]).map { $0["stale"] as! Bool }, [true, false])
    }

    func testNoDataExitsOne() {
        let r = report([:])
        XCTAssertEqual(r.exit, .noData)
        XCTAssertEqual(r.text, "No AI tool found")
        XCTAssertEqual((r.json["sources"] as! [JSONObject]).count, 0)
    }

    /// The schema scripts rely on (version 1). Changing it means a new version.
    func testJSONSchema() throws {
        let r = report([claudeDesktopSource: desktop(), codexSource: codexFile()])
        XCTAssertEqual(Set(r.json.keys), ["version", "generated_at", "stale", "sources"])
        XCTAssertEqual(r.json["version"] as? Int, 1)
        XCTAssertEqual(r.json["generated_at"] as? String, isoString(now))
        let sources = r.json["sources"] as! [JSONObject]
        XCTAssertEqual(Set(sources[0].keys), ["id", "name", "plan", "fetched_at", "stale", "windows"])
        XCTAssertEqual(sources[0]["id"] as? String, claudeDesktopSource)
        XCTAssertEqual(sources[0]["plan"] as? String, "Max")
        let w = (sources[0]["windows"] as! [JSONObject])[0]
        XCTAssertEqual(Set(w.keys), ["id", "kind", "utilization", "resets_at"])
        XCTAssertEqual(w["kind"] as? String, "session")
        XCTAssertEqual(w["utilization"] as? Int, 42)
        XCTAssertEqual(w["resets_at"] as? String, "2026-10-07T14:40:00.000Z")
        // Passed reset: 0 and no time
        let codexSession = (sources[1]["windows"] as! [JSONObject])[0]
        XCTAssertEqual(codexSession["utilization"] as? Int, 0)
        XCTAssertTrue(codexSession["resets_at"] is NSNull)
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: r.json))
    }

    func testNoAccountDataInOutput() throws {
        let r = report([claudeDesktopSource: desktop(), codexSource: codexFile()])
        let json = String(data: try JSONSerialization.data(withJSONObject: r.json), encoding: .utf8)!
        for secret in ["user@example.com", "Test User", "org-desktop"] {
            XCTAssertFalse(json.contains(secret), secret)
            XCTAssertFalse(r.text.contains(secret), secret)
        }
    }
}
