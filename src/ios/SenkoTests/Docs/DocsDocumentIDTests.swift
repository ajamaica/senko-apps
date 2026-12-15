import XCTest
@testable import Senko

/// A Word document's stable id (phase 5 plan, stable id; Review Focus 5): `com.usesenko.doc.id` stamped with the inode,
/// by Sheets' rules (OfficeDocumentID). It survives a rename, a move and Senko's own saves; a copy gets a new one.
/// Android twin: office/docs/ask/DocsDocumentIdTest.kt.
@MainActor
final class DocsDocumentIDTests: XCTestCase {
    private var root: URL!
    private var documents: URL!
    private var store: DocumentStore!
    private var models: [OfficeEditorModel] = []

    override func setUp() async throws {
        root = try OfficeFixtures.temporaryDirectory()
        documents = root.appendingPathComponent("Documents")
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        store = DocumentStore(root: documents)
    }

    override func tearDown() async throws {
        for model in models {
            OfficeOpenDocuments.unregister(model)
            model.wordcraft?.close()
        }
        models = []
        try? FileManager.default.removeItem(at: root)
    }

    private func blank(_ title: String = "Doc") throws -> URL {
        try store.create(title: title, template: Data(contentsOf: OfficeFixtures.template("blank")))
    }

    func testTheKeysAreDocs() {
        XCTAssertEqual(DocsDocumentID.attribute, "com.usesenko.doc.id")
        XCTAssertEqual(DocsDocumentID.inodeAttribute, "com.usesenko.doc.inode")
        XCTAssertEqual(SheetsDocumentID.attribute, "com.usesenko.sheet.id", "Sheets' keys are unchanged")
        XCTAssertEqual(SheetsDocumentID.inodeAttribute, "com.usesenko.sheet.inode")
    }

    func testTheIdSurvivesARenameAndAMove() throws {
        let url = try blank()
        XCTAssertNil(DocsDocumentID.stored(on: url))
        let id = DocsDocumentID.id(for: url)
        XCTAssertEqual(DocsDocumentID.stored(on: url), id, "assigned on first ask")
        XCTAssertEqual(DocsDocumentID.id(for: url), id, "and kept")
        let renamed = try store.rename(url, to: "Q3 Report")
        XCTAssertEqual(DocsDocumentID.id(for: renamed), id)
        XCTAssertEqual(DocsDocumentID.url(for: id, in: documents)?.lastPathComponent, "Q3 Report.docx")
        let folder = documents.appendingPathComponent("Archive")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let moved = folder.appendingPathComponent("Q3 Report.docx")
        try FileManager.default.moveItem(at: renamed, to: moved)
        XCTAssertEqual(DocsDocumentID.url(for: id, in: folder)?.lastPathComponent, "Q3 Report.docx", "a move keeps the id")
        XCTAssertNil(DocsDocumentID.url(for: id, in: documents), "it isn't in the old folder any more")
        XCTAssertNil(DocsDocumentID.url(for: UUID(), in: folder), "an unknown id finds nothing")
        try FileManager.default.removeItem(at: moved)
        XCTAssertNil(DocsDocumentID.url(for: id, in: folder), "a deleted document isn't found")
    }

    func testACopyGetsANewId() throws {
        let url = try blank()
        let id = DocsDocumentID.id(for: url)
        let copy = documents.appendingPathComponent("Doc copy.docx")
        try FileManager.default.copyItem(at: url, to: copy)
        let copyID = DocsDocumentID.id(for: copy)
        XCTAssertNotEqual(copyID, id, "the copy gets its own id")
        XCTAssertEqual(DocsDocumentID.stored(on: copy), copyID)
        XCTAssertEqual(DocsDocumentID.id(for: url), id, "the original keeps its id")
        XCTAssertEqual(DocsDocumentID.url(for: id, in: documents)?.lastPathComponent, "Doc.docx")
        XCTAssertEqual(DocsDocumentID.url(for: copyID, in: documents)?.lastPathComponent, "Doc copy.docx")
        let duplicate = try store.duplicate(url)
        XCTAssertNotEqual(DocsDocumentID.id(for: duplicate), id, "Senko's own Duplicate gets a new id too")
        XCTAssertEqual(DocsDocumentID.url(for: id, in: documents)?.lastPathComponent, "Doc.docx")
    }

    func testALoneFileWhoseInodeChangedKeepsItsId() throws {
        let url = try blank()
        let id = DocsDocumentID.id(for: url)
        OfficeDocumentID.docs.stampWrongInodeForTesting(on: url)
        XCTAssertEqual(DocsDocumentID.stored(on: url), id)
        XCTAssertEqual(DocsDocumentID.id(for: url), id)
        let copy = documents.appendingPathComponent("Doc copy.docx")
        try FileManager.default.copyItem(at: url, to: copy)
        XCTAssertNotEqual(DocsDocumentID.id(for: copy), id, "stamped again: a copy made now is told apart")
    }

    /// The editor's autosave and `senko-docs edit` write the file atomically (a new file) and put the id back.
    func testTheIdSurvivesSenkosSaves() async throws {
        let url = try blank()
        let id = DocsDocumentID.id(for: url)
        let model = try await WordCraftTestEditor.open(url, store: store)
        models.append(model)
        model.wordcraft?.insert("typed")
        await model.wordcraft?.idle()
        XCTAssertEqual(model.session.state, .dirty)
        XCTAssertTrue(model.saveNow())
        XCTAssertEqual(DocsDocumentID.stored(on: url), id, "the editor's save keeps the id")

        var env = DocsOffloadBridge.environment(documentsDir: documents, sessionId: nil)
        env.readInput = { _ in #"[{"op":"insert_after","id":"start","markdown":"Top"}]"# }
        let out = await DocsCommand.run(["edit", "Doc", "--ops", "/in/ops.json"], env: env)
        XCTAssertEqual(out.exit, 0, out.message ?? "")
        XCTAssertEqual(DocsDocumentID.stored(on: url), id, "senko-docs' write keeps the id")
        XCTAssertEqual(DocsDocumentID.url(for: id, in: documents)?.lastPathComponent, "Doc.docx")
    }
}
