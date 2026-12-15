import SwiftUI
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Senko

/// Chat spec part D (§D.1, test gaps D.18 1–6, 9, 11–12): the composer text
/// field — paste routing (file URL, image, long text to a `pasted_*.txt`
/// file), the Insert Line Break menu gate, hardware key commands, caret and
/// selection callbacks, and the pinned height.
///
/// Device-dependent: the pinned-height and caret checks lay out a 320 pt field
/// and were recorded on the iPhone Duo simulator (iOS 27.1).
@MainActor
final class ChatComposerFieldCharacterizationTests: XCTestCase {
    private var windows: [UIWindow] = []
    private var savedPasteboard: [[String: Any]] = []
    private var savedReturnKey: Any?

    override func setUp() async throws {
        savedPasteboard = UIPasteboard.general.items
        savedReturnKey = UserDefaults.standard.object(forKey: "returnKeyBehavior")
    }

    override func tearDown() async throws {
        windows.forEach { $0.isHidden = true; $0.rootViewController = nil }
        windows = []
        UIPasteboard.general.items = savedPasteboard
        if let savedReturnKey { UserDefaults.standard.set(savedReturnKey, forKey: "returnKeyBehavior") }
        else { UserDefaults.standard.removeObject(forKey: "returnKeyBehavior") }
    }

    // MARK: - Helpers

    private func field() -> PastableUITextView {
        let view = PastableUITextView(frame: CGRect(x: 0, y: 0, width: 320, height: 80))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        let host = UIViewController()
        window.rootViewController = host
        host.view.addSubview(view)
        window.isHidden = false
        windows.append(window)
        return view
    }

