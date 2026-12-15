import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// TF0 §5 / §15.3 "Input": key → bytes tables for the hidden keyboard
/// capture view (software keys, IME, hardware keys, key commands) and the
/// accessory bar above the keyboard.
@MainActor
final class TerminalKeyInputCharacterizationTests: XCTestCase {

    private var sent: [[UInt8]] = []

    private func makeInput(applicationCursorKeys: Bool = false) -> TerminalKeyInputView {
        sent = []
        let view = TerminalKeyInputView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        view.applicationCursorKeys = applicationCursorKeys
        view.onInput = { [weak self] data in self?.sent.append(Array(data)) }
        return view
    }

    private func bytes(_ s: String) -> [UInt8] { Array(s.utf8) }

    // MARK: Software keyboard

    func testTextBackspaceAndReturn() {
        let v = makeInput()
        v.insertText("a")
        v.insertText("中")
        v.insertText("\n")
        v.deleteBackward()
        XCTAssertEqual(sent, [[0x61], [0xE4, 0xB8, 0xAD], [0x0D], [0x7F]])
    }

    // K3: sticky Ctrl from the accessory bar.
    func testStickyCtrlConvertsNextLetter() {
        let v = makeInput()
        var consumed = 0
        v.onCtrlConsumed = { consumed += 1 }
        v.ctrlActive = true
        v.insertText("C")
        XCTAssertEqual(sent, [[0x03]])
        XCTAssertEqual(consumed, 1)
        sent = []
        v.insertText("z")
        XCTAssertEqual(sent, [[0x1A]])
        sent = []
        v.insertText("abc")
        XCTAssertEqual(sent, [[0x01]], "only the first letter is sent, as its control code")
    }

    func testStickyCtrlWithNonLetterSendsTextUnchanged() {
        let v = makeInput()
        var consumed = 0
        v.onCtrlConsumed = { consumed += 1 }
        v.ctrlActive = true
        v.insertText("1")
        XCTAssertEqual(sent, [[0x31]])
        XCTAssertEqual(consumed, 1)
        sent = []
        v.insertText("é")
        XCTAssertEqual(sent, [[0xC3, 0xA9]])
        XCTAssertEqual(consumed, 2)
    }

    // K4: IME composition.
    func testIMECompositionSendsOnlyCommittedText() {
        let v = makeInput()
        v.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
        v.setMarkedText("你", selectedRange: NSRange(location: 1, length: 0))
        XCTAssertEqual(sent, [])
        XCTAssertNotNil(v.markedTextRange)
        v.unmarkText()
        XCTAssertEqual(sent, [bytes("你")])
        XCTAssertNil(v.markedTextRange)
    }

    func testBackspaceWhileComposingCancelsAndSendsNothing() {
        let v = makeInput()
        v.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
        v.deleteBackward()
        XCTAssertEqual(sent, [])
        XCTAssertNil(v.markedTextRange)
        v.unmarkText()
        XCTAssertEqual(sent, [], "nothing left to commit")
        v.deleteBackward()
        XCTAssertEqual(sent, [[0x7F]])
    }

    func testInsertTextReplacesComposition() {
        let v = makeInput()
        v.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
        v.insertText("你")
        XCTAssertEqual(sent, [bytes("你")])
        XCTAssertNil(v.markedTextRange)
    }

    func testTextTraits() {
        let v = makeInput()
        XCTAssertEqual(v.autocorrectionType, .no)
        XCTAssertEqual(v.autocapitalizationType, .none)
        XCTAssertEqual(v.smartQuotesType, .no)
        XCTAssertEqual(v.smartDashesType, .no)
        XCTAssertEqual(v.smartInsertDeleteType, .no)
        XCTAssertEqual(v.spellCheckingType, .no)
        XCTAssertEqual(v.keyboardType, .default)
        XCTAssertEqual(v.keyboardAppearance, .dark)
        XCTAssertTrue(v.hasText)
        XCTAssertEqual(v.caretRect(for: v.beginningOfDocument), .zero)
    }

    // MARK: Key commands (Ctrl / Alt)

    private func command(_ input: String, _ flags: UIKeyModifierFlags, in v: TerminalKeyInputView) -> UIKeyCommand? {
        v.keyCommands?.first { $0.input == input && $0.modifierFlags == flags }
    }

    private func fire(_ input: String, _ flags: UIKeyModifierFlags, on v: TerminalKeyInputView,
                      file: StaticString = #filePath, line: UInt = #line) {
        guard let c = command(input, flags, in: v), let action = c.action else {
            return XCTFail("no key command for \(flags.rawValue)+\(input)", file: file, line: line)
        }
        v.perform(action, with: c)
    }

