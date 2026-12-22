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

    /// The closed notch is drawn in Swift, the open one by the page: same tokens (taak 88).
    func testNotchTokensMatchTheCSS() throws {
        for (name, c) in [("--notch-bg", NotchToken.bg), ("--notch-text", NotchToken.text), ("--notch-muted", NotchToken.muted)] {
            XCTAssertTrue(cssToken(name) == c, name)
        }
        let numbers: [(String, Double)] = [
            ("--notch-radius-closed", NotchToken.radiusClosed), ("--notch-radius-open", NotchToken.radiusOpen),
            ("--notch-pad-outer", NotchToken.padOuter), ("--notch-pad-inner", NotchToken.padInner),
            ("--notch-gap", NotchToken.gap), ("--notch-ring", NotchToken.ring), ("--notch-ring-stroke", NotchToken.ringStroke),
            ("--notch-text-closed", NotchToken.textClosed), ("--notch-text-moment", NotchToken.textMoment),
            ("--notch-drop", NotchToken.drop), ("--notch-width", NotchToken.width),
            ("--notch-delay-open", NotchToken.hoverDelay), ("--notch-delay-close", NotchToken.closeDelay),
            ("--notch-dur-open", NotchToken.openDuration), ("--notch-dur-moment", NotchToken.momentDuration),
            ("--notch-dur-reset", NotchToken.resetDuration), ("--stress-track", NotchToken.track * 100),
            ("--notch-spring-open-response", NotchToken.springOpenResponse), ("--notch-spring-open-damping", NotchToken.springOpenDamping),
            ("--notch-spring-close-response", NotchToken.springCloseResponse), ("--notch-spring-close-damping", NotchToken.springCloseDamping),
            ("--notch-spring-width-response", NotchToken.springWidthResponse), ("--notch-spring-width-damping", NotchToken.springWidthDamping),
            ("--notch-overshoot-max", NotchToken.overshootMax), ("--notch-flare-extra", NotchToken.flareExtra),
            ("--notch-radius-span", NotchToken.radiusSpan), ("--notch-flare-ease", NotchToken.flareEase), ("--notch-content-fade", NotchToken.contentFade),
            ("--notch-flare-gain", NotchToken.flareGain), ("--notch-content-lift", NotchToken.contentLift),
        ]
        for (name, value) in numbers {
            let re = try NSRegularExpression(pattern: "\\Q\(name)\\E:\\s*([0-9.]+)(px|s|%)?;")
            let s = Self.dashboard
            let m = try XCTUnwrap(re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), name)
            XCTAssertEqual(Double(s[Range(m.range(at: 1), in: s)!])!, value, accuracy: 0.0001, name)
        }
    }
}
