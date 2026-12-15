// R05 regression tests. The runner compiles the shipped enumerator and item
// classes against the macOS FileProvider framework; only app-group plumbing
// and logging are replaced here. No File Provider domain is installed.
import Foundation
import FileProvider
import XCTest
@testable import FileProviderCore

private final class Observer: NSObject, NSFileProviderEnumerationObserver, NSFileProviderChangeObserver {
    var cached: Set<String> = []
    var deleted: [String] = []
    var updated: [String] = []
    var anchor: NSFileProviderSyncAnchor?
    var error: Error?

    func didEnumerate(_ items: [NSFileProviderItem]) {
        cached.formUnion(items.map { $0.itemIdentifier.rawValue })
    }
    func finishEnumerating(upTo nextPage: NSFileProviderPage?) {}
    func finishEnumeratingWithError(_ error: Error) { self.error = error }
    func didUpdate(_ items: [NSFileProviderItem]) {
        let ids = items.map { $0.itemIdentifier.rawValue }
        updated += ids
        cached.formUnion(ids)
    }
    func didDeleteItems(withIdentifiers identifiers: [NSFileProviderItemIdentifier]) {
        let ids = identifiers.map(\.rawValue)
        deleted += ids
        cached.subtract(ids)
    }
    func finishEnumeratingChanges(upTo syncAnchor: NSFileProviderSyncAnchor, moreComing: Bool) {
        anchor = syncAnchor
        XCTAssertFalse(moreComing)
    }
}

final class FileProviderEnumerationChecks: XCTestCase {
    private var fixture: URL!

    override func setUpWithError() throws {
        // Use the canonical path: directory listings on macOS resolve /tmp
        // and /var aliases, whereas provider identifiers are relative paths.
        fixture = URL(fileURLWithPath: "/private/tmp/senko-file-provider-tests-" + UUID().uuidString)
        FileProviderExtension.providerRoot = fixture.appendingPathComponent("SenkoFileProvider")
        SharedFolderVisibility.visibleFolderNames = Set(SharedFolderVisibility.allFolderNames)
        try FileManager.default.createDirectory(at: FileProviderExtension.providerRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: fixture)
        SharedFolderVisibility.visibleFolderNames = Set(SharedFolderVisibility.allFolderNames)
    }

    private func write(_ relativePath: String) throws -> URL {
        let url = FileProviderExtension.providerRoot.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("example".utf8).write(to: url)
        return url
    }

    private func snapshot(_ enumerator: FileProviderEnumerator) -> (Observer, NSFileProviderSyncAnchor) {
        let observer = Observer()
        enumerator.enumerateItems(for: observer, startingAt: NSFileProviderPage(Data()))
        var anchor: NSFileProviderSyncAnchor?
        enumerator.currentSyncAnchor { anchor = $0 }
        XCTAssertNil(observer.error)
        XCTAssertNotNil(anchor)
        return (observer, anchor!)
    }

    func testExternalDeletionIsReportedAfterEnumeratorRecreation() throws {
        let file = try write("shared/deleted.txt")
        let (observer, anchor) = snapshot(FileProviderEnumerator(containerItemIdentifier: .init("shared")))
        XCTAssertTrue(observer.cached.contains("shared/deleted.txt"))
        try FileManager.default.removeItem(at: file)
        FileProviderEnumerator(containerItemIdentifier: .init("shared"))
            .enumerateChanges(for: observer, from: anchor)
        XCTAssertNil(observer.error)
        XCTAssertEqual(observer.deleted, ["shared/deleted.txt"])
        XCTAssertFalse(observer.cached.contains("shared/deleted.txt"))
        XCTAssertNotNil(observer.anchor)
    }

    func testRenameDeletesOldIdentifierAndPublishesNewIdentifier() throws {
        let file = try write("shared/old.txt")
        let (observer, anchor) = snapshot(FileProviderEnumerator(containerItemIdentifier: .init("shared")))
        try FileManager.default.moveItem(at: file, to: file.deletingLastPathComponent().appendingPathComponent("new.txt"))
        FileProviderEnumerator(containerItemIdentifier: .init("shared"))
            .enumerateChanges(for: observer, from: anchor)
        XCTAssertEqual(observer.deleted, ["shared/old.txt"])
        XCTAssertEqual(observer.updated, ["shared/new.txt"])
        XCTAssertEqual(observer.cached, Set(["shared/new.txt"]))
    }

