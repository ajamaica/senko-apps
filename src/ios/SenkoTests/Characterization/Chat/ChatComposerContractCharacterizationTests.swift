import SwiftUI
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Senko

/// Chat spec §D.1 and §D.2 beyond the D.18 gaps: everything else a rewrite of
/// the field and its chips could lose without a compile error. Text layout,
/// return-key states, marked text, the paste gate, drop classes, chips, sent
/// and queued tiles, the swipe hint, the camera picker and accessibility sizes.
///
/// Device-dependent: recorded in 390 pt windows on the iPhone Duo simulator
/// (iOS 27.1, en).
@MainActor
final class ChatComposerContractCharacterizationTests: XCTestCase {
    private var host: ChatScreenHost!
    private var savedReturnKey: Any?
    private var suites: [String] = []
    private var cleanup: [URL] = []

    override func setUp() async throws {
        host = ChatScreenHost()
        try await host.waitForScene()
        // Never read what another app or test left there: iOS asks first ("Allow Paste") and the test would wait for an answer.
        UIPasteboard.general.items = []
        savedReturnKey = UserDefaults.standard.object(forKey: "returnKeyBehavior")
        UserDefaults.standard.set(0, forKey: "returnKeyBehavior")
    }

    override func tearDown() async throws {
        host.tearDown()
        host = nil
        UIPasteboard.general.items = []
        if let savedReturnKey { UserDefaults.standard.set(savedReturnKey, forKey: "returnKeyBehavior") }
        else { UserDefaults.standard.removeObject(forKey: "returnKeyBehavior") }
        suites.forEach { UserDefaults.standard.removePersistentDomain(forName: $0) }
        suites = []
        cleanup.forEach { try? FileManager.default.removeItem(at: $0) }
        cleanup = []
    }

    // MARK: - Harness

    private final class Model: ObservableObject {
        @Published var text = ""
        @Published var isFocused = false
        @Published var isScrollable = false
        @Published var isAtScrollBottom = true
        @Published var placeholder = "Ask Senko…"
        @Published var override: CGFloat?
    }

    private struct Harness: View {
        @ObservedObject var model: Model
        var settings = FontSettings.shared
        var placeholderLines = 2
        var isEditable = true
        var onImage: (UIImage) -> Void = { _ in }
        var onFile: (URL) -> Void = { _ in }

        var body: some View {
            VStack {
                PastableTextView(
                    fontSettings: settings, text: $model.text, isFocused: $model.isFocused,
                    hasSelection: .constant(false), isScrollable: $model.isScrollable,
                    isAtScrollBottom: $model.isAtScrollBottom, placeholder: model.placeholder,
                    onPasteImage: onImage, onPasteFile: onFile, maxHeightOverride: model.override,
                    placeholderLines: placeholderLines, isEditable: isEditable)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
    }

    private func mount(_ harness: Harness) throws -> (UIWindow, PastableUITextView) {
        let window = host.host(harness, settleFor: 0.4)
        let view = try XCTUnwrap(find(window))
        return (window, view)
    }

    private func find(_ root: UIView) -> PastableUITextView? {
        (root as? PastableUITextView) ?? root.subviews.lazy.compactMap(find).first
    }

    private func settle(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    private func settings(_ category: UIContentSizeCategory) -> FontSettings {
        let name = "ChatComposerContract.\(UUID())"
        suites.append(name)
        return FontSettings(defaults: UserDefaults(suiteName: name)!, notificationCenter: NotificationCenter(),
                            systemCategory: category)
    }

    private func labels(_ window: UIWindow) -> [String] {
        host.nodes(in: window).map(\.label).filter { !$0.isEmpty }
    }

    private func image() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        }
    }

    // MARK: - Text layout

