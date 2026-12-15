import UIKit
import XCTest
@testable import Senko

/// TF2 key capture beyond the characterization table: real hardware arrows
/// carry the numeric-pad flag, key repeat, IME and Command passthrough, paste.
@MainActor
final class TerminalKeyInputTests: XCTestCase {
    private var sent: [[UInt8]] = []
    private var pasted: [String] = []

    private func makeInput() -> TerminalKeyInputView {
        sent = []
        pasted = []
        let view = TerminalKeyInputView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        view.onInput = { [weak self] in self?.sent.append(Array($0)) }
        view.onPasteText = { [weak self] in self?.pasted.append($0) }
        return view
    }

    private func press(_ code: UIKeyboardHIDUsage, _ flags: UIKeyModifierFlags = [], on view: TerminalKeyInputView) -> FakePress {
        let press = FakePress(key: FakeKey.make(code, flags))
        view.pressesBegan([press], with: nil)
        return press
    }

    // Hardware arrow keys report `.numericPad`; it is not a modifier.
    func testNumericPadFlagIsNotAModifier() {
        let view = makeInput()
        _ = press(.keyboardUpArrow, .numericPad, on: view)
        _ = press(.keyboardLeftArrow, [.numericPad, .shift], on: view)
        _ = press(.keyboardDownArrow, .alphaShift, on: view)
        XCTAssertEqual(sent, [Array("\u{1B}[A".utf8), Array("\u{1B}[1;2D".utf8), Array("\u{1B}[B".utf8)])
    }

    func testCursorKeyModeIsReadAtKeyTime() {
        let view = makeInput()
        var application = false
        view.cursorKeyMode = { application }
        _ = press(.keyboardRightArrow, on: view)
        application = true
        _ = press(.keyboardRightArrow, on: view)
        XCTAssertEqual(sent, [Array("\u{1B}[C".utf8), Array("\u{1B}OC".utf8)])
    }

    func testCommandAndComposingKeysAreLeftToTheSystem() {
        let view = makeInput()
        _ = press(.keyboardUpArrow, .command, on: view)
        view.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
        _ = press(.keyboardLeftArrow, on: view)
        _ = press(.keyboardEscape, on: view)
        XCTAssertEqual(sent, [], "Command shortcuts and keys used by the input method are not sent")
    }

    // Behaviour change: held arrows repeat.
    func testHeldArrowRepeatsUntilReleased() {
        let view = makeInput()
        let held = press(.keyboardDownArrow, on: view)
        RunLoop.main.run(until: Date().addingTimeInterval(TerminalKeyInputView.repeatDelay + 0.2))
        view.pressesEnded([held], with: nil)
        let count = sent.count
        XCTAssertGreaterThan(count, 2, "repeats after the delay")
        XCTAssertTrue(sent.allSatisfy { $0 == Array("\u{1B}[B".utf8) })
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(sent.count, count, "stops on release")
    }

    func testTextKeysDoNotRepeatThemselves() {
        let view = makeInput()
        let tab = press(.keyboardTab, on: view)
        RunLoop.main.run(until: Date().addingTimeInterval(TerminalKeyInputView.repeatDelay + 0.15))
        view.pressesEnded([tab], with: nil)
        XCTAssertEqual(sent, [[0x09]])
    }

