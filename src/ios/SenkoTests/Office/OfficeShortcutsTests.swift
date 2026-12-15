import XCTest
@testable import Senko

/// The shortcut table and its matching (SPEC "Wide layout, ribbon, shortcuts and pointer" 7),
/// pinned by shortcuts/cases.json. Android mirror: OfficeShortcutsTest.kt.
final class OfficeShortcutsTests: XCTestCase {
    private func root() throws -> [String: Any] {
        try XCTUnwrap(OfficeFixtures.json("shortcuts/cases.json") as? [String: Any])
    }

    private func modifiers(_ value: Any?) -> Set<OfficeShortcuts.Modifier> {
        Set((value as! [String]).map { OfficeShortcuts.Modifier(rawValue: $0)! })
    }

    func testTheTableMatchesTheCaseFile() throws {
        let expected = try XCTUnwrap(try root()["shortcuts"] as? [[String: Any]]).map { s in
            OfficeShortcuts.Shortcut(
                command: OfficeCommand(rawValue: s["command"] as! String)!,
                title: s["title"] as! String,
                group: OfficeShortcuts.Group(rawValue: s["group"] as! String)!,
                keys: (s["keys"] as! [[String: Any]]).map { k in
                    OfficeShortcuts.Key(
                        key: k["key"] as! String, modifiers: modifiers(k["modifiers"]),
                        hidden: k["hidden"] as? Bool ?? false,
                        platforms: Set(k["platforms"] as? [String] ?? ["ios", "android"]))
                },
                scope: (s["scope"] as? String).map { OfficeShortcuts.Scope(rawValue: $0)! } ?? .anywhere,
                native: s["native"] as? Bool ?? false)
        }
        XCTAssertEqual(OfficeShortcuts.all.count, expected.count)
        for (actual, wanted) in zip(OfficeShortcuts.all, expected) {
            XCTAssertEqual(actual, wanted, wanted.command.rawValue)
        }
        // Every command appears exactly once.
        XCTAssertEqual(OfficeShortcuts.all.map(\.command).sorted { $0.rawValue < $1.rawValue },
                       OfficeCommand.allCases.sorted { $0.rawValue < $1.rawValue })
        // No two listed keys on one platform share a key and modifier set.
        for platform in ["ios", "android"] {
            var seen: [String: OfficeCommand] = [:]
            for shortcut in OfficeShortcuts.all {
                for key in shortcut.keys where !key.hidden && key.platforms.contains(platform) {
                    let id = key.key + "+" + key.modifiers.map(\.rawValue).sorted().joined(separator: "+")
                    XCTAssertNil(seen[id], "\(platform) \(id): \(seen[id]?.rawValue ?? "") and \(shortcut.command.rawValue)")
                    seen[id] = shortcut.command
                }
            }
        }
        // Hidden alternates included: no key can be shadowed by another where both are active
        // (the body: anywhere-scope keys; a cell: those and the cell-scope keys), per platform.
        for platform in ["ios", "android"] {
            for inCell in [false, true] {
                var seen: [String: OfficeCommand] = [:]
                for shortcut in OfficeShortcuts.all where shortcut.scope == .anywhere || inCell {
                    for key in shortcut.keys where key.platforms.contains(platform) {
                        let id = key.key + "+" + key.modifiers.map(\.rawValue).sorted().joined(separator: "+")
                        XCTAssertNil(seen[id], "\(platform) inCell \(inCell) \(id): \(seen[id]?.rawValue ?? "") and \(shortcut.command.rawValue)")
                        seen[id] = shortcut.command
                    }
                }
            }
        }
    }

    func testMatchCases() throws {
        let cases = try XCTUnwrap(try root()["match"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 20)
        for c in cases {
            let name = c["name"] as! String
            let platforms = (c["platform"] as? String).map { [$0] } ?? ["ios", "android"]
            let expected = (c["expected"] as? String).map { OfficeCommand(rawValue: $0)! }
            for platform in platforms {
                let command = OfficeShortcuts.match(key: c["key"] as! String, modifiers: modifiers(c["modifiers"]),
                                                    platform: platform, inCell: c["inCell"] as? Bool ?? false)
                XCTAssertEqual(command, expected, "\(name) on \(platform)")
            }
        }
    }
}
