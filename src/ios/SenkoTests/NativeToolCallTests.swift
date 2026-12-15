import XCTest
@testable import Senko

/// The native tools' CLI contract: argument parsing and the JSON they print
/// must match what the Objective-C helpers (noff_*) did, because skills and
/// the agent were written against that output.
final class NativeToolCallTests: XCTestCase {

    private func call(_ args: String...) -> NativeToolCall {
        NativeToolCall(tool: "apple-test", argv: ["apple-test"] + args)
    }

    func testValueReadsTheArgumentAfterTheOption() {
        let c = call("list", "--start", "-7d", "--limit", "5")
        XCTAssertEqual(c.value("--start"), "-7d")
        XCTAssertEqual(c.int("--limit", "-n"), 5)
        XCTAssertNil(c.value("--end"))
    }

    func testValueIgnoresAnOptionWithNothingAfterIt() {
        XCTAssertNil(call("set", "--text").value("--text"))
    }

    func testRepeatedOptionsCollectEveryValue() {
        XCTAssertEqual(call("send", "--to", "a", "--to", "b").values("--to"), ["a", "b"])
    }

    func testSubcommandSkipsOptionValues() {
        XCTAssertEqual(call("--image", "/tmp/x.png", "get").subcommand, "get")
        XCTAssertEqual(call("-q", "status").subcommand, "status")
        XCTAssertNil(call("--compact").subcommand)
    }

    func testAnOptionFollowedByAFlagTakesNoValue() {
        let c = call("--verbose", "-q", "run", "a", "b")
        XCTAssertEqual(c.subcommand, "run")
        XCTAssertEqual(c.positionals, ["a", "b"])
    }

    func testPositionalsComeAfterTheSubcommand() {
        XCTAssertEqual(call("open", "--app", "Maps", "first", "second").positionals, ["first", "second"])
    }

    func testCommonFlags() {
        let c = call("get", "--compact", "--quiet", "-h")
        XCTAssertTrue(c.compact)
        XCTAssertTrue(c.quiet)
        XCTAssertTrue(c.wantsHelp)
        XCTAssertFalse(call("get").quiet)
    }

    func testEnvelopeShape() {
        let ok = NativeTool.envelope("apple-test", "get", ["a": 1])
        XCTAssertEqual(ok["ok"] as? Bool, true)
        XCTAssertEqual(ok["tool"] as? String, "apple-test")
        XCTAssertEqual(ok["action"] as? String, "get")
        XCTAssertNotNil(ok["timestamp"] as? String)
        XCTAssertTrue(NativeTool.envelope("apple-test", "get", nil)["data"] is NSNull)

        let failed = NativeTool.failure("apple-test", "set", .invalidArgs, "No text")
        XCTAssertEqual(failed["ok"] as? Bool, false)
        let error = failed["error"] as? [String: String]
        XCTAssertEqual(error, ["code": "invalid_args", "message": "No text"])
    }

    func testRenderIsPrettyAndSortedUnlessCompact() {
        let dict: [String: Any] = ["b": 1, "a": true]
        XCTAssertEqual(NativeTool.render(dict, compact: false, quiet: false), "{\n  \"a\" : true,\n  \"b\" : 1\n}")
        let compact = NativeTool.render(dict, compact: true, quiet: false)
        XCTAssertTrue(compact == "{\"a\":true,\"b\":1}" || compact == "{\"b\":1,\"a\":true}")
    }

    func testQuietPrintsOnlyDataOrError() {
        let ok = NativeTool.envelope("t", "get", ["x": 1])
        XCTAssertEqual(NativeTool.render(ok, compact: true, quiet: true), "{\"x\":1}")
        let failed = NativeTool.failure("t", "get", .noData, "none")
        XCTAssertEqual(NativeTool.render(failed, compact: false, quiet: true),
                       "{\n  \"code\" : \"no_data\",\n  \"message\" : \"none\"\n}")
        XCTAssertEqual(NativeTool.render(NativeTool.envelope("t", "clear", nil), compact: true, quiet: true), "{}")
    }

    func testRenderSurvivesValuesJSONCannotEncode() {
        XCTAssertEqual(NativeTool.render(["bad": Date()], compact: true, quiet: false),
                       "{\"error\":\"json_serialization_failed\"}")
    }

    func testParseDateRelativeOffsets() throws {
        let week = try XCTUnwrap(NativeTool.parseDate("-7d"))
        XCTAssertEqual(Date().timeIntervalSince(week), 7 * 86_400, accuracy: 5)
        let hours = try XCTUnwrap(NativeTool.parseDate("-2h"))
        XCTAssertEqual(Date().timeIntervalSince(hours), 7_200, accuracy: 5)
        XCTAssertNil(NativeTool.parseDate("-0d"))
        XCTAssertNil(NativeTool.parseDate(""))
        XCTAssertNil(NativeTool.parseDate("soon"))
    }

    func testParseDateAbsoluteForms() throws {
        let utc = try XCTUnwrap(NativeTool.parseDate("2026-10-16T12:00:00Z"))
        XCTAssertEqual(utc.timeIntervalSince1970, 1_792_152_000)
        XCTAssertEqual(NativeTool.parseDate("2026-10-16T12:00:00.500Z")?.timeIntervalSince1970, 1_792_152_000.5)
        XCTAssertNotNil(NativeTool.parseDate("2026-10-16T09:30"))
        let day = try XCTUnwrap(NativeTool.parseDate("2026-10-16"))
        XCTAssertEqual(Calendar.current.component(.hour, from: day), 0)
    }

    func testFormatRoundTrips() throws {
        let date = Date(timeIntervalSince1970: 1_792_152_000)
        XCTAssertEqual(NativeTool.parseDate(NativeTool.format(date)), date)
    }
}