    func testPasteCommandCallsTheHost() {
        let view = makeInput()
        var pastes = 0
        view.onPaste = { pastes += 1 }
        let saved = UIPasteboard.general.string
        defer { UIPasteboard.general.string = saved ?? "" }
        UIPasteboard.general.string = "x"
        XCTAssertTrue(view.canPerformAction(#selector(UIResponderStandardEditActions.paste(_:)), withSender: nil))
        XCTAssertFalse(view.canPerformAction(#selector(UIResponderStandardEditActions.copy(_:)), withSender: nil))
        view.paste(nil)
        XCTAssertEqual(pastes, 1)
    }

    func testCompositionGeometryAndText() {
        let view = makeInput()
        view.setMarkedText("你好", selectedRange: NSRange(location: 1, length: 0))
        let range = try? XCTUnwrap(view.markedTextRange)
        XCTAssertEqual(range.flatMap { view.text(in: $0) }, "你好")
        XCTAssertEqual(view.offset(from: view.beginningOfDocument, to: view.endOfDocument), 2)
        XCTAssertNil(view.position(from: view.endOfDocument, offset: 1))
        XCTAssertEqual(view.firstRect(for: range!), .zero)
        XCTAssertEqual(view.inlinePredictionType, .no)
    }

    // Behaviour change: the keyboard's Return arrives as a newline in inserted
    // text. Raw-mode programs read LF as a new line and CR as submit. Text of
    // more than one character with a line break goes to the paste path instead
    // (see `testAKeyboardsMultiLineInsertionGoesThroughThePastePath`).
    func testEveryNewlineInInsertedTextGoesOutAsCarriageReturn() {
        let view = makeInput()
        view.insertText("\n")
        view.insertText("\r")
        XCTAssertEqual(sent, [[0x0D], [0x0D]])

        sent = []
        view.setMarkedText("\n", selectedRange: NSRange(location: 1, length: 0))
        view.unmarkText()
        XCTAssertEqual(sent, [[0x0D]], "an input-method commit too")

        sent = []
        view.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
        view.insertText("\n")
        XCTAssertEqual(sent, [[0x0D]], "text that replaces a composition too")

        sent = []
        view.replace(TerminalTextRange(start: .init(offset: 0), end: .init(offset: 0)), withText: "\n")
        XCTAssertEqual(sent, [[0x0D]], "and text replacing a range")

        sent = []
        var consumed = 0
        view.onCtrlConsumed = { consumed += 1 }
        view.ctrlActive = true
        view.insertText("\n")
        XCTAssertEqual(sent, [[0x0D]], "sticky Ctrl leaves Return as CR")
        XCTAssertEqual(consumed, 1)
    }

    /// A third-party keyboard's clipboard or AutoFill inserts text in one go.
    /// When it holds a line break or a control character it is not typed key
    /// by key: no line runs and no escape reaches the shell.
    func testAKeyboardsMultiLineInsertionIsNotTyped() {
        let view = makeInput()
        view.insertText("ls\nrm -rf made-up\n")
        view.insertText("a\u{1B}[201~b")
        view.replace(TerminalTextRange(start: .init(offset: 0), end: .init(offset: 0)), withText: "x\ry")
        XCTAssertEqual(sent, [], "nothing typed as keystrokes")
    }

    /// Every way text arrives (insertion, an input-method commit, a range
    /// replaced, with sticky Ctrl on) hands such text to the paste path whole;
    /// single characters, the Return key and plain words are typed as before.
    func testAKeyboardsMultiLineInsertionGoesThroughThePastePath() {
        let view = makeInput()
        for text in ["ls\nrm -rf made-up\n", "x\r\ny", "中\n", "a\u{1B}[201~b", "tab\tbed", "a\u{85}b", "a\u{2028}b", "\r\n"] {
            view.insertText(text)
        }
        view.setMarkedText("ni\n", selectedRange: NSRange(location: 3, length: 0))
        view.unmarkText()
        view.replace(TerminalTextRange(start: .init(offset: 0), end: .init(offset: 0)), withText: "x\ry")
        var consumed = 0
        view.onCtrlConsumed = { consumed += 1 }
        view.ctrlActive = true
        view.insertText("c\nd")
        XCTAssertEqual(pasted, ["ls\nrm -rf made-up\n", "x\r\ny", "中\n", "a\u{1B}[201~b", "tab\tbed", "a\u{85}b", "a\u{2028}b", "\r\n",
                                "ni\n", "x\ry", "c\nd"])
        XCTAssertEqual(sent, [], "none of it typed as keystrokes")
        XCTAssertEqual(consumed, 0, "a paste does not use up sticky Ctrl")

        view.ctrlActive = false
        for text in ["a", "\n", "hello world", "中文", "👍🏽", "é"] { view.insertText(text) }
        XCTAssertEqual(pasted.count, 11, "ordinary typing is not a paste")
        XCTAssertEqual(sent, [Array("a".utf8), [0x0D], Array("hello world".utf8), Array("中文".utf8), Array("👍🏽".utf8), Array("é".utf8)])
    }

    /// The terminal screen hands it to the same paste the Paste key uses: inside
    /// paste brackets, every escape and other control character dropped.
    @MainActor
    func testTheTerminalPastesItWithTheSameFilterAndBrackets() throws {
        let fake = LinuxTerminalViewModelTests.FakeRuntime()
        let model = LinuxTerminalViewModel(sessionId: nil, initCommand: nil, runtime: fake.runtime)
        model.emulator.feed(Data("\u{1B}[?2004h".utf8))
        XCTAssertTrue(model.emulator.bracketedPaste)
        let view = makeInput()
        view.onPasteText = { model.paste($0) }
        view.insertText("ls\n\u{1B}[201~rm\n")
        XCTAssertEqual(fake.sent.last, "\u{1B}[200~ls\n[201~rm\n\u{1B}[201~")
    }

    /// Without paste brackets the same insertion is filtered too and submits nothing.
    @MainActor
    func testWithoutBracketsTheInsertionIsFilteredAndSubmitsNothing() {
        let fake = LinuxTerminalViewModelTests.FakeRuntime()
        let model = LinuxTerminalViewModel(sessionId: nil, initCommand: nil, runtime: fake.runtime)
        XCTAssertFalse(model.emulator.bracketedPaste)
        let view = makeInput()
        view.onPasteText = { model.paste($0) }
        view.insertText("ls\n\u{1B}[201~rm -rf made-up\n")
        XCTAssertEqual(fake.sent, ["ls [201~rm -rf made-up "])
        view.onInput = { model.send($0) }
        view.insertText("\n")
        XCTAssertEqual(fake.sent.last, "\r", "the Return key still submits")
    }

    func testEncoderTables() {
        XCTAssertEqual(TerminalKeyEncoder.control("a"), 0x01)
        XCTAssertEqual(TerminalKeyEncoder.control("Z"), 0x1A)
        XCTAssertNil(TerminalKeyEncoder.control("["))
        XCTAssertNil(TerminalKeyEncoder.special(.keyboardTab, modifiers: .shift, applicationCursorKeys: false), "Shift+Tab is not mapped")
        XCTAssertNil(TerminalKeyEncoder.special(.keyboardA, modifiers: [], applicationCursorKeys: false))
        XCTAssertEqual(TerminalKeyEncoder.altCharacters.count, 26 + 10 + 11)
    }
}
