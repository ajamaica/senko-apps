import XCTest
@testable import Senko

final class PublishedAppLinksTests: XCTestCase {
    private func file() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("publish-links-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("links.json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        return url
    }

    func testRecordSurvivesAReload() {
        let url = file()
        PublishedAppLinks(file: url).set("app-1", chat: "chat-1", folder: "/var/senko/workspace/trip")
        let reloaded = PublishedAppLinks(file: url)
        XCTAssertEqual(reloaded.appID(chat: "chat-1", folder: "/var/senko/workspace/trip"), "app-1")
        XCTAssertEqual(reloaded.folder(for: "app-1", chat: "chat-1"), "/var/senko/workspace/trip")
    }

    func testTwoFoldersAndTwoChatsAreSeparate() {
        let links = PublishedAppLinks(file: nil)
        links.set("app-1", chat: "chat-1", folder: "/var/senko/workspace/trip")
        links.set("app-2", chat: "chat-1", folder: "/var/senko/workspace/game")
        links.set("app-3", chat: "chat-2", folder: "/var/senko/workspace/trip")
        XCTAssertEqual(links.appID(chat: "chat-1", folder: "/var/senko/workspace/trip"), "app-1")
        XCTAssertEqual(links.appID(chat: "chat-1", folder: "/var/senko/workspace/game"), "app-2")
        XCTAssertEqual(links.appID(chat: "chat-2", folder: "/var/senko/workspace/trip"), "app-3")
        XCTAssertNil(links.appID(chat: "chat-2", folder: "/var/senko/workspace/game"))
        XCTAssertNil(links.folder(for: "app-3", chat: "chat-1"))
        XCTAssertEqual(links.all(chat: "chat-1"), ["/var/senko/workspace/trip": "app-1", "/var/senko/workspace/game": "app-2"])
    }

    func testSettingAFolderAgainReplacesItsApp() {
        let links = PublishedAppLinks(file: nil)
        links.set("app-1", chat: "chat-1", folder: "/var/senko/workspace/trip")
        links.set("app-2", chat: "chat-1", folder: "/var/senko/workspace/trip")
        XCTAssertEqual(links.all(chat: "chat-1"), ["/var/senko/workspace/trip": "app-2"])
    }

    func testFolderPathIsNormalised() {
        let links = PublishedAppLinks(file: nil)
        links.set("app-1", chat: "chat-1", folder: "/var/senko/workspace/./x/../trip/")
        XCTAssertEqual(links.appID(chat: "chat-1", folder: "/var/senko/workspace/trip"), "app-1")
        XCTAssertEqual(links.folder(for: "app-1", chat: "chat-1"), "/var/senko/workspace/trip")
    }

    func testForgettingAnAppRemovesEveryRecordForIt() {
        let url = file()
        let links = PublishedAppLinks(file: url)
        links.set("app-1", chat: "chat-1", folder: "/var/senko/workspace/trip")
        links.set("app-1", chat: "chat-2", folder: "/var/senko/workspace/copy")
        links.set("app-2", chat: "chat-1", folder: "/var/senko/workspace/game")
        links.forget(appID: "app-1")
        let reloaded = PublishedAppLinks(file: url)
        XCTAssertNil(reloaded.appID(chat: "chat-1", folder: "/var/senko/workspace/trip"))
        XCTAssertNil(reloaded.appID(chat: "chat-2", folder: "/var/senko/workspace/copy"))
        XCTAssertEqual(reloaded.appID(chat: "chat-1", folder: "/var/senko/workspace/game"), "app-2")
    }

    func testForgettingOneFolderKeepsTheOthers() {
        let links = PublishedAppLinks(file: nil)
        links.set("app-1", chat: "chat-1", folder: "/var/senko/workspace/trip")
        links.set("app-1", chat: "chat-1", folder: "/var/senko/workspace/copy")
        links.forget(chat: "chat-1", folder: "/var/senko/workspace/trip")
        XCTAssertEqual(links.all(chat: "chat-1"), ["/var/senko/workspace/copy": "app-1"])
    }

    func testUnreadableFileStartsEmpty() throws {
        let url = file()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: url)
        let links = PublishedAppLinks(file: url)
        XCTAssertNil(links.appID(chat: "chat-1", folder: "/var/senko/workspace/trip"))
        links.set("app-1", chat: "chat-1", folder: "/var/senko/workspace/trip")
        XCTAssertEqual(PublishedAppLinks(file: url).appID(chat: "chat-1", folder: "/var/senko/workspace/trip"), "app-1")
    }

    func testPendingNameSurvivesAReloadAndClears() {
        let url = file()
        let links = PublishedAppLinks(file: url)
        links.setPending("Trip planner", known: ["app-0"], chat: "chat-1", folder: "/var/senko/workspace/trip/")
        links.set("app-2", chat: "chat-1", folder: "/var/senko/workspace/game")
        let reloaded = PublishedAppLinks(file: url)
        XCTAssertEqual(reloaded.pendingName(chat: "chat-1", folder: "/var/senko/workspace/trip"), "Trip planner")
        XCTAssertEqual(reloaded.pendingKnown(chat: "chat-1", folder: "/var/senko/workspace/trip"), ["app-0"])
        XCTAssertEqual(reloaded.pendingKnown(chat: "chat-1", folder: "/var/senko/workspace/other"), [])
        XCTAssertNil(reloaded.pendingName(chat: "chat-2", folder: "/var/senko/workspace/trip"))
        XCTAssertEqual(reloaded.allPending(chat: "chat-1"), ["/var/senko/workspace/trip": "Trip planner"])
        XCTAssertEqual(reloaded.appID(chat: "chat-1", folder: "/var/senko/workspace/game"), "app-2")
        reloaded.clearPending(chat: "chat-1", folder: "/var/senko/workspace/trip")
        XCTAssertEqual(PublishedAppLinks(file: url).allPending(chat: "chat-1"), [:])
    }

    func testFileWrittenBeforePendingDeploysStillLoads() throws {
        let url = file()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"version":1,"links":[{"chat":"chat-1","folder":"/var/senko/workspace/trip","app":"app-1"}]}"#.utf8).write(to: url)
        let links = PublishedAppLinks(file: url)
        XCTAssertEqual(links.appID(chat: "chat-1", folder: "/var/senko/workspace/trip"), "app-1")
        XCTAssertTrue(links.isLinked(appID: "app-1"))
        XCTAssertFalse(links.isLinked(appID: "app-2"))
        XCTAssertEqual(links.allPending(chat: "chat-1"), [:])
    }
}
