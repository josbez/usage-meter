import XCTest
@testable import UsageCore

final class LogFileTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func mode(_ url: URL) throws -> Int {
        try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
    }

    func testOnlyTheUserCanReadTheLog() throws {
        let log = dir.appendingPathComponent("a.log")
        appendToLog(Data("one\n".utf8), at: log, maxBytes: 5)
        XCTAssertEqual(try mode(log), 0o600)
        appendToLog(Data("two\n".utf8), at: log, maxBytes: 5)
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "one\ntwo\n")
        // Past the limit: a new file, just as closed
        appendToLog(Data("three\n".utf8), at: log, maxBytes: 5)
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "three\n")
        XCTAssertEqual(try mode(log), 0o600)
        XCTAssertEqual(try mode(log.appendingPathExtension("1")), 0o600)
    }

    func testAnOlderLogIsClosed() throws {
        let log = dir.appendingPathComponent("a.log"), old = log.appendingPathExtension("1")
        for f in [log, old] { FileManager.default.createFile(atPath: f.path, contents: Data(), attributes: [.posixPermissions: 0o644]) }
        restrictLog(at: log)
        XCTAssertEqual(try mode(log), 0o600)
        XCTAssertEqual(try mode(old), 0o600)
    }

    func testAnUnknownShapeIsLoggedWithoutValues() {
        let text = shapeText(["owner": "someone@example.com", "n": 3, "none": NSNull(),
                              "list": [["id": "secret-id", "deep": ["x": "y"]]]] as JSONObject)
        XCTAssertEqual(text, "{list: list(1) of object, n: number, none: null, owner: text}")
        XCTAssertEqual(shapeText([["id": "secret-id"]]), "list(1) of {id: text}")
        XCTAssertEqual(shapeText("secret"), "text")
    }
}
