import Foundation
import XCTest
@testable import Senko

final class ChatFileStorageTests: XCTestCase {
    private func fixture() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("storage-v1-\(UUID().uuidString)")
    }

    @discardableResult
    private func put(_ root: URL, _ path: String, _ bytes: Int) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 3, count: bytes).write(to: url)
        return url
    }

    private func storage(_ root: URL) -> ChatFileStorage {
        ChatFileStorage(sessions: root.appendingPathComponent("sessions"),
                        environments: ["runtime", "alpine"].map { root.appendingPathComponent($0) },
                        database: root.appendingPathComponent("db"))
    }

    func testAccountingAndSelectedWorkspaceBoundary() async throws {
        let root = fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try put(root, "sessions/A/file", 100)
        try put(root, "sessions/A/.hidden", 30)
        try put(root, "sessions/A/nested/file", 40)
        try put(root, "sessions/C/zero", 0)
        let paths = ["sessions/B/file": 70, "sessions/O/file": 23, "db": 7,
                     "db-wal": 11, "db-shm": 13, "runtime/file": 17,
                     "external/keep": 31, "shared/keep": 31]
        for (path, bytes) in paths { try put(root, path, bytes) }
        let store = storage(root)
        let before = await store.measure(chats: [
            .init(id: "C", title: nil), .init(id: "B", title: nil), .init(id: "A", title: "Alpha"),
        ])
        XCTAssertEqual(before.chats.map(\.id), ["A", "B", "C"])
        XCTAssertEqual(before.chats.map(\.bytes), [140, 70, 0])
        XCTAssertEqual(before.database, 7)
        XCTAssertEqual(before.environment, 17)
        XCTAssertFalse(before.incomplete)
        let after = await store.clear(id: "A")
        XCTAssertEqual(after.bytes, 0)
        XCTAssertFalse(after.incomplete)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("sessions/A").path))
        for (path, bytes) in paths {
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(path)), Data(repeating: 3, count: bytes))
        }
    }

    func testFailedChildRetainsBytesAndAttemptsOtherChildren() async throws {
        let root = fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try put(root, "sessions/A/blocked", 29)
        let sibling = try put(root, "sessions/A/other", 19)
        let store = ChatFileStorage(sessions: root.appendingPathComponent("sessions"),
                                    environments: [], database: root.appendingPathComponent("db"),
                                    remove: { url in
            if url.lastPathComponent == "blocked" { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.removeItem(at: url)
        })
        let result = await store.clear(id: "A")
        XCTAssertEqual(result.bytes, 29)
        XCTAssertTrue(result.incomplete)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sibling.path))
    }

    func testSymlinkNeverMeasuresOrDeletesNeighbor() async throws {
        let root = fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let sentinel = try put(root, "neighbor/keep", 31)
        let workspace = root.appendingPathComponent("sessions/A")
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: workspace.appendingPathComponent("link"),
                                                   withDestinationURL: sentinel.deletingLastPathComponent())
        let store = storage(root)
        let before = await store.measureSession(id: "A")
        XCTAssertEqual(before.bytes, 0)
        _ = await store.clear(id: "A")
        XCTAssertEqual(try Data(contentsOf: sentinel), Data(repeating: 3, count: 31))
    }

    func testMissingRootsAndAllEnvironmentRootsExcludeHiddenFiles() async throws {
        let root = fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = storage(root)
        let missing = await store.measure(chats: [.init(id: "C", title: nil)])
        XCTAssertEqual(missing.chats.first?.bytes, 0)
        XCTAssertEqual(missing.environment, 0)
        XCTAssertFalse(missing.incomplete)
        try put(root, "runtime/.hidden/file", 2)
        try put(root, "runtime/file", 3)
        try put(root, "alpine/file", 5)
        let measured = await store.measure(chats: [])
        XCTAssertEqual(measured.environment, 8)
    }

    func testLinkedWorkspaceRootDoesNotReachNeighbor() async throws {
        let root = fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let sentinel = try put(root, "neighbor/A/keep", 31)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("sessions"),
                                                   withDestinationURL: root.appendingPathComponent("neighbor"))
        let store = storage(root)
        let measured = await store.measureSession(id: "A")
        XCTAssertEqual(measured.bytes, 0)
        _ = await store.clear(id: "A")
        XCTAssertEqual(try Data(contentsOf: sentinel), Data(repeating: 3, count: 31))
    }

    @MainActor
    func testSuccessfulRetryClearsFailureAndRefreshesOverview() async throws {
        let root = fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try put(root, "sessions/A/blocked", 29)
        try put(root, "sessions/A/other", 19)
        try put(root, "runtime/file", 17)
        let denial = try put(root, "deny-removal", 0)
        let store = ChatFileStorage(sessions: root.appendingPathComponent("sessions"),
                                    environments: [root.appendingPathComponent("runtime")],
                                    database: root.appendingPathComponent("db"), remove: { url in
            if url.lastPathComponent == "blocked" && FileManager.default.fileExists(atPath: denial.path) {
                throw CocoaError(.fileWriteNoPermission)
            }
            try FileManager.default.removeItem(at: url)
        })
        let vm = StorageManagementViewModel(storage: store, loadChats: { [.init(id: "A", title: "Alpha")] })
        await vm.load()
        let partial = await vm.clear(id: "A")
        XCTAssertTrue(partial.incomplete)
        XCTAssertEqual(vm.overview?.chats.first?.bytes, 29)

        try FileManager.default.removeItem(at: denial)
        try put(root, "runtime/file", 31)
        let retried = await vm.clear(id: "A")
        XCTAssertFalse(retried.incomplete)
        XCTAssertEqual(vm.overview?.incomplete, false)
        XCTAssertEqual(vm.overview?.chats.first?.bytes, 0)
        XCTAssertEqual(vm.overview?.environment, 31)
    }

    @MainActor
    func testOldSessionFetchCannotOverwriteNewLoad() async {
        actor Loader {
            var first: CheckedContinuation<[StorageChat], Never>?
            var count = 0
            func load() async -> [StorageChat] {
                count += 1
                if count == 1 { return await withCheckedContinuation { first = $0 } }
                return [.init(id: "B", title: "New")]
            }
            func started() -> Bool { first != nil }
            func finish() { first?.resume(returning: [.init(id: "A", title: "Old")]); first = nil }
        }
        let loader = Loader()
        let root = fixture()
        let vm = StorageManagementViewModel(storage: storage(root), loadChats: { await loader.load() })
        XCTAssertNil(vm.overview)
        let old = Task { await vm.load() }
        while !(await loader.started()) { await Task.yield() }
        await vm.load()
        await loader.finish()
        await old.value
        XCTAssertEqual(vm.overview?.chats.map(\.id), ["B"])
    }
}

