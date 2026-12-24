import UIKit
import XCTest
@testable import Senko

/// Phase 6 Task 1 (SPEC "Wide layout, ribbon, shortcuts and pointer" 2–4; plan rulings 1–5 and 13) on the WordCraft
/// editor: the page view's zoom is display only, the page it lays out is WordCraft's (a landscape section, and the
/// file's after Use the File's Version), and the keyboard bar hides with a hardware keyboard.
@MainActor
final class OfficePageViewTests: XCTestCase {
    private var root: URL!
    private var store: DocumentStore!
    private var window: UIWindow?

    static let landscape = CGSize(width: 1194, height: 834)

    override func setUp() async throws {
        try requireEnglishStrings()
        root = try OfficeFixtures.temporaryDirectory().appendingPathComponent("Documents")
        store = DocumentStore(root: root)
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    /// `markdown` in the editor, its page in a window `size` big.
    private func open(_ markdown: String, size: CGSize = landscape) async throws -> (OfficeEditorModel, DocsCanvasView) {
        let model = try await WordCraftTestEditor.open(markdown, store: store)
        let (window, canvas) = WordCraftTestEditor.showCanvas(model, size: size)
        self.window = window
        return (model, canvas)
    }

    /// A `.docx` whose page WordCraft sets to `width` × `height` points (`layout.size`).
    private func docx(_ markdown: String, width: Double, height: Double) async throws -> Data {
        let engine = try await DocsEngine(name: "blank.docx", file: try await WordCraftTestEditor.docx(markdown: markdown))
        // `layout.size` keeps the section's orientation: a wider page turns it to landscape first.
        let orientation = try JSONSerialization.data(withJSONObject: [
            "id": "layout.orientation", "params": ["value": width > height ? "landscape" : "portrait"],
        ])
        // An orientation the section already has changes nothing, so the revision stays: follow the answer's.
        let turned = try await engine.run(orientation, revision: 1).revision
        let command = try JSONSerialization.data(withJSONObject: ["id": "layout.size", "params": ["width": width, "height": height]])
        _ = try await engine.run(command, revision: turned)
        let bytes = try await engine.save(as: "docx").bytes
        try await engine.close()
        return bytes
    }

    // MARK: Review Focus 1

    /// Review Focus 1: a zoom change is display-only: the document, its undo history, its save state and the
    /// selection stay.
    func testAZoomChangeKeepsTheDocumentTheUndoHistoryAndTheSelection() async throws {
        let (model, canvas) = try await open("Before\n\nAfter")
        let session = try XCTUnwrap(model.wordcraft)
        session.select(anchor: DocsPos(path: [0], off: 6), focus: DocsPos(path: [0], off: 6))
        session.insert(" kept")
        await session.idle()
        let before = try await WordCraftTestEditor.markdown(model)
        let canUndo = model.canUndo, state = model.session.state, focus = session.focus
        XCTAssertTrue(canUndo, "the typing is a step")
        model.setPageZoom(0.79)
        WordCraftTestEditor.settle(try XCTUnwrap(canvas.window))
        XCTAssertEqual(model.pageZoom, 0.79)
        let awaited34 = try await WordCraftTestEditor.markdown(model)
        XCTAssertEqual(awaited34, before)
        XCTAssertEqual(model.canUndo, canUndo)
        XCTAssertEqual(model.session.state, state)
        XCTAssertEqual(session.focus, focus)
        // Undo still undoes the typing.
        model.undo()
        await session.idle()
        let awaited33 = try await WordCraftTestEditor.markdown(model)
        XCTAssertNotEqual(awaited33, before)
    }

    /// Final review 6: a zoom that lands after Done (the 150 ms wait) leaves the closed document alone.
    func testAZoomAfterCloseLeavesTheDocumentAlone() async throws {
        let (model, _) = try await open("Closed")
        XCTAssertTrue(model.close())
        model.setPageZoom(0.8)
        XCTAssertEqual(model.pageZoom, 1, "no zoom once closed")
    }

    // MARK: The keyboard bar (plan ruling 13)

    func testTheKeyboardBarHidesWithAHardwareKeyboard() async throws {
        let (model, canvas) = try await open("Bar")
        XCTAssertTrue(canvas.becomeFirstResponder())
        XCTAssertTrue(canvas.inputAccessoryView === model.keyboardBar)
        canvas.showsKeyboardBar = false
        XCTAssertNil(canvas.inputAccessoryView, "no bar on the page")
        canvas.showsKeyboardBar = true
        XCTAssertTrue(canvas.inputAccessoryView === model.keyboardBar, "the same bar comes back")
    }

    // MARK: The page of the document (Task 1 review M5)

    /// The page view lays out WordCraft's page: a landscape Letter page (15840 twips), and after Use the File's
    /// Version, the file's page (A4).
    func testThePageFollowsALandscapeSectionAndTakeTheirs() async throws {
        let url = try store.create(title: "Doc", template: try await docx("Wide", width: 792, height: 612))
        let model = try await WordCraftTestEditor.open(url, store: store)
        XCTAssertEqual(model.page.width, 15840)
        XCTAssertEqual(model.page.left, 1440)
        XCTAssertEqual(model.page.right, 1440)
        XCTAssertEqual(model.textWidth, 15840 - 2 * 1440)
        // Portrait 834: zoom 0.73, the phone layout; landscape 1194: the page view at 1:1 (plan ruling 19).
        XCTAssertEqual(OfficeLayout.zoom(width: 834, page: model.page), 0.73)
        XCTAssertEqual(OfficeLayout.zoom(width: 1194, page: model.page), 1)

        let session = try XCTUnwrap(model.wordcraft)
        session.insert("mine")
        await session.idle()
        try await docx("Theirs", width: 595.3, height: 841.9).write(to: model.session.url)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: model.session.url.path)
        model.checkForExternalChange()
        XCTAssertEqual(model.session.state, .conflict)
        model.takeTheirs()
        await session.idle()
        XCTAssertEqual(Double(model.page.width), 11906, accuracy: 2, "A4")
    }
}
