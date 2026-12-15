import XCTest
@testable import Senko

final class RichBlockCommandPolicyTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Case: Decodable {
            var name: String; var language: String; var command: String
            var args: [String]; var allowed: Bool; var shell: String?
        }
        var allowlist: [String: [String: [String]]]
        var cases: [Case]
    }

    private func fixture() throws -> Fixture {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/blocks/fixtures/command_policy.json")
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    func testSharedFixtureCases() throws {
        let f = try fixture()
        XCTAssertEqual(f.cases.count, 13)
        let allowlist = f.allowlist.mapValues { $0.mapValues(Set.init) }
        for c in f.cases {
            let line = RichBlockCommandPolicy.shellLine(language: c.language, command: c.command, args: c.args, allowlist: allowlist)
            XCTAssertEqual(line != nil, c.allowed, c.name)
            XCTAssertEqual(line, c.shell, c.name)
        }
    }

    func testShippedAllowlist() {
        XCTAssertEqual(RichBlockCommandPolicy.allowlist, [
            "agenda": ["apple-calendar": ["create"]],
            "checklist": ["apple-reminders": ["complete"]],
            "home": ["apple-homekit": ["set", "trigger"]],
        ])
    }

    @MainActor
    func testShippedCommandsAreRegisteredOffloads() {
        for command in RichBlockCommandPolicy.allowlist.values.flatMap(\.keys) {
            XCTAssertEqual(OffloadPermissionManager.extractOffloadCommand(from: command + " x"), command, command)
        }
    }

    func testShippedEntriesBuildShellLines() {
        XCTAssertEqual(RichBlockCommandPolicy.shellLine(language: "agenda", command: "apple-calendar",
                                                        args: ["create", "--title", "Dentist", "--start", "2026-10-01T15:00:00-06:00"]),
                       "apple-calendar create --title Dentist --start 2026-10-01T15:00:00-06:00")
        XCTAssertEqual(RichBlockCommandPolicy.shellLine(language: "checklist", command: "apple-reminders",
                                                        args: ["complete", "--id", "x-apple-reminder://1", "--undo"]),
                       "apple-reminders complete --id x-apple-reminder://1 --undo")
        XCTAssertEqual(RichBlockCommandPolicy.shellLine(language: "home", command: "apple-homekit",
                                                        args: ["set", "--name", "Floor Lamp", "--characteristic", "power", "--value", "true"]),
                       "apple-homekit set --name 'Floor Lamp' --characteristic power --value true")
        XCTAssertEqual(RichBlockCommandPolicy.shellLine(language: "home", command: "apple-homekit",
                                                        args: ["trigger", "--name", "Good Night"]),
                       "apple-homekit trigger --name 'Good Night'")
        // Other subcommands and cross-block use stay refused.
        XCTAssertNil(RichBlockCommandPolicy.shellLine(language: "agenda", command: "apple-calendar", args: ["delete", "--id", "1"]))
        XCTAssertNil(RichBlockCommandPolicy.shellLine(language: "checklist", command: "apple-calendar", args: ["create"]))
        XCTAssertNil(RichBlockCommandPolicy.shellLine(language: "home", command: "apple-homekit", args: ["list"]))
    }

    func testNotesArePrefixedOnTheirOwnLines() {
        XCTAssertEqual(RichBlockNotes.prefixed("hi", notes: ["[Card action] a", "[Card action] b"]),
                       "[Card action] a\n[Card action] b\n\nhi")
        XCTAssertEqual(RichBlockNotes.prefixed("hi", notes: []), "hi")
    }
}