extension ChatFileStorageTests {
    func testInvalidSessionIdentifiersCannotDeleteOutsideWorkspace() async throws {
        let root = fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let sentinel = try put(root,"neighbor/keep",31)
        let normal = try put(root,"sessions/A/keep",17)
        let store = storage(root)
        for id in ["", ".", "..", "../neighbor", "A/..", "bad\0id"] {
            let result = await store.clear(id: id)
            XCTAssertTrue(result.incomplete)
            XCTAssertEqual(try Data(contentsOf: sentinel).count,31)
            XCTAssertEqual(try Data(contentsOf: normal).count,17)
        }
    }

    func testWorkspaceAvailabilityTracksClearingIncludingEmptyDirectories() async throws {
        let root = fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = storage(root)
        var available = await store.workspaceExists(id: "A")
        XCTAssertFalse(available)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sessions/A"),withIntermediateDirectories: true)
        available = await store.workspaceExists(id: "A")
        XCTAssertTrue(available)
        _ = await store.clear(id: "A")
        available = await store.workspaceExists(id: "A")
        XCTAssertFalse(available)
    }

    func testLinkedChatDirectoryNeverDeletesItsTarget() async throws {
        let root = fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let sentinel = try put(root,"neighbor/keep",31)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sessions"),withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("sessions/A"),withDestinationURL: sentinel.deletingLastPathComponent())
        let store = storage(root)
        let measured = await store.measureSession(id: "A")
        XCTAssertEqual(measured.bytes,0)
        _ = await store.clear(id: "A")
        XCTAssertEqual(try Data(contentsOf: sentinel).count,31)
    }
}