    // K2: Ctrl+a…z → 0x01…0x1A, with priority over system shortcuts.
    func testCtrlLettersAreControlCodes() {
        let v = makeInput()
        for (i, c) in "abcdefghijklmnopqrstuvwxyz".enumerated() {
            sent = []
            fire(String(c), .control, on: v)
            XCTAssertEqual(sent, [[UInt8(i + 1)]], "Ctrl+\(c)")
            XCTAssertEqual(command(String(c), .control, in: v)?.wantsPriorityOverSystemBehavior, true)
        }
    }

    func testAltKeysArePrefixedWithEscape() {
        let v = makeInput()
        for c in "abz0123456789-=[]\\;',./`" {
            sent = []
            fire(String(c), .alternate, on: v)
            XCTAssertEqual(sent, [[0x1B] + bytes(String(c))], "Alt+\(c)")
        }
    }

    func testUnmappedCtrlCombinationsHaveNoCommand() {
        let v = makeInput()
        for c in ["[", " ", "\\", "1"] { XCTAssertNil(command(c, .control, in: v), "Ctrl+\(c)") }
        XCTAssertNil(command("\t", .shift, in: v), "Shift+Tab")
        XCTAssertEqual(v.keyCommands?.count, 26 * 2 + 21)
    }

    // MARK: Hardware keys

    private func press(_ code: UIKeyboardHIDUsage, _ flags: UIKeyModifierFlags = [], on v: TerminalKeyInputView) {
        v.pressesBegan([FakePress(key: FakeKey.make(code, flags))], with: nil)
    }

    // K1
    func testArrowKeysFollowCursorKeyMode() {
        let normal = makeInput()
        for code in [UIKeyboardHIDUsage.keyboardUpArrow, .keyboardDownArrow, .keyboardRightArrow, .keyboardLeftArrow] {
            press(code, on: normal)
        }
        XCTAssertEqual(sent, [bytes(ESC + "[A"), bytes(ESC + "[B"), bytes(ESC + "[C"), bytes(ESC + "[D")])
        let app = makeInput(applicationCursorKeys: true)
        for code in [UIKeyboardHIDUsage.keyboardUpArrow, .keyboardDownArrow, .keyboardRightArrow, .keyboardLeftArrow] {
            press(code, on: app)
        }
        XCTAssertEqual(sent, [bytes(ESC + "OA"), bytes(ESC + "OB"), bytes(ESC + "OC"), bytes(ESC + "OD")])
    }

    func testModifiedArrowsIgnoreCursorKeyMode() {
        let v = makeInput(applicationCursorKeys: true)
        press(.keyboardUpArrow, .shift, on: v)
        press(.keyboardLeftArrow, [.control, .alternate], on: v)
        press(.keyboardRightArrow, .alternate, on: v)
        press(.keyboardDownArrow, [.shift, .alternate], on: v)
        press(.keyboardUpArrow, .control, on: v)
        press(.keyboardUpArrow, [.control, .shift], on: v)
        press(.keyboardUpArrow, [.control, .shift, .alternate], on: v)
        XCTAssertEqual(sent, [
            bytes(ESC + "[1;2A"), bytes(ESC + "[1;7D"), bytes(ESC + "[1;3C"), bytes(ESC + "[1;4B"),
            bytes(ESC + "[1;5A"), bytes(ESC + "[1;6A"), bytes(ESC + "[1;8A"),
        ])
    }

    func testSpecialAndFunctionKeys() {
        let v = makeInput()
        let table: [(UIKeyboardHIDUsage, String)] = [
            (.keyboardEscape, ESC), (.keyboardTab, "\t"),
            (.keyboardHome, ESC + "[H"), (.keyboardEnd, ESC + "[F"),
            (.keyboardPageUp, ESC + "[5~"), (.keyboardPageDown, ESC + "[6~"),
            (.keyboardDeleteForward, ESC + "[3~"),
            (.keyboardF1, ESC + "OP"), (.keyboardF2, ESC + "OQ"), (.keyboardF3, ESC + "OR"), (.keyboardF4, ESC + "OS"),
            (.keyboardF5, ESC + "[15~"), (.keyboardF6, ESC + "[17~"), (.keyboardF7, ESC + "[18~"),
            (.keyboardF8, ESC + "[19~"), (.keyboardF9, ESC + "[20~"), (.keyboardF10, ESC + "[21~"),
            (.keyboardF11, ESC + "[23~"), (.keyboardF12, ESC + "[24~"),
        ]
        for (code, expected) in table {
            sent = []
            press(code, on: v)
            XCTAssertEqual(sent, [bytes(expected)], "key \(code.rawValue)")
        }
    }