    func testWorkingSetDeletionIncludesDescendants() throws {
        _ = try write("shared/sub/nested.txt")
        let (observer, anchor) = snapshot(FileProviderEnumerator(containerItemIdentifier: .rootContainer, recursive: true))
        try FileManager.default.removeItem(at: FileProviderExtension.providerRoot.appendingPathComponent("shared/sub"))
        FileProviderEnumerator(containerItemIdentifier: .rootContainer, recursive: true)
            .enumerateChanges(for: observer, from: anchor)
        XCTAssertNil(observer.error)
        XCTAssertEqual(Set(observer.deleted), Set(["shared/sub", "shared/sub/nested.txt"]))
        XCTAssertEqual(observer.cached, Set(["shared"]))
    }

    func testVisibilityChangeRemovesFolderAndChildrenFromWorkingSet() throws {
        _ = try write("shared/private.txt")
        let (observer, anchor) = snapshot(FileProviderEnumerator(containerItemIdentifier: .rootContainer, recursive: true))
        SharedFolderVisibility.visibleFolderNames.remove("shared")
        FileProviderEnumerator(containerItemIdentifier: .rootContainer, recursive: true)
            .enumerateChanges(for: observer, from: anchor)
        XCTAssertNil(observer.error)
        XCTAssertEqual(Set(observer.deleted), Set(["shared", "shared/private.txt"]))
        XCTAssertTrue(observer.cached.isEmpty)
    }

    func testOlderKnownAnchorReportsAllInterveningDeletions() throws {
        let a = try write("shared/a.txt")
        let b = try write("shared/b.txt")
        let enumerator = FileProviderEnumerator(containerItemIdentifier: .init("shared"))
        let (observer, oldAnchor) = snapshot(enumerator)
        try FileManager.default.removeItem(at: a)
        let intermediate = Observer()
        enumerator.enumerateChanges(for: intermediate, from: oldAnchor)
        try FileManager.default.removeItem(at: b)
        enumerator.enumerateChanges(for: observer, from: oldAnchor)
        XCTAssertNil(observer.error)
        XCTAssertEqual(Set(observer.deleted), Set(["shared/a.txt", "shared/b.txt"]))
        XCTAssertTrue(observer.cached.isEmpty)
    }

    func testUnchangedAnchorDoesNotReplayUpdatesOrDeletions() throws {
        _ = try write("shared/a.txt")
        let enumerator = FileProviderEnumerator(containerItemIdentifier: .init("shared"))
        let (observer, anchor) = snapshot(enumerator)
        enumerator.enumerateChanges(for: observer, from: anchor)
        XCTAssertNil(observer.error)
        XCTAssertTrue(observer.updated.isEmpty)
        XCTAssertTrue(observer.deleted.isEmpty)
        XCTAssertEqual(observer.anchor, anchor)
    }

    func testUnknownAnchorExpiresWithoutAdvancingOrReturningPartialChanges() throws {
        _ = try write("shared/a.txt")
        let observer = Observer()
        FileProviderEnumerator(containerItemIdentifier: .init("shared"))
            .enumerateChanges(for: observer, from: NSFileProviderSyncAnchor(Data([1, 2, 3])))
        XCTAssertEqual((observer.error as NSError?)?.domain, NSFileProviderErrorDomain)
        XCTAssertEqual((observer.error as NSError?)?.code, NSFileProviderError.syncAnchorExpired.rawValue)
        XCTAssertNil(observer.anchor)
        XCTAssertTrue(observer.updated.isEmpty)
    }

    func testUnreadableDirectoryDoesNotReportItsChildrenDeleted() throws {
        _ = try write("shared/a.txt")
        let enumerator = FileProviderEnumerator(containerItemIdentifier: .init("shared"))
        let (observer, anchor) = snapshot(enumerator)
        let directory = FileProviderExtension.providerRoot.appendingPathComponent("shared")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
        enumerator.enumerateChanges(for: observer, from: anchor)
        XCTAssertNotNil(observer.error)
        XCTAssertNil(observer.anchor)
        XCTAssertTrue(observer.deleted.isEmpty)
        XCTAssertEqual(observer.cached, Set(["shared/a.txt"]))
    }

}
