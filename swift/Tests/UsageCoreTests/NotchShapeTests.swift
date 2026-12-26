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

    func testFlareWidensOnlyTheTop() {
        let p = notchShape(body: body, radius: 12, flare: 20)
        XCTAssertEqual(p.boundingBox.width, 340, accuracy: 0.001)   // any flare the shape is given
        XCTAssertTrue(p.contains(CGPoint(x: 112, y: 1)))   // bottom corners unchanged
    }

    /// Taak 105: ending at the camera, nothing lies over the icon beside it.
    func testNoCornerOnTheRightWhenItEndsAtTheCamera() {
        let box = notchShape(body: body, radius: 12, flareRight: 0).boundingBox
        XCTAssertEqual(box.minX, 88, accuracy: 0.001)
        XCTAssertEqual(box.maxX, 400, accuracy: 0.001)
    }

    func testSpringsSettleOnTheirTarget() {
        for spring in [NotchSpring.open, .close, .width] {
            var v = SpringValue(38)
            v.target = 201
            var t = 0.0, peak = 0.0
            while !v.isSettled && t < 5 {
                v.step(1.0 / 120, spring)
                peak = max(peak, v.value)
                t += 1.0 / 120
            }
            XCTAssertTrue(v.isSettled, "\(spring)")
            XCTAssertLessThan(t, 1, "\(spring)")
            XCTAssertLessThanOrEqual(peak - 201, spring.overshoot * 163 + 0.5, "\(spring)")
        }
    }

    /// Closing must never dip above the menu bar line (the designers' main finding)
    func testClosingNeverUndershoots() {
        var v = SpringValue(549)
        v.target = 38
        var low = 549.0
        for _ in 0..<240 { v.step(1.0 / 120, .close); low = min(low, v.value) }
        XCTAssertGreaterThanOrEqual(low, 37.9)
    }

    func testOpeningBouncesALittle() {
        XCTAssertGreaterThan(NotchSpring.open.overshoot, 0.01)
        XCTAssertLessThan(NotchSpring.open.overshoot, 0.05)
    }

    func testOvershootIsCappedSoftly() {
        XCTAssertEqual(softOvershoot(150, target: 201, from: 38), 150)
        XCTAssertEqual(softOvershoot(205, target: 201, from: 38), 201 + 10 * tanh(0.4), accuracy: 0.001)
        XCTAssertLessThan(softOvershoot(260, target: 201, from: 38), 211)
        XCTAssertGreaterThan(softOvershoot(20, target: 38, from: 201), 28)
    }

    func testRadiusFollowsTheHeight() {
        XCTAssertEqual(notchRadius(below: 0, closedBelow: 0, openBelow: 163), 12)
        XCTAssertEqual(notchRadius(below: 163, closedBelow: 0, openBelow: 163), 22)
        XCTAssertEqual(notchRadius(below: 60, closedBelow: 0, openBelow: 163), 17)
        XCTAssertEqual(notchRadius(below: 300, closedBelow: 0, openBelow: 163), 22)
    }

    /// Opening a source's detail (163 to 511 below) must not make the corners jump (task 93)
    func testTallerPageKeepsTheRadius() {
        XCTAssertEqual(notchRadius(below: 163, closedBelow: 0, openBelow: 511), 22)
    }

    /// Fully alpha always (dt large), with the direction rules
    func testContentLandsLateAndLeavesEarly() {
        XCTAssertEqual(contentAlpha(progress: 0.25, opening: true, now: 0, dt: 1), 0)
        XCTAssertEqual(contentAlpha(progress: 0.8, opening: true, now: 0, dt: 1), 1)
        XCTAssertEqual(contentAlpha(progress: 0.5, opening: false, now: 1, dt: 1), 0)
        // Never back: a resize while open keeps the page shown
        XCTAssertEqual(contentAlpha(progress: 0.3, opening: true, now: 1, dt: 1), 1)
    }

    /// A move that turns around halfway: no jump in one frame (task 93)
    func testContentNeverJumps() {
        let frame = 1.0 / 120
        let a = contentAlpha(progress: 0.6, opening: false, now: 0.64, dt: frame)
        XCTAssertLessThanOrEqual(abs(a - 0.64), frame / NotchToken.contentFade + 1e-9)
        let b = contentAlpha(progress: 0.6, opening: true, now: 0.17, dt: frame)
        XCTAssertLessThanOrEqual(abs(b - 0.17), frame / NotchToken.contentFade + 1e-9)
    }

    func testFlareNeverBelowTheRadius() {
        XCTAssertGreaterThan(NotchToken.flareExtra, 0)
    }

    func testALateFrameStaysStable() {
        var v = SpringValue(0)
        v.target = 100
        v.step(0.5, .open)
        XCTAssertLessThan(abs(v.value - 100), 50)
    }
}
