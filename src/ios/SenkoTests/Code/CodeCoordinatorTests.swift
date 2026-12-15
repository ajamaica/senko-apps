import XCTest
import Foundation
@testable import Senko

/// CodeCoordinator and CodeSession on the real engine (`se_call`), on a temporary library and app data (Phase 2
/// Task 3). Every test closes what it opened: the engine keeps at most 8 projects per process. Android twin:
/// androidTest code/CodeCoordinatorTest.kt.
final class CodeCoordinatorTests: XCTestCase {
    private var base: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("CodeCoordinatorTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    private func store() -> CodeStore {
        CodeStore(library: base.appendingPathComponent("Library", isDirectory: true),
                  appData: base.appendingPathComponent("AppData", isDirectory: true),
                  trash: base.appendingPathComponent("Trash", isDirectory: true))
    }

    /// A coordinator whose projects are all closed when the test ends (unheld projects stay open until then).
    private func makeCoordinator(_ store: CodeStore, cloner: CodeCloneStarter? = nil) -> CodeCoordinator {
        let coordinator = cloner.map { CodeCoordinator(store: store, cloner: $0, pollInterval: .milliseconds(1)) }
            ?? CodeCoordinator(store: store)
        addTeardownBlock { await coordinator.closeAll() }
        return coordinator
    }

    private func text(_ session: CodeSession, _ buffer: UInt64, lines: UInt32) throws -> String {
        try session.lines(buffer: buffer, first: 0, count: lines).lines.map(\.text).joined(separator: "\n")
    }

    func testCreateOpenEditSaveReopen() async throws {
        let coordinator = makeCoordinator(store())
        let recent = try await coordinator.create(name: "demo")
        var (session, _) = try await coordinator.open(recent.id)
        try await coordinator.createEntry("README.md", dir: false, in: recent.id)
        var info = try session.open(path: "README.md")
        XCTAssertEqual(info.revision, 0)
        XCTAssertEqual(info.kind, .text)
        let result = try session.command(CodeCommandRequest(buffer: info.buffer, revision: info.revision,
                                                            selections: [CodeSel(caret: CodePos(line: 0, col: 0))],
                                                            command: .insert("x")))
        XCTAssertGreaterThan(result.revision, info.revision)
        XCTAssertNotNil(result.changed)
        try session.save(buffer: info.buffer, force: false)
        try session.close(buffer: info.buffer)
        try await coordinator.close(recent.id)

        (session, _) = try await coordinator.open(recent.id)
        info = try session.open(path: "README.md")
        XCTAssertEqual(try text(session, info.buffer, lines: info.lineCount), "x")
        XCTAssertEqual(info.revision, 0)
        XCTAssertFalse(info.dirty)
        try await coordinator.close(recent.id)
    }

    func testStaleRevisionIsRefused() async throws {
        let coordinator = makeCoordinator(store())
        let recent = try await coordinator.create(name: "stale")
        let (session, _) = try await coordinator.open(recent.id)
        try await coordinator.createEntry("a.txt", dir: false, in: recent.id)
        let info = try session.open(path: "a.txt")
        let caret = [CodeSel(caret: CodePos(line: 0, col: 0))]
        let typed = try session.command(CodeCommandRequest(buffer: info.buffer, revision: info.revision, selections: caret,
                                                           command: .insert("a")))
        XCTAssertThrowsError(try session.command(CodeCommandRequest(buffer: info.buffer, revision: info.revision,
                                                                    selections: caret, command: .insert("b")))) {
            XCTAssertEqual($0 as? CodeFailure, .stale)
        }
        XCTAssertThrowsError(try session.undo(buffer: info.buffer, revision: info.revision)) {
            XCTAssertEqual($0 as? CodeFailure, .stale)
        }
        let undone = try session.undo(buffer: info.buffer, revision: typed.revision)
        XCTAssertNotEqual(undone.revision, typed.revision)
        XCTAssertEqual(try text(session, info.buffer, lines: 1), "")
        try await coordinator.close(recent.id)
    }

