import Foundation
import XCTest
@testable import Senko

final class MountedFolderCoordinatorTests: XCTestCase {
    private func root(_ path: String, readOnly: Bool = false) -> MountedFolderCoordinator.Root {
        .init(id: UUID(), url: URL(fileURLWithPath: path), path: path, readOnly: readOnly)
    }

    func testActualLookupUsesBoundariesAndManagerOrder() {
        let outer = root("/tmp/Vault")
        let inner = root("/tmp/Vault/nested", readOnly: true)
        for path in ["/tmp/Vault", "/tmp/Vault/", "/tmp/Vault/file", "/tmp/Vault/nested/file"] {
            XCTAssertEqual(MountedFolderCoordinator.mountRoot(for: URL(fileURLWithPath: path),
                roots: [outer, inner]), outer.url)
        }
        XCTAssertNil(MountedFolderCoordinator.mountRoot(
            for: URL(fileURLWithPath: "/tmp/Vault-backup/file"), roots: [outer]))
        XCTAssertTrue(MountedFolderCoordinator.isUnderReadOnlyMount(
            URL(fileURLWithPath: "/tmp/Vault/nested/file"), roots: [outer, inner]))
    }

    @MainActor
    func testMainThreadLookupNeverResolvesSymlinks() {
        XCTAssertNotNil(MountedFolderCoordinator.mountRoot(
            for: URL(fileURLWithPath: "/tmp/Vault/file"), roots: [root("/tmp/Vault")],
            resolvePath: { _ in XCTFail("Must not call the filesystem on main"); return "/unexpected" }))
    }

    func testWorkerLookupIncludesCanonicalSpelling() async {
        let root = root("/real/Vault")
        let result = await Task.detached {
            MountedFolderCoordinator.mountRoot(
                for: URL(fileURLWithPath: "/alias/file"), roots: [root],
                resolvePath: { _ in "/real/Vault/file" })
        }.value
        XCTAssertEqual(result, root.url)
    }

    func testMoveProtectsBothEndsWhileCopyAllowsReadOnlySource() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source")
        let destination = directory.appendingPathComponent("destination")
        let original = Data("original bytes".utf8)
        try original.write(to: source)
        XCTAssertThrowsError(try MountedFolderCoordinator.move(
            from: source, to: destination, roots: [root(source.path, readOnly: true)]))
        XCTAssertThrowsError(try MountedFolderCoordinator.move(
            from: source, to: destination, roots: [root(destination.path, readOnly: true)]))
        XCTAssertThrowsError(try MountedFolderCoordinator.copy(
            from: source, to: destination, roots: [root(destination.path, readOnly: true)]))
        try MountedFolderCoordinator.copy(
            from: source, to: destination, roots: [root(source.path, readOnly: true)])
        XCTAssertEqual(try Data(contentsOf: source), original)
        XCTAssertEqual(try Data(contentsOf: destination), original)
    }
}
