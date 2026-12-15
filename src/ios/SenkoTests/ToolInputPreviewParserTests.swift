import XCTest
@testable import Senko

/// Characterisation tests for the streaming tool-input preview: the partial
/// JSON string scanner, the per-tool preview line, the completed-call preview,
/// the spoken tool announcement and the byte formatter.
///
/// Written against the view-model implementation before it moved into
/// `ToolInputPreviewParser`. Expectations are what that code produced, quirks
/// included: a key nested in an inner object matches first, a space before the
/// colon is not matched, and a surrogate pair leaves its last hex digit behind.
final class ToolInputPreviewParserTests: XCTestCase {

    // MARK: Helpers

    private func value(_ key: String, _ json: String) -> String? {
        ToolInputPreviewParser.stringValue(forKey: key, in: json)
    }

    private func preview(_ name: String, _ json: String) -> (preview: String?, description: String?) {
        ToolInputPreviewParser.streamingPreview(tool: name, json: json)
    }

    private func completedPreview(_ name: String, _ args: [String: Any]) -> String {
        ToolInputPreviewParser.completedPreview(tool: name, args: args)
    }

    private func announcement(_ name: String, _ args: [String: Any], title: String?) -> String {
        ToolInputPreviewParser.announcement(tool: name, args: args, title: title)
    }

    private func bytes(_ count: Int) -> String {
        ToolInputPreviewParser.formatBytes(count)
    }

    /// A JSON `\uXXXX` escape, built at runtime so the source stays plain ASCII.
    private func u(_ hex: String) -> String {
        String(UnicodeScalar(92)) + "u" + hex
    }

    // MARK: Complete and partial values