    func testTheFieldsLayoutConstants() throws {
        let (_, view) = try mount(Harness(model: Model()))
        XCTAssertEqual(PastableUITextView.defaultMaxHeight, 120)
        XCTAssertEqual(view.textContainerInset, .zero)
        XCTAssertEqual(view.textContainer.lineFragmentPadding, 0)
        XCTAssertEqual(view.backgroundColor ?? .clear, .clear)
        XCTAssertEqual(view.textContainer.lineBreakMode, .byWordWrapping)
        XCTAssertEqual(view.font?.pointSize, FontSettings.shared.scaledChatInput(16.5))
    }

    func testNoShortcutBarOrAccessoryStrip() throws {
        let (_, view) = try mount(Harness(model: Model()))
        XCTAssertEqual(view.inputAssistantItem.leadingBarButtonGroups.count, 0)
        XCTAssertEqual(view.inputAssistantItem.trailingBarButtonGroups.count, 0)
        XCTAssertEqual(view.inputAccessoryView?.bounds.height ?? 0, 0)
    }

    func testWordsWrapWholeAndLongTokensStillBreak() throws {
        let model = Model()
        let (window, view) = try mount(Harness(model: model))
        window.layoutIfNeeded()
        let font = try XCTUnwrap(view.font)
        let word = String(repeating: "w", count: 12)
        let words = (0..<30).map { _ in word }.joined(separator: " ")
        model.text = words
        settle(0.4)
        view.layoutManager.ensureLayout(for: view.textContainer)
        let characters = (words as NSString).length
        var range = NSRange()
        var starts: [Int] = []
        var index = 0
        while index < view.layoutManager.numberOfGlyphs {
            _ = view.layoutManager.lineFragmentRect(forGlyphAt: index, effectiveRange: &range)
            starts.append(view.layoutManager.characterIndexForGlyph(at: range.location))
            index = NSMaxRange(range)
        }
        XCTAssertGreaterThan(starts.count, 2)
        for start in starts.dropFirst() where start < characters {
            XCTAssertEqual((words as NSString).character(at: start - 1), 0x20, "a line starts at a word: \(start)")
        }

        model.text = "https://example.com/" + String(repeating: "a", count: 300)
        settle(0.4)
        XCTAssertGreaterThan(view.bounds.height, font.lineHeight * 2, "a long token breaks inside itself")
        let paragraph = view.attributedText.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(paragraph?.lineBreakMode, .byWordWrapping, "assigned text keeps the paragraph style")
    }

    func testPinnedHeightScrollsOnlyPastTheOverride() throws {
        let model = Model()
        model.override = 200
        let (_, view) = try mount(Harness(model: model))
        model.text = (1...5).map { "line \($0)" }.joined(separator: "\n")
        settle(0.4)
        XCTAssertEqual(view.bounds.height, 200, accuracy: 0.5)
        XCTAssertFalse(model.isScrollable)
        model.text = (1...40).map { "line \($0)" }.joined(separator: "\n")
        settle(0.5) { model.isScrollable }
        XCTAssertEqual(view.bounds.height, 200, accuracy: 0.5)
        XCTAssertTrue(model.isScrollable)
        XCTAssertTrue(view.isScrollEnabled)
    }

    // MARK: - Placeholder and editable

    func testThePlaceholderFollowsItsInput() throws {
        let model = Model()
        let (_, view) = try mount(Harness(model: model))
        let label = try XCTUnwrap(view.viewWithTag(999) as? UILabel)
        XCTAssertEqual(label.text, "Ask Senko…")
        XCTAssertEqual(label.font, view.font)
        XCTAssertFalse(label.isAccessibilityElement, "the caller names the field")
        XCTAssertEqual(label.numberOfLines, 2)
        model.placeholder = "Pregunta a Senko…"
        settle(0.3) { label.text != "Ask Senko…" }
        XCTAssertEqual(label.text, "Pregunta a Senko…")
    }

    func testAOneLinePlaceholderKeepsOneLine() throws {
        let (_, view) = try mount(Harness(model: Model(), placeholderLines: 1))
        let label = try XCTUnwrap(view.viewWithTag(999) as? UILabel)
        XCTAssertEqual(label.numberOfLines, 1)
        XCTAssertEqual(view.bounds.height, try XCTUnwrap(view.font).lineHeight, accuracy: 1)
    }

