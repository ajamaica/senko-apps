import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Helpers shared by the chat markdown wrapper contract tests (`docs/cleanroom/ios/chat-markdown-wrapper.md`).
/// The wrapper's update and sizing entry points take a SwiftUI context a test cannot build, so every test
/// hosts the real `SelectableMarkdownView` and changes its inputs.

/// What the hosted wrapper is given. Changing a published value makes SwiftUI update the wrapper.
@MainActor
final class WrapperInputs: ObservableObject {
    @Published var markdown: String
    @Published var cachedContent: MarkdownContent?
    @Published var cachedAttributedString: NSAttributedString?
    @Published var messageId: UUID?
    @Published var blockId: UUID?
    @Published var sessionId: String?
    @Published var width: CGFloat
    @Published var mounted = true
    /// Bumped to make SwiftUI update the wrapper with unchanged text (see `WrapperRig.updateAgain()`).
    @Published var tick = 0
    @Published var fixedHorizontally = false
    /// Put in front of every link the environment's open action records, so a test can tell two actions apart.
    @Published var linkTag = "first"

    var onTapBlank: ((CGPoint) -> Void)?
    var onCopyScreenshot: (() -> Void)?
    var onReadAloud: (() -> Void)?
    var onSpeakText: ((String) -> Void)?
    /// What the environment's open action was asked to open, as "<tag> <link>".
    var opened: [String] = []

    init(markdown: String, width: CGFloat) {
        self.markdown = markdown
        self.width = width
    }
}

struct WrapperHostView: View {
    @ObservedObject var inputs: WrapperInputs
    let fontSettings: FontSettings

    var body: some View {
        VStack(spacing: 0) {
            if inputs.mounted {
                if inputs.fixedHorizontally {
                    wrapper.fixedSize()
                } else {
                    wrapper
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: inputs.width)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
        .environment(\.chatSessionId, inputs.sessionId)
    }

    private var wrapper: some View {
        let tag = inputs.linkTag
        return SelectableMarkdownView(
            fontSettings: fontSettings, markdown: inputs.markdown, cachedContent: inputs.cachedContent,
            cachedAttributedString: inputs.cachedAttributedString, messageId: inputs.messageId,
            blockId: inputs.blockId, onTapBlank: inputs.onTapBlank, onCopyScreenshot: inputs.onCopyScreenshot,
            onReadAloud: inputs.onReadAloud, onSpeakText: inputs.onSpeakText)
            .environment(\.openURL, OpenURLAction { [inputs] url in
                inputs.opened.append(tag + " " + url.absoluteString)
                return .handled
            })
    }
}

/// Records every edit made to a text storage.
final class StorageEditLog: NSObject, NSTextStorageDelegate {
    struct Edit: Equatable {
        let characters: Bool
        let location: Int
        let length: Int
        let delta: Int
    }

    private(set) var edits: [Edit] = []
    /// Lowest alpha seen on the foreground colour of an attributes-only edit, per edit.
    private(set) var fadedAlphas: [CGFloat] = []

    var characterEdits: [Edit] { edits.filter(\.characters) }

    func reset() {
        edits = []
        fadedAlphas = []
    }

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorage.EditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        let characters = editedMask.contains(.editedCharacters)
        edits.append(Edit(characters: characters, location: editedRange.location, length: editedRange.length, delta: delta))
        guard !characters, editedRange.length > 0 else { return }
        var lowest: CGFloat = 1
        textStorage.enumerateAttribute(.foregroundColor, in: editedRange) { value, _, _ in
            if let colour = value as? UIColor { lowest = min(lowest, colour.cgColor.alpha) }
        }
        fadedAlphas.append(lowest)
    }
}

/// The wrapper inside a hosting controller that fills a visible window.
@MainActor
final class WrapperRig {
    let window: UIWindow
    let inputs: WrapperInputs
    let fontSettings: FontSettings
    let controller: UIHostingController<WrapperHostView>
    let edits = StorageEditLog()
    private let suite: String

