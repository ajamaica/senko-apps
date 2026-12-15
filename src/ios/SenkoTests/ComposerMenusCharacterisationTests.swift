import Combine
import XCTest
@testable import Senko

/// The chat composer's `/` command menu and `@` file-mention menu, driven
/// through a plain view model (no session) and compared against transcripts
/// recorded before the view-model PR 1 rewrite. Only state that is decided
/// synchronously is recorded: whether the mention menu appears depends on the
/// file index's scan, so its anchor and filter are recorded instead.
@MainActor
final class ComposerMenusCharacterisationTests: XCTestCase {
    private static let usageKey = "chat.slashUsage"
    private var savedUsage: Any?
    private var transcript = ""

    override func setUp() async throws {
        savedUsage = UserDefaults.standard.object(forKey: Self.usageKey)
        UserDefaults.standard.removeObject(forKey: Self.usageKey)
    }

    override func tearDown() async throws {
        if let savedUsage {
            UserDefaults.standard.set(savedUsage, forKey: Self.usageKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.usageKey)
        }
    }

    private func slashLine(_ vm: AIChatViewModel) -> String {
        "slash show=\(vm.showSlashMenu) filter=\(quoted(vm.slashFilter)) index=\(vm.slashMenuSelectedIndex)"
    }

    private func quoted(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\r", with: "\\r").replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\t", with: "\\t") + "\""
    }

    private func check(_ name: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line) {
        if transcript != expected {
            NSLog("[ComposerMenusGolden] %@ BEGIN\n%@\n[ComposerMenusGolden] %@ END", name, transcript, name)
        }
        XCTAssertEqual(transcript, expected, "golden \(name)", file: file, line: line)
    }

    func testSlashMenuOpensOnlyForShortSingleLineCommands() {
        let vm = AIChatViewModel()
        let inputs = ["", "/", "/co", "/compact", "/a b", "/x\ny", " /co", "hello", "/é", "/🙂🙂",
                      "/" + String(repeating: "a", count: 28), "/" + String(repeating: "a", count: 29),
                      "/a\r\nb", "//", "/MEM"]
        for text in inputs {
            vm.inputText = text
            transcript += "\(quoted(text)) → \(slashLine(vm))\n"
        }
        // Retyping resets a moved selection.
        vm.inputText = "/"
        vm.slashMenuSelectedIndex = 2
        vm.inputText = "/c"
        transcript += "retype → \(slashLine(vm))\n"
        check("slashOpen", Self.slashOpenGolden)
    }

    func testSlashMenuCursorWrapsAndCommits() {
        let vm = AIChatViewModel()
        vm.inputText = "/"
        let count = vm.filteredSlashCommands.count
        transcript += "rows=\(count) builtins=\(vm.filteredSlashCommands.prefix(4).map(\.id))\n"
        var steps: [Int] = []
        for _ in 0..<5 { vm.slashMenuDown(); steps.append(vm.slashMenuSelectedIndex) }
        for _ in 0..<7 { vm.slashMenuUp(); steps.append(vm.slashMenuSelectedIndex) }
        transcript += "down/up \(steps)\n"
        vm.inputText = "/zzzz-no-such-command"
        vm.slashMenuDown()
        transcript += "empty filter down → \(slashLine(vm)) rows=\(vm.filteredSlashCommands.count)\n"
        transcript += "execute with nothing selected → \(vm.executeSelectedSlashCommand())\n"
        vm.inputText = "/cl"
        transcript += "filter cl → \(vm.filteredSlashCommands.map(\.id))\n"
        vm.slashMenuDown()
        transcript += "execute selected → \(vm.executeSelectedSlashCommand()) input=\(quoted(vm.inputText)) "
            + "\(slashLine(vm)) clearRequested=\(vm.clearChatConfirmRequested)\n"
        check("slashCursor", Self.slashCursorGolden)
    }

    func testTypedCommandsAndMemorySubtitle() {
        let vm = AIChatViewModel()
        vm.memoryEnabled = true
        vm.inputText = "/mem"
        transcript += "memory row on: \(vm.filteredSlashCommands.first.map { $0.subtitle } ?? "-")\n"
        for text in ["/memory", "  /MEMORY  ", "/unknown", "memory", "/thinking", "/clear"] {
            vm.inputText = text
            let before = vm.messages.count
            let ran = vm.tryExecuteInputAsSlashCommand()
            let info = vm.messages.count > before ? vm.messages.last.map { "\($0.content) [\($0.systemIcon ?? "")]" } ?? "" : "-"
            transcript += "\(quoted(text)) → ran=\(ran) input=\(quoted(vm.inputText)) memory=\(vm.memoryEnabled) "
                + "info=\(info) clearRequested=\(vm.clearChatConfirmRequested) \(slashLine(vm))\n"
            vm.clearChatConfirmRequested = false
        }
        vm.inputText = "/mem"
        transcript += "memory row now: \(vm.filteredSlashCommands.first.map { $0.subtitle } ?? "-")\n"
        let usage = (UserDefaults.standard.dictionary(forKey: Self.usageKey) as? [String: Double]) ?? [:]
        transcript += "usage ids \(usage.keys.sorted())\n"
        check("slashTyped", Self.slashTypedGolden)
    }

    func testAutocompleteFillsAndCloses() {
        let vm = AIChatViewModel()
        var focus = 0
        let sub = vm.requestComposerFocusSignal.sink { focus += 1 }
        defer { sub.cancel() }
        vm.inputText = "/me"
        vm.slashMenuAutocomplete()
        transcript += "first match → input=\(quoted(vm.inputText)) \(slashLine(vm)) focus=\(focus)\n"
        vm.inputText = "/c"
        vm.slashMenuDown()
        vm.slashMenuDown()
        vm.slashMenuAutocomplete()
        transcript += "selected → input=\(quoted(vm.inputText)) \(slashLine(vm)) focus=\(focus)\n"
        vm.inputText = "/zzzz"
        vm.slashMenuAutocomplete()
        transcript += "no match → input=\(quoted(vm.inputText)) \(slashLine(vm)) focus=\(focus)\n"
        vm.inputText = "/c"
        vm.dismissSlashMenu()
        transcript += "dismiss → input=\(quoted(vm.inputText)) \(slashLine(vm))\n"
        check("slashAutocomplete", Self.slashAutocompleteGolden)
    }

    func testMentionTokenFollowsTheCaret() {
        let vm = AIChatViewModel()
        let cases: [(String, Int)] = [
            ("@", 1), ("hi @do", 6), ("hi @do", 4), ("hi @do", 3), ("a@b", 3), ("@foo bar", 4), ("@foo bar", 5),
            ("x\n@y", 4), ("🙂 @ab", 6), ("🙂@ab", 5), ("@abc", 99), ("@abc", -3), ("tab\t@q", 6), ("@@x", 3),
            ("see @dir/sub/fi", 15), ("/@x", 3), ("", 0),
        ]
        for (text, caret) in cases {
            vm.inputText = text
            vm.inputCaret = caret
            transcript += "\(quoted(text)) caret=\(caret) → anchor=\(vm.mentionAnchor) filter=\(quoted(vm.mentionFilter)) "
                + "slash=\(vm.showSlashMenu)\n"
        }
        vm.inputText = "hi @do"
        vm.inputCaret = 6
        vm.dismissMentionMenu()
        transcript += "dismiss → anchor=\(vm.mentionAnchor) filter=\(quoted(vm.mentionFilter)) "
            + "show=\(vm.showMentionMenu) index=\(vm.mentionSelectedIndex)\n"
        check("mentionToken", Self.mentionTokenGolden)
    }

    func testSelectingAMentionReplacesTheToken() {
        let vm = AIChatViewModel()
        let entry = FileMentionEntry(linuxPath: "/root/docs/a b.txt", scope: .workspace, mountName: nil,
                                     modifiedAt: Date(timeIntervalSince1970: 0), isDirectory: false)
        let cases: [(String, Int)] = [("see @do and more", 7), ("see @do and more", 5), ("@x", 2), ("🙂 @dox", 5),
                                      ("a\n@d\nb", 4), ("@", 1)]
        for (text, caret) in cases {
            vm.inputText = text
            vm.inputCaret = caret
            vm.pendingCaret = nil
            vm.selectMention(entry)
            transcript += "\(quoted(text)) caret=\(caret) → \(quoted(vm.inputText)) pending=\(vm.pendingCaret.map(String.init) ?? "nil") "
                + "anchor=\(vm.mentionAnchor) show=\(vm.showMentionMenu)\n"
        }
        vm.inputText = "no mention here"
        vm.inputCaret = 3
        vm.selectMention(entry)
        transcript += "inactive → \(quoted(vm.inputText))\n"
        vm.inputText = "x @ab"
        vm.inputCaret = 5
        vm.pendingCaret = 2
        vm.inputCaret = 2
        transcript += "caret reached pending → pending=\(vm.pendingCaret.map(String.init) ?? "nil")\n"
        check("mentionSelect", Self.mentionSelectGolden)
    }

    // MARK: Goldens (recorded on the code before the view-model PR 1 rewrite)

    static let slashOpenGolden = """
        "" → slash show=false filter="" index=-1
        "/" → slash show=true filter="" index=-1
        "/co" → slash show=true filter="co" index=-1
        "/compact" → slash show=true filter="compact" index=-1
        "/a b" → slash show=true filter="a b" index=-1
        "/x\\ny" → slash show=false filter="a b" index=-1
        " /co" → slash show=false filter="a b" index=-1
        "hello" → slash show=false filter="a b" index=-1
        "/é" → slash show=true filter="é" index=-1
        "/🙂🙂" → slash show=true filter="🙂🙂" index=-1
        "/aaaaaaaaaaaaaaaaaaaaaaaaaaaa" → slash show=true filter="aaaaaaaaaaaaaaaaaaaaaaaaaaaa" index=-1
        "/aaaaaaaaaaaaaaaaaaaaaaaaaaaaa" → slash show=false filter="aaaaaaaaaaaaaaaaaaaaaaaaaaaa" index=-1
        "/a\\r\\nb" → slash show=true filter="a\\r\\nb" index=-1
        "//" → slash show=true filter="/" index=-1
        "/MEM" → slash show=true filter="MEM" index=-1
        retype → slash show=true filter="c" index=-1

        """
    static let slashCursorGolden = """
        rows=5 builtins=["clear", "compact", "memory", "thinking"]
        down/up [0, 1, 2, 3, 4, 3, 2, 1, 0, 4, 3, 2]
        empty filter down → slash show=true filter="zzzz-no-such-command" index=-1 rows=0
        execute with nothing selected → false
        filter cl → ["clear"]
        execute selected → true input="" slash show=false filter="cl" index=-1 clearRequested=true

        """
    static let slashTypedGolden = """
        memory row on: Writes on — tap to toggle
        "/memory" → ran=true input="" memory=false info=Memory writes disabled. Reads are unaffected. [brain.head.profile] clearRequested=false slash show=false filter="memory" index=-1
        "  /MEMORY  " → ran=true input="" memory=true info=Memory writes enabled. Reads are unaffected. [brain.head.profile] clearRequested=false slash show=false filter="memory" index=-1
        "/unknown" → ran=false input="/unknown" memory=true info=- clearRequested=false slash show=true filter="unknown" index=-1
        "memory" → ran=false input="memory" memory=true info=- clearRequested=false slash show=false filter="unknown" index=-1
        "/thinking" → ran=true input="" memory=true info=- clearRequested=false slash show=false filter="thinking" index=-1
        "/clear" → ran=true input="" memory=true info=- clearRequested=true slash show=false filter="clear" index=-1
        memory row now: Writes on — tap to toggle
        usage ids ["clear", "memory", "thinking"]

        """
    static let slashAutocompleteGolden = """
        first match → input="/Memory " slash show=false filter="Memory " index=-1 focus=1
        selected → input="/Compact " slash show=false filter="Compact " index=-1 focus=2
        no match → input="/zzzz" slash show=true filter="zzzz" index=-1 focus=2
        dismiss → input="" slash show=false filter="c" index=-1

        """
    static let mentionTokenGolden = """
        "@" caret=1 → anchor=0 filter="" slash=false
        "hi @do" caret=6 → anchor=3 filter="do" slash=false
        "hi @do" caret=4 → anchor=3 filter="" slash=false
        "hi @do" caret=3 → anchor=3 filter="" slash=false
        "a@b" caret=3 → anchor=3 filter="" slash=false
        "@foo bar" caret=4 → anchor=0 filter="foo" slash=false
        "@foo bar" caret=5 → anchor=0 filter="foo" slash=false
        "x\\n@y" caret=4 → anchor=2 filter="y" slash=false
        "🙂 @ab" caret=6 → anchor=3 filter="ab" slash=false
        "🙂@ab" caret=5 → anchor=3 filter="ab" slash=false
        "@abc" caret=99 → anchor=0 filter="abc" slash=false
        "@abc" caret=-3 → anchor=0 filter="abc" slash=false
        "tab\\t@q" caret=6 → anchor=4 filter="q" slash=false
        "@@x" caret=3 → anchor=4 filter="q" slash=false
        "see @dir/sub/fi" caret=15 → anchor=4 filter="dir/sub/fi" slash=false
        "/@x" caret=3 → anchor=4 filter="dir/sub/fi" slash=true
        "" caret=0 → anchor=4 filter="dir/sub/fi" slash=false
        dismiss → anchor=-1 filter="" show=false index=-1

        """
    static let mentionSelectGolden = """
        "see @do and more" caret=7 → "see @/root/docs/a b.txt  and more" pending=24 anchor=4 show=true
        "see @do and more" caret=5 → "see @/root/docs/a b.txt  and more" pending=24 anchor=4 show=true
        "@x" caret=2 → "@/root/docs/a b.txt " pending=20 anchor=0 show=true
        "🙂 @dox" caret=5 → "🙂 @/root/docs/a b.txt " pending=23 anchor=3 show=true
        "a\\n@d\\nb" caret=4 → "a\\n@/root/docs/a b.txt \\nb" pending=22 anchor=2 show=true
        "@" caret=1 → "@/root/docs/a b.txt " pending=20 anchor=0 show=true
        inactive → "no mention here"
        caret reached pending → pending=nil

        """
}
