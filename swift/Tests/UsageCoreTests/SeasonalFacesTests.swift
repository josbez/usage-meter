import Foundation
import XCTest
@testable import UsageCore

final class SeasonalFacesTests: XCTestCase {
    let amsterdam = TimeZone(identifier: "Europe/Amsterdam")!

    func date(_ iso: String) -> Date { parseDate(iso)! }

    func testHalloweenWindowInLocalTime() {
        // 1 Oct 00:00 through 31 Oct 23:59 Amsterdam (UTC+2 until 25 Oct 2026, then UTC+1)
        XCTAssertNil(activeFaceTheme(date("2026-09-30T21:59:00Z"), timeZone: amsterdam, region: "US"))
        XCTAssertEqual(activeFaceTheme(date("2026-09-30T22:00:00Z"), timeZone: amsterdam, region: "US")?.id, "halloween")
        XCTAssertEqual(activeFaceTheme(date("2026-10-31T22:59:00Z"), timeZone: amsterdam, region: "US")?.id, "halloween")
        XCTAssertNil(activeFaceTheme(date("2026-10-31T23:00:00Z"), timeZone: amsterdam, region: "US"))
        XCTAssertNil(activeFaceTheme(date("2026-06-15T12:00:00Z"), timeZone: amsterdam, region: "US"))
    }

    func testEveryThemeHasSevenFacesAndANameInBothLanguages() {
        let strings = try! Strings(contentsOf: FixtureCase.testsDir
            .appendingPathComponent("../../Resources/strings.json").standardizedFileURL)
        for theme in faceThemes {
            XCTAssertEqual(theme.faces.count, 7, theme.id)
            for lang in ["nl", "en"] {
                XCTAssertNotEqual(strings.t("theme_\(theme.id)", lang), "theme_\(theme.id)", "\(theme.id) \(lang)")
            }
        }
    }

