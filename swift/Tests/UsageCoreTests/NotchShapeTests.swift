import CoreGraphics
import XCTest
@testable import UsageCore

/// Taak 89 and 91: the shape's top corners bend outwards, and it moves on a spring.
final class NotchShapeTests: XCTestCase {
    let body = CGRect(x: 100, y: 0, width: 300, height: 38)

    func testTopCornersBendOutwards() {
        let p = notchShape(body: body, radius: 12)
        let box = p.boundingBox
        for (a, b) in [(box.minX, 88.0), (box.minY, 0), (box.width, 324), (box.height, 38)] { XCTAssertEqual(a, b, accuracy: 0.001) }
        // Just outside the body at the top edge: filled; in the hollow of the corner: not
        XCTAssertTrue(p.contains(CGPoint(x: 99, y: 37)))
        XCTAssertFalse(p.contains(CGPoint(x: 89, y: 27)))
        XCTAssertTrue(p.contains(CGPoint(x: 401, y: 37)))
        XCTAssertFalse(p.contains(CGPoint(x: 411, y: 27)))
        // Below the top corners nothing sticks out
        XCTAssertFalse(p.contains(CGPoint(x: 99, y: 20)))
    }

    func testBottomCornersStayRound() {
        let p = notchShape(body: body, radius: 12)
        XCTAssertFalse(p.contains(CGPoint(x: 101, y: 1)))
        XCTAssertTrue(p.contains(CGPoint(x: 112, y: 1)))
        XCTAssertTrue(p.contains(CGPoint(x: 250, y: 19)))
    }

    func testRadiusNeverMoreThanHalfTheHeight() {
        let flat = CGRect(x: 0, y: 0, width: 200, height: 10)
        XCTAssertEqual(notchShape(body: flat, radius: 22).boundingBox.width, 210, accuracy: 0.001)
    }

    func testSpringSettlesOnItsTarget() {
        for spring in NotchSpring.variants.values {
            var v = SpringValue(0)
            v.target = 100
            var t = 0.0, peak = 0.0
            while !v.isSettled && t < 5 {
                v.step(1.0 / 120, spring)
                peak = max(peak, v.value)
                t += 1.0 / 120
            }
            XCTAssertTrue(v.isSettled, "\(spring)")
            XCTAssertLessThan(t, 2, "\(spring)")
            // Never further past the target than the panel leaves room for
            XCTAssertLessThanOrEqual(peak - 100, spring.overshoot * 100 + 0.5, "\(spring)")
        }
    }

    func testTheStandardSpringOvershootsALittle() {
        XCTAssertEqual(NotchSpring.variants["calm"]!.overshoot, 0)
        XCTAssertGreaterThan(NotchSpring.standard.overshoot, 0.02)
        XCTAssertLessThan(NotchSpring.standard.overshoot, 0.1)
    }

    func testALateFrameStaysStable() {
        var v = SpringValue(0)
        v.target = 100
        v.step(0.5, .standard)
        XCTAssertLessThan(abs(v.value - 100), 50)
    }
}
