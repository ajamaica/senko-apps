import SwiftUI
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Senko

/// Chat spec part D (§D.1.3, §D.1.4, §D.1.7, test gaps D.18 7, 8, 10 and the
/// rest of 13) and the iOS chat input delta (section 6):
/// the composer field's scroll flags, IME clearing and focus gate, seen through
/// a hosted `PastableTextView`.
///
/// Bugs from the delta were pinned as the correct behaviour inside
/// `XCTExpectFailure`; the clean-room rewrite fixed them and the wrappers are gone.
///
/// Device-dependent: laid out at 390 pt and recorded on the iPhone Duo
/// simulator (iOS 27.1).
@MainActor
final class ChatComposerFieldStateCharacterizationTests: XCTestCase {
    private var host: ChatScreenHost!
    private var savedPasteboard: [[String: Any]] = []
    private var savedReturnKey: Any?

    override func setUp() async throws {
        host = ChatScreenHost()
        try await host.waitForScene()
        savedPasteboard = UIPasteboard.general.items
        savedReturnKey = UserDefaults.standard.object(forKey: "returnKeyBehavior")
    }

    override func tearDown() async throws {
        host.tearDown()
        host = nil
        UIPasteboard.general.items = savedPasteboard
        if let savedReturnKey { UserDefaults.standard.set(savedReturnKey, forKey: "returnKeyBehavior") }
        else { UserDefaults.standard.removeObject(forKey: "returnKeyBehavior") }
    }

    // MARK: - Harness

    private final class FieldModel: ObservableObject {
        @Published var text = ""
        @Published var isFocused = false
        @Published var hasSelection = false
        @Published var isScrollable = false
        @Published var isAtScrollBottom = true
        var hasSelectionWrites = 0
    }

    private struct Harness: View {
        @ObservedObject var model: FieldModel
        var text: Binding<String>?
        var onReturn: () -> Void = {}
        var onCaret: (Int) -> Void = { _ in }
        var onReplace: (String, String) -> Void = { _, _ in }