    func testWindowsDontOverlap() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = amsterdam
        var day = cal.date(from: DateComponents(year: 2025, month: 1, day: 1, hour: 12))!
        let end = cal.date(from: DateComponents(year: 2041, month: 1, day: 3))!
        while day < end {
            let p = LocalParts(day, timeZone: amsterdam)
            for region in ["NL", "BE", "US"] {
                let hits = faceThemes.filter { $0.isKnown(in: region) && $0.contains(year: p.year, month: p.month, day: p.day) }.map(\.id)
                // The allowed overlaps: the first one wins
                let allowed = [["valentine", "carnival"]: [2, 14], ["sinterklaas", "christmas"]: [12, 5], ["easter", "kingsday"]: [4, 26]]
                if let when = allowed[hits] {
                    XCTAssertEqual([p.month, p.day], when)
                    XCTAssertEqual(activeFaceTheme(day, timeZone: amsterdam, region: region)?.id, hits[0])
                } else {
                    XCTAssertLessThanOrEqual(hits.count, 1, "\(p.year)-\(p.month)-\(p.day) \(region): \(hits)")
                }
            }
            day = cal.date(byAdding: .day, value: 1, to: day)!
        }
    }

    func testEasterSunday() {
        let want = [2021: [4, 4], 2024: [3, 31], 2025: [4, 20], 2026: [4, 5], 2027: [3, 28],
                    2029: [4, 1], 2038: [4, 25]]
        for (year, day) in want {
            let e = easterSunday(year)
            XCTAssertEqual([e.month, e.day], day, "\(year)")
        }
    }

    /// First and last day per year, and the days around them.
    func testCarnivalAndEasterMoveWithTheYear() {
        let want: [(String, String?)] = [
            // 2021: carnival 14–16 Feb, the first day is Valentine's
            ("2021-02-13", nil), ("2021-02-14", "valentine"), ("2021-02-15", "carnival"),
            ("2021-02-16", "carnival"), ("2021-02-17", nil),
            ("2021-04-01", nil), ("2021-04-02", "easter"), ("2021-04-05", "easter"), ("2021-04-06", nil),
            // 2024, leap year: 11–13 Feb, Valentine's right after
            ("2024-02-10", nil), ("2024-02-11", "carnival"), ("2024-02-13", "carnival"),
            ("2024-02-14", "valentine"), ("2024-02-15", nil),
            ("2024-03-28", nil), ("2024-03-29", "easter"), ("2024-04-01", "easter"), ("2024-04-02", nil),
            // 2027: 7–9 Feb
            ("2027-02-06", nil), ("2027-02-07", "carnival"), ("2027-02-09", "carnival"), ("2027-02-10", nil),
            ("2027-03-25", nil), ("2027-03-26", "easter"), ("2027-03-29", "easter"), ("2027-03-30", nil),
            // 2029: 11–13 Feb
            ("2029-02-10", nil), ("2029-02-11", "carnival"), ("2029-02-13", "carnival"),
            ("2029-02-14", "valentine"), ("2029-02-15", nil),
            ("2029-03-29", nil), ("2029-03-30", "easter"), ("2029-04-02", "easter"), ("2029-04-03", nil),
        ]
        for (day, id) in want {
            XCTAssertEqual(activeFaceTheme(date(day + "T12:00:00Z"), timeZone: amsterdam, region: "US")?.id, id, day)
        }
    }

    /// The third Monday of January, that day only: the 15th through the 21st.
    func testBlueMonday() {
        let days = [2026: 19, 2027: 18, 2028: 17, 2029: 15, 2030: 21, 2036: 21]
        for (year, day) in days {
            for d in 1...31 {
                let theme = activeFaceTheme(date(String(format: "%d-01-%02dT12:00:00Z", year, d)), timeZone: amsterdam, region: "US")
                XCTAssertEqual(theme?.id == "bluemonday", d == day, "\(year)-01-\(d)")
            }
        }
        // Local midnight to midnight, and no other month
        XCTAssertNil(activeFaceTheme(date("2027-01-17T22:59:00Z"), timeZone: amsterdam, region: "US"))
        XCTAssertEqual(activeFaceTheme(date("2027-01-17T23:00:00Z"), timeZone: amsterdam, region: "US")?.id, "bluemonday")
        XCTAssertNil(activeFaceTheme(date("2027-01-18T23:00:00Z"), timeZone: amsterdam, region: "US"))
        XCTAssertNil(activeFaceTheme(date("2027-07-19T12:00:00Z"), timeZone: amsterdam, region: "US"))
    }

    /// King's Day only in the Netherlands, Sinterklaas also in Belgium, summer everywhere.
    func testDutchHolidaysFollowTheRegion() {
        let want: [(String, String?, String?, String?)] = [   // day, NL, BE, US
            ("2027-04-25", nil, nil, nil), ("2027-04-26", "kingsday", nil, nil),
            ("2027-04-27", "kingsday", nil, nil), ("2027-04-28", nil, nil, nil),
            ("2038-04-26", "easter", "easter", "easter"), ("2038-04-27", "kingsday", nil, nil),
            ("2027-06-17", nil, nil, nil), ("2027-06-18", "summer", "summer", "summer"),
            ("2027-06-24", "summer", "summer", "summer"), ("2027-06-25", nil, nil, nil),
            ("2027-11-14", nil, nil, nil), ("2027-11-15", "sinterklaas", "sinterklaas", nil),
            ("2027-12-04", "sinterklaas", "sinterklaas", nil), ("2027-12-05", "sinterklaas", "sinterklaas", "christmas"),
            ("2027-12-06", "christmas", "christmas", "christmas"),
        ]
        for (day, nl, be, us) in want {
            for (region, id) in [("NL" as String?, nl), ("BE", be), ("US", us), (nil, us)] {
                XCTAssertEqual(activeFaceTheme(date(day + "T12:00:00Z"), timeZone: amsterdam, region: region)?.id, id,
                               "\(day) \(region ?? "-")")
            }
        }
    }

    /// An English app on a Dutch Mac shows them too.
    func testDashboardFollowsTheRegionNotTheLanguage() {
        let strings = try! Strings(contentsOf: FixtureCase.testsDir
            .appendingPathComponent("../../Resources/strings.json").standardizedFileURL)
        for lang in ["nl", "en"] {
            for (region, id, face) in [("NL", "kingsday" as String?, "🧡"), ("US", nil, "🚀")] {
                let f = UsageFormatter(strings: strings, now: date("2027-04-27T12:00:00Z"), timeZone: amsterdam, region: region)
                let d = f.dashboardData(limits: [:], settings: normalizeSettings(nil), state: AppState(), lang: lang)
                XCTAssertEqual((d["season_theme"] as? JSONObject)?["id"] as? String, id, "\(lang) \(region)")
                XCTAssertEqual(d["session_face"] as? String, face, "\(lang) \(region)")
            }
        }
    }

    func testThemeDateOnlyMovesTheTheme() {
        let strings = try! Strings(contentsOf: FixtureCase.testsDir
            .appendingPathComponent("../../Resources/strings.json").standardizedFileURL)
        let now = date("2026-06-15T12:00:00Z")
        let f = UsageFormatter(strings: strings, now: now, timeZone: amsterdam, themeDate: date("2027-02-08T12:00:00Z"))
        XCTAssertEqual(f.faceTheme(normalizeSettings(nil))?.id, "carnival")
        XCTAssertEqual(f.now, now)
        let d = f.dashboardData(limits: [:], settings: normalizeSettings(nil), state: AppState(), lang: "en")
        XCTAssertEqual((d["season_theme"] as? JSONObject)?["id"] as? String, "carnival")
    }

    func testWinterAndValentineWindows() {
        let want: [(String, String?)] = [
            ("2026-12-03T23:00:00Z", nil),           // 4 Dec 00:00 local
            ("2026-12-04T22:59:00Z", nil),
            ("2026-12-04T23:00:00Z", "christmas"),   // 5 Dec
            ("2026-12-25T22:59:00Z", "christmas"),
            ("2026-12-25T23:00:00Z", "newyear"),     // 26 Dec
            ("2026-12-31T23:30:00Z", "newyear"),     // 1 Jan, across the year
            ("2027-01-02T22:59:00Z", "newyear"),
            ("2027-01-02T23:00:00Z", nil),           // 3 Jan
            ("2027-02-13T22:59:00Z", nil),
            ("2027-02-13T23:00:00Z", "valentine"),   // 14 Feb, that day only
            ("2027-02-14T22:59:00Z", "valentine"),
            ("2027-02-14T23:00:00Z", nil),
        ]
        for (iso, id) in want {
            XCTAssertEqual(activeFaceTheme(date(iso), timeZone: amsterdam, region: "US")?.id, id, iso)
        }
    }

    func testHalloweenFacesFollowTheThresholds() {
        let halloween = faceThemes.first { $0.id == "halloween" }
        let want = [0: "🎃", 19: "🎃", 20: "🧙", 40: "🧛", 60: "👻", 75: "🧟", 89: "🧟",
                    90: "🪦", 99: "🪦", 100: "💀", 130: "💀"]
        for (pct, face) in want { XCTAssertEqual(faceIcon(pct, theme: halloween), face, "\(pct)") }
        XCTAssertEqual(faceIcon(45), "😅")   // no theme: the usual faces
    }

    func testStatusTitleUsesTheTheme() {
        let halloween = faceThemes.first { $0.id == "halloween" }
        XCTAssertEqual(statusTitle(session: 45, weekly: 82, compact: "2u10m", style: "session", theme: halloween),
                       "🧛 45%")
    }

    func testSettingSwitchesTheThemeOff() {
        let strings = try! Strings(contentsOf: FixtureCase.testsDir
            .appendingPathComponent("../../Resources/strings.json").standardizedFileURL)
        let f = UsageFormatter(strings: strings, now: date("2026-10-30T12:00:00Z"), timeZone: amsterdam)
        XCTAssertEqual(f.faceTheme(normalizeSettings(nil))?.id, "halloween")   // on by default
        XCTAssertNil(f.faceTheme(normalizeSettings(["seasonal_faces": false])))

        let data = f.dashboardData(limits: [:], settings: normalizeSettings(["seasonal_faces": false]),
                                   state: AppState(), lang: "nl")
        XCTAssertEqual((data["season_theme"] as? JSONObject)?["id"] as? String, "halloween")  // switch stays visible
        XCTAssertEqual(data["seasonal_faces"] as? Bool, false)
        XCTAssertEqual(data["session_face"] as? String, "🚀")

        let limits: JSONObject = ["five_hour": ["utilization": 92]]
        let on = f.dashboardData(limits: limits, settings: normalizeSettings(["menubar_icon": "emoji"]),
                                 state: AppState(), lang: "nl")
        XCTAssertEqual(on["session_face"] as? String, "🪦")   // the popover donut follows the theme
        XCTAssertEqual((on["menubar_previews"] as? JSONObject)?["emoji"] as? String, "🪦")
        XCTAssertEqual(strings.t("theme_halloween", "nl"), "Halloween")
        // Every theme has a name and an end date in both languages (settings row)
        for theme in faceThemes {
            for lang in ["nl", "en"] {
                XCTAssertNotEqual(strings.t("theme_\(theme.id)", lang), "theme_\(theme.id)")
                XCTAssertNotEqual(strings.t("theme_\(theme.id)_until", lang), "theme_\(theme.id)_until")
            }
        }
    }

    func testInvalidSettingFallsBackToOn() {
        XCTAssertEqual(normalizeSettings(["seasonal_faces": 1])["seasonal_faces"] as? Bool, true)
        XCTAssertEqual(normalizeSettings(["seasonal_faces": "no"])["seasonal_faces"] as? Bool, true)
    }
}
