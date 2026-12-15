import XCTest
@testable import Senko

/// The Documents screen's actions, against a temporary folder.
@MainActor
final class OfficeDocumentsModelTests: XCTestCase {
    private var root: URL!
    private var model: OfficeDocumentsModel!
    /// The remembered Docs | Sheets tab lives here, not in the app's own defaults.
    private var suite: String!

    override func setUp() async throws {
        try requireEnglishStrings()
        root = try OfficeFixtures.temporaryDirectory().appendingPathComponent("Documents")
        suite = "office-documents-model-\(UUID().uuidString)"
        model = OfficeDocumentsModel(store: DocumentStore(root: root), defaults: UserDefaults(suiteName: suite)!) { name in
            try Data(contentsOf: OfficeFixtures.template(name))
        }
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
        if let suite { UserDefaults.standard.removePersistentDomain(forName: suite) }
    }

    private var template: (String) -> OfficeDocumentsModel.Template {
        { id in OfficeDocumentsModel.templates.first { $0.id == id }! }
    }

    func testCreateNamesBlankDocumentsUntitledAndListsThem() async throws {
        let blank = try await XCTUnwrapAsync(await model.create(from: template("blank")))
        let letter = try await XCTUnwrapAsync(await model.create(from: template("letter")))
        XCTAssertEqual(blank.lastPathComponent, "Untitled.docx")
        XCTAssertEqual(letter.lastPathComponent, "Letter.docx")
        XCTAssertEqual(Set(model.documents.map(\.title)), ["Untitled", "Letter"])
        let engine = try await DocsEngine(name: letter.lastPathComponent, file: Data(contentsOf: letter))
        try await engine.close()
        XCTAssertNil(model.errorMessage)
    }

    /// Final review M5: with Sheets remembered, New Document and a document import switch the list
    /// back to Docs, so the new document doesn't seem to vanish on the way back.
    func testANewOrImportedDocumentSwitchesTheListToDocs() async throws {
        model.tab = .sheets
        let created = await model.create(from: template("blank"))
        XCTAssertNotNil(created)
        XCTAssertEqual(model.tab, .docs)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertEqual(OfficeDocumentsModel(store: DocumentStore(root: root), defaults: defaults).tab, .docs, "remembered")

        model.tab = .sheets
        let imported = await model.importFile(at: OfficeFixtures.fixture("06-table.docx"))
        XCTAssertNotNil(imported)
        XCTAssertEqual(model.tab, .docs)
        XCTAssertEqual(Set(model.rows.map(\.title)), ["Untitled", "06-table"])
    }

    /// Documents › Slides: a new presentation switches the list to Slides and lists there; rename and
    /// delete list again. Docs and Sheets rows stay out of it.
    func testPresentationsListUnderTheSlidesTab() async throws {
        _ = try await XCTUnwrapAsync(await model.create(from: template("blank")))
        let created = await model.createPresentation()
        let id = try XCTUnwrap(created)
        XCTAssertEqual(model.tab, .slides)
        XCTAssertEqual(model.rows, [], "Slides lists presentations, not documents")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertEqual(OfficeDocumentsModel(store: DocumentStore(root: root), defaults: defaults).tab, .slides, "remembered")

        let project = try XCTUnwrap(model.presentations.first { $0.id == id })
        XCTAssertTrue(project.title.hasPrefix("Untitled Presentation"))
        // One store: the presentation is a .deckcraft file in the Documents folder.
        XCTAssertEqual(project.url.deletingLastPathComponent().standardizedFileURL, try DeckWorker.root().standardizedFileURL)
        XCTAssertEqual(project.url.pathExtension, "deckcraft")

        await model.renamePresentation(project, to: "Slides store \(id.uuidString.prefix(8))")
        let renamed = try XCTUnwrap(model.presentations.first { $0.id == id }, "a rename keeps the project id")
        XCTAssertEqual(renamed.url.lastPathComponent, "Slides store \(id.uuidString.prefix(8)).deckcraft")
        XCTAssertFalse(FileManager.default.fileExists(atPath: project.url.path))

        await model.duplicatePresentation(renamed)
        let copy = try XCTUnwrap(model.presentations.first { $0.title == renamed.title + " copy" })
        XCTAssertNotEqual(copy.id, id, "a duplicate is its own presentation")

        await model.deletePresentation(copy)
        await model.deletePresentation(renamed)
        XCTAssertFalse(model.presentations.contains { $0.id == id || $0.id == copy.id })
        XCTAssertFalse(FileManager.default.fileExists(atPath: renamed.url.path))
        XCTAssertNil(model.errorMessage)
    }

