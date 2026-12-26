import Foundation
import XCTest
@testable import UsageCore

/// Taak 88: where the notch is, what it shows, when it moves by itself.
final class NotchTests: FixtureCase {
    let now = Date(timeIntervalSince1970: 1_791_386_000)
    var f: UsageFormatter { UsageFormatter(strings: formatter.strings, now: now, timeZone: TimeZone(identifier: "Europe/Amsterdam")!) }
    let settings = normalizeSettings(["seasonal_faces": false])

    func claude(_ session: Double, week: Double = 35, used: Int? = nil, reached: Bool = false, age: Double = 0) -> JSONObject {
        var d: JSONObject = [
            "five_hour": ["utilization": session, "resets_at": isoString(now + 9600)],
            "seven_day": ["utilization": week, "resets_at": isoString(now + 3 * 86400)],
            "fetched_at": isoString(now - age * 60),
        ]
        if let used {
            d["extra_usage"] = ["is_enabled": true, "used_credits": used, "monthly_limit": 4000, "currency": "EUR",
                                "decimal_places": 2, "spend_limit_reached": reached] as JSONObject
        }
        return d
    }
    func snap(_ d: JSONObject) -> SourceSnapshot { claudeSnapshot(limits: d, now: now) }
    func codex(_ session: Double) -> SourceSnapshot {
        SourceSnapshot(source: UsageSource(id: "codex", tool: "codex", accountLabel: ""),
                       windows: [UsageWindow(id: "primary", kind: .session, utilization: session, resetsAt: now + 3000)],
                       fetchedAt: now, plan: "plus", resetCredits: nil, extras: [:])
    }

    // MARK: Geometry and display

    let screen = CGRect(x: 0, y: 0, width: 2056, height: 1329)
    var geo: NotchGeometry {
        NotchGeometry(screen: screen, left: CGRect(x: 0, y: 1291, width: 918, height: 38),
                      right: CGRect(x: 1138, y: 1291, width: 918, height: 38), safeTop: 38)!
    }

    func testGeometry() {
        XCTAssertEqual(geo.notch, CGRect(x: 918, y: 1291, width: 220, height: 38))
        XCTAssertNil(NotchGeometry(screen: screen, left: nil, right: nil, safeTop: 0))
        XCTAssertEqual(geo.openWidth(closed: 288), 480)
        XCTAssertEqual(geo.openWidth(closed: 520), 520)
        for w in [288.0, 400, 480] { XCTAssertEqual(geo.frame(width: w, below: 24).midX, geo.notch.midX) }
        XCTAssertEqual(geo.frame(width: 480), CGRect(x: 788, y: 1291, width: 480, height: 38))
        XCTAssertEqual(geo.frame(width: 480, below: 24), CGRect(x: 788, y: 1267, width: 480, height: 62))
        XCTAssertEqual(geo.frame(width: 480, below: 200), CGRect(x: 788, y: 1091, width: 480, height: 238))
        // A second screen to the left of the notch screen
        let moved = NotchGeometry(screen: screen.offsetBy(dx: -2056, dy: 100), left: CGRect(x: -2056, y: 0, width: 918, height: 38),
                                  right: CGRect(x: -918, y: 0, width: 918, height: 38), safeTop: 38)!
        XCTAssertEqual(moved.notch, CGRect(x: -1138, y: 1391, width: 220, height: 38))
    }

    /// Taak 105: with room the camera is the middle; a full menu bar takes the right side first.
    func testClosedNotchGivesWayToIcons() {
        func wings(_ l: CGFloat, _ r: CGFloat, room: CGFloat?, line: CGFloat = 0) -> [CGFloat] {
            let w = geo.closedWings(left: l, right: r, room: room, line: line)
            XCTAssertEqual(w.timer, r > 0 && w.right >= r)
            return [w.left, w.right]
        }
        // Room for the wider side, mirrored
        XCTAssertEqual(wings(110, 64, room: 400), [110, 110])
        XCTAssertEqual(wings(60, 90, room: 102), [90, 90])
        XCTAssertEqual(wings(34, 0, room: 46), [34, 34])       // only the ring
        // Less: only as wide as the timer
        XCTAssertEqual(wings(110, 64, room: 121), [110, 64])
        XCTAssertEqual(wings(110, 64, room: 76), [110, 64])
        // Full, or not known: it ends at the camera, and the left side doesn't grow
        XCTAssertEqual(wings(110, 64, room: 75), [110, 0])
        XCTAssertEqual(wings(110, 64, room: 0), [110, 0])
        XCTAssertEqual(wings(110, 64, room: nil), [110, 0])
        XCTAssertEqual(wings(34, 0, room: 20), [34, 0])
        // Icons left of the camera too: only the camera
        XCTAssertEqual(wings(110, 64, room: -221), [0, 0])
        XCTAssertFalse(geo.closedWings(left: 110, right: 64, room: -221).numbers)
        // A long line below needs its width on both sides of the camera
        XCTAssertEqual(wings(34, 0, room: 400, line: 310), [45, 45])
        XCTAssertEqual(wings(110, 64, room: nil, line: 200), [110, 0])
    }

