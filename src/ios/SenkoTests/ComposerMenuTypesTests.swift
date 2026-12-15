import XCTest
@testable import Senko

/// The composer menus' pure types (view-model PR 1), compared with the old
/// logic kept in `LegacyComposerMenus` where one existed.
final class ComposerMenuTypesTests: XCTestCase {
    private typealias Skill = LegacyComposerMenus.Skill
    private typealias Server = LegacyComposerMenus.Server

    private let skills = [
        Skill(id: "1", name: "feedback", description: "Collect feedback", version: "1.0"),
        Skill(id: "2", name: "Zeta", description: ">-", version: "2"),
        Skill(id: "3", name: "alpha", description: "  |  ", version: "0.3"),
        Skill(id: "4", name: "beta", description: "|2", version: "1"),
        Skill(id: "5", name: "Clearance", description: "> folded but real", version: "1"),
        Skill(id: "6", name: "gamma", description: "", version: "9"),
        Skill(id: "7", name: "Delta", description: "\n  Multi\nline  ", version: "1"),
    ]
    private let servers = [
        Server(id: "github", note: nil, isSTDIO: false),
        Server(id: "Files", note: "  local files ", isSTDIO: true),
        Server(id: "comp", note: "", isSTDIO: true),
    ]

    private func flatten(_ rows: [SlashCommand]) -> [String] {
        rows.map { "\($0.id)|\($0.icon)|\($0.title)|\($0.subtitle)|\($0.isSkill)|\($0.isMCP)" }
    }

    private func flatten(_ rows: [LegacyComposerMenus.Row]) -> [String] {
        rows.map { "\($0.id)|\($0.icon)|\($0.title)|\($0.subtitle)|\($0.isSkill)|\($0.isMCP)" }
    }

    func testCatalogMatchesTheOldRowsForEveryFilterAndUsage() {
        let usages: [[String: Double]] = [
            [:],
            ["skill:2": 50, "skill:6": 50, "mcp:comp": 10, "memory": 99],
            ["skill:1": 1, "mcp:github": 3, "mcp:Files": 2],
        ]
        let filters = ["", "c", "C", "mem", "a", "zzz", "file", " ", "é"]
        for memory in [true, false] {
            for usage in usages {
                for filter in filters {
                    let new = SlashCatalog.rows(
                        filter: filter, memoryEnabled: memory,
                        skills: skills.map { SlashCatalog.Skill(id: $0.id, name: $0.name, description: $0.description, version: $0.version) },
                        servers: servers.map { SlashCatalog.Server(id: $0.id, note: $0.note, isSTDIO: $0.isSTDIO) },
                        usage: usage)
                    let old = LegacyComposerMenus.rows(memoryEnabled: memory, skills: skills, servers: servers,
                                                       filter: filter, usage: usage)
                    XCTAssertEqual(flatten(new), flatten(old), "filter=\(filter) memory=\(memory) usage=\(usage)")
                }
            }
        }
    }

    func testUnfilteredMenuIsCappedAtAHundredRows() {
        let many = (0..<150).map { SlashCatalog.Skill(id: "\($0)", name: String(format: "s%03d", $0), description: "", version: "1") }
        let rows = SlashCatalog.rows(filter: "", memoryEnabled: true, skills: many, servers: [], usage: [:])
        XCTAssertEqual(rows.count, 100)
        XCTAssertEqual(rows.prefix(4).map(\.id), ["clear", "compact", "memory", "thinking"])
        XCTAssertEqual(SlashCatalog.rows(filter: "s", memoryEnabled: true, skills: many, servers: [], usage: [:]).count, 150)
    }

    func testTypedBuiltins() {
        let cases: [(String, String?)] = [("/memory", "memory"), ("  /MEMORY \n", "memory"), ("/Clear", "clear"),
                                          ("/compact now", nil), ("memory", nil), ("/feedback", nil), ("/", nil), ("", nil)]
        for (line, id) in cases {
            XCTAssertEqual(SlashCatalog.builtin(typed: line)?.id, id, line)
        }
    }

    func testUsageKeepsTheNewestTwoHundred() {
        var usage: [String: Double] = [:]
        var legacy: [String: Double] = [:]
        for i in 0..<230 {
            let id = "id\(i % 215)"
            usage = SlashUsage.updated(usage, picking: id, at: Double(i))
            legacy = LegacyComposerMenus.recording(id, at: Double(i), in: legacy)
            XCTAssertEqual(usage, legacy)
        }
        XCTAssertEqual(usage.count, 200)
    }

    func testUsageRoundTripsThroughDefaults() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ComposerMenuTypesTests"))
        defaults.removePersistentDomain(forName: "ComposerMenuTypesTests")
        SlashUsage.record("memory", at: 12, in: defaults)
        SlashUsage.record("skill:1", at: 30, in: defaults)
        XCTAssertEqual(SlashUsage.load(from: defaults), ["memory": 12, "skill:1": 30])
        defaults.removePersistentDomain(forName: "ComposerMenuTypesTests")
    }

    func testCursorMatchesTheOldWrapRules() {
        for count in 0...4 {
            for index in -2...5 {
                XCTAssertEqual(MenuCursor.up(from: index, count: count), LegacyComposerMenus.up(index, count: count))
                XCTAssertEqual(MenuCursor.down(from: index, count: count), LegacyComposerMenus.down(index, count: count))
                XCTAssertEqual(MenuCursor.kept(index, count: count), LegacyComposerMenus.refiltered(index, count: count))
                let committed: Int? = count == 0 ? nil : ((index >= 0 && index < count) ? index : 0)
                XCTAssertEqual(MenuCursor.committed(index, count: count), committed)
            }
        }
    }

    func testSlashTrigger() {
        XCTAssertEqual(SlashTrigger.filter(for: "/co"), "co")
        XCTAssertEqual(SlashTrigger.filter(for: "/"), "")
        XCTAssertNil(SlashTrigger.filter(for: "/a\nb"))
        XCTAssertNil(SlashTrigger.filter(for: " /a"))
        XCTAssertNil(SlashTrigger.filter(for: "/" + String(repeating: "x", count: 29)))
        XCTAssertEqual(SlashTrigger.filter(for: "/" + String(repeating: "x", count: 28)), String(repeating: "x", count: 28))
    }

    func testMentionTokenInsertion() {
        let cases: [(String, Int, String, Int)] = [
            ("see @do and more", 4, "see @/a b.txt  and more", 14),
            ("@", 0, "@/a b.txt ", 10),
            ("🙂 @dox", 3, "🙂 @/a b.txt ", 13),
            ("a\n@d\nb", 2, "a\n@/a b.txt \nb", 12),
        ]
        for (text, anchor, expected, caret) in cases {
            let result = MentionToken.inserting(path: "/a b.txt", at: anchor, in: text)
            XCTAssertEqual(result.text, expected, text)
            XCTAssertEqual(result.caret, caret, text)
        }
        XCTAssertEqual(MentionToken.at(caret: 6, in: "hi @do"), MentionToken(anchor: 3, filter: "do"))
        XCTAssertNil(MentionToken.at(caret: 3, in: "a@b"))
        XCTAssertEqual(MentionToken.at(caret: 6, in: "🙂 @ab"), MentionToken(anchor: 3, filter: "ab"))
    }
}
