import Combine
import SwiftUI
import UIKit
import XCTest
@testable import Senko

@MainActor
final class FontSettingsTests: XCTestCase {
    private var suites: [String] = []
    private var windows: [UIWindow] = []

    override func tearDown() {
        windows.forEach { $0.rootViewController?.dismiss(animated: false); $0.isHidden = true; $0.rootViewController = nil }
        windows = []
        suites.forEach { UserDefaults.standard.removePersistentDomain(forName: $0) }
        suites = []
        super.tearDown()
    }

    private func settings(_ category: UIContentSizeCategory = .large,
                          center: NotificationCenter = NotificationCenter()) -> FontSettings {
        let name = "FontSettingsTests.\(UUID())"
        suites.append(name)
        return FontSettings(defaults: UserDefaults(suiteName: name)!,
                            notificationCenter: center, systemCategory: category)
    }

    private func change(_ category: UIContentSizeCategory, center: NotificationCenter) {
        center.post(name: UIContentSizeCategory.didChangeNotification, object: nil,
                    userInfo: [UIContentSizeCategory.newValueUserInfoKey: category])
    }

    @discardableResult
    private func settle(until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(3)
        while !condition(), Date() < deadline {
            windows.forEach { $0.layoutIfNeeded() }
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return condition()
    }

    private func host<V: View>(_ view: V) -> UIHostingController<V> {
        let controller = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 800))
        window.rootViewController = controller
        window.isHidden = false
        windows.append(window)
        window.layoutIfNeeded()
        return controller
    }

    private func descendants<T: UIView>(_ root: UIView, of type: T.Type) -> [T] {
        (root as? T).map { [$0] } ?? root.subviews.flatMap { descendants($0, of: type) }
    }

    func testDefaultUsesNativeMetricsThroughAccessibility5() {
        for (size, category) in DynamicTypeSize.nativeCategories {
            let subject = settings(category)
            let native = UIFontMetrics(forTextStyle: .body).scaledValue(
                for: 16.5, compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
            XCTAssertEqual(subject.scaledChatInput(16.5), native, accuracy: 0.001)
            XCTAssertEqual(subject.scaledMessage(16.5), native, accuracy: 0.001)
            XCTAssertEqual(subject.scaledApp(16.5), native, accuracy: 0.001)
            XCTAssertEqual(FontScaleLevel.default.adjusted(size), size)
        }
        XCTAssertGreaterThan(settings(.accessibilityExtraExtraExtraLarge).scaledMessage(16.5),
                             settings(.large).scaledMessage(16.5) * 2)
    }

    func testLocalAdjustmentsStayIndependentAndScaleOnlyOnce() {
        let subject = settings(.accessibilityExtraExtraExtraLarge)
        let native = subject.scaledMessage(16.5)
        for level in FontScaleLevel.allCases {
            subject.chatInputScale = level
            subject.messageBaseScale = .default
            subject.appBaseScale = .extraLarge
            XCTAssertEqual(subject.scaledChatInput(16.5), native * level.multiplier, accuracy: 0.001)
            XCTAssertEqual(subject.scaledMessage(16.5), native, accuracy: 0.001)
            subject.chatInputScale = .default
            subject.messageBaseScale = level
            subject.appBaseScale = .xSmall
            XCTAssertEqual(subject.scaledChatInput(16.5), native, accuracy: 0.001)
            XCTAssertEqual(subject.scaledMessage(16.5), native * level.multiplier, accuracy: 0.001)
        }
        XCTAssertEqual(FontScaleLevel.extraLarge.adjusted(.accessibility5), .accessibility5)
        XCTAssertEqual(FontScaleLevel.small.adjusted(.accessibility5), .accessibility4)
        XCTAssertEqual(FontScaleLevel.extraLarge.adjusted(.large), .xxxLarge)
        subject.resetToDefaults()
        XCTAssertFalse(subject.isModified)
        XCTAssertEqual(subject.scaledMessage(16.5), native, accuracy: 0.001)
        XCTAssertEqual(subject.systemCategory, .accessibilityExtraExtraExtraLarge)
    }

    func testSavedPreferencesRetainTheirMeaningAtDefaultSystemSize() {
        let subject = settings()
        let defaults = UserDefaults(suiteName: suites.last!)!
        let legacyAppSizes: [DynamicTypeSize] = [.small, .medium, .large, .xLarge, .xxLarge, .xxxLarge]
        for (level, expectedSize) in zip(FontScaleLevel.allCases, legacyAppSizes) {
            subject.chatInputScale = level
            subject.messageBaseScale = level
            subject.appBaseScale = level
            let reloaded = FontSettings(defaults: defaults, notificationCenter: NotificationCenter(), systemCategory: .large)
            XCTAssertEqual(reloaded.chatInputScale, level)
            XCTAssertEqual(reloaded.messageBaseScale, level)
            XCTAssertEqual(reloaded.appBaseScale.adjusted(.large), expectedSize)
            // UIFontMetrics rounds fractional point sizes to the device pixel grid,
            // even at the default category. Preferences preserve the multiplier.
            let baseline = UIFontMetrics(forTextStyle: .body).scaledValue(
                for: 16.5, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large))
            XCTAssertEqual(reloaded.scaledMessage(16.5), baseline * level.multiplier, accuracy: 0.001)
            XCTAssertEqual(reloaded.scaledChatInput(16.5), baseline * level.multiplier, accuracy: 0.001)
        }
    }

    func testLiveSystemChangePublishesAndInvalidatesAfterNewMetricsAreAvailable() {
        let center = NotificationCenter()
        let subject = settings(center: center)
        var invalidatedSizes: [CGFloat] = []
        var publications = 0
        let observer = center.addObserver(forName: .fontSettingsMessageBaseChanged, object: nil, queue: .main) { _ in
            invalidatedSizes.append(subject.scaledMessage(16.5))
        }
        let subscription = subject.objectWillChange.sink { publications += 1 }
        defer { center.removeObserver(observer); subscription.cancel() }
        change(.accessibilityExtraExtraExtraLarge, center: center)
        XCTAssertTrue(settle { invalidatedSizes.count == 1 })
        XCTAssertGreaterThan(publications, 0)
        XCTAssertEqual(invalidatedSizes.first, subject.scaledMessage(16.5))
        XCTAssertGreaterThan(invalidatedSizes.first ?? 0, 33)
        change(.large, center: center)
        XCTAssertTrue(settle { invalidatedSizes.count == 2 })
        XCTAssertEqual(invalidatedSizes.last ?? 0, subject.scaledMessage(16.5), accuracy: 0.001)
    }

    func testResetPostsOneInvalidationHoweverManyScalesChanged() {
        let center = NotificationCenter()
        let subject = settings(center: center)
        var posts = 0
        let observer = center.addObserver(forName: .fontSettingsMessageBaseChanged, object: nil, queue: .main) { _ in
            posts += 1
        }
        defer { center.removeObserver(observer) }
        subject.chatInputScale = .large
        subject.messageBaseScale = .extraLarge
        subject.appBaseScale = .small
        XCTAssertTrue(settle { posts == 2 }, "message and app scale each post; chat input does not")
        posts = 0
        subject.resetToDefaults()
        XCTAssertTrue(settle { posts == 1 })
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(posts, 1)
        XCTAssertFalse(subject.isModified)
        let defaults = UserDefaults(suiteName: suites.last!)!
        XCTAssertEqual(defaults.integer(forKey: "fontSettings.messageBaseScale"), 0)
        XCTAssertEqual(defaults.integer(forKey: "fontSettings.appBaseScale"), 0)
        XCTAssertEqual(defaults.integer(forKey: "fontSettings.chatInputScale"), 0)
    }

    func testResetPostsNothingWhenNoInvalidatingScaleChanged() {
        let center = NotificationCenter()
        let subject = settings(center: center)
        var posts = 0
        let observer = center.addObserver(forName: .fontSettingsMessageBaseChanged, object: nil, queue: .main) { _ in
            posts += 1
        }
        defer { center.removeObserver(observer) }
        subject.chatInputScale = .extraLarge
        subject.resetToDefaults()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(posts, 0)
        XCTAssertEqual(subject.chatInputScale, .default)
    }

    func testNestedAppModifiersFollowLiveEnvironmentWithoutCompounding() {
        let saved = FontSettings.shared.appBaseScale
        defer { FontSettings.shared.appBaseScale = saved }
        FontSettings.shared.appBaseScale = .medium
        var observed: DynamicTypeSize?
        func content(_ size: DynamicTypeSize) -> AnyView {
            AnyView(TypeSizeProbe { observed = $0 }
                .appFontScale().appFontScale().dynamicTypeSize(size))
        }
        let controller = host(content(.large))
        XCTAssertTrue(settle { observed == .xLarge })
        controller.rootView = content(.accessibility4)
        XCTAssertTrue(settle { observed == .accessibility5 })
        FontSettings.shared.appBaseScale = .default
        controller.rootView = content(.accessibility5)
        XCTAssertTrue(settle { observed == .accessibility5 })
        controller.rootView = content(.large)
        XCTAssertTrue(settle { observed == .large })
    }

    func testPresentedSheetInheritsSystemSizeAndAppliesPreferenceOnce() {
        let saved = FontSettings.shared.appBaseScale
        defer { FontSettings.shared.appBaseScale = saved }
        FontSettings.shared.appBaseScale = .medium
        var observed: DynamicTypeSize?
        let presentation = SheetPresentation()
        _ = host(SheetTypeSizeHost(presentation: presentation) { observed = $0 }
            .appFontScale().dynamicTypeSize(.accessibility4))
        presentation.show = true
        XCTAssertTrue(settle { observed == .accessibility5 })
        FontSettings.shared.appBaseScale = .default
        XCTAssertTrue(settle { observed == .accessibility4 })
    }

    func testSystemNotificationInvalidatesCompletedMessageCache() {
        let saved = FontSettings.shared.systemCategory
        defer { change(saved, center: .default); _ = settle { FontSettings.shared.systemCategory == saved } }
        let model = AIChatViewModel()
        let block = AssistantBlock(kind: .text, content: "A completed reply")
        block.cachedAttributedString = NSAttributedString(string: block.content)
        model.messages = [ChatMessage(role: .assistant, content: block.content, blocks: [block])]
        let next: UIContentSizeCategory = saved == .large ? .accessibilityExtraExtraExtraLarge : .large
        change(next, center: .default)
        XCTAssertTrue(settle { block.cachedAttributedString == nil && FontSettings.shared.systemCategory == next })
        XCTAssertEqual(block.content, "A completed reply")
    }

    func testComposerAndMarkdownResizeLiveWithoutChangingText() throws {
        let center = NotificationCenter()
        let subject = settings(center: center)
        let controller = host(VStack {
            PastableTextView(fontSettings: subject, text: .constant("Read this message"),
                             isFocused: .constant(false), hasSelection: .constant(false),
                             isScrollable: .constant(false), isAtScrollBottom: .constant(true),
                             placeholder: "Ask Senko…", onPasteImage: { _ in }, onPasteFile: { _ in })
                .fixedSize(horizontal: false, vertical: true)
            SelectableMarkdownView(fontSettings: subject, markdown: "Read this message")
                .fixedSize(horizontal: false, vertical: true)
        }.padding().appFontScale())
        XCTAssertTrue(settle {
            !self.descendants(controller.view, of: PastableUITextView.self).isEmpty &&
            !self.descendants(controller.view, of: SelectableMarkdownTextView.self).isEmpty
        })
        let composer = try XCTUnwrap(descendants(controller.view, of: PastableUITextView.self).first)
        let markdown = try XCTUnwrap(descendants(controller.view, of: SelectableMarkdownTextView.self).first)
        func renderedSize() -> CGFloat {
            guard let text = markdown.attributedText, text.length > 0 else { return 0 }
            return (text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)?.pointSize ?? 0
        }
        XCTAssertTrue(settle { renderedSize() == subject.scaledMessage(16.5) })
        let originalHeight = composer.bounds.height
        subject.chatInputScale = .extraLarge
        XCTAssertTrue(settle { composer.font?.pointSize == subject.scaledChatInput(16.5) })
        XCTAssertEqual(renderedSize(), subject.scaledMessage(16.5))
        change(.accessibilityExtraExtraExtraLarge, center: center)
        XCTAssertTrue(settle {
            composer.font?.pointSize == subject.scaledChatInput(16.5) &&
            renderedSize() == subject.scaledMessage(16.5) && renderedSize() > 33 &&
            composer.bounds.height > originalHeight
        })
        XCTAssertEqual(composer.text, "Read this message")
        XCTAssertGreaterThan(composer.bounds.height, originalHeight)
        XCTAssertGreaterThanOrEqual(composer.maxHeight, ceil(try XCTUnwrap(composer.font).lineHeight) * 2)
        let placeholder = try XCTUnwrap(composer.viewWithTag(999) as? UILabel)
        XCTAssertEqual(placeholder.font.pointSize, composer.font?.pointSize)
        XCTAssertEqual(placeholder.numberOfLines, 2)
        change(.large, center: center)
        XCTAssertTrue(settle { renderedSize() == subject.scaledMessage(16.5) })
    }

    func testEmptyComposerFitsWrappedPlaceholderAtAccessibility5() throws {
        let subject = settings(.accessibilityExtraExtraExtraLarge)
        subject.chatInputScale = .extraLarge
        let controller = host(PastableTextView(
            fontSettings: subject, text: .constant(""), isFocused: .constant(false),
            hasSelection: .constant(false), isScrollable: .constant(false), isAtScrollBottom: .constant(true),
            placeholder: "Ask Senko…", onPasteImage: { _ in }, onPasteFile: { _ in })
            .fixedSize(horizontal: false, vertical: true).padding(16))
        XCTAssertTrue(settle {
            guard let view = self.descendants(controller.view, of: PastableUITextView.self).first,
                  let label = view.viewWithTag(999) as? UILabel else { return false }
            return label.bounds.height > 0 && view.bounds.height >= label.bounds.height
        })
        let view = try XCTUnwrap(descendants(controller.view, of: PastableUITextView.self).first)
        let label = try XCTUnwrap(view.viewWithTag(999) as? UILabel)
        XCTAssertFalse(label.isHidden)
        XCTAssertGreaterThan(label.bounds.height, label.font.lineHeight)
        XCTAssertLessThanOrEqual(label.bounds.width, view.bounds.width)
        XCTAssertGreaterThanOrEqual(view.bounds.height, label.bounds.height)
    }

    func testRemountedMarkdownRejectsPrebuiltTextAtOldSize() throws {
        let subject = settings(.accessibilityExtraExtraExtraLarge)
        let markdown = "A cached reply with enough words to wrap over several lines."
        let stale = MarkdownNSRenderer(baseFontSize: 16.5).render(blocks: MarkdownContent(markdown).blocks)
        XCTAssertEqual(stale.renderedMessageFontSize, 16.5)
        let controller = host(SelectableMarkdownView(fontSettings: subject, markdown: markdown,
                                                     cachedAttributedString: stale)
            .fixedSize(horizontal: false, vertical: true))
        XCTAssertTrue(settle {
            guard let view = self.descendants(controller.view, of: SelectableMarkdownTextView.self).first,
                  let text = view.attributedText else { return false }
            return text.renderedMessageFontSize == subject.scaledMessage(16.5)
        })
        let view = try XCTUnwrap(descendants(controller.view, of: SelectableMarkdownTextView.self).first)
        XCTAssertEqual(view.attributedText.string.trimmingCharacters(in: .whitespacesAndNewlines), markdown)
    }

    func testRendererRebuildsCodeAndTableThemesWhenSizeChanges() throws {
        let renderer = MarkdownNSRenderer(baseFontSize: 16.5)
        let blocks = MarkdownContent("""
        ```swift
        let value = 1
        ```

        | A | B |
        |---|---|
        | one | two |
        """).blocks
        _ = renderer.render(blocks: blocks)
        let code = try XCTUnwrap(renderer.codeBlockAttachmentCache.values.first)
        let table = try XCTUnwrap(renderer.tableAttachmentCache.values.first)
        _ = renderer.render(blocks: blocks)
        XCTAssertTrue(code === renderer.codeBlockAttachmentCache.values.first)
        XCTAssertTrue(table === renderer.tableAttachmentCache.values.first)
        let large = settings(.accessibilityExtraExtraExtraLarge).scaledMessage(16.5)
        renderer.updateFontSize(large)
        _ = renderer.render(blocks: blocks)
        let newCode = try XCTUnwrap(renderer.codeBlockAttachmentCache.values.first)
        let newTable = try XCTUnwrap(renderer.tableAttachmentCache.values.first)
        XCTAssertFalse(code === newCode)
        XCTAssertFalse(table === newTable)
        XCTAssertEqual(newCode.theme.baseFontSize, large)
        XCTAssertEqual(newTable.theme.baseFontSize, large)
        renderer.updateFontSize(16.5)
        _ = renderer.render(blocks: blocks)
        XCTAssertEqual(renderer.tableAttachmentCache.values.first?.theme.baseFontSize, 16.5)
    }
}

private struct TypeSizeProbe: UIViewRepresentable {
    @Environment(\.dynamicTypeSize) private var size
    var report: (DynamicTypeSize) -> Void
    func makeUIView(context: Context) -> UIView { UIView() }
    func updateUIView(_ view: UIView, context: Context) { report(size) }
}

@MainActor
private final class SheetPresentation: ObservableObject {
    @Published var show = false
}

private struct SheetTypeSizeHost: View {
    @ObservedObject var presentation: SheetPresentation
    var report: (DynamicTypeSize) -> Void
    var body: some View {
        Color.clear.sheet(isPresented: $presentation.show) {
            TypeSizeProbe(report: report).appFontScale()
        }
    }
}