    func testCompleteValue() {
        XCTAssertEqual(value("command", #"{"command":"ls -la"}"#), "ls -la")
    }

    func testUnterminatedValueReturnsWhatHasArrived() {
        XCTAssertEqual(value("command", #"{"command": "apt install py"#), "apt install py")
        XCTAssertEqual(value("command", #"{"command":""#), "")
        XCTAssertEqual(value("command", #"{"command":"""#), "")
    }

    func testValueNotStartedYetIsNil() {
        XCTAssertNil(value("command", #"{"command":"#))
        XCTAssertNil(value("command", #"{"tool_title":"Run"}"#))
        XCTAssertNil(value("command", ""))
        XCTAssertNil(value("a", #""a":"#))
    }

    func testSpacingRules() {
        XCTAssertEqual(value("command", #"{"command":   "x"}"#), "x")
        XCTAssertNil(value("command", #"{"command" : "x"}"#))
    }

    func testNonStringValueIsNil() {
        XCTAssertNil(value("command", #"{"command": 5}"#))
    }

    func testShortestMatchingInput() {
        XCTAssertEqual(value("a", #"{"a":"x"}"#), "x")
    }

    // MARK: Key matching

    func testKeyMustMatchWholeName() {
        XCTAssertEqual(value("path", #"{"file_path":"/a","path":"/b"}"#), "/b")
        XCTAssertNil(value("path", #"{"filepath":"/a"}"#))
    }

    func testKeyTextInsideAValueIsSkipped() {
        XCTAssertEqual(value("command", #"{"title":"command","command":"real"}"#), "real")
        XCTAssertEqual(value("command", #"{"note":"say \"command\": \"hi\"","command":"real"}"#), "real")
    }

    func testNestedObjectKeyMatchesFirst() {
        XCTAssertEqual(value("command", #"{"tool_title":"T","args":{"command":"inner"},"command":"outer"}"#), "inner")
    }

    // MARK: Escapes

    func testSimpleEscapes() {
        XCTAssertEqual(
            value("content", #"{"content":"a\nb\tc\r\"q\" \\ \/ \b\f end"}"#),
            "a\nb\tc\r\"q\" \\ / \u{08}\u{0C} end"
        )
    }

    func testUnknownEscapeIsKeptVerbatim() {
        XCTAssertEqual(value("content", #"{"content":"x\qy"}"#), #"x\qy"#)
    }

    func testDanglingBackslashIsDropped() {
        XCTAssertEqual(value("content", #"{"content":"abc\"#), "abc")
    }

    func testUnicodeEscapes() {
        XCTAssertEqual(value("content", #"{"content":"ab"# + u("00e9")), "ab\u{E9}")
        XCTAssertEqual(value("content", #"{"content":"ab"# + u("00e9") + "x"), "ab\u{E9}x")
        XCTAssertEqual(value("content", #"{"content":"x"# + u("4E2D") + #""}"#), "x\u{4E2D}")
    }

    func testPartialUnicodeEscapeIsDropped() {
        XCTAssertEqual(value("content", #"{"content":"ab"# + u("00")), "ab")
        XCTAssertEqual(value("content", #"{"content":"ab"# + u("00e")), "ab")
    }

    func testMalformedUnicodeEscapeIsKeptLiterally() {
        XCTAssertEqual(value("content", #"{"content":"x"# + u("ZZZZ") + "y"), "x" + u("ZZZZ") + "y")
    }

    func testSurrogatePairKeepsItsLastHexDigit() {
        // Existing behaviour: the pair decodes, then the cursor stops one byte
        // short and the final hex digit of the low half is emitted as text.
        XCTAssertEqual(value("content", #"{"content":"x"# + u("d83d") + u("de00") + "y"), "x\u{1F600}0y")
        XCTAssertEqual(value("content", #"{"content":"x"# + u("d83d") + u("de00")), "x\u{1F600}0")
    }

    func testLoneOrIncompleteSurrogateIsDropped() {
        XCTAssertEqual(value("content", #"{"content":"hi "# + u("d83d") + " there"), "hi  there")
        XCTAssertEqual(value("content", #"{"content":"hi "# + u("d83d")), "hi ")
        XCTAssertEqual(value("content", #"{"content":"x"# + u("d83d") + u("de0")), "x")
    }

    // MARK: Streaming preview per tool

    func testShellPreview() {
        let r = preview("shell_execute", #"{"tool_title":"List files","command":"ls"#)
        XCTAssertEqual(r.preview, "ls")
        XCTAssertEqual(r.description, "List files")
    }

    func testOnlyTitleStreamedKeepsPreviousPreview() {
        let r = preview("shell_execute", #"{"tool_title":"List files"#)
        XCTAssertNil(r.preview)
        XCTAssertEqual(r.description, "List files")
        XCTAssertNil(preview("file_write", #"{"tool_title":"W"}"#).preview)
        XCTAssertEqual(preview("file_write", #"{"tool_title":"W"}"#).description, "W")
    }

    func testFileReadPreview() {
        let r = preview("file_read", #"{"path":"/tmp/a.txt"}"#)
        XCTAssertEqual(r.preview, "Reading /tmp/a.txt...")
        XCTAssertNil(r.description)
    }

    func testFileWritePreview() {
        XCTAssertEqual(preview("file_write", #"{"path":"/tmp/a.txt","content":"short"#).preview, "Writing /tmp/a.txt...")
        let big = #"{"path":"/tmp/a.txt","content":""# + String(repeating: "x", count: 2048)
        XCTAssertEqual(preview("file_write", big).preview, "Writing /tmp/a.txt  (2.0 KB received)")
        let noPath = #"{"content":""# + String(repeating: "x", count: 101)
        XCTAssertEqual(preview("file_write", noPath).preview, "Writing...  (101 B received)")
        XCTAssertEqual(preview("file_write", #"{"content":"hi"#).preview, "Writing...")
        XCTAssertEqual(preview("file_write", #"{"path":"/w"#).preview, "Writing /w...")
    }

    func testFileEditPreview() {
        XCTAssertEqual(preview("file_edit", #"{"path":"/e.swift"#).preview, "Editing /e.swift...")
        let r = preview("file_edit", #"{"old_string":"x"#)
        XCTAssertNil(r.preview)
        XCTAssertNil(r.description)
    }

    func testBrowserPreview() {
        XCTAssertEqual(preview("browser_use", #"{"action":"open","url":"https://a.b"#).preview, "Browser: open https://a.b")
        XCTAssertEqual(preview("browser_use", ##"{"action":"click","selector":"#btn"##).preview, "Browser: click #btn")
        XCTAssertEqual(preview("browser_use", #"{"action":"scroll"#).preview, "Browser: scroll")
        XCTAssertNil(preview("browser_use", #"{"url":"https://a.b"#).preview)
    }

    func testReadImagePreview() {
        XCTAssertEqual(preview("read_image", #"{"path":"/i.png"#).preview, "Reading image /i.png...")
    }

    func testOtherToolsOnlyGetTheTitle() {
        let r = preview("memory_get", #"{"tool_title":"Recall","key":"x"}"#)
        XCTAssertNil(r.preview)
        XCTAssertEqual(r.description, "Recall")
    }

    // MARK: Completed-call preview

    func testCompletedCallPreview() {
        XCTAssertEqual(completedPreview("shell_execute", ["command": "ls"]), "Executing...")
        XCTAssertEqual(completedPreview("file_read", ["path": "/a/b.txt"]), "Reading /a/b.txt...")
        XCTAssertEqual(completedPreview("file_read", [:]), "Reading ?...")
        XCTAssertEqual(completedPreview("file_write", ["path": "/w"]), "Writing /w...")
        XCTAssertEqual(completedPreview("file_edit", ["path": "/e"]), "Editing /e...")
        XCTAssertEqual(completedPreview("browser_use", ["action": "go"]), "Browser: go...")
        XCTAssertEqual(completedPreview("browser_use", [:]), "Browser: ?...")
        XCTAssertEqual(completedPreview("read_image", ["path": "/i"]), "Reading image /i...")
        XCTAssertEqual(completedPreview("other", [:]), "Tool: other")
    }

    // MARK: Spoken announcement

    func testEnglishAnnouncements() {
        XCTAssertEqual(announcement("shell_execute", ["command": "npm install"], title: nil), "Executing script: npm install")
        XCTAssertEqual(announcement("shell_execute", [:], title: nil), "Executing script: ")
        XCTAssertEqual(announcement("file_read", ["path": "/a/b/c.txt"], title: nil), "Reading file: c.txt")
        XCTAssertEqual(announcement("file_read", [:], title: nil), "Reading file: a file")
        XCTAssertEqual(announcement("file_write", ["path": "/w.md"], title: nil), "Writing file: w.md")
        XCTAssertEqual(announcement("file_edit", ["path": "/e.md"], title: "  "), "Editing file: e.md")
        XCTAssertEqual(announcement("browser_use", ["action": "open"], title: nil), "Using browser: open")
        XCTAssertEqual(announcement("read_image", ["path": "/p.png"], title: nil), "Reading image: p.png")
        XCTAssertEqual(announcement("memory_get", [:], title: nil), "Running: memory_get")
    }

    func testChineseTitleSwitchesLanguage() {
        XCTAssertEqual(announcement("shell_execute", ["command": "x"], title: "安装依赖"), "正在执行脚本:安装依赖")
        XCTAssertEqual(announcement("file_read", [:], title: "读取"), "正在读取文件:读取")
    }

    func testLongDetailsAreClippedToForty() {
        let command = String(repeating: "y", count: 45)
        XCTAssertEqual(
            announcement("shell_execute", ["command": command], title: nil),
            "Executing script: " + String(repeating: "y", count: 40) + "…"
        )
        let title = String(repeating: "长", count: 41)
        XCTAssertEqual(announcement("memory_get", [:], title: title), "正在执行:" + String(repeating: "长", count: 40) + "…")
    }

    // MARK: Byte formatting

    func testFormatBytes() {
        XCTAssertEqual(bytes(0), "0 B")
        XCTAssertEqual(bytes(1023), "1023 B")
        XCTAssertEqual(bytes(1024), "1.0 KB")
        XCTAssertEqual(bytes(1536), "1.5 KB")
        XCTAssertEqual(bytes(1_048_575), "1024.0 KB")
        XCTAssertEqual(bytes(1_048_576), "1.0 MB")
        XCTAssertEqual(bytes(5_500_000), "5.2 MB")
    }
}
