import Foundation
import XCTest
@testable import Senko

/// Pins the skills persistence contract (session-stores spec §2): the
/// `skills.db` layout, how `SKILL.md` is read, how ids are derived, and the
/// stale-metadata repair that runs on load. Expected values are literals
/// captured from the current build.
@MainActor
final class SkillStoreCharacterizationTests: XCTestCase {

    private var dbURL: URL { CharDB.senkoChat.appendingPathComponent("skills.db") }
    private var created: [String] = []

    override func setUp() async throws {
        _ = SkillStore.shared // opens skills.db and creates tables
        _ = MCPStore.shared
    }

    override func tearDown() async throws {
        for id in created { SkillStore.shared.deleteSkill(id) }
        created = []
    }

    // MARK: - skills.db layout

    func testSkillsTableColumns() {
        XCTAssertEqual(CharDB.columns("skills", at: dbURL), [
            "id TEXT 0 NULL 1",
            "name TEXT 1 NULL 0",
            "description TEXT 1 '' 0",
            "version TEXT 1 '1.0.0' 0",
            "import_source TEXT 1 'file' 0",
            "is_enabled INTEGER 1 1 0",
            "installed_at REAL 1 NULL 0",
            "updated_at REAL 1 NULL 0",
            "use_count REAL 1 0 0",
        ])
    }

    func testOverrideTables() {
        XCTAssertEqual(CharDB.columns("session_skill_overrides", at: dbURL), [
            "session_id TEXT 1 NULL 1",
            "skill_id TEXT 1 NULL 2",
            "is_enabled INTEGER 1 NULL 0",
        ])
        XCTAssertEqual(CharDB.columns("mcp_session_overrides", at: dbURL), [
            "session_id TEXT 1 NULL 1",
            "server_id TEXT 1 NULL 2",
            "is_enabled INTEGER 1 NULL 0",
        ])
    }

