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

    /// Runs the script in a folder of its own: PID and label don't exist, `open` finds no app to start.
    private func swap(locked: Bool) throws -> (content: String?, backup: Bool, log: String) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("swap-\(UUID().uuidString)")
        let apps = root.appendingPathComponent("apps"), work = root.appendingPathComponent("work")
        let target = apps.appendingPathComponent("Nothing.bundle-test"), new = work.appendingPathComponent("Nothing.bundle-test")
        for (dir, text) in [(target, "old"), (new, "new")] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try text.write(to: dir.appendingPathComponent("version"), atomically: true, encoding: .utf8)
        }
        let script = work.appendingPathComponent("swap.sh"), log = root.appendingPathComponent("log")
        // The restart part is for a real app: stop before it
        let part = s.components(separatedBy: "if /bin/launchctl print").first!
        try part.write(to: script, atomically: true, encoding: .utf8)
        if locked { try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: apps.path) }
        defer {
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: apps.path)
            try? fm.removeItem(at: root)
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [script.path, "999999", target.path, new.path, "test.none", log.path]
        p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        return (try? String(contentsOf: target.appendingPathComponent("version"), encoding: .utf8),
                fm.fileExists(atPath: target.path + ".previous"), (try? String(contentsOf: log, encoding: .utf8)) ?? "")
    }

    func testReplacesTheApp() throws {
        let r = try swap(locked: false)
        XCTAssertEqual(r.content, "new")
        XCTAssertFalse(r.backup)
        XCTAssertTrue(r.log.contains("new version installed"))
    }

    /// Without the right to move the old app it must stay as it is, not be removed.
    func testKeepsTheAppItCannotMove() throws {
        let r = try swap(locked: true)
        XCTAssertEqual(r.content, "old")
        XCTAssertTrue(r.log.contains("old version kept"))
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
