import XCTest
@testable import UsageCore

/// Automatic updates (taak 107).
final class AutoUpdateTests: XCTestCase {
    let now = parseDate("2027-03-10T12:00:00Z")!
    func ago(_ hours: Double) -> String { pyIsoformatUTC(now.addingTimeInterval(-hours * 3600)) }
    func release(_ version: String = "4.0", hoursOld: Double = 30) -> [String: String] {
        ["version": version, "published_at": ago(hoursOld)]
    }
    func step(enabled: Bool = true, _ release: [String: String]?, state: JSONObject? = nil, quiet: Bool = true) -> AutoUpdateStep {
        autoUpdateStep(enabled: enabled, release: release, current: "3.11",
                       state: state ?? ["last_check": ago(0.1), "latest_confirmed": ago(0.1)], now: now, quiet: quiet)
    }

    func testInstallsAConfirmedReleaseOfADayOld() {
        XCTAssertEqual(step(release()), .install)
        XCTAssertEqual(step(release(hoursOld: 24)), .install)
    }

    func testWaits() {
        XCTAssertEqual(step(enabled: false, release()), .wait)
        XCTAssertEqual(step(release(), quiet: false), .wait)
        XCTAssertEqual(step(nil), .wait)
        XCTAssertEqual(step(release(hoursOld: 23.9)), .wait, "time to notice a broken release")
        XCTAssertEqual(step(release("3.11")), .wait)
        XCTAssertEqual(step(release("3.10")), .wait)
        XCTAssertEqual(step(["version": "4.0"]), .wait, "release date unknown")
        XCTAssertEqual(step(["version": "4.0", "published_at": "soon"]), .wait)
    }

    func testAsksGitHubAgainFirst() {
        XCTAssertEqual(step(release(), state: ["last_check": ago(5), "latest_confirmed": ago(5)]), .confirm)
        XCTAssertEqual(step(release(), state: [:]), .confirm)
        // The last check failed: not installed from memory, and not asked every minute
        XCTAssertEqual(step(release(), state: ["last_check": ago(0.5), "latest_confirmed": ago(5)]), .wait)
        XCTAssertEqual(step(release(), state: ["last_check": ago(1), "latest_confirmed": ago(5)]), .confirm)
        // A clock that was set back
        XCTAssertEqual(step(release(), state: ["last_check": ago(5), "latest_confirmed": ago(-5)]), .confirm)
    }

    func testOneVersionIsTriedOnceADay() {
        func state(_ version: String, _ hours: Double) -> JSONObject {
            ["last_check": ago(0.1), "latest_confirmed": ago(0.1), "auto_attempt": ["version": version, "at": ago(hours)]]
        }
        XCTAssertEqual(step(release(), state: state("4.0", 1)), .wait)
        XCTAssertEqual(step(release(), state: state("4.0", 24)), .install)
        XCTAssertEqual(step(release(), state: state("3.12", 1)), .install, "a newer version is a new try")
    }

    func testNewUsersOnOthersAskedOnce() {
        let none = normalizeSettings([:])
        XCTAssertNil(autoUpdateChoice(none))
        XCTAssertFalse(autoUpdateOn(none))
        XCTAssertEqual(autoUpdateStart(none, usedBefore: false), .turnOn)
        XCTAssertEqual(autoUpdateStart(none, usedBefore: true), .ask)
        for choice in [true, false] {
            let s = normalizeSettings(["auto_update": choice])
            XCTAssertEqual(autoUpdateStart(s, usedBefore: true), .keep)
            XCTAssertEqual(autoUpdateStart(s, usedBefore: false), .keep)
            XCTAssertEqual(autoUpdateOn(s), choice)
        }
        XCTAssertNil(autoUpdateChoice(normalizeSettings(["auto_update": "yes"])))
        XCTAssertFalse(autoUpdateOn(normalizeSettings(["auto_update": true, "update_check": false])))
    }

    /// Not chosen yet survives saving another setting.
    func testUnchosenSurvivesTheFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("s-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var s = normalizeSettings([:])
        s["notifications"] = false
        try saveSettings(s, url)
        XCTAssertNil(autoUpdateChoice(loadSettings(url)))
        s["auto_update"] = false
        try saveSettings(s, url)
        XCTAssertEqual(autoUpdateChoice(loadSettings(url)), false)
    }

    func testUsedBefore() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let paths = Paths(isDev: false, home: home)
        XCTAssertFalse(paths.usedBefore())
        // Claude Code's own folder says nothing about this app
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        XCTAssertFalse(paths.usedBefore())
        try FileManager.default.createDirectory(at: paths.sourcesDir, withIntermediateDirectories: true)
        XCTAssertTrue(paths.usedBefore())
        XCTAssertFalse(Paths(isDev: true, home: home).usedBefore())
    }

    func testOutcome() {
        let noted: JSONObject = ["auto_swap": ["version": "4.0", "from": "3.11", "url": "https://x/v4.0"]]
        XCTAssertNil(autoUpdateOutcome([:], current: "4.0"))
        XCTAssertEqual(autoUpdateOutcome(noted, current: "4.0"), .updated(version: "4.0", from: "3.11", url: "https://x/v4.0"))
        XCTAssertEqual(autoUpdateOutcome(noted, current: "3.11"), .failed(version: "4.0"))
    }

    func testReleaseDate() {
        XCTAssertEqual(parseRelease(["tag_name": "v4.0", "published_at": "2027-03-01T10:00:00Z"])?["published_at"], "2027-03-01T10:00:00Z")
        XCTAssertNil(parseRelease(["tag_name": "v4.0"])?["published_at"])
    }

    func testTextsInBothLanguages() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/strings.json")
        let strings = try Strings(contentsOf: url)
        for key in ["set_auto_update", "set_auto_update_sub", "alert_auto_update_title", "alert_auto_update_body",
                    "btn_auto_update", "btn_auto_update_no", "notif_updated_title", "notif_updated_body"] {
            let (en, nl) = (strings.t(key, "en"), strings.t(key, "nl"))
            XCTAssertNotEqual(en, key); XCTAssertNotEqual(nl, key); XCTAssertNotEqual(en, nl)
        }
    }
}