    private func host<V: View>(_ view: V, height: CGFloat = 800) -> UIView {
        let controller = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: height))
        window.rootViewController = controller
        window.isHidden = false
        windows.append(window)
        window.layoutIfNeeded()
        return controller.view
    }

    private func descendants<T: UIView>(_ root: UIView, of type: T.Type) -> [T] {
        (root as? T).map { [$0] } ?? root.subviews.flatMap { descendants($0, of: type) }
    }

    private func settle(_ seconds: TimeInterval = 0.3, until: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !until() { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    private struct PasteResult {
        var files: [URL] = []
        var images = 0
    }

    private func paste(_ text: String) -> (PasteResult, PastableUITextView) {
        UIPasteboard.general.items = []
        UIPasteboard.general.string = text
        let view = field()
        var result = PasteResult()
        view.onPasteFile = { result.files.append($0) }
        view.onPasteImage = { _ in result.images += 1 }
        view.paste(nil)
        settle(0.1)
        return (result, view)
    }

    // MARK: - Paste routing

    func testLongEnglishTextBecomesAFileOverOneThousandWords() throws {
        let long = String(repeating: "word ", count: 1001)
        let (result, view) = paste(long)
        XCTAssertEqual(result.files.count, 1)
        let url = try XCTUnwrap(result.files.first)
        XCTAssertNotNil(url.lastPathComponent.range(of: #"^pasted_[0-9A-F]{8}\.txt$"#, options: .regularExpression),
                        url.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: url), Data(long.utf8))
        XCTAssertEqual(view.text, "")

        let (atLimit, _) = paste(String(repeating: "word ", count: 1000))
        XCTAssertEqual(atLimit.files.count, 0, "1000 words stay text")
    }

    /// The word rule only applies when ASCII letters are more than half of
    /// the characters. One-letter words ("w ") are exactly half, so the
    /// 1200-character rule decides.
    func testHalfLetterTextUsesTheCharacterRule() {
        XCTAssertEqual(paste(String(repeating: "w ", count: 600)).0.files.count, 0, "1200 characters")
        XCTAssertEqual(paste(String(repeating: "w ", count: 601)).0.files.count, 1, "1202 characters")
    }

    func testLongCJKTextUsesTheCharacterRule() {
        XCTAssertEqual(paste(String(repeating: "字", count: 1201)).0.files.count, 1)
        XCTAssertEqual(paste(String(repeating: "字", count: 1200)).0.files.count, 0)
        let mixed = String(repeating: "a", count: 600) + String(repeating: "字", count: 700)
        XCTAssertEqual(paste(mixed).0.files.count, 1, "600 letters ≤ 1300/2 → 1300 characters > 1200")
    }

    func testFileURLWinsOverAnImage() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("char-paste-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }
        UIPasteboard.general.items = [[UTType.fileURL.identifier: file as NSURL, UTType.png.identifier: image.pngData()!]]
        let view = field()
        var files: [URL] = [], images = 0
        view.onPasteFile = { files.append($0) }
        view.onPasteImage = { _ in images += 1 }
        view.paste(nil)
        settle(0.5) { !files.isEmpty }
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(images, 0)

        UIPasteboard.general.images = [image, image]
        files = []
        view.paste(nil)
        settle(0.2)
        XCTAssertEqual(images, 2, "one callback per image")
        XCTAssertEqual(files.count, 0)
    }

    // MARK: - Menu and keys

    func testInsertLineBreakIsOfferedOnlyInSendOnReturnMode() {
        let view = field()
        let action = #selector(PastableUITextView.insertLineBreakFromMenu(_:))
        UserDefaults.standard.set(1, forKey: "returnKeyBehavior")
        XCTAssertTrue(view.canPerformAction(action, withSender: nil))
        UserDefaults.standard.set(0, forKey: "returnKeyBehavior")
        XCTAssertFalse(view.canPerformAction(action, withSender: nil))
        view.text = "ab"
        view.selectedRange = NSRange(location: 1, length: 0)
        view.insertLineBreakFromMenu(nil)
        XCTAssertEqual(view.text, "a\nb")
    }

    private func perform(_ view: PastableUITextView, input: String, modifiers: UIKeyModifierFlags = []) {
        guard let command = view.keyCommands?.first(where: { $0.input == input && $0.modifierFlags == modifiers }),
              let action = command.action else {
            return XCTFail("no key command for \(input.debugDescription) \(modifiers)")
        }
        view.perform(action, with: command)
    }

    func testHardwareKeyCommands() {
        let view = field()
        XCTAssertEqual(view.keyCommands?.count, 5)
        view.text = "ab"
        view.selectedRange = NSRange(location: 2, length: 0)
        perform(view, input: "\r", modifiers: .shift)
        XCTAssertEqual(view.text, "ab\n", "Shift+Return inserts a newline")

        var returns = 0
        view.onReturnKey = { returns += 1 }
        perform(view, input: "\r")
        XCTAssertEqual(returns, 1)
        XCTAssertEqual(view.text, "ab\n", "plain Return only reports")

        view.onTab = { false }
        perform(view, input: "\t")
        XCTAssertEqual(view.text, "ab\n\t", "an unconsumed Tab inserts a tab")
        view.onTab = { true }
        perform(view, input: "\t")
        XCTAssertEqual(view.text, "ab\n\t")

        view.text = "one\ntwo"
        view.selectedRange = NSRange(location: 6, length: 0)
        view.onArrowUp = { true }
        perform(view, input: UIKeyCommand.inputUpArrow)
        XCTAssertEqual(view.selectedRange, NSRange(location: 6, length: 0), "a consumed Up does not move the caret")
    }

    // MARK: - Wrapper (PastableTextView)

    private struct Field: View {
        @State var text: String
        var desiredCaret: Int?
        var maxHeightOverride: CGFloat?
        var onCaret: (Int) -> Void = { _ in }
        var onReplace: (String, String) -> Void = { _, _ in }
        var body: some View {
            PastableTextView(text: $text, isFocused: .constant(false), hasSelection: .constant(false),
                             isScrollable: .constant(false), isAtScrollBottom: .constant(true),
                             placeholder: "Ask Senko…", onPasteImage: { _ in }, onPasteFile: { _ in },
                             onCaretChange: onCaret, onSelectionReplace: onReplace,
                             desiredCaret: desiredCaret, maxHeightOverride: maxHeightOverride)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    func testDesiredCaretIsClampedAndTypingReportsTheCaret() throws {
        var carets: [Int] = []
        let root = host(Field(text: "abc", desiredCaret: 999, onCaret: { carets.append($0) }))
        settle(1) { !self.descendants(root, of: PastableUITextView.self).isEmpty }
        let view = try XCTUnwrap(descendants(root, of: PastableUITextView.self).first)
        settle(0.5) { view.selectedRange == NSRange(location: 3, length: 0) }
        XCTAssertEqual(view.selectedRange, NSRange(location: 3, length: 0))
        view.insertText("d")
        settle(0.3)
        XCTAssertEqual(carets.last, 4)
    }

    func testReplacingASelectionReportsBeforeAndAfter() throws {
        var replaces: [String] = []
        let root = host(Field(text: "abc", onReplace: { replaces.append("\($0)->\($1)") }))
        settle(1) { !self.descendants(root, of: PastableUITextView.self).isEmpty }
        let view = try XCTUnwrap(descendants(root, of: PastableUITextView.self).first)
        // Typing goes through the text view's delegate; drive it as the keyboard does.
        func type(_ text: String, over range: NSRange) {
            view.selectedRange = range
            if view.delegate?.textView?(view, shouldChangeTextIn: range, replacementText: text) ?? true {
                view.insertText(text)
            }
            settle(0.2)
        }
        type("x", over: NSRange(location: 1, length: 2))
        XCTAssertEqual(replaces, ["bc->x"])
        type("y", over: NSRange(location: 2, length: 0))
        XCTAssertEqual(replaces, ["bc->x"], "plain insertion does not report")
    }

    func testPinnedHeightOverridesGrowth() throws {
        let root = host(Field(text: "a", maxHeightOverride: 400))
        settle(1) { (self.descendants(root, of: PastableUITextView.self).first?.bounds.height ?? 0) >= 399 }
        let view = try XCTUnwrap(descendants(root, of: PastableUITextView.self).first)
        XCTAssertEqual(view.bounds.height, 400, accuracy: 0.5)
        let caret = view.caretRect(for: view.beginningOfDocument)
        XCTAssertLessThan(caret.minY, view.textContainerInset.top + 1, "the first line sits at the top")
    }

    func testAFreshFieldRefusesFirstResponder() {
        let view = field()
        XCTAssertFalse(view.allowsFirstResponder)
        XCTAssertFalse(view.becomeFirstResponder())
    }
}
