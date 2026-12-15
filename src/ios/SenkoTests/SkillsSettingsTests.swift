import Foundation
import XCTest
@testable import Senko

@MainActor
final class SkillsSettingsTests: XCTestCase {
    private var root: URL!
    override func setUp() async throws {
        try await super.setUp()
        try await MainActor.run {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("SkillsSettingsTests-\(UUID())")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }
    }
    override func tearDown() async throws {
        await MainActor.run { try? FileManager.default.removeItem(at: root) }
        try await super.tearDown()
    }

    func testFailedSavePreservesDraftAndBaseline() throws {
        var draft = SkillFileDraft(content: "---\nname: original\nunknown: keep\n---\nRaw body")
        let original = draft.content
        draft.content += "\nChanged"
        XCTAssertThrowsError(try draft.save { _ in throw CocoaError(.fileWriteNoPermission) })
        XCTAssertTrue(draft.isDirty)
        XCTAssertTrue(draft.content.hasSuffix("Changed"))
        draft.content = original
        XCTAssertFalse(draft.isDirty)
    }

    func testSuccessfulWriteAdvancesBaselineWithExactRawContent() throws {
        var draft = SkillFileDraft(content: "old")
        draft.content = "---\nname: changed\nextra: 'keep : this'\n---\n\nBody\n"
        var written = ""
        try draft.save { written = $0 }
        XCTAssertEqual(written, draft.content)
        XCTAssertFalse(draft.isDirty)
        draft.content += "x"
        XCTAssertTrue(draft.isDirty)
    }

    func testProjectionTrimsSearchAndSortsBothDirections() {
        func skill(_ name: String, _ description: String, _ time: Double) -> Skill {
            Skill(id: name, name: name, description: description, version: "1", importSource: .file,
                  isEnabled: true, installedAt: .distantPast, updatedAt: Date(timeIntervalSince1970: time), body: "")
        }
        let rows = [skill("Zulu", "Needle", 1), skill("alpha", "", 2)]
        XCTAssertTrue(projectSkills([], query: "", sort: .name, ascending: true).isEmpty)
        XCTAssertEqual(projectSkills(rows, query: " NEEDLE \n", sort: .name, ascending: true).map(\.id), ["Zulu"])
        XCTAssertTrue(projectSkills(rows, query: "missing", sort: .name, ascending: true).isEmpty)
        XCTAssertEqual(projectSkills(rows, query: "", sort: .name, ascending: true).map(\.id), ["alpha", "Zulu"])
        XCTAssertEqual(projectSkills(rows, query: "", sort: .modified, ascending: false).map(\.id), ["alpha", "Zulu"])
    }

    func testBoundedReadAcceptsExactlyTwentyMiBAndRejectsOneMore() throws {
        let limit = 20 * 1024 * 1024
        let files = SkillSettingsFiles(temporaryRoot: root)
        XCTAssertEqual(try files.read(InputStream(data: Data(repeating: 42, count: limit)), limit: limit).count, limit)
        XCTAssertThrowsError(try files.read(InputStream(data: Data(repeating: 42, count: limit + 1)), limit: limit))
    }

    func testReadFailureAndInvalidUTF8AreNotEditableEmptyContent() throws {
        let files = SkillSettingsFiles(temporaryRoot: root)
        let missing = root.appendingPathComponent("missing.md")
        if case .failure = files.pick(missing) {} else { XCTFail("Missing file must fail") }
        let invalid = root.appendingPathComponent("invalid.md")
        try Data([0xff, 0xfe]).write(to: invalid)
        if case .failure = files.pick(invalid) {} else { XCTFail("iOS requires valid UTF-8") }
    }

    func testArchivePickerCreatesIndependentTemporaryCopies() throws {
        let files = SkillSettingsFiles(temporaryRoot: root)
        let source = root.appendingPathComponent("input.skill")
        let bytes = Data([80, 75, 3, 4, 1])
        try bytes.write(to: source)
        guard case .archiveURL(let first) = files.pick(source),
              case .archiveURL(let second) = files.pick(source) else { return XCTFail("Archive dispatch") }
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(first.pathExtension, "zip")
        XCTAssertEqual(try Data(contentsOf: first), bytes)
        XCTAssertEqual(try Data(contentsOf: second), bytes)
    }

