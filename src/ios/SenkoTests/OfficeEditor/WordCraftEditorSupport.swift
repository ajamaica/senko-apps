import UIKit
import XCTest
@testable import Senko

/// An autosave that never fires on its own (Done and backgrounding still save).
@MainActor
final class HeldAutosaveScheduler: DocAutosaveScheduler {
    func schedule(after seconds: TimeInterval, _ work: @escaping @Sendable @MainActor () -> Void) -> DocScheduledWork { Held() }
    private struct Held: DocScheduledWork { func cancel() {} }
}

/// The Docs editor on WordCraft for unit tests: a new document from a template, its body imported from Markdown
/// by WordCraft (`WD_SET_MARKDOWN`), opened as the app opens it (`DocsEditorSetup.open`).
@MainActor
enum WordCraftTestEditor {
    /// A `.docx` whose body is `markdown` (the template's own body when nil).
    static func docx(markdown: String?, template: String = "blank") async throws -> Data {
        var bytes = try Data(contentsOf: OfficeFixtures.template(template))
        guard let markdown else { return bytes }
        let engine = try await DocsEngine(name: "\(template).docx", file: bytes)
        _ = try await engine.setMarkdown(markdown, revision: 1)
        bytes = try await engine.save(as: "docx").bytes
        try await engine.close()
        return bytes
    }

    /// The editor on a new document titled `title` in `store`.
    static func open(_ markdown: String? = nil, template: String = "blank", title: String = "Doc", store: DocumentStore,
                     scheduler: DocAutosaveScheduler? = HeldAutosaveScheduler()) async throws -> OfficeEditorModel {
        let url = try store.create(title: title, template: try await docx(markdown: markdown, template: template))
        return try await open(url, store: store, scheduler: scheduler)
    }

    /// The editor on the document at `url`, as `DocsEditorSetup.open` makes it, with the test's store (rename, delete).
    static func open(_ url: URL, store: DocumentStore, scheduler: DocAutosaveScheduler? = HeldAutosaveScheduler()) async throws
        -> OfficeEditorModel {
        await WordCraftTestCleanup.makeRoom()
        let model = OfficeEditorModel(url: url, store: store, scheduler: scheduler)
        let canvas = DocsCanvasSession()
        model.attachWordCraft(canvas)
        WordCraftTestCleanup.track(model)
        canvas.open(name: url.lastPathComponent, data: try Data(contentsOf: url))
        await canvas.idle()
        XCTAssertTrue(canvas.isOpen, canvas.failure ?? "WordCraft didn't open \(url.lastPathComponent)")
        return model
    }

    /// Selects body paragraph `block`'s characters `from..<to` (UTF-8 offsets, as WordCraft counts) and waits for WordCraft.
    static func select(_ model: OfficeEditorModel, block: Int, from: Int, to: Int) async throws {
        let canvas = try XCTUnwrap(model.wordcraft)
        canvas.select(anchor: DocsPos(path: [block], off: from), focus: DocsPos(path: [block], off: to))
        await canvas.idle()
    }

    /// The body as WordCraft's Markdown export (what the editor shows), after its queued edits.
    static func markdown(_ model: OfficeEditorModel) async throws -> String {
        let canvas = try XCTUnwrap(model.wordcraft)
        await canvas.idle()
        return try await canvas.queued { try await $0.markdown() }
    }

    /// Taps down page 0 of a document with a picture (fixtures/08-image) until WordCraft selects the picture;
    /// returns where (page points).
    static func selectPicture(_ model: OfficeEditorModel) async throws -> CGPoint {
        let canvas = try XCTUnwrap(model.wordcraft)
        for y in stride(from: 72.0, to: 720.0, by: 12.0) {
            for x in stride(from: 90.0, to: 520.0, by: 40.0) {
                canvas.tap(page: 0, at: CGPoint(x: x, y: y))
                await canvas.idle()
                if canvas.selectedPicture != nil { return CGPoint(x: x, y: y) }
            }
        }
        XCTFail("no picture on page 0")
        return .zero
    }

    /// The editor's page (`DocsCanvasRepresentable.canvas`) in a key window of its own, `size` big.
    static func showCanvas(_ model: OfficeEditorModel, size: CGSize = CGSize(width: 834, height: 1194)) -> (UIWindow, DocsCanvasView) {
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        let controller = UIViewController()
        window.rootViewController = controller
        let canvas = DocsCanvasRepresentable.canvas(for: model)
        canvas.frame = controller.view.bounds
        controller.view.addSubview(canvas)
        window.makeKeyAndVisible()
        settle(window)
        return (window, canvas)
    }

    /// Lets SwiftUI and UIKit lay a hosted view out.
    static func settle(_ window: UIWindow, turns: Int = 6) {
        for _ in 0..<turns {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            window.layoutIfNeeded()
        }
    }
}

/// Runs the main run loop for `seconds` (a plain function, so async tests can call it: `RunLoop.run(until:)`
/// itself isn't available from async contexts).
@MainActor
func spinRunLoop(_ seconds: TimeInterval) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
}

/// Closes the WordCraft sessions tests opened (the core keeps at most 4 documents open): a finished test's at the next
/// open, and within a test the oldest once three are open, so a test that keeps its editors doesn't use up the room.
@MainActor
final class WordCraftTestCleanup: NSObject, XCTestObservation {
    private static let shared = WordCraftTestCleanup()
    private static var registered = false
    /// The editor and its WordCraft session, held until the session is closed (tests keep only what they need).
    private struct Held {
        let model: OfficeEditorModel
        let canvas: DocsCanvasSession?
    }
    private var current: [Held] = []
    private var finished: [Held] = []

    static func track(_ model: OfficeEditorModel) {
        if !registered {
            registered = true
            XCTestObservationCenter.shared.addTestObserver(shared)
        }
        shared.current.append(Held(model: model, canvas: model.wordcraft))
    }

    /// Closes the finished tests' sessions, and this test's oldest beyond two, waiting for the core.
    static func makeRoom() async {
        let closing = shared.finished + shared.current.dropLast(2)
        shared.finished = []
        shared.current = Array(shared.current.suffix(2))
        for held in closing {
            OfficeOpenDocuments.unregister(held.model)
            let engine = held.canvas?.engine
            held.canvas?.close()
            try? await engine?.close()
        }
    }

    nonisolated func testCaseDidFinish(_ testCase: XCTestCase) {
        MainActor.assumeIsolated {
            // A finished test's editor is no longer open: later tests (`senko-docs open` answering .busy)
            // must not see it. Its WordCraft session is still closed by the next makeRoom().
            for held in current { OfficeOpenDocuments.unregister(held.model) }
            finished += current
            current = []
        }
    }
}