    init(_ markdown: String, width: CGFloat = 360, category: UIContentSizeCategory = .large,
         windowWidth: CGFloat = 700, hostIn container: UIView? = nil, window given: UIWindow? = nil,
         configure: (WrapperInputs) -> Void = { _ in }) {
        suite = "ChatMarkdownWrapper.\(UUID().uuidString)"
        fontSettings = FontSettings(defaults: UserDefaults(suiteName: suite)!,
                                    notificationCenter: NotificationCenter(), systemCategory: category)
        inputs = WrapperInputs(markdown: markdown, width: width)
        configure(inputs)
        controller = UIHostingController(rootView: WrapperHostView(inputs: inputs, fontSettings: fontSettings))
        controller.safeAreaRegions = []
        if let container, let given {
            // Inside a view the test built (a row of the message list): the hosting view fills it.
            window = given
            controller.view.frame = container.bounds
            controller.view.backgroundColor = .clear
            container.addSubview(controller.view)
        } else {
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: .zero)
            window.frame = CGRect(x: 0, y: 0, width: windowWidth, height: 3000)
            window.rootViewController = controller
            window.isHidden = false
        }
        settle()
    }

    func close() {
        controller.view.removeFromSuperview()
        window.isHidden = true
        window.rootViewController = nil
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    var textViewIfAny: SelectableMarkdownTextView? {
        Self.descendants(controller.view, of: SelectableMarkdownTextView.self).first
    }

    var textView: SelectableMarkdownTextView {
        guard let view = textViewIfAny else {
            XCTFail("the wrapper's text view is not in the window")
            return SelectableMarkdownTextView()
        }
        return view
    }

    var coordinator: SelectableMarkdownView.Coordinator {
        guard let found = textView.delegate as? SelectableMarkdownView.Coordinator else {
            XCTFail("the text view's delegate is not the wrapper's coordinator")
            return SelectableMarkdownView.Coordinator()
        }
        return found
    }

    /// Starts recording edits to the shown text view's storage.
    func watchEdits() {
        textView.textStorage.delegate = edits
        edits.reset()
    }

    /// Lets SwiftUI update and lay out, and lets queued main-thread work run.
    func settle(_ seconds: TimeInterval = 0.12) {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        } while Date() < end
        window.layoutIfNeeded()
    }

    @discardableResult
    func settle(until timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > end { return false }
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return true
    }

    /// Changes the inputs and waits for the update.
    func set(_ change: (WrapperInputs) -> Void) {
        change(inputs)
        settle()
    }

    /// Makes SwiftUI call the wrapper's update with the same text: a new tap callback is a changed input.
    func updateAgain() {
        let number = inputs.tick + 1
        inputs.onTapBlank = { _ in _ = number }
        inputs.tick = number
        settle()
    }

    /// Empties the coordinator's size cache and makes SwiftUI ask the wrapper for its size again.
    func measureAgain() {
        coordinator.cachedSizes = [:]
        textView.invalidateIntrinsicContentSize()
        settle()
    }

    /// Changes the markdown and waits only until the text view shows `text`.
    func show(_ markdown: String, until text: String, file: StaticString = #filePath, line: UInt = #line) {
        inputs.markdown = markdown
        XCTAssertTrue(settle(until: 3) { self.textViewIfAny?.textStorage.string == text },
                      "the text view never showed the new text", file: file, line: line)
    }

    /// The size SwiftUI gave the wrapper.
    var size: CGSize { textView.bounds.size }

    var shownText: String { textView.textStorage.string }

    /// The height the text view itself needs at its own width.
    var fittedHeight: CGFloat {
        let view = textView
        return view.sizeThatFits(CGSize(width: view.bounds.width, height: .greatestFiniteMagnitude)).height
    }

    func attachments<T: NSTextAttachment>(_ type: T.Type) -> [T] {
        var found: [T] = []
        let storage = textView.textStorage
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            if let attachment = value as? T { found.append(attachment) }
        }
        return found
    }

    func view(for attachment: NSTextAttachment) -> UIView? {
        textView.attachmentViewMap[ObjectIdentifier(attachment)]
    }

    static func descendants<T: UIView>(_ root: UIView, of type: T.Type) -> [T] {
        (root as? T).map { [$0] } ?? root.subviews.flatMap { descendants($0, of: type) }
    }
}

