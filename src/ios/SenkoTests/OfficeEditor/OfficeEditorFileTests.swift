import UIKit
import XCTest
@testable import Senko

/// The editor's file actions on WordCraft (moved from the old editor's OfficeEditorModelTests, OfficeEditorFormatTests
/// and OfficeEditorImageTests): delete, a failed delete, an inserted picture, the exports and Document Info.
@MainActor
final class OfficeEditorFileTests: XCTestCase {
    private var root: URL!
    private var store: DocumentStore!
    private var models: [OfficeEditorModel] = []

    override func setUp() async throws {
        root = try OfficeFixtures.temporaryDirectory().appendingPathComponent("Documents")
        store = DocumentStore(root: root)
    }

    override func tearDown() async throws {
        models.forEach {
            OfficeOpenDocuments.unregister($0)
            $0.wordcraft?.close()
        }
        models = []
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    private func open(_ markdown: String) async throws -> OfficeEditorModel {
        let model = try await WordCraftTestEditor.open(markdown, store: store)
        models.append(model)
        return model
    }

    private func type(_ text: String, in model: OfficeEditorModel) async throws {
        try await WordCraftTestEditor.select(model, block: 0, from: 0, to: 0)
        let canvas = try XCTUnwrap(model.wordcraft)
        canvas.insert(text)
        await canvas.idle()
    }

    private func picture(_ width: Int, _ height: Int) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).pngData { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    func testDeleteRemovesTheFileAndNothingIsSavedAfterwards() async throws {
        let model = try await open("x")
        try await type("y", in: model)
        XCTAssertTrue(model.deleteDocument())
        XCTAssertTrue(model.close())
        XCTAssertEqual(try store.list(), [])
    }

    func testAFailedDeleteKeepsUnsavedEdits() async throws {
        let model = try await open("x")
        let url = model.session.url
        try await type("y", in: model)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        var restored = false
        func restore() {
            if !restored { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path); restored = true }
        }
        defer { restore() }
        XCTAssertFalse(model.deleteDocument())
        XCTAssertNotNil(model.errorMessage)
        XCTAssertTrue(OfficeOpenDocuments.model(for: url) === model, "still open for the agent")
        restore()
        XCTAssertTrue(model.close())
        let reopened = try await WordCraftTestEditor.open(url, store: store)
        models.append(reopened)
        let awaited32 = try await WordCraftTestEditor.markdown(reopened).contains("yx")
        XCTAssertTrue(awaited32)
    }

    /// A wide picture is fitted to the page's text width (6.5 in on Letter) at its own proportions, and is saved.
    func testAnInsertedPictureIsFittedToThePageAndSaved() async throws {
        let model = try await open("ab")
        try await WordCraftTestEditor.select(model, block: 0, from: 1, to: 1)
        await model.insertImage(data: picture(1200, 600))
        XCTAssertNil(model.errorMessage)
        await model.wordcraft?.idle()
        XCTAssertTrue(model.close())

        let reopened = try await WordCraftTestEditor.open(model.session.url, store: store)
        models.append(reopened)
        _ = try await WordCraftTestEditor.selectPicture(reopened)
        let frame = try XCTUnwrap(reopened.wordcraft?.selectedPicture?.frame)
        XCTAssertEqual(frame.width, OfficeChrome.maxPictureWidth, accuracy: 1)
        XCTAssertEqual(frame.height, OfficeChrome.maxPictureWidth / 2, accuracy: 1)
    }

    func testAnUnreadablePictureSaysSoAndChangesNothing() async throws {
        let model = try await open("ab")
        let before = try await WordCraftTestEditor.markdown(model)
        await model.insertImage(data: Data("not a picture".utf8))
        XCTAssertEqual(model.errorMessage, OfficeEditorModel.pictureUnreadable)
        let awaited31 = try await WordCraftTestEditor.markdown(model)
        XCTAssertEqual(awaited31, before)
    }

    func testTheExportsAreReadableFiles() async throws {
        let model = try await open("# Title\n\nSome words here.")
        try await type("New ", in: model)

        let awaited30 = await model.exportDocx()
        let docx = try XCTUnwrap(awaited30)
        let engine = try await DocsEngine(name: docx.lastPathComponent, file: Data(contentsOf: docx))
        let saved = try await engine.markdown()
        try await engine.close()
        XCTAssertTrue(saved.contains("New Title"), saved)

        let awaited29 = await model.exportMarkdown()
        let markdown = try XCTUnwrap(awaited29)
        XCTAssertEqual(markdown.pathExtension, "md")
        XCTAssertTrue(try String(contentsOf: markdown, encoding: .utf8).contains("Some words here."))

        let awaited28 = await model.exportPDF()
        let pdf = try XCTUnwrap(awaited28)
        XCTAssertEqual(pdf.pathExtension, "pdf")
        XCTAssertTrue(try Data(contentsOf: pdf).starts(with: Data("%PDF".utf8)))
    }

    func testDocumentInfoCountsWhatWordCraftShows() async throws {
        let model = try await open("One two three.\n\nFour five.")
        XCTAssertTrue(model.saveNow())
        let info = model.documentInfo()
        XCTAssertEqual(info.words, 5)
        XCTAssertEqual(info.paragraphs, 2)
        XCTAssertEqual(info.characters, "One two three.Four five.".count)
        XCTAssertNotNil(info.modified)
        XCTAssertGreaterThan(info.bytes ?? 0, 0)
    }
}
