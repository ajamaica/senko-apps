import XCTest
@testable import Senko

/// The guest can write the skills folder. Skill writes replace a link at the
/// name instead of writing through it, reads do not follow one, and a skill
/// folder that is a link is not a skill. The "app file" holds made-up text.
@MainActor
final class SkillStoreLinkTests: XCTestCase {
    private var skillIds: [String] = []
    private var outside: URL!
    private var appFile: URL!

    override func setUp() async throws {
        outside = FileManager.default.temporaryDirectory.appendingPathComponent("skill-links-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        appFile = outside.appendingPathComponent("app.sqlite")
        try Data("made-up app data".utf8).write(to: appFile)
    }

    override func tearDown() async throws {
        for id in skillIds {
            try? FileManager.default.removeItem(at: SkillStore.shared.skillDirectoryURL(for: id))
            SkillStore.shared.deleteSkill(id)
        }
        skillIds = []
        try? FileManager.default.removeItem(at: outside)
    }

    private func makeSkill(_ id: String) {
        skillIds.append(id)
        let past = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(SkillStore.shared.importSkillFromSync(
            skillId: id, content: "---\nname: \(id)\ndescription: d\n---\nbody", source: .file,
            isEnabled: true, installedAt: past, updatedAt: past))
    }

    func testWritesReplaceLinksAtTheNameInsteadOfWritingThroughThem() throws {
        let id = "char-link-writes"
        makeSkill(id)
        let root = SkillStore.shared.skillDirectoryURL(for: id)
        let document = root.appendingPathComponent("SKILL.md")
        try FileManager.default.removeItem(at: document)
        try FileManager.default.createSymbolicLink(at: document, withDestinationURL: appFile)
        XCTAssertNil(SkillStore.shared.readSkillContent(id))
        try SkillStore.shared.writeSkillFile(id, relativePath: "SKILL.md", content: "---\nname: \(id)\n---\nnew")
        XCTAssertTrue(GuestFolderFile.isPlainFile(document))

        let notes = root.appendingPathComponent("notes.txt")
        try FileManager.default.createSymbolicLink(at: notes, withDestinationURL: appFile)
        XCTAssertNil(SkillStore.shared.readSkillFile(id, relativePath: "notes.txt"))
        try SkillStore.shared.writeSkillFile(id, relativePath: "notes.txt", content: "own")
        XCTAssertTrue(GuestFolderFile.isPlainFile(notes))
        XCTAssertEqual(try String(contentsOf: appFile, encoding: .utf8), "made-up app data")
    }

    func testALinkedSkillFolderIsNeitherLoadedNorWrittenNorExported() throws {
        let id = "char-link-folder"
        skillIds.append(id)
        try Data("---\nname: Leaked\n---\nmade-up secret".utf8).write(to: outside.appendingPathComponent("SKILL.md"))
        let folder = SkillStore.shared.skillDirectoryURL(for: id)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: outside)
        SkillStore.shared.reload()
        XCTAssertFalse(SkillStore.shared.skills.contains { $0.id == id })
        XCTAssertNil(SkillStore.shared.readSkillContent(id))
        XCTAssertNil(SkillStore.shared.buildSkillZipData(id))
        XCTAssertEqual(try String(contentsOf: appFile, encoding: .utf8), "made-up app data")
    }
}
