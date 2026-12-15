import XCTest
#if !SWIFT_PACKAGE
@testable import Senko
#endif

final class FileMentionScanTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("senko-mention-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    @discardableResult
    private func file(_ path: String) throws -> URL {
        let url = directory.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(path.utf8).write(to: url)
        return url
    }

    private func root(_ path: String, scope: FileMentionEntry.Scope = .workspace, mount: String? = nil) -> FileMentionScanRoot {
        FileMentionScanRoot(scope: scope, hostURL: directory.appendingPathComponent(path),
                            linuxPrefix: "/var/senko/\(path)", mountName: mount)
    }

    func testDescendantsFilterHiddenAndBuildDirectoriesAndPreserveMetadata() throws {
        let visible = try file("workspace/a/readme.md")
        let modified = Date(timeIntervalSince1970: 1234567890)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: visible.path)
        try file("workspace/.hidden")
        try file("workspace/.git/config")
        try file("workspace/node_modules/pkg/main.js")
        try file("workspace/venv/bin/python")
        try file("workspace/a/node_modules")
        let entries = try XCTUnwrap(FileMentionScanner(budget: 100).descendants([root("workspace")], depth: .max))
        XCTAssertEqual(Set(entries.map(\.linuxPath)), [
            "/var/senko/workspace/a", "/var/senko/workspace/a/readme.md", "/var/senko/workspace/a/node_modules",
        ])
        let readme = try XCTUnwrap(entries.first { $0.linuxPath.hasSuffix("readme.md") })
        XCTAssertEqual(readme.modifiedAt, modified)
        XCTAssertFalse(readme.isDirectory)
        XCTAssertNil(readme.mountName)
        XCTAssertEqual(readme.scope, .workspace)
    }

    func testBudgetSpansLayersAndMountRootsSurviveExhaustion() throws {
        try file("workspace/one")
        try file("shared/two")
        try file("shared/three")
        try file("external/four")
        let scanner = FileMentionScanner(budget: 2)
        var layers: [[FileMentionEntry]] = []
        var completed: [Bool] = []
        scanner.run(session: [root("workspace")], shared: [root("shared", scope: .shared)],
                    mounts: [root("external", scope: .mount, mount: "files"), root("missing", scope: .mount, mount: "files")]) {
            layers.append($0)
            completed.append($2)
        }
        XCTAssertEqual(layers.map(\.count), [1, 1, 1, 1])
        XCTAssertEqual(completed, [false, false, false, true])
        XCTAssertTrue(layers[2][0].isDirectory)
        XCTAssertEqual(layers[2][0].mountName, "files")
        XCTAssertEqual(layers[3][0].modifiedAt, .distantPast)
    }

    func testDepthIsOneBasedAndDoesNotIncludeTheFourthLevel() throws {
        try file("external/a/b/c/d/e/file")
        let root = root("external", scope: .mount, mount: "external")
        XCTAssertTrue(try XCTUnwrap(FileMentionScanner(budget: 100).descendants([root], depth: 0)).isEmpty)
        let entries = try XCTUnwrap(FileMentionScanner(budget: 100).descendants([root], depth: 3))
        XCTAssertEqual(entries.map(\.linuxPath), ["/var/senko/external/a", "/var/senko/external/a/b", "/var/senko/external/a/b/c"])
    }

    func testEmptyAndMissingRootsStillPublishCompletion() {
        var counts: [Int] = []
        var completed: [Bool] = []
        FileMentionScanner(budget: 0).run(session: [root("missing")], shared: [], mounts: []) {
            counts.append($0.count)
            completed.append($2)
        }
        XCTAssertEqual(counts, [0, 0])
        XCTAssertEqual(completed, [false, true])
    }

    func testAliasedRootPreservesNestedRelativePaths() throws {
        try file("real/parent/child")
        let alias = directory.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: directory.appendingPathComponent("real"))
        let scanRoot = FileMentionScanRoot(scope: .mount, hostURL: alias, linuxPrefix: "/mount", mountName: "alias")
        let entries = try XCTUnwrap(FileMentionScanner(budget: 100).descendants([scanRoot], depth: .max))
        XCTAssertEqual(Set(entries.map(\.linuxPath)), ["/mount/parent", "/mount/parent/child"])
    }

    func testCancellationDuringTraversalDiscardsPartialBatch() throws {
        for i in 0..<20 { try file("workspace/\(i)") }
        var checks = 0
        let scanner = FileMentionScanner(budget: 100) {
            checks += 1
            return checks >= 5
        }
        XCTAssertNil(scanner.descendants([root("workspace")], depth: .max))
        XCTAssertEqual(checks, 5)
    }

    func testCancellationAfterSessionPublicationStopsLaterLayers() throws {
        try file("workspace/one")
        try file("shared/two")
        let cancellation = FileMentionScanCancellation()
        let scanner = FileMentionScanner(budget: 100, cancelled: { cancellation.isCancelled })
        var layers: [String] = []
        scanner.run(session: [root("workspace")], shared: [root("shared")], mounts: [root("external")]) { _, layer, _ in
            layers.append(layer)
            cancellation.cancel()
        }
        XCTAssertEqual(layers, ["session"])
        XCTAssertTrue(cancellation.isCancelled)
    }

    private func entry(_ path: String, scope: FileMentionEntry.Scope = .workspace,
                       directory: Bool = false, age: TimeInterval = 0) -> FileMentionEntry {
        FileMentionEntry(linuxPath: path, scope: scope, mountName: nil,
                         modifiedAt: Date(timeIntervalSince1970: 1000 - age), isDirectory: directory)
    }

    func testFreshRowsReplaceStaleMetadataAndDeletedRowsDisappearOnlyAtCompletion() {
        var snapshot = FileMentionScanSnapshot()
        let stale = entry("/workspace/file", age: 20)
        let deleted = entry("/workspace/deleted")
        let fresh = entry("/workspace/file")
        let partial = snapshot.merge([fresh], previous: [stale, deleted, deleted], done: false)
        XCTAssertEqual(partial.filter { $0.linuxPath == fresh.linuxPath }, [fresh])
        XCTAssertEqual(partial.count, 2)
        XCTAssertEqual(snapshot.merge([], previous: partial, done: true), [fresh])
        // The next scan cannot inherit entries from the completed accumulator.
        XCTAssertTrue(snapshot.merge([], previous: [fresh], done: true).isEmpty)
    }

    func testFirstFreshEntryWinsAcrossLayers() {
        var snapshot = FileMentionScanSnapshot()
        let first = entry("/workspace/file", age: 10)
        let later = entry("/workspace/file")
        let partial = snapshot.merge([first], previous: [], done: false)
        XCTAssertEqual(snapshot.merge([later], previous: partial, done: true), [first])
    }

    func testDefaultOrderingUsesScopeThenScopeRootThenFilesThenRecency() {
        var snapshot = FileMentionScanSnapshot()
        let scopeRoot = entry("/var/senko/skills/tool", scope: .skills, directory: true, age: 100)
        let file = entry("/var/senko/skills/tool/readme", scope: .skills)
        let folder = entry("/var/senko/skills/tool/subdir", scope: .skills, directory: true)
        let old = entry("/var/senko/workspace/old", age: 10)
        let recent = entry("/var/senko/workspace/new")
        XCTAssertEqual(snapshot.merge([old, folder, recent, file, scopeRoot], previous: [], done: true),
                       [scopeRoot, file, folder, recent, old])
    }
}