    func testANonEditableFieldIsNotSelectable() throws {
        let (_, view) = try mount(Harness(model: Model(), isEditable: false))
        XCTAssertFalse(view.isEditable)
        XCTAssertFalse(view.isSelectable)
    }

    // MARK: - Return and marked text

    func testTheReturnKeyFollowsTheSettingOnEachUpdate() throws {
        let model = Model()
        let (_, view) = try mount(Harness(model: model))
        XCTAssertEqual(view.returnKeyType, .default)
        UserDefaults.standard.set(1, forKey: "returnKeyBehavior")
        model.text = "x"
        settle(0.4) { view.returnKeyType == .send }
        XCTAssertEqual(view.returnKeyType, .send)
        UserDefaults.standard.set(0, forKey: "returnKeyBehavior")
        model.text = "xy"
        settle(0.4) { view.returnKeyType == .default }
        XCTAssertEqual(view.returnKeyType, .default)
    }

    func testReturnConfirmsACompositionEvenWhenItSends() throws {
        UserDefaults.standard.set(1, forKey: "returnKeyBehavior")
        let model = Model()
        let (_, view) = try mount(Harness(model: model))
        model.isFocused = true
        settle(1) { view.isFirstResponder }
        view.setMarkedText("zh", selectedRange: NSRange(location: 2, length: 0))
        settle(0.2)
        let allowed = view.delegate?.textView?(view, shouldChangeTextIn: NSRange(location: 2, length: 0), replacementText: "\n")
        XCTAssertEqual(allowed, true, "Return belongs to the input method here")
    }

    func testKeyCommandsOutrankTheSystem() throws {
        let (_, view) = try mount(Harness(model: Model()))
        let commands = try XCTUnwrap(view.keyCommands)
        XCTAssertEqual(commands.count, 5)
        for input in [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow, "\t"] {
            let command = try XCTUnwrap(commands.first { $0.input == input }, input)
            XCTAssertTrue(command.wantsPriorityOverSystemBehavior, input)
        }
    }

    func testDownArrowFallsThroughToTheCaret() throws {
        let (_, view) = try mount(Harness(model: Model()))
        view.text = "one\ntwo"
        view.selectedRange = NSRange(location: 1, length: 0)
        view.onArrowDown = { false }
        let command = try XCTUnwrap(view.keyCommands?.first { $0.input == UIKeyCommand.inputDownArrow })
        view.perform(command.action, with: command)
        XCTAssertGreaterThan(view.selectedRange.location, 1, "an unconsumed Down moves the caret")
    }

    func testInsertLineBreakReplacesTheSelection() throws {
        let (_, view) = try mount(Harness(model: Model()))
        view.text = "abcd"
        view.selectedRange = NSRange(location: 1, length: 2)
        view.insertLineBreakFromMenu(nil)
        XCTAssertEqual(view.text, "a\nd")
    }

    // MARK: - Paste gate and order

    func testPasteIsOfferedOnlyWithSomethingToPaste() throws {
        let (_, view) = try mount(Harness(model: Model()))
        let paste = #selector(UIResponderStandardEditActions.paste(_:))
        UIPasteboard.general.items = []
        XCTAssertFalse(view.canPerformAction(paste, withSender: nil))
        UIPasteboard.general.string = "x"
        XCTAssertTrue(view.canPerformAction(paste, withSender: nil))
        UIPasteboard.general.items = []
        UIPasteboard.general.images = [image()]
        XCTAssertTrue(view.canPerformAction(paste, withSender: nil))
        UIPasteboard.general.items = []
        UIPasteboard.general.url = URL(string: "https://example.com")
        XCTAssertTrue(view.canPerformAction(paste, withSender: nil))
    }

