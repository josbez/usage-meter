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

    /// A token's value in the light `:root` and in the dark one (the light value when dark has none).
    private func values(_ name: String, _ pattern: String) throws -> (light: String, dark: String) {
        let s = Self.dashboard
        let split = try XCTUnwrap(s.range(of: "@media (prefers-color-scheme: dark)"))
        let re = try NSRegularExpression(pattern: "\\Q\(name)\\E:\\s*\(pattern)")
        func first(_ part: Substring) -> String? {
            let t = String(part)
            return re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)).map { String(t[Range($0.range(at: 1), in: t)!]) }
        }
        let light = try XCTUnwrap(first(s[..<split.lowerBound]), name)
        return (light, first(s[split.lowerBound...].prefix(1500)) ?? light)
    }

    /// Every text colour on every tint it can sit on, read from the page's own tokens (taak 96).
    func testTextOnTintedCards() throws {
        func rgb(_ hex: String) -> RGB { let v = Int(hex, radix: 16)!; return ((v >> 16) & 255, (v >> 8) & 255, v & 255) }
        let hex = "#([0-9A-Fa-f]{6})", pct = "([0-9.]+)%"
        let card = try values("--card-bg", hex), muted = try values("--muted", hex), text = try values("--text", hex)
        let tint = try values("--stress-tint", pct)
        XCTAssertEqual(Double(tint.light)! / 100, stressTint(dark: false))
        XCTAssertEqual(Double(tint.dark)! / 100, stressTint(dark: true))
        XCTAssertNotEqual(card.light, card.dark)
        let tints = [Double(try values("--notch-tint", pct).light)! / 100, Double(try values("--notch-tint-hover", pct).light)! / 100]
        for p in 0...100 {
            let c = stressColor(p)
            for (bg, t, colours) in [(card.light, tint.light, [muted.light, text.light]), (card.dark, tint.dark, [muted.dark, text.dark])] {
                let on = mixRGB(c, rgb(bg), Double(t)! / 100)
                for f in colours { XCTAssertGreaterThanOrEqual(contrastRatio(rgb(f), on), 4.5, "\(f) on \(bg) at \(p)%") }
            }
            // The notch: the number in its own colour too
            for t in tints {
                let on = mixRGB(c, NotchToken.bg, t)
                for f in [c, NotchToken.text, NotchToken.muted] {
                    XCTAssertGreaterThanOrEqual(contrastRatio(f, on), 4.5, "\(f) in the notch, tint \(t) at \(p)%")
                }
            }
        }
        // Mono: white, on a white tint
        for t in tints { XCTAssertGreaterThanOrEqual(contrastRatio(NotchToken.muted, mixRGB(NotchToken.text, NotchToken.bg, t)), 4.5, "mono \(t)") }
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