    /// Measured on macOS 27.2: "«" opened puts the hidden icons left of the camera, and the
    /// empty item left of those. The bar was full (nil) before, so the numbers go at once.
    func testNumbersGiveWayWhenIconsComeLeftOfTheCamera() {
        let item = CGRect(x: 652, y: 1290, width: 16, height: 39)
        let room = geo.roomRight(item: item, itemScreen: screen)
        let full = geo.closedWings(left: 110, right: 64, room: nil), open = geo.closedWings(left: 110, right: 64, room: room)
        XCTAssertEqual([full.left, full.right], [110, 0])
        XCTAssertEqual([open.left, open.right], [0, 0])
        XCTAssertFalse(open.numbers || open.timer)
        XCTAssertTrue(full.givesWay(to: open))
        XCTAssertFalse(open.givesWay(to: full))   // back after a while
        XCTAssertFalse(full.givesWay(to: full))
    }

    /// Never over an icon, whatever the room.
    func testClosedNotchNeverReachesPastTheRoom() {
        for room in stride(from: CGFloat(-300), through: 300, by: 1) {
            let w = geo.closedWings(left: 110, right: 64, room: room)
            XCTAssertLessThanOrEqual(w.right, max(0, room), "\(room)")
            let body = geo.frame(width: geo.notch.width + w.left + w.right, shift: w.shift)
            XCTAssertEqual(body.minX, geo.notch.minX - w.left, accuracy: 0.001)
            XCTAssertEqual(body.maxX, geo.notch.maxX + w.right, accuracy: 0.001)
        }
    }

    /// Measured on macOS 27.2 with a 16 pt wide empty item.
    func testRoomFromTheEmptyItem() {
        let item = CGRect(x: 1501, y: 1290, width: 16, height: 39)
        XCTAssertEqual(geo.roomRight(item: item, itemScreen: screen), 379)
        // The active bar is on another screen: the same icons, so the same distance from its right edge
        let other = CGRect(x: 2056, y: 0, width: 2560, height: 1440)
        XCTAssertEqual(geo.roomRight(item: CGRect(x: 4061, y: 1410, width: 16, height: 30), itemScreen: other), 379)
        XCTAssertNil(geo.roomRight(item: nil, itemScreen: screen))
    }

    func testMenuBarTakesOverWithoutNotch() {
        let notch = normalizeSettings(["display": "notch"])
        XCTAssertEqual(displayTarget(notch, hasNotch: true), .notch)
        XCTAssertEqual(displayTarget(notch, hasNotch: false), .menubar)
        XCTAssertEqual(displayTarget(settings, hasNotch: true), .menubar)          // nothing changes by itself
        XCTAssertEqual(normalizeSettings(["display": "x", "notch_color": 3])["display"] as? String, "menubar")
        XCTAssertEqual(normalizeSettings(["notch_color": 3])["notch_color"] as? String, "stress")
    }

    func testSettingsRowOnlyWithANotchOrToUndo() {
        var state = AppState()
        XCTAssertEqual(f.notchSettings(settings, state: state, lang: "en")["available"] as? Bool, false)
        let away = f.notchSettings(normalizeSettings(["display": "notch"]), state: state, lang: "en")
        XCTAssertEqual(away["available"] as? Bool, true)
        XCTAssertEqual(away["note"] as? String, "No notch on this screen: shown in the menu bar")
        state.hasNotch = true
        XCTAssertEqual(f.notchSettings(settings, state: state, lang: "en")["note"] as? String, "")
        state.otherNotchApp = "Boring Notch"
        XCTAssertTrue((f.notchSettings(settings, state: state, lang: "nl")["note"] as! String).hasPrefix("Boring Notch"))
    }

    // MARK: Full screen (window lists as measured on macOS 27)

