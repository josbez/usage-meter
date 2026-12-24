import XCTest
@testable import UsageCore

final class MenubarIconHidingTests: XCTestCase {
    private let off = normalizeSettings(["show_menubar": false])

    func testNeverInvisible() {
        XCTAssertTrue(menubarIconHidden(off, widgets: .placed(1)))
        XCTAssertTrue(menubarIconHidden(off, widgets: .unknown))      // just started: no flash
        XCTAssertFalse(menubarIconHidden(off, widgets: .placed(0)))
        XCTAssertFalse(menubarIconHidden(off, widgets: .failed))
        XCTAssertFalse(menubarIconHidden(off, widgets: .unsupported))
        for w in [WidgetPresence.unknown, .failed, .unsupported, .placed(0), .placed(3)] {
            XCTAssertFalse(menubarIconHidden(normalizeSettings(nil), widgets: w))
        }
    }

    func testTheIconComesBackOnlyWhenTheLastWidgetIsGone() {
        XCTAssertTrue(menubarIconMustReturn(off, widgets: .placed(0)))
        XCTAssertFalse(menubarIconMustReturn(off, widgets: .placed(1)))
        XCTAssertFalse(menubarIconMustReturn(off, widgets: .failed))
        XCTAssertFalse(menubarIconMustReturn(normalizeSettings(nil), widgets: .placed(0)))
    }

    func testSettingIsCleaned() {
        XCTAssertEqual(normalizeSettings(["show_menubar": "no"])["show_menubar"] as? Bool, true)
        XCTAssertEqual(off["show_menubar"] as? Bool, false)
    }

    func testSettingsRow() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/strings.json")
        let f = UsageFormatter(strings: try Strings(contentsOf: url.standardizedFileURL))
        var state = AppState()
        func row(_ s: JSONObject) -> JSONObject { f.showMenubarSettings(s, state: state, lang: "en") }
        let on = normalizeSettings(nil)
        XCTAssertEqual(row(on)["available"] as? Bool, false)          // no widget in this build
        state.widgets = .placed(0)
        XCTAssertEqual(row(on)["available"] as? Bool, true)
        XCTAssertEqual(row(on)["enabled"] as? Bool, false)
        XCTAssertTrue((row(on)["note"] as! String).hasPrefix("Add the Usage Meter widget first"))
        state.widgets = .placed(1)
        XCTAssertEqual(row(on)["enabled"] as? Bool, true)
        XCTAssertTrue((row(on)["note"] as! String).hasPrefix("Off:"))
        state.widgets = .failed
        XCTAssertEqual(row(off)["enabled"] as? Bool, true)            // back on is always possible
        XCTAssertEqual(row(normalizeSettings(["display": "notch"]))["available"] as? Bool, false)
    }
}