    func testPickedArchiveCleanupOccursAfterSuccessAndRejection() throws {
        let files = SkillSettingsFiles(temporaryRoot: root)
        let source = root.appendingPathComponent("input.zip")
        try Data([80, 75, 3, 4]).write(to: source)
        var imported: URL?
        try files.pick(source).apply(text: { _ in XCTFail("Archive dispatch") }, archive: {
            imported = $0
            XCTAssertTrue(FileManager.default.fileExists(atPath: $0.path))
            return fixtureSkill(id: "imported")
        })
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(imported).path))
        XCTAssertThrowsError(try files.pick(source).apply(text: { _ in XCTFail("Archive dispatch") }, archive: {
            imported = $0
            throw CocoaError(.fileReadCorruptFile)
        }))
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(imported).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    private func fixtureSkill(id: String) -> Skill {
        Skill(id: id, name: id, description: "", version: "1", importSource: .file,
              isEnabled: true, installedAt: .distantPast, updatedAt: .distantPast, body: "Inert original")
    }

    func testArchiveUpdateReportsImportedIdentityWithoutUpdatingCurrentRecord() throws {
        let current = fixtureSkill(id: "current-\(UUID())")
        let imported = fixtureSkill(id: "different-\(UUID())")
        var records = [current.id: current]
        let archive = root.appendingPathComponent("picked.zip")
        try Data([80, 75, 3, 4]).write(to: archive)
        var textUpdateCalled = false

        let message = try SkillFilePickResult.archiveURL(archive).apply(text: { content in
            textUpdateCalled = true
            records[current.id]?.body = content
        }, archive: { url in
            XCTAssertEqual(url, archive)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            records[imported.id] = imported
            return imported
        })

        XCTAssertEqual(message, AppLocalized("\(imported.name) imported"))
        XCTAssertNotEqual(message, AppLocalized("Done"))
        XCTAssertFalse(textUpdateCalled)
        XCTAssertEqual(records[current.id]?.id, current.id)
        XCTAssertEqual(records[current.id]?.body, "Inert original")
        XCTAssertEqual(records[imported.id]?.name, imported.name)
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.path))
    }

    func testPlainFileUpdateStillReportsDoneAfterOwnerWrite() throws {
        var written = ""
        let message = try SkillFilePickResult.text("Changed raw file").apply(text: {
            written = $0
        }, archive: { _ in
            XCTFail("Plain updates must not import an archive")
            throw CocoaError(.fileReadCorruptFile)
        })
        XCTAssertEqual(written, "Changed raw file")
        XCTAssertEqual(message, AppLocalized("Done"))
    }

    func testLatestDiskTimestampSkipsHiddenFiles() throws {
        let visible = root.appendingPathComponent("SKILL.md")
        let hidden = root.appendingPathComponent(".hidden")
        try Data([1]).write(to: visible)
        try Data([2]).write(to: hidden)
        let old = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: visible.path)
        try FileManager.default.setAttributes([.modificationDate: old.addingTimeInterval(100)], ofItemAtPath: hidden.path)
        XCTAssertEqual(SkillSettingsFiles(temporaryRoot: root).latestModification(in: root), old)
    }

    func testExportIsUniqueNonemptySanitizedAndSurvivesShareDismissal() throws {
        let source = root.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("inert".utf8).write(to: source.appendingPathComponent("SKILL.md"))
        let files = SkillSettingsFiles(temporaryRoot: root)
        let first = try files.export(directory: source, name: "a/b:c")
        let second = try files.export(directory: source, name: "")
        XCTAssertNotEqual(first.deletingLastPathComponent(), second.deletingLastPathComponent())
        XCTAssertEqual(first.lastPathComponent, "a-b-c.zip")
        XCTAssertEqual(second.lastPathComponent, "skill.zip")
        XCTAssertFalse(try Data(contentsOf: first).isEmpty)
        var operation = SkillOperation.share(first)
        operation = .idle
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        if case .idle = operation {} else { XCTFail("Share presentation closes") }
    }

    func testFailedExportRemovesOnlyItsNewDirectory() throws {
        let files = SkillSettingsFiles(temporaryRoot: root)
        let before = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertThrowsError(try files.export(directory: root.appendingPathComponent("absent"), name: "bad"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), before)
    }

    func testSweepOnlyRemovesOwnedDirectoriesStrictlyOlderThanADay() throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let old = root.appendingPathComponent("skill-export-\(UUID())")
        let boundary = root.appendingPathComponent("skill-export-\(UUID())")
        let unrelated = root.appendingPathComponent("unrelated")
        let prefixedFile = root.appendingPathComponent("skill-export-not-a-directory")
        for url in [old, boundary, unrelated] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-86400 - (url == boundary ? 0 : 1))], ofItemAtPath: url.path)
        }
        try Data([1]).write(to: prefixedFile)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-90000)], ofItemAtPath: prefixedFile.path)
        SkillSettingsFiles(temporaryRoot: root).sweep(now: now)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        for url in [boundary, unrelated, prefixedFile] { XCTAssertTrue(FileManager.default.fileExists(atPath: url.path)) }
    }
}