    func testHardwareSpecialKeysDoNotConsumeStickyCtrl() {
        let v = makeInput()
        var consumed = 0
        v.onCtrlConsumed = { consumed += 1 }
        v.ctrlActive = true
        press(.keyboardUpArrow, on: v)
        press(.keyboardTab, on: v)
        XCTAssertEqual(consumed, 0)
        XCTAssertEqual(sent, [bytes(ESC + "[A"), [0x09]])
    }

    // K5 / R6: paste is sent as-is, even with bracketed paste on.
    func testCanvasPasteSendsPasteboardTextUnchanged() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let emulator = TerminalEmulator()
        emulator.feed(Data((ESC + "[?2004h").utf8))
        var pasted: [Data] = []
        let window = host.host(TerminalCanvasView(emulator: emulator, onResize: nil, onPaste: { pasted.append($0) }),
                               width: 390, height: 600)
        let text = try XCTUnwrap(Self.find(TerminalTextView.self, in: window))
        let saved = UIPasteboard.general.string
        defer { UIPasteboard.general.string = saved ?? "" }
        UIPasteboard.general.string = "a\nb"
        text.paste(nil)
        XCTAssertEqual(pasted.map { String(decoding: $0, as: UTF8.self) }, ["a\nb"])
        XCTAssertTrue(emulator.bracketedPaste)
        UIPasteboard.general.string = ""
        text.paste(nil)
        XCTAssertEqual(pasted.count, 1, "an empty pasteboard sends nothing")
    }

    func testBracketedPasteShouldWrapPaste() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let emulator = TerminalEmulator()
        emulator.feed(Data((ESC + "[?2004h").utf8))
        var pasted: [Data] = []
        let window = host.host(TerminalCanvasView(emulator: emulator, onResize: nil, onPaste: { pasted.append($0) }),
                               width: 390, height: 600)
        let text = try XCTUnwrap(Self.find(TerminalTextView.self, in: window))
        let saved = UIPasteboard.general.string
        defer { UIPasteboard.general.string = saved ?? "" }
        UIPasteboard.general.string = "a\nb"
        text.paste(nil)
        XCTExpectFailure("R6 (decision pending): paste is never wrapped in ESC[200~ … ESC[201~ even with mode 2004 on")
        XCTAssertEqual(pasted.map { String(decoding: $0, as: UTF8.self) }, [ESC + "[200~a\nb" + ESC + "[201~"])
    }

    // MARK: Accessory bar (§5.5)

    /// Every accessibility element under `root`, also following the informal
    /// container protocol (`accessibilityElementCount` / `accessibilityElement(at:)`)
    /// that SwiftUI scroll views use for their content.
    private func axElements(_ root: NSObject) -> [NSObject] {
        var out: [NSObject] = []
        var seen = Set<ObjectIdentifier>()
        func walk(_ o: NSObject, _ depth: Int) {
            guard depth < 80, seen.insert(ObjectIdentifier(o)).inserted else { return }
            if o.isAccessibilityElement { out.append(o) }
            if let v = o as? UIView { v.subviews.forEach { walk($0, depth + 1) } }
            for c in o.accessibilityElements ?? [] { if let c = c as? NSObject { walk(c, depth + 1) } }
            let n = o.accessibilityElementCount()
            if n != NSNotFound, n > 0 {
                for i in 0..<n { if let c = o.accessibilityElement(at: i) as? NSObject { walk(c, depth + 1) } }
            }
        }
        walk(root, 0)
        return out
    }

    private func element(_ label: String, in window: UIWindow, host: ChatScreenHost) -> NSObject? {
        for _ in 0..<20 {
            if let e = axElements(window).first(where: { $0.accessibilityLabel == label }) { return e }
            host.settle(window, 0.15)
        }
        return nil
    }

    private func tap(_ label: String, in window: UIWindow, host: ChatScreenHost,
                     file: StaticString = #filePath, line: UInt = #line) {
        guard let e = element(label, in: window, host: host) else {
            let all = axElements(window).compactMap(\.accessibilityLabel)
            return XCTFail("no element labelled \(label); have \(all)", file: file, line: line)
        }
        _ = e.accessibilityActivate()
        host.settle(window, 0.15)
    }

    func testAccessoryBarKeysByLabel() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let state = AccessoryState()
        var window = host.host(AccessoryHarness(state: state), width: 1200, height: 200)
        // SwiftUI sometimes publishes no accessibility nodes for the horizontal
        // scroller's content after other hosted views ran in the same process;
        // re-host a couple of times before giving up.
        for _ in 0..<3 where element("Esc", in: window, host: host) == nil {
            window.isHidden = true
            window = host.host(AccessoryHarness(state: state), width: 1200, height: 200, settleFor: 1.0)
        }
        guard element("Esc", in: window, host: host) != nil else {
            throw XCTSkip("the accessory scroller's keys were not exposed to accessibility in this run; they pass when the class runs alone")
        }

        let labels = ["Esc", "Tab", "Return", "Up arrow", "Down arrow", "Left arrow", "Right arrow",
                      "End of input", "Suspend", "Stop command"]
        let expected: [[UInt8]] = [[0x1B], [0x09], [0x0D], bytes(ESC + "[A"), bytes(ESC + "[B"), bytes(ESC + "[D"),
                                   bytes(ESC + "[C"), [0x04], [0x1A], [0x03]]
        for (label, want) in zip(labels, expected) {
            state.sent = []
            tap(label, in: window, host: host)
            XCTAssertEqual(state.sent, [want], label)
        }

        // DECCKM is read at tap time.
        state.applicationCursorKeys = true
        state.sent = []
        tap("Up arrow", in: window, host: host)
        XCTAssertEqual(state.sent, [bytes(ESC + "OA")])

        // Paste is the host's job; the bar only calls back.
        tap("Paste", in: window, host: host)
        XCTAssertEqual(state.pasteTaps, 1)

        // Control toggles sticky Ctrl and reports its value.
        XCTAssertEqual(element("Control", in: window, host: host)?.accessibilityValue, "Off")
        tap("Control", in: window, host: host)
        XCTAssertTrue(state.ctrl)
        XCTAssertEqual(element("Control", in: window, host: host)?.accessibilityValue, "On")

        let order = ["Show keyboard", "Paste", "Esc", "Tab", "Control", "Return", "Up arrow", "Down arrow",
                     "Left arrow", "Right arrow", "End of input", "Suspend", "Stop command"]
        let frames = order.compactMap { l in element(l, in: window, host: host).map { (l, $0.accessibilityFrame.minX) } }
        XCTAssertEqual(frames.sorted { $0.1 < $1.1 }.map(\.0), order, "left-to-right order")
    }

    func testAccessoryKeyboardToggle() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let state = AccessoryState()
        state.keyboardActive = false
        let window = host.host(AccessoryHarness(state: state), width: 1200, height: 200)
        tap("Show keyboard", in: window, host: host)
        XCTAssertTrue(state.keyboardActive, "inactive → activate")
        state.softwareKeyboardVisible = true
        host.settle(window, 0.2)
        tap("Hide keyboard", in: window, host: host)
        XCTAssertFalse(state.keyboardActive, "keyboard visible → deactivate")
        XCTAssertEqual(state.sent, [], "toggling the keyboard sends no bytes")
    }

    static func find<T: UIView>(_ type: T.Type, in view: UIView) -> T? {
        if let v = view as? T { return v }
        for s in view.subviews { if let f = find(type, in: s) { return f } }
        return nil
    }
}