/// The wrapper inside a row of the message list. The list has no data source: it is only there to be found
/// by the text view, and its layout counts how often it is told that a row's height changed.
@MainActor
final class WrapperListRig {
    let layout = CountingListLayout()
    let window: UIWindow
    let list: NoAnimationCollectionView
    let cell: SelfSizingCell
    let rig: WrapperRig

    init(_ markdown: String, width: CGFloat = 360, configure: (WrapperInputs) -> Void = { _ in }) {
        window = TextViewFixtures.window(width: 700, height: 3000)
        list = NoAnimationCollectionView(frame: window.bounds, collectionViewLayout: layout)
        window.addSubview(list)
        cell = SelfSizingCell(frame: CGRect(x: 0, y: 0, width: 700, height: 3000))
        list.addSubview(cell)
        rig = WrapperRig(markdown, width: width, hostIn: cell.contentView, window: window, configure: configure)
    }

    func close() {
        rig.close()
        list.removeFromSuperview()
        window.isHidden = true
    }
}

/// Stands in for the app's state. `UIApplication.applicationState` cannot be set, so its getter is replaced
/// for the whole test run and answers `forced` while that is set.
enum StandInAppState {
    nonisolated(unsafe) static var forced: UIApplication.State?
    nonisolated(unsafe) private static var installed = false

    static func force(_ state: UIApplication.State?) {
        install()
        forced = state
    }

    private static func install() {
        let getter = #selector(getter: UIApplication.applicationState)
        guard !installed, let method = class_getInstanceMethod(UIApplication.self, getter) else { return }
        installed = true
        let original = method_getImplementation(method)
        typealias Getter = @convention(c) (AnyObject, Selector) -> Int
        let replacement: @convention(block) (AnyObject) -> Int = { application in
            if let forced = StandInAppState.forced { return forced.rawValue }
            return unsafeBitCast(original, to: Getter.self)(application, getter)
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
    }
}

/// Catches view controller presentations while `catching` is true, instead of showing them.
enum PresentationCatcher {
    nonisolated(unsafe) static var catching = false
    nonisolated(unsafe) static var caught: [(presenter: UIViewController, presented: UIViewController, animated: Bool)] = []
    nonisolated(unsafe) private static var installed = false

    static func start() {
        install()
        caught = []
        catching = true
    }

    static func stop() {
        catching = false
        caught = []
    }

    private static func install() {
        let selector = #selector(UIViewController.present(_:animated:completion:))
        guard !installed, let method = class_getInstanceMethod(UIViewController.self, selector) else { return }
        installed = true
        let original = method_getImplementation(method)
        typealias Present = @convention(c) (AnyObject, Selector, UIViewController, Bool, (() -> Void)?) -> Void
        let replacement: @convention(block) (UIViewController, UIViewController, Bool, (() -> Void)?) -> Void = {
            presenter, presented, animated, completion in
            if PresentationCatcher.catching {
                PresentationCatcher.caught.append((presenter, presented, animated))
            } else {
                unsafeBitCast(original, to: Present.self)(presenter, selector, presented, animated, completion)
            }
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
    }
}

/// The debug snapshot collector, switched on for one test.
@MainActor
enum SnapshotPhases {
    static func start() {
        MarkdownSnapshotCollector.shared.clear()
        MarkdownSnapshotCollector.isEnabled = true
    }

    static func stop() {
        MarkdownSnapshotCollector.isEnabled = false
        MarkdownSnapshotCollector.shared.clear()
    }

    static func clear() { MarkdownSnapshotCollector.shared.clear() }

    /// The phases recorded since the last `clear()`, oldest first, as "<phase> <measure|shown>".
    static var recorded: [String] {
        MarkdownSnapshotCollector.shared.listBrief().map { row in
            let phase = row["phase"] as? String ?? "?"
            return phase + ((row["isMeasureView"] as? Bool) == true ? " measure" : " shown")
        }
    }
}