    func testFullScreen() {
        let zoomed = ScreenWindow(layer: 0, bounds: CGRect(x: 0, y: 39, width: 2056, height: 1290))
        let icons = ScreenWindow(layer: -2147483603, bounds: screen)
        let wallpaper = ScreenWindow(layer: -2147483624, bounds: screen)
        let menubar = ScreenWindow(layer: 24, bounds: CGRect(x: 0, y: 0, width: 2056, height: 39))
        func full(_ w: [ScreenWindow], marker: Bool) -> Bool {
            isFullScreen(w, screen: screen, menuBarHeight: 39, markerVisible: marker)
        }
        XCTAssertFalse(full([menubar, zoomed, icons, wallpaper], marker: true))   // zoomed: same frame
        XCTAssertFalse(full([menubar, zoomed, wallpaper], marker: true))          // desktop icons off, Finder restarting
        XCTAssertTrue(full([menubar, zoomed, wallpaper], marker: false))
        XCTAssertFalse(full([menubar, wallpaper], marker: false))                 // nothing covers the screen
        // Split View; two windows side by side on the desktop are not
        let halves = [ScreenWindow(layer: 0, bounds: CGRect(x: 0, y: 39, width: 1023, height: 1290)),
                      ScreenWindow(layer: 0, bounds: CGRect(x: 1033, y: 39, width: 1023, height: 1290)), wallpaper]
        XCTAssertTrue(full(halves, marker: false))
        XCTAssertFalse(full(halves, marker: true))
        // A full-screen app on another screen
        XCTAssertFalse(full([ScreenWindow(layer: 0, bounds: CGRect(x: 2056, y: 0, width: 1920, height: 1080)), icons], marker: true))
    }

    // MARK: Closed

    func testClosedStyles() {
        let c = f.notchContent(limits: claude(26), others: [], settings: settings, lang: "en")
        XCTAssertEqual([c.main, c.week, c.timer], ["26%", " / 35%", "2h40m"])
        XCTAssertNil(c.face)
        XCTAssertEqual(c.tone, .stress(26))
        XCTAssertEqual(c.label, "Claude, 26%, session · resets in 2h 40m, week 35%")
        let s = f.notchContent(limits: claude(26), others: [], settings: normalizeSettings(["menubar_style": "session"]), lang: "en")
        XCTAssertEqual([s.main, s.week, s.timer], ["26%", "", ""])
        // Number hidden: only the ring
        let i = f.notchContent(limits: claude(26), others: [], settings: normalizeSettings(["menubar_style": "emoji"]), lang: "en")
        XCTAssertEqual([i.main, i.week, i.timer], ["", "", ""])
        let e = f.notchContent(limits: claude(41), others: [], settings: normalizeSettings(["menubar_icon": "emoji", "seasonal_faces": false]), lang: "en")
        XCTAssertEqual(e.face, "😅")
    }

    func testClosedShowsTheTightestSource() {
        let c = f.notchContent(limits: claude(26), others: [codex(88)], settings: settings, lang: "en")
        XCTAssertEqual(c.sourceId, "codex")
        XCTAssertEqual([c.main, c.week], ["88%", ""])   // no week reported: nothing made up
    }

    func testStaleNoDataAndExtra() {
        let old = f.notchContent(limits: claude(41, age: 60), others: [], settings: settings, lang: "en")
        XCTAssertEqual(old.tone, .muted)
        XCTAssertEqual([old.main, old.timer], ["41%", ""])
        let none = f.notchContent(limits: [:], others: [], settings: settings, lang: "en")
        XCTAssertEqual([none.main, none.week, none.timer], ["—", "", ""])
        XCTAssertEqual(none.fraction, 0)
        XCTAssertEqual(f.notchTone(snap(claude(100, used: 40)), settings: settings), .extra)
        XCTAssertEqual(f.notchTone(snap(claude(100, used: 4000, reached: true)), settings: settings), .neutral)
        XCTAssertEqual(f.notchTone(snap(claude(99, used: 40)), settings: settings), .stress(99))
        XCTAssertTrue(NotchTone.extra.rgb(mono: false) == stressStops[1])
        XCTAssertTrue(NotchTone.stress(80).rgb(mono: true) == NotchToken.text)
        // Closed (taak 90): grey below 50%, colour from 50% on; mono stays white
        for p in [0, 37, 49] {
            XCTAssertTrue(NotchTone.stress(p).closedRGB(mono: false) == NotchToken.muted)
            XCTAssertTrue(NotchTone.stress(p).rgb(mono: false) == stressColor(Double(p)))
            XCTAssertTrue(NotchTone.stress(p).closedRGB(mono: true) == NotchToken.text)
        }
        for p in [50, 91, 100] { XCTAssertTrue(NotchTone.stress(p).closedRGB(mono: false) == stressColor(Double(p))) }
        XCTAssertTrue(NotchTone.extra.closedRGB(mono: false) == stressStops[1])
    }

