import XCTest
@testable import Senko

/// Android mirror: DocumentStoreTest.kt.
final class DocumentStoreTests: XCTestCase {
    private var root: URL!
    private var store: DocumentStore!
    private var template: Data!

    override func setUpWithError() throws {
        root = try OfficeFixtures.temporaryDirectory().appendingPathComponent("Documents")
        store = DocumentStore(root: root)
        template = try Data(contentsOf: OfficeFixtures.template("blank"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    private func setModified(_ url: URL, _ seconds: TimeInterval) throws {
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: url.path)
    }

    func testListCreatesTheFolderAndShowsOnlyDocxNewestFirst() throws {
        XCTAssertEqual(try store.list(), [])
        let a = try store.create(title: "Alpha", template: template)
        let b = try store.create(title: "Beta", template: template)
        try Data("x".utf8).write(to: root.appendingPathComponent("notes.txt"))
        try Data("x".utf8).write(to: root.appendingPathComponent(".Alpha.docx.1234.tmp"))
        try setModified(a, 2_000)
        try setModified(b, 1_000)
        XCTAssertEqual(try store.list().map(\.title), ["Alpha", "Beta"])
        try setModified(b, 3_000)
        XCTAssertEqual(try store.list().map(\.title), ["Beta", "Alpha"])
    }

    func testCreateUsesTheTemplateAndPicksUniqueNames() throws {
        let first = try store.create(title: "Report", template: template)
        let second = try store.create(title: "report", template: template)
        let third = try store.create(title: "Report", template: template)
        XCTAssertEqual([first, second, third].map(\.lastPathComponent), ["Report.docx", "report 2.docx", "Report 3.docx"])
        XCTAssertEqual(try Data(contentsOf: first), template)
    }

    func testTitlesAreSanitized() {
        XCTAssertEqual(DocumentStore.sanitized("  a/b:c\\d\u{1}e  "), "a-b-c-d-e")
        XCTAssertEqual(DocumentStore.sanitized("..hidden"), "hidden")
        XCTAssertEqual(DocumentStore.sanitized("Notes.docx"), "Notes")
        XCTAssertEqual(DocumentStore.sanitized("   "), "Untitled")
        XCTAssertEqual(DocumentStore.sanitized(String(repeating: "x", count: 300)).count, 120)
        XCTAssertEqual(DocumentStore.sanitized(String(repeating: "\u{1F600}", count: 130)).unicodeScalars.count, 50)
    }

    /// The same table runs on Android (DocumentStoreTest.titlesMatchTheSharedTable).
    func testTitlesMatchTheSharedTable() {
        let cases: [(String, String)] = [
            (".. .notes", "notes"),
            ("\u{00A0}Report\u{3000}", "Report"),
            ("\u{0085}x", "-x"),
            (".\u{2028}abc", "-abc"),
            ("a\u{2029}b", "a-b"),
            ("Notes.DOCX ", "Notes"),
            ("\t", "-"),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(DocumentStore.sanitized(input), expected, input.debugDescription)
        }
        let cjk = DocumentStore.sanitized(String(repeating: "\u{6771}", count: 120))
        XCTAssertEqual(cjk.unicodeScalars.count, 66)
        XCTAssertEqual(cjk.utf8.count, 198)
    }

    func testCaseOnlyRenameKeepsTheName() throws {
        let url = try store.create(title: "report", template: template)
        let renamed = try store.rename(url, to: "Report")
        XCTAssertEqual(renamed.lastPathComponent, "Report.docx")
        XCTAssertEqual(try store.list().map(\.title), ["Report"])
    }

    func testCopiesAndImportsAreDatedNowAndListedFirst() throws {
        let old = try store.create(title: "Old", template: template)
        try setModified(old, 1_000)
        let copy = try store.duplicate(old)
        let imported = try store.importCopy(checked: OfficeFixtures.fixture("01-plain.docx"))
        let list = try store.list()
        XCTAssertEqual(list.last?.url.lastPathComponent, old.lastPathComponent)
        XCTAssertEqual(Set(list.prefix(2).map(\.url.lastPathComponent)), [copy.lastPathComponent, imported.lastPathComponent])
        XCTAssertGreaterThan(list[0].modified.timeIntervalSince1970, 100_000)
    }

    func testFoldersNamedLikeDocumentsAreNotListed() throws {
        _ = try store.list()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("folder.docx"), withIntermediateDirectories: true)
        XCTAssertEqual(try store.list(), [])
    }

    func testFailedCreateLeavesNothingBehind() throws {
        _ = try store.list()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path) }
        XCTAssertThrowsError(try store.create(title: "Nope", template: template))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
    }

    func testRenameThatResolvesToItselfIsANoOp() throws {
        _ = try store.create(title: "Report", template: template)
        let second = try store.create(title: "Report", template: template)
        XCTAssertEqual(second.lastPathComponent, "Report 2.docx")
        XCTAssertEqual(try store.rename(second, to: "Report"), second)
        XCTAssertEqual(Set(try store.list().map(\.title)), ["Report", "Report 2"])
    }

    func testRenameDuplicateAndDelete() throws {
        let url = try store.create(title: "Draft", template: template)
        let renamed = try store.rename(url, to: "Final")
        XCTAssertEqual(renamed.lastPathComponent, "Final.docx")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try store.rename(renamed, to: "Final"), renamed)
        let copy = try store.duplicate(renamed)
        XCTAssertEqual(copy.lastPathComponent, "Final copy.docx")
        XCTAssertEqual(try Data(contentsOf: copy), try Data(contentsOf: renamed))
        try store.delete(renamed)
        XCTAssertEqual(try store.list().map(\.title), ["Final copy"])
    }

    /// The caller opened the file first (WordCraft for a document, OfficeDocumentsModelTests; the Sheets engine for a
    /// spreadsheet): the copy keeps its name and extension.
    func testImportCopiesACheckedDocument() throws {
        let imported = try store.importCopy(checked: OfficeFixtures.fixture("03-paragraph-props.docx"))
        XCTAssertEqual(imported.lastPathComponent, "03-paragraph-props.docx")
        XCTAssertEqual(try Data(contentsOf: imported), try Data(contentsOf: OfficeFixtures.fixture("03-paragraph-props.docx")))
        XCTAssertEqual(try store.list().count, 1)
    }
}