        var body: some View {
            VStack {
                Spacer(minLength: 0)
                PastableTextView(
                    text: text ?? $model.text, isFocused: $model.isFocused,
                    hasSelection: Binding(get: { model.hasSelection }, set: {
                        model.hasSelectionWrites += 1
                        model.hasSelection = $0
                    }),
                    isScrollable: $model.isScrollable, isAtScrollBottom: $model.isAtScrollBottom,
                    placeholder: "Ask Senko…", onPasteImage: { _ in }, onPasteFile: { _ in },
                    onReturnKey: onReturn, onCaretChange: onCaret, onSelectionReplace: onReplace)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func mount(_ harness: Harness) throws -> (window: UIWindow, field: PastableUITextView) {
        let window = host.host(harness, settleFor: 0.3)
        let field = try XCTUnwrap(descendants(window, of: PastableUITextView.self).first)
        return (window, field)
    }

    private func descendants<T: UIView>(_ root: UIView, of type: T.Type) -> [T] {
        (root as? T).map { [$0] } ?? root.subviews.flatMap { descendants($0, of: type) }
    }

    /// Runs SwiftUI's pending update without turning the run loop.
    private func flushUpdate(_ window: UIWindow) {
        window.rootViewController?.view.setNeedsLayout()
        window.layoutIfNeeded()
    }

    /// Lets everything already queued on main run: one turn, as the spec counts them.
    private func nextTurn() {
        var ran = false
        DispatchQueue.main.async { ran = true }
        while !ran { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }

    private func settle(_ seconds: TimeInterval = 1, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    private func wait(_ seconds: TimeInterval = 0.3) { settle(seconds) { false } }

    private func placeholder(_ field: PastableUITextView) throws -> UILabel {
        try XCTUnwrap(field.viewWithTag(999) as? UILabel)
    }

    private let fortyLines = (1...40).map { "line \($0)" }.joined(separator: "\n")

    private func maxOffset(_ field: PastableUITextView) -> CGFloat {
        field.contentSize.height - field.bounds.height + field.adjustedContentInset.bottom
    }

    private func scroll(_ field: PastableUITextView, to offset: CGFloat) {
        field.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
        wait(0.1)
    }

    private func perform(_ field: PastableUITextView, input: String, modifiers: UIKeyModifierFlags = []) {
        guard let command = field.keyCommands?.first(where: { $0.input == input && $0.modifierFlags == modifiers }),
              let action = command.action else {
            return XCTFail("no key command for \(input.debugDescription) \(modifiers)")
        }
        field.perform(action, with: command)
    }

    // MARK: - D.18 7: scroll flags after a one-shot set

    func testASingleLongSetIsScrollableInTheSameTurn() throws {
        let model = FieldModel()
        let (window, field) = try mount(Harness(model: model))
        XCTAssertFalse(model.isScrollable)
        XCTAssertTrue(model.isAtScrollBottom)

        model.text = fortyLines
        flushUpdate(window)

        XCTAssertEqual(field.text, fortyLines)
        XCTAssertTrue(field.isScrollEnabled, "scrolling is on before the run loop turns")
        let font = try XCTUnwrap(field.font)
        XCTAssertGreaterThanOrEqual(field.contentSize.height, 40 * font.lineHeight - 1, "nothing is clipped")
        XCTAssertEqual(field.bounds.height, 120, accuracy: 0.5, "the field stays at the natural cap")
        nextTurn()
        XCTAssertTrue(model.isScrollable, "republished within one turn")
    }

    func testClearingSettlesBothFlags() throws {
        let model = FieldModel()
        let (window, field) = try mount(Harness(model: model))
        model.text = fortyLines
        flushUpdate(window)
        wait()
        XCTAssertTrue(model.isScrollable)
        scroll(field, to: 0)
        XCTAssertFalse(model.isAtScrollBottom)

        model.text = ""
        flushUpdate(window)
        XCTAssertFalse(field.isScrollEnabled)
        settle { !model.isScrollable && model.isAtScrollBottom }
        XCTAssertFalse(model.isScrollable)
        XCTAssertTrue(model.isAtScrollBottom)
        XCTAssertLessThan(field.bounds.height, 120, "the field shrinks back")
    }

    // MARK: - D.18 8: at-bottom

    func testAtBottomFollowsTheScrollOffset() throws {
        let model = FieldModel()
        let (window, field) = try mount(Harness(model: model))
        model.text = fortyLines
        flushUpdate(window)
        wait()
        let bottom = maxOffset(field)
        XCTAssertGreaterThan(bottom, 100)

        scroll(field, to: 0)
        XCTAssertFalse(model.isAtScrollBottom, "top of a long draft")
        scroll(field, to: bottom - 1)
        XCTAssertTrue(model.isAtScrollBottom, "within 2 pt of the end")
        scroll(field, to: bottom - 3)
        XCTAssertFalse(model.isAtScrollBottom, "3 pt away is not the end")
        scroll(field, to: bottom + 10)
        XCTAssertTrue(model.isAtScrollBottom, "overscroll past the end counts")
    }

    // MARK: - D.18 10: clear with IME

    /// Marked text as a focused field gets it from the keyboard.
    private func compose(_ text: String, in field: PastableUITextView, model: FieldModel) {
        model.isFocused = true
        settle { field.isFirstResponder }
        XCTAssertTrue(field.isFirstResponder)
        field.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0))
        wait(0.3)
        XCTAssertEqual(field.text, text)
        XCTAssertEqual(model.text, text)
    }

    func testClearingDuringACompositionLeavesNoResidue() throws {
        let model = FieldModel()
        let (window, field) = try mount(Harness(model: model))
        compose("zh", in: field, model: model)
        XCTAssertNotNil(field.markedTextRange)
        XCTAssertTrue(try placeholder(field).isHidden)

        model.text = ""
        flushUpdate(window)
        settle(0.5) { field.text == "" }
        XCTAssertNil(field.markedTextRange, "the composition ends")
        nextTurn()
        wait(0.1)
        XCTAssertEqual(field.text, "")
        XCTAssertEqual(field.selectedRange, NSRange(location: 0, length: 0))
        XCTAssertFalse((try? placeholder(field).isHidden) ?? true)
        XCTAssertEqual(model.text, "", "no residual text comes back")

        // No swallowed keystroke: the next real character still arrives.
        field.insertText("a")
        wait(0.1)
        XCTAssertEqual(field.text, model.text)
        XCTAssertTrue(field.text.hasSuffix("a"))
    }

    func testACompositionIsNotOverwrittenByANonEmptyBinding() throws {
        let model = FieldModel()
        let (window, field) = try mount(Harness(model: model))
        compose("zh", in: field, model: model)

        model.text = "other"
        flushUpdate(window)
        XCTAssertEqual(field.text, "zh")
        XCTAssertNotNil(field.markedTextRange)
    }

    // MARK: - D.18 13: focus gate

    func testASwiftUIRequestFocusesTheField() throws {
        let model = FieldModel()
        let (_, field) = try mount(Harness(model: model))
        XCTAssertFalse(field.isFirstResponder)
        XCTAssertFalse(field.becomeFirstResponder(), "the gate is shut for hand-offs")

        model.isFocused = true
        settle { field.isFirstResponder }
        XCTAssertTrue(field.isFirstResponder)
        XCTAssertTrue(model.isFocused)
    }

    func testResigningClosesTheGateAgain() throws {
        let model = FieldModel()
        let (_, field) = try mount(Harness(model: model))
        model.isFocused = true
        settle { field.isFirstResponder }
        XCTAssertTrue(field.isFirstResponder)

        model.isFocused = false
        settle { !field.isFirstResponder }
        XCTAssertFalse(field.isFirstResponder)
        XCTAssertFalse(field.becomeFirstResponder())
    }

    func testEndingEditingInUIKitClearsTheBinding() throws {
        let model = FieldModel()
        let (_, field) = try mount(Harness(model: model))
        model.isFocused = true
        settle { field.isFirstResponder }

        XCTAssertTrue(field.resignFirstResponder())
        settle { !model.isFocused }
        XCTAssertFalse(model.isFocused)
    }

    func testAPresentedSheetKeepsTheFieldUnfocused() throws {
        let model = FieldModel()
        let (window, field) = try mount(Harness(model: model))
        let root = try XCTUnwrap(window.rootViewController)
        root.present(UIViewController(), animated: false)
        settle { root.presentedViewController != nil }
        XCTAssertNotNil(root.presentedViewController)

        model.isFocused = true
        wait(0.5)
        XCTAssertFalse(field.isFirstResponder)
    }

    // MARK: - Delta section 6, bug 1: the coordinator's stale wrapper

    func testHardwareReturnUsesTheLatestClosure() throws {
        var calls: [String] = []
        let model = FieldModel()
        let (window, field) = try mount(Harness(model: model, onReturn: { calls.append("old") }))
        (window.rootViewController as? UIHostingController<Harness>)?.rootView =
            Harness(model: model, onReturn: { calls.append("new") })
        wait()

        perform(field, input: "\r")
        XCTAssertEqual(calls, ["new"])
    }

    func testSoftReturnUsesTheLatestClosure() throws {
        UserDefaults.standard.set(1, forKey: "returnKeyBehavior")
        var calls: [String] = []
        let model = FieldModel()
        let (window, field) = try mount(Harness(model: model, onReturn: { calls.append("old") }))
        (window.rootViewController as? UIHostingController<Harness>)?.rootView =
            Harness(model: model, onReturn: { calls.append("new") })
        wait()

        let insert = field.delegate?.textView?(field, shouldChangeTextIn: NSRange(location: 0, length: 0), replacementText: "\n")
        wait(0.1)
        XCTAssertEqual(insert, false, "Send on Return swallows the newline")
        XCTAssertEqual(calls, ["new"])
    }

    func testTypingReportsTheCaretToTheLatestClosure() throws {
        var calls: [String] = []
        let model = FieldModel()
        let (window, field) = try mount(Harness(model: model, onCaret: { calls.append("old \($0)") }))
        (window.rootViewController as? UIHostingController<Harness>)?.rootView =
            Harness(model: model, onCaret: { calls.append("new \($0)") })
        wait()
        calls = []

        field.insertText("d")
        wait(0.1)
        XCTAssertEqual(field.text, "d")
        XCTAssertEqual(calls.last, "new 1")
    }

    func testSelectionReplaceAndBindingWritesUseTheLatestRender() throws {
        var replaces: [String] = []
        var oldText = "abc", newText = "abc"
        let model = FieldModel()
        let (window, field) = try mount(Harness(
            model: model, text: Binding(get: { oldText }, set: { oldText = $0 }),
            onReplace: { replaces.append("old \($0)->\($1)") }))
        (window.rootViewController as? UIHostingController<Harness>)?.rootView = Harness(
            model: model, text: Binding(get: { newText }, set: { newText = $0 }),
            onReplace: { replaces.append("new \($0)->\($1)") })
        wait()

        let range = NSRange(location: 1, length: 2)
        field.selectedRange = range
        if field.delegate?.textView?(field, shouldChangeTextIn: range, replacementText: "x") ?? true {
            field.insertText("x")
        }
        wait(0.1)
        XCTAssertEqual(replaces, ["new bc->x"])
        XCTAssertEqual(newText, "ax")
        XCTAssertEqual(field.text, "ax")
    }

    // MARK: - Delta section 6, bug 3: `hasSelection` writes

    func testMovingTheCaretNeverWritesHasSelection() throws {
        var carets: [Int] = []
        let model = FieldModel()
        model.text = "abcdef"
        let (_, field) = try mount(Harness(model: model, onCaret: { carets.append($0) }))
        wait()
        model.hasSelectionWrites = 0
        carets = []

        for location in [1, 2, 3, 4] {
            field.selectedRange = NSRange(location: location, length: 0)
            wait(0.05)
        }
        XCTAssertEqual(carets, [1, 2, 3, 4], "the moves reached the field's delegate")
        XCTAssertFalse(model.hasSelection)
        XCTAssertEqual(model.hasSelectionWrites, 0)
    }

    func testHasSelectionFollowsTheSelectionLength() throws {
        let model = FieldModel()
        model.text = "abcdef"
        let (_, field) = try mount(Harness(model: model))
        wait()

        field.selectedRange = NSRange(location: 1, length: 2)
        settle { model.hasSelection }
        XCTAssertTrue(model.hasSelection)
        field.selectedRange = NSRange(location: 1, length: 0)
        settle { !model.hasSelection }
        XCTAssertFalse(model.hasSelection)
    }
}
