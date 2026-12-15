import XCTest
import Foundation
@testable import Senko

/// CodeLineCache on the real engine (`se_call`): pages of `SE_LINES` and line changes applied without refetching
/// (Phase 2 Task 6). Android twin: code/CodeLineCacheTest.kt.
final class CodeLineCacheTests: XCTestCase {
    private var base: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("CodeLineCacheTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    func testCacheFetchesByPageAndAppliesChanges() async throws {
        let store = CodeStore(library: base.appendingPathComponent("Library", isDirectory: true),
                              appData: base.appendingPathComponent("AppData", isDirectory: true),
                              trash: base.appendingPathComponent("Trash", isDirectory: true))
        let coordinator = CodeCoordinator(store: store)
        addTeardownBlock { await coordinator.closeAll() }
        let recent = try await coordinator.create(name: "lines")
        let text = (0..<5_000).map { "line \($0)" }.joined(separator: "\n")
        try Data(text.utf8).write(to: store.library.appendingPathComponent("lines/big.txt"))
        let (session, _) = try await coordinator.open(recent.id)
        let info = try session.open(path: "big.txt")
        XCTAssertEqual(info.lineCount, 5_000)

        var calls: [(first: UInt32, count: UInt32)] = []
        let cache = CodeLineCache(lineCount: info.lineCount, page: 200) { first, count in
            calls.append((first, count))
            return try session.lines(buffer: info.buffer, first: first, count: count).lines
        }
        XCTAssertEqual(cache.lineCount, 5_000)

        // One page of 200 around line 4,000, and nothing more for lines in it.
        XCTAssertEqual(cache.line(4_000)?.text, "line 4000")
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.first, 4_000)
        XCTAssertEqual(calls.first?.count, 200)
        XCTAssertEqual(cache.line(4_150)?.text, "line 4150")
        XCTAssertEqual(calls.count, 1)

        // The first page, then a change at line 10: one line became two.
        XCTAssertEqual(cache.line(5)?.text, "line 5")
        XCTAssertEqual(calls.count, 2)
        cache.apply(CodeLineChange(first: 10, removed: 1, inserted: 2))
        XCTAssertEqual(cache.lineCount, 5_001)

        // Later lines moved down by one and were not fetched again, in both pages.
        XCTAssertEqual(cache.line(12)?.text, "line 11")
        XCTAssertEqual(cache.line(4_001)?.text, "line 4000")
        XCTAssertEqual(cache.line(4_151)?.text, "line 4150")
        XCTAssertEqual(cache.line(9)?.text, "line 9")
        XCTAssertEqual(calls.count, 2)

        // Only the two changed lines are fetched again, in one call.
        _ = cache.line(10)
        XCTAssertEqual(calls.count, 3)
        XCTAssertEqual(calls.last?.first, 10)
        XCTAssertEqual(calls.last?.count, 2)
        _ = cache.line(11)
        XCTAssertEqual(calls.count, 3)

        // Past the end there is no line and no call.
        XCTAssertNil(cache.line(5_001))
        XCTAssertEqual(calls.count, 3)

        try session.close(buffer: info.buffer)
        try await coordinator.close(recent.id)
    }

    /// The session-backed cache counts lines from the engine and fetches through `SE_LINES`.
    func testSessionCacheReadsTheBuffer() async throws {
        let store = CodeStore(library: base.appendingPathComponent("Library", isDirectory: true),
                              appData: base.appendingPathComponent("AppData", isDirectory: true),
                              trash: base.appendingPathComponent("Trash", isDirectory: true))
        let coordinator = CodeCoordinator(store: store)
        addTeardownBlock { await coordinator.closeAll() }
        let recent = try await coordinator.create(name: "small")
        try Data("let a = 1\nlet b = 2".utf8).write(to: store.library.appendingPathComponent("small/a.swift"))
        let (session, _) = try await coordinator.open(recent.id)
        let info = try session.open(path: "a.swift")
        let cache = CodeLineCache(session: session, buffer: info.buffer)
        XCTAssertEqual(cache.lineCount, 2)
        XCTAssertEqual(cache.line(1)?.text, "let b = 2")
        XCTAssertFalse(cache.line(0)?.spans.isEmpty ?? true, "Swift lines come highlighted")
        try session.close(buffer: info.buffer)
        try await coordinator.close(recent.id)
    }
}