// MARK: - Fakes

@MainActor
final class AccessoryState: ObservableObject {
    var sent: [[UInt8]] = []
    var applicationCursorKeys = false
    var pasteTaps = 0
    @Published var ctrl = false
    @Published var keyboardActive = true
    @Published var softwareKeyboardVisible = false
}

private struct AccessoryHarness: View {
    @ObservedObject var state: AccessoryState
    var body: some View {
        TerminalKeyboardAccessory(
            onInput: { state.sent.append(Array($0)) },
            applicationCursorKeys: { state.applicationCursorKeys },
            ctrlActive: $state.ctrl,
            onShowFileBrowser: {},
            onShowRootfsManagement: {},
            keyboardActive: $state.keyboardActive,
            softwareKeyboardVisible: state.softwareKeyboardVisible,
            onPaste: { state.pasteTaps += 1 })
    }
}

/// A hardware key with a chosen HID code and modifiers.
final class FakeKey: UIKey {
    private var code: UIKeyboardHIDUsage = .keyboardA
    private var flags: UIKeyModifierFlags = []

    static func make(_ code: UIKeyboardHIDUsage, _ flags: UIKeyModifierFlags) -> FakeKey {
        let key = FakeKey()
        key.code = code
        key.flags = flags
        return key
    }

    override var keyCode: UIKeyboardHIDUsage { code }
    override var modifierFlags: UIKeyModifierFlags { flags }
    override var characters: String { "" }
    override var charactersIgnoringModifiers: String { "" }
}

final class FakePress: UIPress {
    private let fakeKey: UIKey
    init(key: UIKey) {
        fakeKey = key
        super.init()
    }
    override var key: UIKey? { fakeKey }
}
