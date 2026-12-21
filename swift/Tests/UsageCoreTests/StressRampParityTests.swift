import Foundation
import JavaScriptCore
import XCTest
@testable import UsageCore

/// The stress ramp exists twice: StressColor.swift (widget, notifications, menu
/// bar ring, notch) and dev/dashboard.html (popover). Run the popover's own JS
/// and compare, so the two can never drift (taak 87).
final class StressRampParityTests: XCTestCase {
    static let dashboard: String = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../dev/dashboard.html").standardizedFileURL
        return try! String(contentsOf: url, encoding: .utf8)
    }()

    func cssToken(_ name: String) -> RGB {
        let re = try! NSRegularExpression(pattern: "\(name):\\s*#([0-9A-Fa-f]{6})")
        let s = Self.dashboard
        let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s))!
        let hex = Int(s[Range(m.range(at: 1), in: s)!], radix: 16)!
        return ((hex >> 16) & 255, (hex >> 8) & 255, hex & 255)
    }

    func testStopsMatchTheCSSTokens() {
        for (i, name) in ["--stress-low", "--stress-mid", "--stress-high"].enumerated() {
            XCTAssertTrue(cssToken(name) == stressStops[i], name)
        }
    }

    func testSwiftAndPopoverJSGiveTheSameColour() throws {
        let s = Self.dashboard
        let begin = try XCTUnwrap(s.range(of: "// stress-ramp:begin"))
        let end = try XCTUnwrap(s.range(of: "// stress-ramp:end"))
        let ctx = try XCTUnwrap(JSContext())
        ctx.evaluateScript(String(s[begin.upperBound..<end.lowerBound]))
        XCTAssertNil(ctx.exception, "\(String(describing: ctx.exception))")
        let stops = stressStops.map { "[\($0.r), \($0.g), \($0.b)]" }.joined(separator: ", ")
        var pct = -5.0
        while pct <= 105 {
            let js = ctx.evaluateScript("stressRamp(\(pct), \(stops)).join(',')")!.toString()!
            let c = stressColor(pct)
            XCTAssertEqual(js, "\(c.r),\(c.g),\(c.b)", "pct \(pct)")
            pct += 0.25
        }
    }

    func testAnchorsAndNoOlive() {
        XCTAssertTrue(stressColor(0) == stressStops[0])
        XCTAssertTrue(stressColor(50) == stressStops[1])
        XCTAssertTrue(stressColor(100) == stressStops[2])
        // The old RGB blend gave (151, 159, 37) at 25%: grey-olive, saturation ~0.62.
        // Every step of the green half must stay as saturated as its two ends.
        for p in stride(from: 0, through: 50, by: 1) {
            let hsl = rgbToHSL(stressColor(p))
            XCTAssertGreaterThanOrEqual(hsl.s, rgbToHSL(stressStops[0]).s - 0.01, "pct \(p)")
        }
    }
}
