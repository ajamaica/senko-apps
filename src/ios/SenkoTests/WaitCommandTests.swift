import XCTest
@testable import Senko

final class WaitCommandTests: XCTestCase {
    private func ok(_ a: String...) throws -> WaitCommand.Request { try WaitCommand.parse(a).get() }
    private func invalid(_ a: String..., file: StaticString = #filePath, line: UInt = #line) -> WaitCommand.ParseError {
        guard case .failure(let e) = WaitCommand.parse(a) else { XCTFail("expected invalid: \(a)", file: file, line: line); return .init(message: "") }
        return e
    }

    func testDurations() {
        XCTAssertEqual(WaitCommand.parseDuration("30s"), 30)
        XCTAssertEqual(WaitCommand.parseDuration("90m"), 5400)
        XCTAssertEqual(WaitCommand.parseDuration("1d12h"), 129_600)
        XCTAssertEqual(WaitCommand.parseDuration("2H"), 7200)
        for bad in ["", "10", "5x", "0m", "-5m", "99999999999999999999d"] { XCTAssertNil(WaitCommand.parseDuration(bad), bad) }
    }

    func testInParsesAndBounds() throws {
        XCTAssertEqual(try ok("in", "10m", "--note", "check PR"), .wait(seconds: 600, note: "check PR"))
        XCTAssertEqual(try ok("--compact", "in", "10m", "--note=check PR", "-q"), .wait(seconds: 600, note: "check PR"))
        _ = invalid("in", "29s", "--note", "x")
        _ = invalid("in", "8d", "--note", "x")
        _ = invalid("in", "10m")
        _ = invalid("in", "--note", "x")
        _ = invalid("in", "10m", "--note", "   ")
        _ = invalid("in", "10m", "--note", String(repeating: "x", count: 201))
    }

    func testWatchParsesAndBounds() throws {
        XCTAssertEqual(try ok("watch", "--every", "10m", "--for", "6h", "--until", "gh pr view 12 | grep -q APPROVED", "--note", "PR 12 approved"),
                       .watch(every: 600, span: 21_600, until: "gh pr view 12 | grep -q APPROVED", note: "PR 12 approved"))
        _ = invalid("watch", "--every", "4m", "--for", "1h", "--until", "true", "--note", "x")
        _ = invalid("watch", "--every", "25h", "--for", "2d", "--until", "true", "--note", "x")
        _ = invalid("watch", "--every", "10m", "--for", "5m", "--until", "true", "--note", "x")
        _ = invalid("watch", "--every", "10m", "--for", "8d", "--until", "true", "--note", "x")
        _ = invalid("watch", "--every", "10m", "--for", "1h", "--note", "x")
        _ = invalid("watch", "--every", "10m", "--for", "1h", "--until", " ", "--note", "x")
    }

    func testListAndCancel() throws {
        XCTAssertEqual(try ok("list"), .list)
        XCTAssertEqual(try ok("cancel", "w_abc123"), .cancel(id: "w_abc123"))
        XCTAssertEqual(try ok("cancel", "--all"), .cancel(id: nil))
        _ = invalid("cancel")
    }

    func testUnknownsAndHelp() {
        XCTAssertTrue(invalid().showHelp)
        XCTAssertTrue(invalid("sleep", "5m").showHelp)
        _ = invalid("in", "10m", "--note", "x", "--bogus", "1")
        _ = invalid("in", "10m", "--note")
    }

    func testCheckTokens() {
        XCTAssertEqual(WaitCommand.checkTokens("gh pr view 12|grep -q APPROVED; /usr/local/bin/apple-location now && $(curl x)"),
                       ["gh", "pr", "view", "12", "grep", "-q", "APPROVED", "apple-location", "now", "curl", "x"])
    }

    func testCheckTokensSeesThroughQuotesAndAssignments() {
        let inputs = [
            "sh -c 'apple-location now'",
            "X=apple-location",
            "\"apple-location\" now",
            "{ apple-location; }",
            "a\\ apple-location",
        ]
        for input in inputs {
            XCTAssertTrue(WaitCommand.checkTokens(input).contains("apple-location"), input)
        }
    }

    func testNewlineOnlyValuesAreBlank() throws {
        _ = invalid("in", "10m", "--note", "\n")
        _ = invalid("watch", "--every", "10m", "--for", "1h", "--until", "\n", "--note", "x")
        XCTAssertEqual(try ok("in", "10m", "--note", "check PR\n"), .wait(seconds: 600, note: "check PR"))
    }

    func testIdShape() {
        XCTAssertNotNil(WaitCommand.newId().range(of: "^w_[0-9a-f]{6}$", options: .regularExpression))
    }
}