    func testAWebURLOnThePasteboardIsNotAFile() throws {
        var files: [URL] = []
        let model = Model()
        let (_, view) = try mount(Harness(model: model, onFile: { files.append($0) }))
        model.isFocused = true
        settle(1) { view.isFirstResponder }
        UIPasteboard.general.items = []
        let link = try XCTUnwrap(URL(string: "https://example.com/a"))
        UIPasteboard.general.items = [[UTType.url.identifier: link, UTType.utf8PlainText.identifier: link.absoluteString]]
        view.paste(nil)
        // UIKit reads the pasteboard on its own time; a busy CI simulator can take more than a moment.
        settle(5) { !view.text.isEmpty }
        XCTAssertEqual(files, [])
        XCTAssertEqual(view.text, "https://example.com/a")
    }

    func testAnImageOnlyProviderPastesAnImage() throws {
        var images = 0
        let (_, view) = try mount(Harness(model: Model(), onImage: { _ in images += 1 }))
        UIPasteboard.general.itemProviders = [NSItemProvider(object: image())]
        view.paste(nil)
        settle(2) { images > 0 }
        XCTAssertEqual(images, 1)
    }

    func testTextAtTheThresholdPastesIntoAFocusedField() throws {
        var files: [URL] = []
        let model = Model()
        let (_, view) = try mount(Harness(model: model, onFile: { files.append($0) }))
        model.isFocused = true
        settle(1) { view.isFirstResponder }
        let text = String(repeating: "字", count: 1200)
        UIPasteboard.general.items = []
        UIPasteboard.general.string = text
        view.paste(nil)
        settle(0.5) { !view.text.isEmpty }
        XCTAssertEqual(files, [])
        XCTAssertEqual(view.text, text)
        XCTAssertEqual(model.text, text, "a paste writes the binding")
    }

    // MARK: - Attachment chips

    private func document(_ name: String, _ state: InputAttachment.LoadState = .ready) -> InputAttachment {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("char-\(UUID().uuidString)-\(name)")
        try? Data("x".utf8).write(to: url)
        cleanup.append(url)
        return InputAttachment(fileName: name, cacheURL: url, kind: .document, loadState: state)
    }

    func testLoadingVideosShowCaptionedPlaceholders() {
        let window = host.host(InputAttachmentGridView(attachments: [], loadingVideoCount: 2, onRemove: { _ in }))
        XCTAssertEqual(labels(window).filter { $0.contains("Loading…") }.count, 2, "\(labels(window))")
    }

    func testAReadyChipShowsItsName() {
        let window = host.host(InputAttachmentGridView(attachments: [document("report.txt")], onRemove: { _ in }))
        XCTAssertTrue(labels(window).contains { $0.contains("report.txt") }, "\(labels(window))")
    }

    func testAnImageChipLoadsAThumbnailUnderItsFilePath() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("char-thumb-\(UUID().uuidString).png")
        try XCTUnwrap(image().pngData()).write(to: url)
        cleanup.append(url)
        let attachment = InputAttachment(fileName: "a.png", cacheURL: url, kind: .image)
        let window = host.host(InputAttachmentGridView(attachments: [attachment], onRemove: { _ in }))
        let cache = SenkoMediaCache.shared
        settle(2) { cache.image(for: url.path) != nil || cache.thumbnail(for: url.path) != nil }
        host.settle(window, 0.1)
        XCTAssertTrue(cache.image(for: url.path) != nil || cache.thumbnail(for: url.path) != nil)
    }

    func testChipsStayReachableAtTheLargestAccessibilitySize() {
        var removed: [String] = []
        let failed = document("bad.txt", .failed)
        let window = host.host(InputAttachmentGridView(attachments: [document("ok.txt"), failed], onRemove: { removed.append($0.fileName) })
            .dynamicTypeSize(.accessibility5))
        host.activate("Remove", in: window)
        XCTAssertEqual(removed, ["bad.txt"])
    }

    func testTheStripMeasuresTheGridThroughItsHeightKey() {
        var height: CGFloat = 0
        let chips = (0..<3).map { document("f\($0).txt") }
        _ = host.host(ComposerAttachmentStrip(attachments: chips, loadingVideoCount: 0,
                                              gridHeight: Binding(get: { height }, set: { height = $0 }),
                                              onRemove: { _ in }, onMove: { _, _ in }))
        XCTAssertGreaterThanOrEqual(height, 64, "one row of 64 pt tiles at least")
    }

