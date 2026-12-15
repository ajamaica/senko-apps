import SwiftUI
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Senko

/// Behaviour the clean-room composer adds or changes on top of the
/// characterization suites (`Characterization/Chat/ChatComposer*`): the shared
/// icon table, safe tile metrics, hardware Return during a composition, a
/// repeated pending caret, the status-bar tap, own-window measuring and the
/// file tile an undecodable image falls back to.
///
/// Device-dependent: hosted in 390 pt windows on the iPhone Duo simulator (iOS 27.1).
@MainActor
final class ChatComposerRewriteTests: XCTestCase {
    private var host: ChatScreenHost!
    private var savedReturnKey: Any?
    private var windows: [UIWindow] = []
    private var cleanup: [URL] = []

    override func setUp() async throws {
        host = ChatScreenHost()
        try await host.waitForScene()
        savedReturnKey = UserDefaults.standard.object(forKey: "returnKeyBehavior")
    }

    override func tearDown() async throws {
        host.tearDown()
        host = nil
        windows.forEach { $0.isHidden = true; $0.rootViewController = nil }
        windows = []
        cleanup.forEach { try? FileManager.default.removeItem(at: $0) }
        cleanup = []
        if let savedReturnKey { UserDefaults.standard.set(savedReturnKey, forKey: "returnKeyBehavior") }
        else { UserDefaults.standard.removeObject(forKey: "returnKeyBehavior") }
    }

    // MARK: - Harness

    private final class Model: ObservableObject {
        @Published var text = ""
        @Published var isFocused = false
        @Published var caret: Int?
    }

