import XCTest
@testable import Senko

final class SessionMenuEffectTests: XCTestCase {
    private let filed = ChatSession(id: "a", title: "A", modelId: "m", createdAt: .distantPast, updatedAt: .distantPast, folderId: "f")
    private let loose = ChatSession(id: "b", title: "B", modelId: "m", createdAt: .distantPast, updatedAt: .distantPast)

    func testEachActionsEffect() {
        let sessions = [filed, loose]
        let table: [(SessionMenuAction, SessionMenuEffect?)] = [
            (.togglePin("a"), .togglePin("a")),
            (.exportJSON("a"), .export(["a"], .json)),
            (.exportText("b"), .export(["b"], .plainText)),
            (.editTitle("a"), .edit(filed)),
            (.editTitle("gone"), nil),
            (.regenerateTitle("a"), .regenerateTitle("a")),
            (.lockSession("a"), .lock("a")),
            (.unlockSession("a"), .unlock("a")),
            (.duplicate("b"), .duplicate("b")),
            (.forceSync("a"), .forceSync(single: "a")),
            (.forcePull("a"), .forcePull("a")),
            (.select("b"), .select("b")),
            (.moveToFolder("a"), .pickFolder(["a"], anyFiled: true, fromMultiSelect: false)),
            (.moveToFolder("b"), .pickFolder(["b"], anyFiled: false, fromMultiSelect: false)),
            (.moveToFolder("gone"), .pickFolder(["gone"], anyFiled: false, fromMultiSelect: false)),
            (.delete("b"), .confirmDelete(loose)),
            (.delete("gone"), nil),
        ]
        for (action, effect) in table {
            XCTAssertEqual(SessionMenuEffect.of(action, in: sessions), effect, "\(action)")
        }
        XCTAssertEqual(SessionMenuEffect.pickFolder(for: ["a", "b"], in: sessions), .pickFolder(["a", "b"], anyFiled: true, fromMultiSelect: true))
        XCTAssertEqual(SessionMenuEffect.pickFolder(for: ["b"], in: sessions), .pickFolder(["b"], anyFiled: false, fromMultiSelect: true))
    }
}