    // MARK: - Sent and queued tiles

    func testTheSentFileTileShowsItsName() {
        let meta = AttachmentMeta(path: "/var/senko/attachments/uploads/notes.pdf", size: 1, modified: .distantPast)
        let window = host.host(UserAttachmentList(attachments: [meta]))
        XCTAssertTrue(labels(window).contains { $0.contains("notes.pdf") }, "\(labels(window))")
    }

    func testQueuedFilesShowTheirNames() {
        let window = host.host(QueuedAttachmentPreview(attachments: [document("later.pdf")]))
        XCTAssertTrue(labels(window).contains { $0.contains("later.pdf") }, "\(labels(window))")
    }

    // MARK: - Swipe hint

    private func hint(progress: CGFloat, isEnqueue: Bool) -> UIWindow {
        host.host(SwipeToSendHint(progress: progress, armFraction: SwipeToSend.armFraction,
                                  location: CGPoint(x: 100, y: 300), isEnqueue: isEnqueue))
    }

    func testTheSwipeHintNamesItsAction() {
        XCTAssertTrue(labels(hint(progress: 1, isEnqueue: false)).contains("Release to send"))
        XCTAssertTrue(labels(hint(progress: 1, isEnqueue: true)).contains("Release to queue"))
    }

    func testTheSwipeHintIsHiddenAtZero() {
        XCTAssertEqual(labels(hint(progress: 0, isEnqueue: false)), [])
    }

    // MARK: - Camera

    func testTheCameraPickerFallsBackToTheLibraryAndHandsBackTheOriginal() throws {
        var captured: [UIImage] = []
        let window = host.host(CameraPicker { captured.append($0) })
        func picker(_ controller: UIViewController?) -> UIImagePickerController? {
            guard let controller else { return nil }
            return (controller as? UIImagePickerController) ?? controller.children.lazy.compactMap(picker).first
        }
        let found = try XCTUnwrap(picker(window.rootViewController))
        XCTAssertEqual(found.sourceType, UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary)
        let source = image()
        found.delegate?.imagePickerController?(found, didFinishPickingMediaWithInfo: [.originalImage: source])
        settle(0.3) { !captured.isEmpty }
        XCTAssertEqual(captured.count, 1)
        XCTAssertTrue(captured.first === source)
    }

    // MARK: - Dynamic Type

    func testTheGrowthCapFollowsTheFontAtTheLargestSize() throws {
        let subject = settings(.accessibilityExtraExtraExtraLarge)
        subject.chatInputScale = .extraLarge
        let model = Model()
        let (_, view) = try mount(Harness(model: model, settings: subject))
        let line = ceil(try XCTUnwrap(view.font).lineHeight)
        XCTAssertGreaterThan(line, 40)
        XCTAssertEqual(view.maxHeight, max(120, line * 2), accuracy: 0.5)

        model.text = (1...12).map { "line \($0)" }.joined(separator: "\n")
        settle(0.6) { model.isScrollable }
        XCTAssertTrue(model.isScrollable)
        XCTAssertEqual(view.bounds.height, view.maxHeight, accuracy: 0.5)
    }

    func testAFontChangeWhileTypingKeepsTheText() throws {
        let subject = settings(.large)
        let model = Model()
        model.text = "Keep me"
        let (_, view) = try mount(Harness(model: model, settings: subject))
        let before = view.bounds.height
        subject.chatInputScale = .extraLarge
        settle(1) { view.font?.pointSize == subject.scaledChatInput(16.5) }
        XCTAssertEqual(view.font?.pointSize, subject.scaledChatInput(16.5))
        XCTAssertEqual(view.text, "Keep me")
        settle(0.5) { view.bounds.height > before }
        XCTAssertGreaterThan(view.bounds.height, before, "a font change re-measures")
    }
}