    private struct Harness: View {
        @ObservedObject var model: Model
        var onReturn: () -> Void = {}
        var onCaret: (Int) -> Void = { _ in }
        var label: String?
        var body: some View {
            VStack {
                PastableTextView(text: $model.text, isFocused: $model.isFocused, hasSelection: .constant(false),
                                 isScrollable: .constant(false), isAtScrollBottom: .constant(true),
                                 placeholder: "Ask Senko…", onPasteImage: { _ in }, onPasteFile: { _ in },
                                 onReturnKey: onReturn, onCaretChange: onCaret, desiredCaret: model.caret,
                                 accessibilityLabel: label)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
    }

    private func mount(_ harness: Harness) throws -> (UIWindow, PastableUITextView) {
        let window = host.host(harness, settleFor: 0.3)
        return (window, try XCTUnwrap(find(window)))
    }

    private func find(_ root: UIView) -> PastableUITextView? {
        (root as? PastableUITextView) ?? root.subviews.lazy.compactMap(find).first
    }

    private func settle(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    private func perform(_ view: PastableUITextView, _ input: String, _ modifiers: UIKeyModifierFlags = []) throws {
        let command = try XCTUnwrap(view.keyCommands?.first { $0.input == input && $0.modifierFlags == modifiers })
        view.perform(command.action, with: command)
    }

    // MARK: - Pure rules

    func testOneIconTableServesChipsAndSentTiles() {
        XCTAssertEqual(AttachmentFileIcon.symbol(forFileName: "a.PDF"), "doc.richtext")
        XCTAssertEqual(AttachmentFileIcon.symbol(forFileName: "x.unknown"), "doc")
        XCTAssertEqual(AttachmentFileIcon.symbol(forFileName: "no-extension"), "doc")
        XCTAssertEqual(AttachmentFileIcon.symbol(forExtension: "Markdown"), "doc.text")
        XCTAssertEqual(AttachmentFileIcon.symbol(forExtension: "MKV"), "film")
        XCTAssertEqual(AttachmentFileIcon.symbol(forExtension: "m4a"), "waveform")
        XCTAssertEqual(AttachmentFileIcon.symbol(forExtension: "7z"), "doc.zipper")
    }

    func testTileMetricsSurviveWidthsThatAreNotNumbers() {
        XCTAssertEqual(UserAttachmentTileMetrics.tilesPerRow(availableWidth: .nan), 1)
        XCTAssertEqual(UserAttachmentTileMetrics.tilesPerRow(availableWidth: -40), 1)
        XCTAssertGreaterThan(UserAttachmentTileMetrics.tilesPerRow(availableWidth: .infinity), 100)
        XCTAssertEqual(UserAttachmentTileMetrics.blockHeight(count: 3, availableWidth: .infinity), 70)
        XCTAssertEqual(UserAttachmentTileMetrics.blockHeight(count: 2, availableWidth: .nan), 140)
    }

    func testTheLongTextRuleAtItsEdges() {
        XCTAssertFalse(ComposerPasteRules.isLongText(String(repeating: "字", count: 1200)))
        XCTAssertTrue(ComposerPasteRules.isLongText(String(repeating: "字", count: 1201)))
        XCTAssertFalse(ComposerPasteRules.isLongText(String(repeating: "word ", count: 1000)))
        XCTAssertTrue(ComposerPasteRules.isLongText(String(repeating: "word ", count: 1001)))
        XCTAssertFalse(ComposerPasteRules.isLongText(""))
    }

    // MARK: - Keys

    /// Shift+Return types a new line even when Return sends.
    func testShiftReturnNeverSendsInSendOnReturnMode() throws {
        UserDefaults.standard.set(1, forKey: "returnKeyBehavior")
        var returns = 0
        let model = Model()
        model.text = "a"
        let (_, view) = try mount(Harness(model: model, onReturn: { returns += 1 }))
        view.selectedRange = NSRange(location: 1, length: 0)
        try perform(view, "\r", .shift)
        settle(0.2)
        XCTAssertEqual(view.text, "a\n")
        XCTAssertEqual(model.text, "a\n")
        XCTAssertEqual(returns, 0)
    }

    /// Behaviour change: a hardware Return during an input-method composition
    /// confirms the composition instead of sending half a word.
    func testHardwareReturnConfirmsACompositionFirst() throws {
        var returns = 0
        let model = Model()
        let (_, view) = try mount(Harness(model: model, onReturn: { returns += 1 }))
        model.isFocused = true
        settle(1) { view.isFirstResponder }
        XCTAssertTrue(view.isFirstResponder)
        view.setMarkedText("zh", selectedRange: NSRange(location: 2, length: 0))
        settle(0.2)
        try perform(view, "\r")
        XCTAssertNil(view.markedTextRange)
        XCTAssertEqual(returns, 0)
        XCTAssertEqual(view.text, "zh")
        try perform(view, "\r")
        XCTAssertEqual(returns, 1, "the next Return goes to the caller")
    }

    // MARK: - Caret

    /// The same pending caret applies again when new text arrives with it.
    func testAPendingCaretRepeatsWithNewText() throws {
        let model = Model()
        let (window, view) = try mount(Harness(model: model))
        model.text = "abc"
        model.caret = 1
        host.settle(window, 0.3)
        XCTAssertEqual(view.selectedRange, NSRange(location: 1, length: 0))
        view.selectedRange = NSRange(location: 3, length: 0)
        host.settle(window, 0.2)
        XCTAssertEqual(view.selectedRange, NSRange(location: 3, length: 0), "an unrelated update leaves the user's caret")

        model.text = "xyz"
        host.settle(window, 0.3)
        XCTAssertEqual(view.selectedRange, NSRange(location: 1, length: 0))
    }

    // MARK: - Layout

    /// Behaviour change: the composer never claims the status-bar tap from the transcript.
    func testTheFieldLeavesTheStatusBarTapToTheTranscript() throws {
        let (_, view) = try mount(Harness(model: Model()))
        XCTAssertFalse(view.scrollsToTop)
    }

    /// With no width proposed and none of its own yet, the field measures
    /// against its own window, not the key window.
    func testMeasuringWithoutAWidthUsesItsOwnWindow() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 250, height: 400))
        window.rootViewController = UIViewController()
        window.isHidden = false
        windows.append(window)
        let view = PastableUITextView(frame: .zero)
        window.rootViewController?.view.addSubview(view)
        XCTAssertEqual(view.bounds.width, 0)
        XCTAssertEqual(view.measuringWidth(for: nil), 250)
        XCTAssertEqual(view.measuringWidth(for: 120), 120)
        XCTAssertEqual(view.preferredHeight(forWidth: 0), view.lineHeight, "a zero-width pass reports one line")
    }

    // MARK: - Chips

