import Foundation
import XCTest
@testable import UsageCore

/// Taak 70: the swap script restarts the app, checks it runs, retries, falls back to `open`.
final class SwapScriptTests: XCTestCase {
    let s = SwapScript.text

    func testKickstartThenWaitsForProcess() {
        XCTAssertTrue(s.contains("launchctl kickstart -k"))
        XCTAssertTrue(s.contains("pid = [0-9]+"))
        XCTAssertTrue(s.contains("pgrep"))
        XCTAssertTrue(s.contains("i < 20; i++"), "wait is bounded (~10 s)")
    }

    func testRetryAndOpenFallbackAreLogged() {
        XCTAssertEqual(s.components(separatedBy: "launchctl kickstart -k").count - 1, 2, "kickstart + one retry")
        XCTAssertTrue(s.contains("restart retried"))
        XCTAssertTrue(s.contains("restart via open"))
        let retry = s.range(of: "restart retried")!.lowerBound
        let open = s.range(of: "restart via open")!.lowerBound
        XCTAssertLessThan(retry, open)
    }

    func testEveryRestartCommandHasATimeout() {
        XCTAssertTrue(s.contains("run_limited 10 /bin/launchctl kickstart"))
        XCTAssertTrue(s.contains("run_limited 10 /usr/bin/open"))
        XCTAssertFalse(s.contains("\n    /bin/launchctl kickstart"), "no unguarded kickstart")
        XCTAssertFalse(s.contains("\n    /usr/bin/open "), "no unguarded open")
        XCTAssertTrue(s.contains("kill -9"))
    }

    func testNonLaunchAgentPathStillOpens() {
        XCTAssertTrue(s.contains("else\n    run_limited 10 /usr/bin/open \"$TARGET\""))
    }

    /// Taak 83: the old widget extension stops after the swap, before the restart.
    func testStopsOldWidgetExtension() {
        let stop = s.range(of: "pkill -f \"$TARGET/Contents/PlugIns/UsageMeterWidget.appex/\"")
        XCTAssertNotNil(stop)
        XCTAssertLessThan(s.range(of: "new version installed")!.lowerBound, stop!.lowerBound)
        XCTAssertLessThan(stop!.lowerBound, s.range(of: "launchctl kickstart -k")!.lowerBound)
    }

    func testTestHookPresent() {
        XCTAssertTrue(s.contains(SwapScript.failFirstKickstartArg))
    }

    func testSyntaxIsValidBash() throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("swap-\(UUID().uuidString).sh")
        try s.write(to: f, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: f) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-n", f.path]
        try p.run(); p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)
    }
}