    func testDotDotNamesAreRefused() async throws {
        let coordinator = makeCoordinator(store())
        for name in ["..", "../escape", "a/b"] {
            do {
                _ = try await coordinator.create(name: name)
                XCTFail("\(name) was accepted")
            } catch {
                XCTAssertEqual(error as? CodeFailure, .invalidName, name)
            }
        }
        let recent = try await coordinator.create(name: "inside")
        _ = try await coordinator.open(recent.id)
        try await coordinator.createEntry("keep.txt", dir: false, in: recent.id)
        for path in ["../outside.txt", "a/../../outside.txt"] {
            do {
                try await coordinator.createEntry(path, dir: false, in: recent.id)
                XCTFail("\(path) was accepted")
            } catch {
                XCTAssertEqual(error as? CodeFailure, .invalidPath, path)
            }
        }
        do {
            try await coordinator.rename("keep.txt", to: "../moved.txt", in: recent.id)
            XCTFail("a rename out of the project was accepted")
        } catch {
            XCTAssertEqual(error as? CodeFailure, .invalidPath)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: base.appendingPathComponent("Library/outside.txt").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: base.appendingPathComponent("Library/moved.txt").path))
        try await coordinator.close(recent.id)
    }

    func testHeldSessionSurvivesTheIdleLimitAndAnUnheldOneCloses() async throws {
        let coordinator = makeCoordinator(store())
        var ids: [CodeProjectID] = []
        for n in 0..<6 { ids.append(try await coordinator.create(name: "p\(n)").id) }
        // p0 is held with only its file tree showing (no buffer); p1 was opened and closed (unheld, idle).
        let (held, _) = try await coordinator.open(ids[0])
        let (unheld, _) = try await coordinator.open(ids[1])
        try await coordinator.close(ids[1])
        for id in ids[2...] { _ = try await coordinator.open(id) }

        XCTAssertTrue(held.isOpen, "a held session survives the idle limit")
        let tree = try await coordinator.listDir(ids[0], "")
        XCTAssertEqual(tree, [])
        XCTAssertFalse(unheld.isOpen, "the unheld idle project is closed")
        let open = await coordinator.openProjects
        XCTAssertFalse(open.contains(ids[1]))
        XCTAssertEqual(open.count, 5)

        // Reopening a closed project gives a fresh session.
        let (again, _) = try await coordinator.open(ids[1])
        XCTAssertTrue(again.isOpen)
        XCTAssertEqual(try again.listDir(""), [])
    }

    /// A reopen whose registry write fails still succeeds with its hold taken, so the caller's `close` balances it.
    func testReopenWithAnUnwritableRegistryKeepsHoldsBalanced() async throws {
        let store = store()
        let coordinator = makeCoordinator(store)
        let recent = try await coordinator.create(name: "locked")
        let (session, _) = try await coordinator.open(recent.id)
        XCTAssertEqual(session.holders, 1)
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: store.appData.path)
        addTeardownBlock { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.appData.path) }
        XCTAssertThrowsError(try store.touch(recent.id), "the registry can't be written")

        let (again, _) = try await coordinator.open(recent.id)
        XCTAssertTrue(again === session)
        XCTAssertEqual(session.holders, 2)
        try await coordinator.close(recent.id)
        try await coordinator.close(recent.id)
        XCTAssertEqual(session.holders, 0)
    }

    func testCloneStreamsStatesAndAddsRecent() async throws {
        let store = store()
        let cloner = FakeCloner()
        let coordinator = makeCoordinator(store, cloner: cloner)
        var phases: [CodeClonePhase] = []
        for try await state in await coordinator.clone(url: "https://example.com/repo.git", name: "repo") {
            phases.append(state.phase)
        }
        XCTAssertEqual(phases, [.connecting, .receiving, .done])
        XCTAssertEqual(cloner.started?.name, "repo")
        XCTAssertEqual(cloner.started?.parent.standardizedFileURL.path, store.library.standardizedFileURL.path)
        let recents = try await coordinator.recents()
        XCTAssertEqual(recents.map(\.title), ["repo"])
        XCTAssertEqual(recents.first?.isGit, true)
        XCTAssertEqual(recents.first?.location, .library(name: "repo"))

        cloner.failWith = .notFound
        do {
            for try await _ in await coordinator.clone(url: "https://example.com/missing.git", name: "missing") {}
            XCTFail("a failed clone finished")
        } catch {
            XCTAssertEqual(error as? CodeFailure, .clone(.notFound))
        }
        let after = try await coordinator.recents()
        XCTAssertEqual(after.map(\.title), ["repo"])
    }
}

/// A clone that never touches the network: connecting, receiving, then a folder with `.git` under the parent.
private final class FakeCloner: CodeCloneStarter, @unchecked Sendable {
    private let lock = NSLock()
    private var polls = 0
    private var target: URL?
    var failWith: CodeCloneFailure?
    private(set) var started: (parent: URL, name: String)?

    func start(url: String, parent: URL, name: String, depth: UInt32) throws -> UInt64 {
        lock.withLock {
            started = (parent, name)
            target = parent.appendingPathComponent(name, isDirectory: true)
            polls = 0
        }
        return 7
    }

    func poll(_ clone: UInt64) throws -> CodeCloneState {
        let (count, target, failure) = lock.withLock { () -> (Int, URL?, CodeCloneFailure?) in
            polls += 1
            return (polls, self.target, failWith)
        }
        switch count {
        case 1: return CodeCloneState(phase: .connecting)
        case 2: return CodeCloneState(phase: .receiving, receivedBytes: 10, objects: 1, totalObjects: 2)
        default:
            if let failure { return CodeCloneState(phase: .failed, failure: failure) }
            let target = try XCTUnwrap(target)
            try FileManager.default.createDirectory(at: target.appendingPathComponent(".git"), withIntermediateDirectories: true)
            return CodeCloneState(phase: .done, objects: 2, totalObjects: 2, path: target.path)
        }
    }

    func cancel(_ clone: UInt64) {}
}