    /// An image the thumbnailer can't read shows as a file tile with its name.
    func testAnUndecodableImageChipShowsItsName() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("rewrite-\(UUID().uuidString).png")
        try Data("not an image".utf8).write(to: url)
        cleanup.append(url)
        let attachment = InputAttachment(fileName: "broken.png", cacheURL: url, kind: .image)
        let window = host.host(InputAttachmentGridView(attachments: [attachment], onRemove: { _ in }))
        var labels: [String] = []
        let end = Date().addingTimeInterval(3)
        while Date() < end, !labels.contains(where: { $0.contains("broken.png") }) {
            host.settle(window, 0.1)
            labels = host.nodes(in: window).map(\.label)
        }
        XCTAssertTrue(labels.contains { $0.contains("broken.png") }, "\(labels)")
    }
    // MARK: - Review fixes

    /// Only a touch that stayed put focuses; a swipe-to-send or short drag never does.
    func testOnlyAStillTouchCountsAsATap() {
        let start = CGPoint(x: 100, y: 100)
        XCTAssertTrue(PastableUITextView.isTap(from: start, to: CGPoint(x: 106, y: 108), scrolled: false))
        XCTAssertFalse(PastableUITextView.isTap(from: start, to: CGPoint(x: 100, y: 70), scrolled: false), "an upward swipe")
        XCTAssertFalse(PastableUITextView.isTap(from: start, to: start, scrolled: true))
        XCTAssertFalse(PastableUITextView.isTap(from: nil, to: start, scrolled: false))
    }

    /// During a composition the arrows and Tab belong to the input method; Return
    /// still confirms it, through the responder chain.
    func testACompositionKeepsArrowsAndTabForTheInputMethod() throws {
        var returns = 0
        let model = Model()
        let (window, view) = try mount(Harness(model: model, onReturn: { returns += 1 }))
        model.isFocused = true
        settle(1) { view.isFirstResponder }
        XCTAssertEqual(view.keyCommands?.count, 5)
        view.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
        settle(0.2)
        let composing = try XCTUnwrap(view.keyCommands)
        XCTAssertEqual(composing.map(\.input), ["\r", "\r"])
        view.upArrowPressed()
        view.tabPressed()
        XCTAssertEqual(view.text, "ni")
        XCTAssertNotNil(view.markedTextRange, "nothing moved the composition")

        let confirm = try XCTUnwrap(composing.first { $0.modifierFlags.isEmpty })
        XCTAssertTrue(UIApplication.shared.sendAction(try XCTUnwrap(confirm.action), to: nil, from: confirm, for: nil))
        host.settle(window, 0.2)
        XCTAssertNil(view.markedTextRange)
        XCTAssertEqual(returns, 0)
        XCTAssertEqual(view.keyCommands?.count, 5)
    }

    /// Key commands invoked without a sender (`perform(_:)`, as the Office card's
    /// tests do) are safe: the handlers read no argument.
    func testKeyCommandsRunWithoutASender() throws {
        var returns = 0
        let (_, view) = try mount(Harness(model: Model(), onReturn: { returns += 1 }))
        for _ in 0..<50 {
            let command = try XCTUnwrap(view.keyCommands?.first { $0.input == "\r" && $0.modifierFlags.isEmpty })
            view.perform(try XCTUnwrap(command.action))
        }
        XCTAssertEqual(returns, 50)
    }

    /// Shift+Return dispatched through the responder chain to the focused field.
    func testShiftReturnThroughTheResponderChain() throws {
        UserDefaults.standard.set(1, forKey: "returnKeyBehavior")
        var returns = 0
        let model = Model()
        model.text = "a"
        let (window, view) = try mount(Harness(model: model, onReturn: { returns += 1 }))
        model.isFocused = true
        settle(1) { view.isFirstResponder }
        view.selectedRange = NSRange(location: 1, length: 0)
        let command = try XCTUnwrap(view.keyCommands?.first { $0.input == "\r" && $0.modifierFlags == .shift })
        XCTAssertTrue(UIApplication.shared.sendAction(try XCTUnwrap(command.action), to: nil, from: command, for: nil))
        host.settle(window, 0.2)
        XCTAssertEqual(model.text, "a\n")
        XCTAssertEqual(returns, 0)
    }

    /// Text set from outside reports where the caret went, so a pending caret clears.
    func testOutsideTextReportsTheCaret() throws {
        var carets: [Int] = []
        let model = Model()
        let (window, _) = try mount(Harness(model: model, onCaret: { carets.append($0) }))
        carets = []
        model.text = "hello"
        host.settle(window, 0.3)
        XCTAssertEqual(carets.last, 5)
    }

    /// VoiceOver and Voice Control focus the field without a touch; the chat names it.
    func testAssistiveActivationFocusesAndTheFieldHasALabel() throws {
        let model = Model()
        let (window, view) = try mount(Harness(model: model, label: "Message"))
        XCTAssertEqual(view.accessibilityLabel, "Message")
        XCTAssertFalse(view.isFirstResponder)
        XCTAssertTrue(view.accessibilityActivate())
        host.settle(window, 0.3)
        XCTAssertTrue(view.isFirstResponder)
        XCTAssertTrue(model.isFocused)
    }

    /// A copy whose field went away is deleted, not left in tmp.
    func testACopyForAFieldThatIsGoneIsDeleted() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("rewrite-orphan-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: url)
        PastableUITextView.deliver(url, to: nil)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testAChipReorderIsNotADropIntoTheField() {
        let chip = ChipDragState.provider(for: UUID())
        let text = NSItemProvider(object: "hello" as NSString)
        XCTAssertTrue(PastableUITextView.isChipReorder(local: true, providers: [chip]))
        XCTAssertFalse(PastableUITextView.isChipReorder(local: false, providers: [chip]))
        XCTAssertFalse(PastableUITextView.isChipReorder(local: true, providers: [text]))
        XCTAssertFalse(PastableUITextView.isChipReorder(local: true, providers: [chip, text]))
    }

    // MARK: - Drop

    private func dropField() throws -> (UIWindow, PastableUITextView) {
        try mount(Harness(model: Model()))
    }

    private func drop(_ providers: [NSItemProvider], on view: PastableUITextView) throws {
        let interaction = try XCTUnwrap(view.interactions.compactMap { $0 as? UIDropInteraction }.first)
        interaction.delegate?.dropInteraction?(interaction, performDrop: RewriteDropSession(providers: providers))
    }

    /// Behaviour change: rich text (Notes, a web page) drops in as plain text, not as an attachment.
    func testDroppedRichTextGoesInAsPlainText() throws {
        var files: [URL] = []
        let (window, view) = try dropField()
        view.onPasteFile = { files.append($0) }
        let rich = NSAttributedString(string: "Bold idea", attributes: [.font: UIFont.boldSystemFont(ofSize: 14)])
        try drop([NSItemProvider(object: rich)], on: view)
        let end = Date().addingTimeInterval(2)
        while Date() < end, view.text.isEmpty { host.settle(window, 0.1) }
        XCTAssertEqual(view.text, "Bold idea")
        XCTAssertEqual(files, [])
    }

    /// Behaviour change: a dropped file URL is copied (under its security scope), not passed on.
    func testADroppedFileURLIsCopied() throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("rewrite-drop-\(UUID().uuidString.prefix(6)).txt")
        try Data("dropped".utf8).write(to: source)
        cleanup.append(source)
        var files: [URL] = []
        let (window, view) = try dropField()
        view.onPasteFile = { files.append($0) }
        let provider = NSItemProvider(object: source as NSURL)
        provider.suggestedName = source.lastPathComponent
        try drop([provider], on: view)
        let end = Date().addingTimeInterval(2)
        while Date() < end, files.isEmpty { host.settle(window, 0.1) }
        let copy = try XCTUnwrap(files.first)
        cleanup.append(copy)
        XCTAssertNotEqual(copy, source)
        XCTAssertTrue(copy.lastPathComponent.hasSuffix("_" + source.lastPathComponent), copy.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: copy), Data("dropped".utf8))
    }

    /// A named file that also reads as text (notes.txt) is still attached, not typed in.
    func testADroppedNamedTextFileIsAttached() throws {
        var files: [URL] = []
        let (window, view) = try dropField()
        view.onPasteFile = { files.append($0) }
        let provider = NSItemProvider(object: "file body" as NSString)
        provider.suggestedName = "notes.txt"
        try drop([provider], on: view)
        let end = Date().addingTimeInterval(2)
        while Date() < end, files.isEmpty { host.settle(window, 0.1) }
        let copy = try XCTUnwrap(files.first)
        cleanup.append(copy)
        XCTAssertNotNil(copy.lastPathComponent.range(of: #"^[0-9A-F]{8}_notes\.txt$"#, options: .regularExpression),
                        copy.lastPathComponent)
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "file body")
        XCTAssertEqual(view.text, "", "the file's text is not typed into the draft")
    }

    /// A chip drag's id that loads after the drag left or ended doesn't revive it.
    func testALateChipRecoveryAfterTheDragEndedIsIgnored() {
        let state = ChipDragState()
        var moves: [String] = []
        state.onMove = { moves.append("\($0)->\($1)") }
        let chip = UUID(), target = UUID()

        let started = state.generation
        state.end()
        state.recover(chip, to: target, generation: started)
        XCTAssertNil(state.dragging)
        XCTAssertEqual(moves, [])

        state.begin(UUID())
        let stale = state.generation - 1
        state.recover(chip, to: target, generation: stale)
        XCTAssertEqual(moves, [], "a callback from an earlier drag")

        state.end()
        let current = state.generation
        state.recover(chip, to: target, generation: current)
        XCTAssertEqual(state.dragging, chip)
        XCTAssertEqual(moves, ["\(chip)->\(target)"], "a re-entry with nothing ended in between")
    }

    /// A field that left the screen drops its handlers, so a late import deletes its copy.
    func testAFieldThatLeftTheScreenDeletesLateImports() throws {
        var files: [URL] = []
        let window = host.host(AnyView(VStack {
            PastableTextView(
                text: .constant(""), isFocused: .constant(false), hasSelection: .constant(false),
                isScrollable: .constant(false), isAtScrollBottom: .constant(true), placeholder: "p",
                onPasteImage: { _ in }, onPasteFile: { files.append($0) })
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }), settleFor: 0.3)
        let controller = try XCTUnwrap(window.rootViewController as? UIHostingController<AnyView>)
        let view = try XCTUnwrap(find(window))
        XCTAssertNotNil(view.onPasteFile)

        controller.rootView = AnyView(EmptyView())
        host.settle(window, 0.3)
        XCTAssertNil(view.onPasteFile)
        XCTAssertNil(view.onPasteImage)

        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("rewrite-late-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: copy)
        PastableUITextView.deliver(copy, to: view)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertEqual(files, [])
    }

    // MARK: - Trailing newline

    private func caretIsVisible(_ view: PastableUITextView) -> Bool {
        // The caret rect runs a little past the line; its middle must be in view.
        let caret = view.caretRect(for: view.endOfDocument)
        let visible = CGRect(origin: view.contentOffset, size: view.bounds.size)
        return visible.insetBy(dx: -1, dy: 0).contains(CGPoint(x: caret.midX, y: caret.midY))
    }

    /// Return after "a" makes the field two lines tall, with the caret on the new line in view.
    func testATrailingNewlineGrowsTheField() throws {
        let model = Model()
        let (window, view) = try mount(Harness(model: model))
        model.text = "a"
        host.settle(window, 0.3)
        let line = view.lineHeight
        view.selectedRange = NSRange(location: 1, length: 0)
        view.insertText("\n")
        host.settle(window, 0.3)
        XCTAssertEqual(model.text, "a\n")
        XCTAssertEqual(view.bounds.height, 2 * line, accuracy: 2)
        XCTAssertGreaterThan(view.caretRect(for: view.endOfDocument).minY, line / 2, "the caret is on the second line")
        XCTAssertTrue(caretIsVisible(view))
    }

    /// At the growth cap a trailing newline turns scrolling on and keeps the caret reachable.
    func testATrailingNewlineAtTheCapScrolls() throws {
        let model = Model()
        let (window, view) = try mount(Harness(model: model))
        model.text = (1...6).map { "line \($0)" }.joined(separator: "\n")
        host.settle(window, 0.3)
        XCTAssertFalse(view.isScrollEnabled, "six lines fit the 120 pt cap")
        view.selectedRange = NSRange(location: (model.text as NSString).length, length: 0)
        view.insertText("\n")
        host.settle(window, 0.4)
        XCTAssertTrue(view.isScrollEnabled)
        XCTAssertEqual(view.bounds.height, view.maxHeight, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(view.contentSize.height, 7 * view.lineHeight - 1)
        view.scrollRectToVisible(view.caretRect(for: view.endOfDocument), animated: false)
        host.settle(window, 0.2)
        XCTAssertTrue(caretIsVisible(view))
    }

    /// A composition on the new line measures the same way.
    func testACompositionAfterATrailingNewlineKeepsTheHeight() throws {
        let model = Model()
        let (window, view) = try mount(Harness(model: model))
        model.isFocused = true
        settle(1) { view.isFirstResponder }
        model.text = "a\n"
        host.settle(window, 0.3)
        let twoLines = view.bounds.height
        XCTAssertEqual(twoLines, 2 * view.lineHeight, accuracy: 2)
        view.selectedRange = NSRange(location: 2, length: 0)
        view.setMarkedText("zh", selectedRange: NSRange(location: 2, length: 0))
        host.settle(window, 0.3)
        XCTAssertEqual(view.bounds.height, twoLines, accuracy: 0.5)
        view.unmarkText()
        view.insertText("\n")
        host.settle(window, 0.3)
        XCTAssertEqual(view.bounds.height, 3 * view.lineHeight, accuracy: 2)
        XCTAssertTrue(caretIsVisible(view))
    }

    // MARK: - Localized hint

    /// The swipe hint's caption comes from the string catalog in either state.
    func testTheSwipeHintIsLocalized() {
        func labels(_ enqueue: Bool) -> [String] {
            let window = host.host(SwipeToSendHint(progress: 1, armFraction: SwipeToSend.armFraction,
                                                   location: CGPoint(x: 100, y: 300), isEnqueue: enqueue)
                .environment(\.locale, Locale(identifier: "es")))
            return host.nodes(in: window).map(\.label)
        }
        XCTAssertTrue(labels(false).contains("Suelta para enviar"), "\(labels(false))")
        XCTAssertTrue(labels(true).contains("Suelta para poner en cola"), "\(labels(true))")
    }

    /// Providers built outside the main actor: their handlers run on the provider's queue.
    nonisolated private static func failingFileProvider() -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = "wanted.txt"
        provider.registerFileRepresentation(forTypeIdentifier: UTType.fileURL.identifier, fileOptions: [],
                                            visibility: .all) { done in
            done(nil, false, CocoaError(.fileReadNoPermission))
            return nil
        }
        return provider
    }

    nonisolated private static func fileProvider(for url: URL) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = "wanted.txt"
        provider.registerFileRepresentation(forTypeIdentifier: UTType.fileURL.identifier, fileOptions: [],
                                            visibility: .all) { done in
            done(url, false, nil)
            return nil
        }
        return provider
    }

    /// A pasted file whose provider keeps failing attaches nothing, even if the
    /// clipboard meanwhile holds another file: only the pasted item is ever read.
    func testAFailingPastedFileNeverAttachesAnotherFile() throws {
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("rewrite-other-\(UUID().uuidString.prefix(6)).txt")
        try Data("other".utf8).write(to: other)
        cleanup.append(other)
        UIPasteboard.general.itemProviders = [Self.failingFileProvider()]
        let (window, view) = try mount(Harness(model: Model()))
        var files: [URL] = []
        view.onPasteFile = { files.append($0) }
        view.paste(nil)
        // While the field retries, the clipboard changes to a different file under the same name.
        UIPasteboard.general.itemProviders = [Self.fileProvider(for: other)]
        host.settle(window, 2.5)
        files.forEach { cleanup.append($0) }
        XCTAssertEqual(files, [], "nothing from the new clipboard is attached")
    }
}

/// `UIDropSession` for a drop that never went through the system drag.
private final class RewriteDropSession: NSObject, @preconcurrency ProgressReporting, UIDropSession {
    let items: [UIDragItem]
    var progress = Progress()
    var progressIndicatorStyle: UIDropSessionProgressIndicatorStyle = .none
    let localDragSession: UIDragSession? = nil
    let allowsMoveOperation = false
    let isRestrictedToDraggingApplication = false

    init(providers: [NSItemProvider]) {
        items = providers.map(UIDragItem.init(itemProvider:))
    }

    func location(in view: UIView) -> CGPoint { .zero }

    func hasItemsConforming(toTypeIdentifiers typeIdentifiers: [String]) -> Bool {
        items.contains { item in typeIdentifiers.contains { item.itemProvider.hasItemConformingToTypeIdentifier($0) } }
    }

    func canLoadObjects(ofClass aClass: any NSItemProviderReading.Type) -> Bool {
        items.contains { $0.itemProvider.canLoadObject(ofClass: aClass) }
    }

    func loadObjects(ofClass aClass: any NSItemProviderReading.Type,
                     completion: @escaping ([any NSItemProviderReading]) -> Void) -> Progress {
        completion([])
        return Progress()
    }
}