    func testRenameDuplicateAndDeleteRefreshTheList() async throws {
        let url = try await XCTUnwrapAsync(await model.create(from: template("report")))
        model.rename(url: url, to: "Quarterly")
        XCTAssertEqual(model.documents.map(\.title), ["Quarterly"])
        let quarterly = try XCTUnwrap(model.documents.first)
        model.duplicate(quarterly)
        XCTAssertEqual(Set(model.documents.map(\.title)), ["Quarterly", "Quarterly copy"])
        model.delete(quarterly)
        XCTAssertEqual(model.documents.map(\.title), ["Quarterly copy"])
    }

    /// WordCraft refuses a Word 2003 XML file named .docx (`unsupported`): the import says so and copies nothing.
    func testImportRejectsLegacyFilesWithAReadableMessage() async {
        let legacy = await model.importDocument(at: OfficeFixtures.edge("19-legacy-word.docx"))
        XCTAssertNil(legacy)
        XCTAssertEqual(model.errorMessage, "This file type isn't supported here. Open it in another app.")
        XCTAssertEqual(model.documents, [])

        model.errorMessage = nil
        let table = await model.importDocument(at: OfficeFixtures.fixture("06-table.docx"))
        XCTAssertNotNil(table)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.documents.map(\.title), ["06-table"])
    }

    /// WordCraft's Markdown of the file (`wordcraft/ai/export`).
    func testMarkdownExportWritesAShareableFile() async throws {
        _ = try await XCTUnwrapAsync(await model.importDocument(at: OfficeFixtures.fixture("06-table.docx")))
        let document = try XCTUnwrap(model.documents.first)
        let exported = try await XCTUnwrapAsync(await model.markdownExport(of: document))
        XCTAssertEqual(exported.lastPathComponent, "06-table.md")
        let expected = try String(contentsOf: OfficeFixtures.url("wordcraft/ai/export/06-table.md"), encoding: .utf8)
        XCTAssertEqual(try String(contentsOf: exported, encoding: .utf8), expected)
    }

    func testMarkdownExportSurvivesTheShareViewsStaging() async throws {
        _ = try await XCTUnwrapAsync(await model.importDocument(at: OfficeFixtures.fixture("06-table.docx")))
        let document = try XCTUnwrap(model.documents.first)
        let url = try await XCTUnwrapAsync(await model.markdownExport(of: document))
        // DocumentExportView stages into temporaryDirectory by file name.
        let staged = FileManager.default.temporaryDirectory.appendingPathComponent(url.lastPathComponent)
        try? FileManager.default.removeItem(at: staged)
        try FileManager.default.copyItem(at: url, to: staged)
        defer { try? FileManager.default.removeItem(at: staged) }
        let expected = try String(contentsOf: OfficeFixtures.url("wordcraft/ai/export/06-table.md"), encoding: .utf8)
        XCTAssertEqual(try String(contentsOf: staged, encoding: .utf8), expected)
    }

    func testFailuresSurfaceAsAMessageInsteadOfThrowing() {
        let missing = root.appendingPathComponent("missing.docx")
        model.rename(url: missing, to: "Anything")
        XCTAssertNotNil(model.errorMessage)
    }
}

/// `XCTUnwrap` for a value an `await` produced.
private func XCTUnwrapAsync<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) async throws -> T {
    try XCTUnwrap(value, file: file, line: line)
}
