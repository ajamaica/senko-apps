import XCTest
@testable import Senko

/// The Slides shortcut table (spec §5.3), its matching, what each command does (busy included) and which deliveries
/// run, pinned by src/shared/decks/ui/shortcuts.json. Android twin: SlideShortcutsTest.kt.
final class SlideShortcutsTests: XCTestCase {
    private func cases() throws -> DeckValue { try SlidesSharedCases.json("shared/decks/ui/shortcuts.json") }
    /// Every selection kind (`SlideSelectionFormat.Kind` isn't CaseIterable).
    private let kinds: [SlideSelectionFormat.Kind] = [.none, .text, .shape, .line, .picture, .media, .table, .chart, .mixed, .other]
    private func modifiers(_ value: DeckValue) -> Set<OfficeShortcuts.Modifier> {
        Set(value.array.map { OfficeShortcuts.Modifier(rawValue: $0.text)! })
    }

    func testTheSlidesTableMatchesTheSharedFile() throws {
        let expected = try cases()["shortcuts"].array.map { s in
            OfficeShortcuts.SlideShortcut(
                command: OfficeShortcuts.SlideCommand(rawValue: s["command"].text)!,
                title: s["title"].text,
                group: OfficeShortcuts.SlideGroup(rawValue: s["group"].text)!,
                keys: s["keys"].array.map { k in
                    OfficeShortcuts.Key(key: k["key"].text, modifiers: modifiers(k["modifiers"]), hidden: k["hidden"].flag,
                                        platforms: k["platforms"] == .null ? ["ios", "android"] : Set(k["platforms"].array.map(\.text)))
                })
        }
        XCTAssertEqual(OfficeShortcuts.slides.count, expected.count)
        for (actual, wanted) in zip(OfficeShortcuts.slides, expected) { XCTAssertEqual(actual, wanted, wanted.command.rawValue) }
        XCTAssertEqual(OfficeShortcuts.slides.map(\.command), OfficeShortcuts.SlideCommand.allCases, "every command once, in order")
        for platform in ["ios", "android"] {
            var seen: [String: OfficeShortcuts.SlideCommand] = [:]
            for shortcut in OfficeShortcuts.slides {
                for key in shortcut.keys where key.platforms.contains(platform) {
                    let id = key.key + "+" + key.modifiers.map(\.rawValue).sorted().joined(separator: "+")
                    XCTAssertNil(seen[id], "\(platform) \(id)")
                    seen[id] = shortcut.command
                }
            }
        }
        XCTAssertFalse(OfficeShortcuts.slides.flatMap(\.keys).contains { $0.platforms.contains("android") && $0.modifiers.contains(.alt) },
                       "Android never uses Alt: Ctrl+Alt is AltGr (ruling 1)")
    }

    func testTheSharedMatchCases() throws {
        let cases = try cases()["match"].array
        XCTAssertEqual(cases.count, 24)
        for c in cases {
            let platforms = c["platform"] == .null ? ["ios", "android"] : [c["platform"].text]
            let expected = c["expected"] == .null ? nil : OfficeShortcuts.SlideCommand(rawValue: c["expected"].text)!
            for platform in platforms {
                XCTAssertEqual(OfficeShortcuts.matchSlide(key: c["key"].text, modifiers: modifiers(c["modifiers"]), platform: platform),
                               expected, "\(c["name"].text) on \(platform)")
            }
        }
    }

    /// What a key does for a selection, the engine's enabled set and a running task: run, swallow or pass (rulings 3–7, 22).
    func testWhatEachCommandDoes() throws {
        let cases = try cases()["perform"].array
        XCTAssertEqual(cases.count, 34)
        for c in cases {
            var format = SlideSelectionFormat()
            format.kind = try XCTUnwrap(SlideSelectionFormat.Kind(rawValue: c["kind"].text), c["name"].text)
            format.bold = c["bold"].flag
            format.italic = c["italic"].flag
            format.underline = c["underline"].flag
            let command = try XCTUnwrap(OfficeShortcuts.SlideCommand(rawValue: c["command"].text))
            let outcome = SlideKeys.outcome(command, format: format, slide: Int(c["slide"].number),
                                            enabled: Set(c["enabled"].array.map(\.text)), busy: c["busy"].flag)
            let expect = c["expect"]
            if expect == .null {
                XCTAssertEqual(outcome, .pass, c["name"].text)
            } else if expect["swallow"].flag {
                XCTAssertEqual(outcome, .swallow, c["name"].text)
            } else if expect["ui"].text == "play" {
                XCTAssertEqual(outcome, .run(.play), c["name"].text)
            } else {
                guard case .object(let params) = expect["params"] else { return XCTFail("\(c["name"].text): params") }
                XCTAssertEqual(outcome, .run(.run(expect["run"].text, params)), c["name"].text)
            }
        }
    }