    func testImportWritesRowAndFile() throws {
        let text = "---\nname: Char Import Probe\ndescription: Probe skill\nversion: 3.1.4\n---\n\n# Probe\nBody line\n"
        let skill = try SkillStore.shared.importSkill(content: text, source: .url("https://github.com/u/r/blob/main/x/SKILL.md"))
        created.append(skill.id)
        XCTAssertEqual(skill.id, "char-import-probe")
        let row = CharDB.rows("""
            SELECT name, description, version, import_source, is_enabled, use_count,
                   typeof(installed_at), typeof(updated_at), installed_at = updated_at
            FROM skills WHERE id = 'char-import-probe'
            """, at: dbURL).first
        XCTAssertEqual(row, ["Char Import Probe", "Probe skill", "3.1.4",
                             "url:https://github.com/u/r/blob/main/x/SKILL.md", "1", "0.0", "real", "real", "1"])
        let updatedAt = Double(CharDB.rows("SELECT updated_at FROM skills WHERE id='char-import-probe'",
                                           at: dbURL).first?.first! ?? "0") ?? 0
        XCTAssertEqual(updatedAt, Date().timeIntervalSince1970, accuracy: 60, "unix seconds")
        let file = SkillStore.shared.skillDirectoryURL(for: skill.id).appendingPathComponent("SKILL.md")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), text, "SKILL.md is written verbatim")
        XCTAssertEqual(file.path, SenkoPaths.skills.appendingPathComponent("char-import-probe/SKILL.md").path)

        // Re-import keeps installed_at and use_count, keeps a disabled state.
        SkillStore.shared.setEnabled(skill.id, enabled: false)
        let installed = CharDB.rows("SELECT installed_at FROM skills WHERE id='char-import-probe'", at: dbURL).first?.first ?? nil
        _ = try SkillStore.shared.importSkill(content: text.replacingOccurrences(of: "Probe skill", with: "Changed"))
        let again = CharDB.rows("SELECT installed_at, is_enabled, description, import_source FROM skills WHERE id='char-import-probe'",
                                at: dbURL).first
        XCTAssertEqual(again, [installed, "0", "Changed", "file"])
    }

    func testImportSourceStoredValues() {
        XCTAssertEqual(SkillImportSource.url("https://x/y").dbValue, "url:https://x/y")
        XCTAssertEqual(SkillImportSource.file.dbValue, "file")
        XCTAssertEqual(SkillImportSource.bundled.dbValue, "bundled")
        XCTAssertEqual(SkillImportSource.session.dbValue, "session")
        XCTAssertEqual(SkillImportSource.fromDB("url:https://a/b"), .url("https://a/b"))
        XCTAssertEqual(SkillImportSource.fromDB("bundled"), .bundled)
        XCTAssertEqual(SkillImportSource.fromDB("session"), .session)
        XCTAssertEqual(SkillImportSource.fromDB("something-else"), .file)
    }

    func testSessionOverrideRows() throws {
        let skill = try SkillStore.shared.importSkill(content: "---\nname: Char Override Probe\n---\nx")
        created.append(skill.id)
        SkillStore.shared.setSessionOverride(skillId: skill.id, sessionId: "char-sess", enabled: false)
        XCTAssertEqual(CharDB.rows("SELECT session_id, skill_id, is_enabled FROM session_skill_overrides WHERE skill_id='\(skill.id)'",
                                   at: dbURL), [["char-sess", skill.id, "0"]])
        XCTAssertFalse(SkillStore.shared.isEnabledForSession(skill.id, sessionId: "char-sess"))
        XCTAssertTrue(SkillStore.shared.isEnabledForSession(skill.id, sessionId: "other-sess"))
        SkillStore.shared.deleteSkill(skill.id)
        XCTAssertEqual(CharDB.rows("SELECT COUNT(*) FROM session_skill_overrides WHERE skill_id='\(skill.id)'", at: dbURL),
                       [["0"]], "deleting a skill drops its overrides")
        XCTAssertEqual(CharDB.rows("SELECT COUNT(*) FROM skills WHERE id='\(skill.id)'", at: dbURL), [["0"]])
    }

    // MARK: - SKILL.md parsing

    private func parsed(_ text: String) -> [String] {
        let p = SkillStore.parse(skillMD: text)
        return [p.name, p.description, p.version, p.body]
    }

    func testParseFencedFrontmatter() {
        XCTAssertEqual(parsed("---\nname: My Skill\ndescription: Does things\nversion: 2.0\n---\n\n# Body\ntext\n"),
                       ["My Skill", "Does things", "2.0", "# Body\ntext"])
    }

    func testParseDefaults() {
        XCTAssertEqual(parsed(""), ["Untitled Skill", "", "1.0.0", ""])
        XCTAssertEqual(SkillStore.defaultSkillName, "Untitled Skill")
    }

    func testParseKeepsQuotesAndLowercasesKeys() {
        XCTAssertEqual(parsed("---\nName: \"Quoted Name\"\nDESCRIPTION: 'single'\n---\nb"),
                       ["\"Quoted Name\"", "'single'", "1.0.0", "b"])
    }

    func testParseLastRepeatedKeyWinsAndOtherKeysIgnored() {
        XCTAssertEqual(parsed("---\nname: first\nname: second\nlicense: MIT\nauthor: x\n---\nb"),
                       ["second", "", "1.0.0", "b"])
    }

    func testParseValueKeepsTextAfterFirstColon() {
        XCTAssertEqual(parsed("---\nname: a: b: c\ndescription: see https://x.y/z\n---\n"),
                       ["a: b: c", "see https://x.y/z", "1.0.0", ""])
    }

    func testParseFoldedAndLiteralBlockScalars() {
        XCTAssertEqual(parsed("---\nname: Blocky\ndescription: >\n  line one\n  line two\nversion: 1.2\n---\nb"),
                       ["Blocky", "line one line two", "1.2", "b"])
        XCTAssertEqual(parsed("---\nname: Blocky\ndescription: |\n  line one\n  line two\n---\nb"),
                       ["Blocky", "line one\nline two", "1.0.0", "b"])
        XCTAssertEqual(parsed("---\nname: Blocky\ndescription: >-\n  folded\n\n  more\n---\nb"),
                       ["Blocky", "folded  more", "1.0.0", "b"])
    }

    func testParseHeadlessFrontmatter() {
        XCTAssertEqual(parsed("name: Headless\ndescription: no opening fence\n---\nBody here"),
                       ["Headless", "no opening fence", "1.0.0", "Body here"])
        // Not headless: a prose line before the fence.
        XCTAssertEqual(parsed("Intro prose line\nname: X\n---\nBody"),
                       ["Untitled Skill", "", "1.0.0", "Intro prose line\nname: X\n---\nBody"])
        // Not headless: no name/description/version key.
        XCTAssertEqual(parsed("license: MIT\n---\nBody"),
                       ["Untitled Skill", "", "1.0.0", "license: MIT\n---\nBody"])
    }

    func testParseMissingClosingFenceMeansWholeTextIsBody() {
        XCTAssertEqual(parsed("---\nname: Never Closed\nbody text"),
                       ["Untitled Skill", "", "1.0.0", "---\nname: Never Closed\nbody text"])
    }

    func testParseBodyTrimsSurroundingNewlinesOnly() {
        XCTAssertEqual(parsed("---\nname: N\n---\n\n\n  indented body\n\n"),
                       ["N", "", "1.0.0", "  indented body"])
    }

    // MARK: - Ids and URL-derived names

    func testSlugExamples() {
        XCTAssertEqual(SkillStore.slugify("My Skill!"), "my-skill")
        XCTAssertEqual(SkillStore.slugify("PDF/Tools v2"), "pdf-tools-v2")
        XCTAssertEqual(SkillStore.slugify("already-a-slug"), "already-a-slug")
        XCTAssertEqual(SkillStore.slugify("  Spaces   Everywhere  "), "spaces-everywhere")
        XCTAssertEqual(SkillStore.slugify("snake_case_name"), "snake-case-name")
        XCTAssertEqual(SkillStore.slugify("Café Ünïcode"), "café-ünïcode")
        XCTAssertEqual(SkillStore.slugify("技能 助手"), "技能-助手")
        XCTAssertEqual(SkillStore.slugify("a--b"), "a--b")
        XCTAssertEqual(SkillStore.slugify("!!!"), "")
    }

    func testNameFromURL() {
        XCTAssertEqual(SkillStore.nameFromURL("https://github.com/user/repo/blob/main/skills/pdf/SKILL.md"),
                       "user/repo/skills/pdf")
        XCTAssertEqual(SkillStore.nameFromURL("https://github.com/user/repo/tree/dev/skills/pdf"),
                       "user/repo/skills/pdf")
        XCTAssertEqual(SkillStore.nameFromURL("https://raw.githubusercontent.com/user/repo/main/a/skill.md"),
                       "user/repo/main/a")
    }

    func testUntitledURLImportTakesIdFromURL() throws {
        let skill = try SkillStore.shared.importSkill(
            content: "No frontmatter at all",
            source: .url("https://github.com/charuser/charrepo/blob/main/tools/char-probe/SKILL.md"))
        created.append(skill.id)
        XCTAssertEqual(skill.name, "charuser/charrepo/tools/char-probe")
        XCTAssertEqual(skill.id, "charuser-charrepo-tools-char-probe")
    }

    // MARK: - Stale-metadata repair at load (replaces the GH#215 standalone check)

    /// Imports a skill, then rewrites its DB description/name and its file,
    /// reloads, and reports what the store and the DB hold afterwards.
    private func reloadAfter(dbName: String? = nil, dbDescription: String,
                             file: String, id: String) throws -> (store: [String], db: [String?]) {
        let skill = try SkillStore.shared.importSkill(content: "---\nname: \(id)\ndescription: seed\n---\nseed")
        created.append(skill.id)
        XCTAssertEqual(skill.id, id)
        let name = (dbName ?? id).replacingOccurrences(of: "'", with: "''")
        let desc = dbDescription.replacingOccurrences(of: "'", with: "''")
        XCTAssertTrue(CharDB.exec("UPDATE skills SET name='\(name)', description='\(desc)' WHERE id='\(id)'", at: dbURL))
        try file.write(to: SkillStore.shared.skillDirectoryURL(for: id).appendingPathComponent("SKILL.md"),
                       atomically: true, encoding: .utf8)
        SkillStore.shared.reload()
        let s = SkillStore.shared.skills.first { $0.id == id }
        let row = CharDB.rows("SELECT name, description FROM skills WHERE id='\(id)'", at: dbURL).first ?? []
        return ([s?.name ?? "<missing>", s?.description ?? "<missing>"], row)
    }

    func testEmptyDBDescriptionIsRepairedFromFile() throws {
        let r = try reloadAfter(dbDescription: "", file: "---\nname: char-stale-a\ndescription: Fetch a web page\n---\nb",
                                id: "char-stale-a")
        XCTAssertEqual(r.store, ["char-stale-a", "Fetch a web page"])
        XCTAssertEqual(r.db, ["char-stale-a", "Fetch a web page"])
    }

    func testBlockIndicatorDBDescriptionsAreRepaired() throws {
        for (i, indicator) in ["|", ">"].enumerated() {
            let id = "char-stale-ind\(i)"
            let r = try reloadAfter(dbDescription: indicator, file: "---\nname: \(id)\ndescription: Real\n---\nb", id: id)
            XCTAssertEqual(r.store[1], "Real", indicator)
            XCTAssertEqual(r.db[1] ?? nil, "Real", indicator)
        }
    }

    func testFailedParseNeverOverwritesGoodMetadata() throws {
        let r = try reloadAfter(dbDescription: "Fetch a web page", file: "---\nmid-edit with no closing fence",
                                id: "char-stale-b")
        XCTAssertEqual(r.store, ["char-stale-b", "Fetch a web page"])
        XCTAssertEqual(r.db, ["char-stale-b", "Fetch a web page"])
    }

    func testUserDescriptionIsNeverReplaced() throws {
        let r = try reloadAfter(dbDescription: "My own wording",
                                file: "---\nname: char-stale-c\ndescription: Upstream wording\n---\nb", id: "char-stale-c")
        XCTAssertEqual(r.store[1], "My own wording")
        XCTAssertEqual(r.db[1] ?? nil, "My own wording")
    }

    func testWhitespaceOnlyDescriptionIsNotTreatedAsEmpty() throws {
        let r = try reloadAfter(dbDescription: " ", file: "---\nname: char-stale-d\ndescription: Real\n---\nb",
                                id: "char-stale-d")
        XCTAssertEqual(r.store[1], " ")
        XCTAssertEqual(r.db[1] ?? nil, " ")
    }

    func testEmptyFileDescriptionLeavesEmptyDBDescription() throws {
        let r = try reloadAfter(dbDescription: "", file: "---\nname: char-stale-e\n---\nb", id: "char-stale-e")
        XCTAssertEqual(r.store[1], "")
        XCTAssertEqual(r.db[1] ?? nil, "")
    }

    func testUntitledDBNameIsRepairedFromFile() throws {
        let r = try reloadAfter(dbName: "Untitled Skill", dbDescription: "d",
                                file: "---\nname: Real Name\ndescription: d\n---\nb", id: "char-stale-f")
        XCTAssertEqual(r.store, ["Real Name", "d"])
        XCTAssertEqual(r.db, ["Real Name", "d"])
    }

    func testRowWithoutFileIsHiddenButKept() throws {
        let skill = try SkillStore.shared.importSkill(content: "---\nname: char-no-file\n---\nb")
        created.append(skill.id)
        try FileManager.default.removeItem(at: SkillStore.shared.skillDirectoryURL(for: skill.id))
        SkillStore.shared.reload()
        XCTAssertNil(SkillStore.shared.skills.first { $0.id == skill.id })
        XCTAssertEqual(CharDB.rows("SELECT COUNT(*) FROM skills WHERE id='char-no-file'", at: dbURL), [["1"]])
    }

    func testOrphanDirectoryIsRegisteredAsSession() throws {
        let dir = SkillStore.shared.skillDirectoryURL(for: "char-orphan-dir")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try "---\nname: Shell Made\ndescription: from shell\n---\nb".write(
            to: dir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        created.append("char-orphan-dir")
        SkillStore.shared.reload()
        let row = CharDB.rows("SELECT name, description, import_source, is_enabled FROM skills WHERE id='char-orphan-dir'",
                              at: dbURL).first
        XCTAssertEqual(row, ["Shell Made", "from shell", "session", "1"], "the id is the directory name, unchanged")
    }

    func testRenameRewritesNameLineButKeepsId() throws {
        let skill = try SkillStore.shared.importSkill(content: "---\nname: char-rename\ndescription: d\n---\nbody")
        created.append(skill.id)
        SkillStore.shared.renameSkill(skill.id, newName: "Renamed Thing")
        let text = try String(contentsOf: SkillStore.shared.skillDirectoryURL(for: skill.id)
            .appendingPathComponent("SKILL.md"), encoding: .utf8)
        XCTAssertEqual(text, "---\nname: Renamed Thing\ndescription: d\n---\nbody")
        XCTAssertEqual(CharDB.rows("SELECT name FROM skills WHERE id='char-rename'", at: dbURL), [["Renamed Thing"]])
    }

    func testListFilesPutsSkillMDFirst() throws {
        let skill = try SkillStore.shared.importSkill(content: "---\nname: char-files\n---\nb")
        created.append(skill.id)
        try SkillStore.shared.writeSkillFile(skill.id, relativePath: "scripts/run.sh", content: "echo")
        try SkillStore.shared.writeSkillFile(skill.id, relativePath: "a.md", content: "a")
        try SkillStore.shared.writeSkillFile(skill.id, relativePath: ".hidden", content: "h")
        XCTAssertEqual(SkillStore.shared.listSkillFiles(skill.id), ["SKILL.md", "a.md", "scripts/run.sh"])
    }
}