    func testOpenData() {
        let d = f.notchData(limits: claude(41), others: [codex(88)], settings: settings, state: AppState(), lang: "en")
        let cards = d["sources"] as! [JSONObject]
        XCTAssertEqual(cards.map { $0["tone"] as? String }, ["stress", "stress"])
        XCTAssertEqual(cards.map { $0["id"] as? String }, ["claude-desktop", "codex"])
        let none = f.notchData(limits: [:], others: [], settings: settings, state: AppState(), lang: "en")["sources"] as! [JSONObject]
        XCTAssertEqual(none.first?["id"] as? String, emptySourceId)
    }

    // MARK: Moments

    func run(_ steps: [(JSONObject, [NotchAlert])], shown: String? = "claude-desktop") -> [[String]] {
        var m = NotchMoments()
        return steps.map { m.after(snap($0.0), alerts: $0.1, shownId: shown, formatter: f, lang: "en").map(\.text) }
    }

    func testThresholdMoments() {
        let s80 = NotchAlert(window: .session, threshold: 80), w90 = NotchAlert(window: .weekly, threshold: 90)
        XCTAssertEqual(run([(claude(74), []), (claude(80), [s80]), (claude(82), [])]), [[], ["80% · resets in 2h 40m"], []])
        XCTAssertEqual(run([(claude(10, week: 90), [w90])]).first?.first?.hasPrefix("week 90% · resets "), true)
        XCTAssertEqual(run([(claude(80), [s80])], shown: "codex"), [["Claude 80%"]])
        XCTAssertEqual(run([(claude(10, week: 91), [w90])], shown: "codex"), [["Claude week 91%"]])
    }

    func testFullOnceAndNeverOnStart() {
        XCTAssertEqual(run([(claude(100), []), (claude(100), [])]), [[], []])
        XCTAssertEqual(run([(claude(97), []), (claude(100), []), (claude(100), [])]), [[], ["100% · resets in 2h 40m"], []])
        // 70 → 100: threshold and full in one fetch is one moment
        XCTAssertEqual(run([(claude(70), []), (claude(100), [NotchAlert(window: .session, threshold: 95)])])[1].count, 1)
    }

    func testExtraUsageMoments() {
        let steps = run([(claude(97, used: 0), []), (claude(100, used: 0), []), (claude(100, used: 40), []),
                         (claude(100, used: 900), []), (claude(100, used: 4000, reached: true), []), (claude(100, used: 4000, reached: true), [])])
        XCTAssertEqual(steps, [[], ["100% · resets in 2h 40m"], ["Extra usage · €0.40 of €40.00"], [], ["Monthly cap reached"], []])
        // Already running when the app starts: silent
        XCTAssertEqual(run([(claude(100, used: 40), []), (claude(100, used: 90), [])]), [[], []])
        // A new full window announces it again
        XCTAssertEqual(run([(claude(100, used: 40), []), (claude(5, used: 40), []), (claude(100, used: 90), [])])[2], ["Extra usage · €0.90 of €40.00"])
    }

    func testResetsShareOneLine() {
        let reset = NotchAlert(window: .session, threshold: nil)
        var m = NotchMoments()
        let a = m.after(snap(claude(0)), alerts: [reset], shownId: nil, formatter: f, lang: "en")
        let b = m.after(codex(0), alerts: [reset], shownId: nil, formatter: f, lang: "en")
        XCTAssertEqual(a.map(\.text), ["Claude: you can carry on"])
        XCTAssertEqual(a[0].duration, NotchToken.resetDuration)
        let q = queueMoment(b[0], in: queueMoment(a[0], in: [], formatter: f, lang: "en"), formatter: f, lang: "en")
        XCTAssertEqual(q.map(\.text), ["Claude, ChatGPT: you can carry on"])
    }

    // MARK: Contrast on black (WCAG 2.2 AA)

    func testTextContrast() {
        func lum(_ c: RGB) -> Double {
            func ch(_ v: Int) -> Double { let x = Double(v) / 255; return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
            return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b)
        }
        let all = (0...100).map { stressColor(Double($0)) } + [NotchToken.text, NotchToken.muted]
        for c in all { XCTAssertGreaterThanOrEqual((lum(c) + 0.05) / (lum(NotchToken.bg) + 0.05), 4.5, "\(c)") }
    }
}
