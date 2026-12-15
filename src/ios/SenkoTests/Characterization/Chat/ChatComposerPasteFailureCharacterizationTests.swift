import SwiftUI
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Senko

/// Chat spec §D.1.6 and the iOS chat input delta (section 6, bug 2): pasting
/// and dropping into the composer field. The drop paths are driven through the
/// field's public `UIDropInteraction`.
///
/// Failures are forced from outside the field. A 250-character file name fails
/// the `<8 chars>_<name>` copy (the target name is too long) while Foundation's
/// own provider copy still works. A long-text write fails in a read-only
/// directory the field is pointed at (`longPasteDirectory`): locking the whole
/// temp directory also stops the pasteboard from being read, so it can't test this.
///
/// Device-dependent: recorded on the iPhone Duo simulator (iOS 27.1).
@MainActor
final class ChatComposerPasteFailureCharacterizationTests: XCTestCase {
    private var windows: [UIWindow] = []
    private var savedPasteboard: [[String: Any]] = []
    private var cleanup: [URL] = []
    private var host: ChatScreenHost!

    override func setUp() async throws {
        host = ChatScreenHost()
        try await host.waitForScene()
        savedPasteboard = UIPasteboard.general.items
    }

    override func tearDown() async throws {
        host.tearDown()
        host = nil
        windows.forEach { $0.isHidden = true; $0.rootViewController = nil }
        windows = []
        UIPasteboard.general.items = savedPasteboard
        cleanup.forEach { try? FileManager.default.removeItem(at: $0) }
        cleanup = []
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

    private func settle(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    /// A file outside the temp directory, so it stays readable when that is locked.
    private func sourceFile(_ name: String, _ contents: String = "source bytes") throws -> URL {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("char-paste-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        cleanup.append(directory)
        let url = directory.appendingPathComponent(name)
        try Data(contents.utf8).write(to: url)
        return url
    }

    /// A directory nothing can be written into; made writable again at tear-down so it can be removed.
    private func readOnlyDirectory() throws -> URL {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("char-readonly-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
            try? FileManager.default.removeItem(at: directory)
        }
        let probe = directory.appendingPathComponent("char-probe")
        guard (try? Data("x".utf8).write(to: probe)) == nil else {
            try? FileManager.default.removeItem(at: probe)
            throw XCTSkip("this host ignores directory permissions")
        }
        return directory
    }

    private let longName = String(repeating: "n", count: 246) + ".pdf"

    /// A provider that only offers a file as its file-URL representation, so
    /// the pasteboard has no plain URL and the field must copy the file.
    nonisolated private func pastedProvider(for url: URL) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = url.lastPathComponent
        provider.registerFileRepresentation(forTypeIdentifier: UTType.fileURL.identifier,
                                            fileOptions: [], visibility: .all) { done in
            done(url, false, nil)
            return nil
        }
        return provider
    }

    /// A drag of a document by file representation. Nonisolated: the provider
    /// runs its handler off the main actor.
    nonisolated private func droppedProvider(for url: URL) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = url.lastPathComponent
        provider.registerFileRepresentation(forTypeIdentifier: UTType.pdf.identifier,
                                            fileOptions: [], visibility: .all) { done in
            done(url, false, nil)
            return nil
        }
        return provider
    }

    private struct FocusedField: View {
        @State private var text = ""
        @State private var isFocused = true
        var onPasteFile: (URL) -> Void = { _ in }
        var body: some View {
            PastableTextView(text: $text, isFocused: $isFocused, hasSelection: .constant(false),
                             isScrollable: .constant(false), isAtScrollBottom: .constant(true), placeholder: "p",
                             onPasteImage: { _ in }, onPasteFile: onPasteFile)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// A normal paste needs a focused field in a real scene.
    private func focusedField(onPasteFile: @escaping (URL) -> Void = { _ in }) throws -> PastableUITextView {
        let window = host.host(FocusedField(onPasteFile: onPasteFile))
        func find(_ root: UIView) -> PastableUITextView? {
            (root as? PastableUITextView) ?? root.subviews.lazy.compactMap(find).first
        }
        let view = try XCTUnwrap(find(window))
        settle(1) { view.isFirstResponder }
        XCTAssertTrue(view.isFirstResponder)
        return view
    }

    /// The drop interaction sits on a hosted field, so go through the wrapper.
    private func hostedField(onPasteFile: @escaping (URL) -> Void = { _ in }) throws -> PastableUITextView {
        let controller = UIHostingController(rootView: PastableTextView(
            text: .constant(""), isFocused: .constant(false), hasSelection: .constant(false),
            isScrollable: .constant(false), isAtScrollBottom: .constant(true), placeholder: "p",
            onPasteImage: { _ in }, onPasteFile: onPasteFile))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        window.rootViewController = controller
        window.isHidden = false
        windows.append(window)
        window.layoutIfNeeded()
        settle(0.2)
        func find(_ root: UIView) -> PastableUITextView? {
            (root as? PastableUITextView) ?? root.subviews.lazy.compactMap(find).first
        }
        return try XCTUnwrap(find(window))
    }

    private func dropInteraction(on view: UIView) throws -> UIDropInteraction {
        func all(_ root: UIView) -> [UIInteraction] { root.interactions + root.subviews.flatMap(all) }
        let found = all(view)
        return try XCTUnwrap(found.compactMap { $0 as? UIDropInteraction }.first,
                             "interactions: \(found.map { String(describing: type(of: $0)) })")
    }

    // MARK: - Long text

    /// The control for the failure below: a focused field takes a normal paste.
    func testShortTextPastesNormally() throws {
        UIPasteboard.general.items = []
        UIPasteboard.general.string = "short"
        let view = try focusedField()
        view.paste(nil)
        settle(0.5) { view.text == "short" }
        XCTAssertEqual(view.text, "short")
    }

    /// Delta 6.2: a failed long-text write must fall through to a normal paste.
    func testAFailedLongTextWriteFallsThroughToANormalPaste() throws {
        let long = String(repeating: "字", count: 1201)
        UIPasteboard.general.items = []
        UIPasteboard.general.string = long
        var files: [URL] = []
        let view = try focusedField(onPasteFile: { files.append($0) })
        view.longPasteDirectory = try readOnlyDirectory()

        view.paste(nil)
        settle(1) { !files.isEmpty }

        XCTAssertEqual(view.text, long)
        XCTAssertEqual(files, [], "no file callback for a file that was never written")
    }

    // MARK: - Item providers on the pasteboard

    func testAPastedFileProviderIsCopiedToATempName() throws {
        let source = try sourceFile("notes.txt")
        let view = field()
        var files: [URL] = []
        view.onPasteFile = { files.append($0) }
        // The simulator's pasteboard can refuse a just-published file
        // representation for a while; publish again and paste again if so.
        for _ in 0..<3 where files.isEmpty {
            UIPasteboard.general.itemProviders = [pastedProvider(for: source)]
            settle(0.3)
            view.paste(nil)
            settle(2) { !files.isEmpty }
        }

        let url = try XCTUnwrap(files.first)
        cleanup.append(url)
        XCTAssertEqual(files.count, 1)
        XCTAssertNotNil(url.lastPathComponent.range(of: #"^[0-9A-F]{8}_notes\.txt$"#, options: .regularExpression),
                        url.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: url), Data("source bytes".utf8))
    }

    /// §D.1.6 step 1: a plain file URL goes straight through, with no copy.
    func testAPastedFileURLIsReportedAsIs() throws {
        let source = try sourceFile("plain.txt")
        UIPasteboard.general.items = [[UTType.fileURL.identifier: source as NSURL]]
        let view = field()
        var files: [URL] = []
        view.onPasteFile = { files.append($0) }
        view.paste(nil)
        settle(1) { !files.isEmpty }
        XCTAssertEqual(files.map(\.lastPathComponent), ["plain.txt"])
    }

    /// Delta 6.2: a failed provider copy reports nothing.
    func testAFailedProviderCopyDoesNotReportAFile() throws {
        let source = try sourceFile(longName)
        UIPasteboard.general.itemProviders = [pastedProvider(for: source)]
        let view = field()
        var files: [URL] = []
        view.onPasteFile = { files.append($0) }
        view.paste(nil)
        settle(1) { !files.isEmpty }

        XCTAssertEqual(files, [], "a copy that failed reports nothing")
    }

    // MARK: - Drop

    func testTheFieldReplacesUIKitsTextDrop() throws {
        let view = try hostedField()
        XCTAssertNil(view.textDropInteraction, "the built-in drop is removed")
        let drop = try dropInteraction(on: view)
        XCTAssertEqual(view.interactions.filter { $0 is UIDropInteraction }.count, 1)

        let session = FakeDropSession(providers: [NSItemProvider(object: "text" as NSString)])
        let proposal = drop.delegate?.dropInteraction?(drop, sessionDidUpdate: session)
        XCTAssertEqual(proposal?.operation, .copy)
    }

    func testADroppedFileIsCopiedToATempName() throws {
        let source = try sourceFile("dropped.pdf")
        var files: [URL] = []
        let view = try hostedField(onPasteFile: { files.append($0) })
        let drop = try dropInteraction(on: view)

        drop.delegate?.dropInteraction?(drop, performDrop: FakeDropSession(providers: [droppedProvider(for: source)]))
        settle(2) { !files.isEmpty }

        let url = try XCTUnwrap(files.first)
        cleanup.append(url)
        XCTAssertEqual(files.count, 1)
        XCTAssertNotNil(url.lastPathComponent.range(of: #"^[0-9A-F]{8}_dropped\.pdf$"#, options: .regularExpression),
                        url.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: url), Data("source bytes".utf8))
        XCTAssertEqual(view.text, "")
    }

    func testDroppedTextIsInsertedAtTheCaret() throws {
        var files: [URL] = []
        let view = try hostedField(onPasteFile: { files.append($0) })
        view.text = "ab"
        view.selectedRange = NSRange(location: 1, length: 0)
        let drop = try dropInteraction(on: view)

        drop.delegate?.dropInteraction?(drop, performDrop: FakeDropSession(providers: [NSItemProvider(object: "X" as NSString)]))
        settle(2) { view.text != "ab" }

        XCTAssertEqual(view.text, "aXb")
        XCTAssertEqual(files, [])
    }

    /// Delta 6.2: a failed drop copy reports nothing.
    func testAFailedDropCopyDoesNotReportAFile() throws {
        let source = try sourceFile(longName)
        var files: [URL] = []
        let view = try hostedField(onPasteFile: { files.append($0) })
        let drop = try dropInteraction(on: view)

        drop.delegate?.dropInteraction?(drop, performDrop: FakeDropSession(providers: [droppedProvider(for: source)]))
        settle(1) { !files.isEmpty }

        XCTAssertEqual(files, [], "a copy that failed reports nothing")
    }
}

/// `UIDropSession` for a drop that never went through the system drag.
private final class FakeDropSession: NSObject, @preconcurrency ProgressReporting, UIDropSession {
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
        items.contains { item in
            typeIdentifiers.contains { item.itemProvider.hasItemConformingToTypeIdentifier($0) }
        }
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