    /// Held keys repeat only the nudges, Undo and Redo; a repeat is never dropped; a second delivery of one press within
    /// 50 ms is (ruling 21).
    func testHeldKeysAndDoubleDeliveries() throws {
        let nudges: [OfficeShortcuts.SlideCommand] = [.nudgeLeft, .nudgeRight, .nudgeUp, .nudgeDown, .nudgeLeftFar, .nudgeRightFar, .nudgeUpFar, .nudgeDownFar]
        for command in OfficeShortcuts.SlideCommand.allCases {
            XCTAssertEqual(SlideKeys.repeats(command), nudges.contains(command) || [.undo, .redo].contains(command), command.rawValue)
            XCTAssertEqual(SlideKeys.offset(command) != nil, nudges.contains(command), command.rawValue)
        }
        XCTAssertEqual(SlideKeys.offset(.nudgeUpFar)?.dy, -10)
        let deliveries = try cases()["deliveries"].array
        XCTAssertEqual(deliveries.count, 12)
        for c in deliveries {
            let command = try XCTUnwrap(OfficeShortcuts.SlideCommand(rawValue: c["command"].text), c["name"].text)
            let sinceLast: TimeInterval? = c["sinceLast"] == .null ? nil : c["sinceLast"].number
            XCTAssertEqual(SlideKeys.runs(command, repeat: c["repeat"].flag, sinceLast: sinceLast), c["runs"].flag, c["name"].text)
        }
    }

    /// Every id a key can run is a catalog command (controls.json) or one the app already sends outside it (Global
    /// Constraints: edit.select, edit.undo, edit.redo). Both sets are read from the files, and `intent` ignores the
    /// enabled set, so a misspelt id fails here (pre-flight D1).
    /// The ⌘-hold overlay's Group and the Arrange menu's Group are the arrange verb, the "Group (arrange)" context key
    /// (S4 Task 3), not the shared "Group" key's noun; Android's deck_arrange_group shows the same words.
    @MainActor func testTheArrangeGroupTitleUsesTheSlidesContextKey() {
        defer { Bundle.setLanguage(nil) }
        for (code, verb, noun) in [("de", "Gruppieren", "Gruppe"), ("ja", "グループ化", "グループ")] {
            Bundle.setLanguage(code)
            XCTAssertEqual(SlideKeys.title(.group), verb, code)
            XCTAssertEqual(SlidesWords.arrange("group"), verb, code)
            XCTAssertEqual(AppLocalized("Group"), noun, "\(code): the shared key keeps its word")
        }
        Bundle.setLanguage("en")
        XCTAssertEqual(SlideKeys.title(.group), "Group")
    }

    func testEveryCommandIsInTheCatalog() throws {
        let catalog = Set(try SlidesSharedCases.json("shared/core/decks/engine/controls.json")["controls"].array.map { $0["id"].text })
            .union(["edit.select", "edit.undo", "edit.redo"])
        var ran = Set<String>()
        for command in OfficeShortcuts.SlideCommand.allCases {
            for kind in kinds {
                var format = SlideSelectionFormat()
                format.kind = kind
                if case .run(let id, _) = SlideKeys.intent(command, format: format, slide: 0) { ran.insert(id) }
            }
        }
        XCTAssertEqual(ran.count, 16, "every id a key runs: \(ran.sorted())")
        XCTAssertTrue(ran.isSubset(of: catalog), "not in the catalog: \(ran.subtracting(catalog).sorted())")
        let named = Set(try cases()["perform"].array.map { $0["expect"]["run"].text }.filter { !$0.isEmpty })
        XCTAssertTrue(named.isSubset(of: catalog), "perform cases outside the catalog: \(named.subtracting(catalog).sorted())")
    }
}
