import Foundation
import XCTest
@testable import Senko

/// The Git tab's client over the real engine (Phase 4 Task 5a): a project folder made a repository on the device
/// (`CodeGitFixtures`, no git program), its status and commits through `CodeGitClient`, and the network jobs against a
/// `file://` bare repository inside the test's own remotes folder (SE_CONFIGURE's testRemoteRoot): nothing leaves the
/// device. Android twin: code/git/CodeGitClientTest.kt.
final class CodeGitClientTests: XCTestCase {
    nonisolated(unsafe) private var base: URL!
    nonisolated(unsafe) private var remotes: URL!
    nonisolated(unsafe) private var coordinator: CodeCoordinator!
    nonisolated(unsafe) private var store: CodeStore!

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("code-git-\(UUID().uuidString)", isDirectory: true)
        remotes = base.appendingPathComponent("Remotes", isDirectory: true)
        try FileManager.default.createDirectory(at: remotes, withIntermediateDirectories: true)
        try CodeCoordinator.configureEngine(stateDir: base.appendingPathComponent("State", isDirectory: true), testRemoteRoot: remotes)
        store = CodeStore(library: base.appendingPathComponent("Library", isDirectory: true),
                          appData: base.appendingPathComponent("AppData", isDirectory: true),
                          trash: base.appendingPathComponent("Trash", isDirectory: true))
        coordinator = CodeCoordinator(store: store)
    }

    override func tearDown() async throws {
        await coordinator.closeAll()
        // The app's own folders again, as its coordinator configures them.
        let folders = CodeCoordinator.engineFolders(appData: CodeStore.applicationStore().appData)
        try? CodeCoordinator.configureEngine(stateDir: folders.stateDir, testRemoteRoot: folders.testRemoteRoot)
        try? FileManager.default.removeItem(at: base)
    }

    static let author = CodeCommitIdentity(name: "Test Person", email: "test@example.com")

    /// A library project made a repository on `main`, holding `files`, and its open session.
    private func repository(_ files: [String: String]) async throws -> (CodeSession, URL) {
        let recent = try await coordinator.create(name: "Repo-\(UUID().uuidString.prefix(6))")
        guard case .library(let name) = recent.location else { throw XCTSkip("not a library project") }
        let root = store.library.appendingPathComponent(name, isDirectory: true)
        try CodeGitFixtures.initRepository(at: root)
        for (rel, text) in files { try Data(text.utf8).write(to: root.appendingPathComponent(rel)) }
        let (session, _) = try await coordinator.open(recent.id)
        return (session, root)
    }

    private func bareOrigin() throws -> URL {
        let origin = remotes.appendingPathComponent("origin-\(UUID().uuidString.prefix(6)).git", isDirectory: true)
        try CodeGitFixtures.initRepository(at: origin, bare: true)
        return origin
    }

    private func events(_ stream: CodeJobStream) async -> [CodeJobStream.Event] {
        var seen: [CodeJobStream.Event] = []
        for await event in stream { seen.append(event) }
        return seen
    }

    func testStatusDecodes() async throws {
        let (session, root) = try await repository(["README.md": "# Hello\n"])
        let git = CodeGitClient(session: session)
        var status = try await git.status()
        XCTAssertEqual(status.branch, "main")
        XCTAssertNil(status.head, "no commit yet")
        XCTAssertEqual(status.files, [GitFileStatus(path: "README.md", index: .none, worktree: .untracked, conflicted: false)])
        XCTAssertEqual(status.unstaged.map(\.path), ["README.md"])
        XCTAssertTrue(status.staged.isEmpty)

        status = try await git.stage("README.md", hunks: nil)
        XCTAssertEqual(status.staged.map(\.path), ["README.md"])
        XCTAssertEqual(status.staged.first?.index, .added)
        let oid = try await git.commit(message: "First", author: Self.author)
        XCTAssertEqual(oid.count, 40)
        status = try await git.status()
        XCTAssertEqual(status.head, oid)
        XCTAssertTrue(status.files.isEmpty)
        let log = try await git.log(skip: 0, limit: 10)
        XCTAssertEqual(log.map(\.summary), ["First"])
        XCTAssertEqual(log.first?.author, "Test Person <test@example.com>")
        XCTAssertEqual(log.first?.parents, [])

        // A hunk of the next change, staged alone.
        try Data("# Hello\n\nMore.\n".utf8).write(to: root.appendingPathComponent("README.md"))
        let diff = try await git.diff(path: "README.md", staged: false)
        XCTAssertEqual(diff.hunks.count, 1)
        XCTAssertTrue(diff.hunks[0].lines.contains { $0.kind == "+" && $0.text == "More." })
        status = try await git.stage("README.md", hunks: [diff.hunks[0].id])
        XCTAssertEqual(status.staged.first?.index, .modified)
        let staged = try await git.diff(path: "README.md", staged: true)
        XCTAssertEqual(staged.hunks.count, 1)
    }

    func testJobStreamEndsOnDone() async throws {
        let (session, root) = try await repository(["a.txt": "one\n"])
        let git = CodeGitClient(session: session)
        _ = try await git.stage("a.txt", hunks: nil)
        let head = try await git.commit(message: "One", author: Self.author)
        let origin = try bareOrigin()
        let url = origin.absoluteString

        let push = try git.push(url: url, remoteName: "origin", branch: "main", expect: head, setUpstream: true)
        let pushed = await events(push)
        guard case .done(let status, let result)? = pushed.last else { return XCTFail("the push ends with done: \(pushed)") }
        XCTAssertEqual(status, 0)
        let answer = try JSONDecoder().decode(GitPushResult.self, from: try XCTUnwrap(result))
        XCTAssertEqual(answer.oid, head)
        XCTAssertEqual(answer.upstream, "origin/main")
        let status1 = try await git.status()
        XCTAssertEqual(status1.upstream, "origin/main")
        XCTAssertEqual(status1.ahead, 0)

        // Another commit on the remote, made from a second repository, comes in with a fetch: progress, then done(0).
        let other = base.appendingPathComponent("Other", isDirectory: true)
        try CodeGitFixtures.initRepository(at: other)
        let second = try CodeGitFixtures.openSession(root: other, scratch: base.appendingPathComponent("OtherData", isDirectory: true))
        defer { try? second.closeProject() }
        let otherGit = CodeGitClient(session: second)
        let pulled = await events(try otherGit.pull(url: url, remoteName: "origin", mode: .ff, author: nil))
        guard case .done(0, _)? = pulled.last else { return XCTFail("the first pull fast-forwards: \(pulled)") }
        try Data("one\ntwo\n".utf8).write(to: other.appendingPathComponent("a.txt"))
        _ = try await otherGit.stage("a.txt", hunks: nil)
        let theirs = try await otherGit.commit(message: "Two", author: Self.author)
        let theirPush = await events(try otherGit.push(url: url, remoteName: "origin", branch: "main", expect: theirs, setUpstream: false))
        guard case .done(0, _)? = theirPush.last else { return XCTFail("their push lands: \(theirPush)") }

        let fetched = await events(try git.fetch(url: url, remoteName: "origin", unshallow: false))
        guard case .done(let fetchStatus, let fetchResult)? = fetched.last else { return XCTFail("the fetch ends with done") }
        XCTAssertEqual(fetchStatus, 0)
        XCTAssertEqual(try JSONDecoder().decode(GitFetchResult.self, from: try XCTUnwrap(fetchResult)).updated, 1)
        XCTAssertEqual(fetched.dropLast().filter { if case .done = $0 { true } else { false } }.count, 0, "done comes once, last")
        let after = try await git.status()
        XCTAssertEqual(after.behind, 1)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("a.txt"), encoding: .utf8), "one\n",
                       "a fetch never writes the working folder")
    }

    func testJobStreamCancelYieldsCancelled() async throws {
        // A remote with something to send (a few MiB), so the fetch is still transferring when the cancel lands.
        let (session, root) = try await repository(["big.bin": ""])
        var noise = [UInt8](repeating: 0, count: 6 << 20)
        for index in noise.indices { noise[index] = UInt8(truncatingIfNeeded: index &* 2654435761 >> 13) }
        try Data(noise).write(to: root.appendingPathComponent("big.bin"))
        let git = CodeGitClient(session: session)
        _ = try await git.stage("big.bin", hunks: nil)
        let head = try await git.commit(message: "Big", author: Self.author)
        let origin = try bareOrigin()
        let pushed = await events(try git.push(url: origin.absoluteString, remoteName: "origin", branch: "main", expect: head,
                                              setUpstream: false))
        guard case .done(0, _)? = pushed.last else { return XCTFail("the push lands: \(pushed)") }

        let other = base.appendingPathComponent("Fresh", isDirectory: true)
        try CodeGitFixtures.initRepository(at: other)
        let fresh = try CodeGitFixtures.openSession(root: other, scratch: base.appendingPathComponent("FreshData", isDirectory: true))
        defer { try? fresh.closeProject() }
        let stream = try CodeGitClient(session: fresh).fetch(url: origin.absoluteString, remoteName: "origin", unshallow: false)
        stream.cancel()
        let seen = await events(stream)
        guard case .done(let status, let result)? = seen.last else { return XCTFail("a cancelled job still ends: \(seen)") }
        XCTAssertNotEqual(status, 0)
        let failure = try JSONDecoder().decode(CodeJobFailureBody.self, from: try XCTUnwrap(result))
        XCTAssertEqual(failure.failure, "cancelled")
        XCTAssertEqual(CodeFailure.job(failure), .git(CodeGitError(code: "cancelled")))
        // Cancelling again after the end was read: the job is gone (noJob), and that is no error here.
        stream.cancel()
    }

    func testDirtyMapsToSaveFirst() async throws {
        let (session, _) = try await repository(["a.txt": "one\n"])
        let git = CodeGitClient(session: session)
        _ = try await git.stage("a.txt", hunks: nil)
        _ = try await git.commit(message: "One", author: Self.author)
        _ = try await git.createBranch("x", checkout: false)
        // An unsaved edit in an open buffer: a checkout would leave the tab behind the file.
        let info = try session.open(path: "a.txt")
        _ = try session.command(CodeCommandRequest(buffer: info.buffer, revision: info.revision,
                                                   selections: [CodeSel(caret: CodePos(line: 0, col: 0))], command: .insert("x")))
        do {
            _ = try await git.checkout("x")
            XCTFail("a checkout with unsaved edits is refused")
        } catch let failure as CodeFailure {
            XCTAssertEqual(failure, .dirty(["a.txt"]))
            XCTAssertEqual(CodeGitMessages.saveFirst, failure.message)
        }
        do {
            _ = try await git.stash(.push(message: nil, includeUntracked: false))
            XCTFail("a stash with unsaved edits is refused")
        } catch let failure as CodeFailure {
            XCTAssertEqual(failure, .dirty(["a.txt"]))
        }
        try session.close(buffer: info.buffer)
        let status = try await git.checkout("x")
        XCTAssertEqual(status.branch, "x")
    }

    /// The push sends exactly the commit the person saw: a branch moved since is `stale` and nothing is sent.
    func testPushOfAMovedBranchIsStale() async throws {
        let (session, root) = try await repository(["a.txt": "one\n"])
        let git = CodeGitClient(session: session)
        _ = try await git.stage("a.txt", hunks: nil)
        let shown = try await git.commit(message: "One", author: Self.author)
        try Data("two\n".utf8).write(to: root.appendingPathComponent("a.txt"))
        _ = try await git.stage("a.txt", hunks: nil)
        _ = try await git.commit(message: "Two", author: Self.author)
        let origin = try bareOrigin()
        do {
            _ = try await CodeGitClient.finish(try git.push(url: origin.absoluteString, remoteName: "origin", branch: "main",
                                                            expect: shown, setUpstream: true), as: GitPushResult.self)
            XCTFail("a moved branch is not pushed")
        } catch let failure as CodeFailure {
            XCTAssertEqual(failure, .git(CodeGitError(code: "stale")))
        }
        let status = try await git.status()
        XCTAssertNil(status.upstream, "nothing changed")
    }

    /// Review fix (important 1): a conflicted pull's status names the merge commit's parents from the engine's record
    /// (the commit form shows those); a forged `.git/MERGE_HEAD` changes nothing, and the commit gets exactly them.
    func testConflictedPullNamesTheMergedCommit() async throws {
        let (session, root) = try await repository(["a.txt": "base\n"])
        let git = CodeGitClient(session: session)
        _ = try await git.stage("a.txt", hunks: nil)
        let base = try await git.commit(message: "Base", author: Self.author)
        let url = try bareOrigin().absoluteString
        _ = try await CodeGitClient.finish(try git.push(url: url, remoteName: "origin", branch: "main", expect: base, setUpstream: true),
                                           as: GitPushResult.self)
        let theirsRoot = self.base.appendingPathComponent("Theirs", isDirectory: true)
        try CodeGitFixtures.initRepository(at: theirsRoot)
        let them = try CodeGitFixtures.openSession(root: theirsRoot, scratch: self.base.appendingPathComponent("TheirsData", isDirectory: true))
        defer { try? them.closeProject() }
        let theirGit = CodeGitClient(session: them)
        _ = try await CodeGitClient.finish(try theirGit.pull(url: url, remoteName: "origin", mode: .ff, author: nil), as: GitPullResult.self)
        try Data("theirs\n".utf8).write(to: theirsRoot.appendingPathComponent("a.txt"))
        _ = try await theirGit.stage("a.txt", hunks: nil)
        let theirs = try await theirGit.commit(message: "Theirs", author: Self.author)
        _ = try await CodeGitClient.finish(try theirGit.push(url: url, remoteName: "origin", branch: "main", expect: theirs, setUpstream: false),
                                           as: GitPushResult.self)
        try Data("mine\n".utf8).write(to: root.appendingPathComponent("a.txt"))
        _ = try await git.stage("a.txt", hunks: nil)
        _ = try await git.commit(message: "Mine", author: Self.author)
        let pulled = try await CodeGitClient.finish(try git.pull(url: url, remoteName: "origin", mode: .merge, author: Self.author),
                                                    as: GitPullResult.self)
        XCTAssertEqual(pulled.outcome, "conflicts")
        let status = try await git.status()
        XCTAssertTrue(status.merging)
        let mine = try XCTUnwrap(status.head)
        XCTAssertEqual(status.mergeParents, [mine, theirs], "status names the commit's parents")
        // A MERGE_HEAD written by something else changes nothing: the engine goes by its own record.
        try Data("\(mine)\n".utf8).write(to: root.appendingPathComponent(".git/MERGE_HEAD"))
        let forged = try await git.status()
        XCTAssertEqual(forged.mergeParents, [mine, theirs])
        _ = try await git.resolve("a.txt", take: .theirs)
        let oid = try await git.commit(message: "Merge", author: Self.author)
        let log = try await git.log(skip: 0, limit: 1)
        XCTAssertEqual(log.first?.oid, oid)
        XCTAssertEqual(log.first?.parents, [mine, theirs], "the commit got the parents status showed")
        let after = try await git.status()
        XCTAssertNil(after.mergeParents)
    }

    /// Review fix (critical): the bridge puts `"code":"stale"` in every SE_STALE body; outside git calls it stays the
    /// buffer revision failure the editor and Senko's tools retry on, and a real stale buffer edit throws `.stale`.
    func testStaleRevisionIsNotAGitFailure() async throws {
        let body = Data(#"{"code":"stale","message":"x"}"#.utf8)
        let error = CodeNative.BridgeError(status: CodeNative.Status.stale, body: body, revision: 3)
        XCTAssertEqual(CodeFailure.from(error) as? CodeFailure, .stale)
        // Through the real bridge: an edit at an old revision.
        let (session, _) = try await repository(["a.txt": "one\n"])
        let info = try session.open(path: "a.txt")
        let caret = [CodeSel(caret: CodePos(line: 0, col: 0))]
        _ = try session.command(CodeCommandRequest(buffer: info.buffer, revision: info.revision, selections: caret, command: .insert("x")))
        XCTAssertThrowsError(try session.command(CodeCommandRequest(buffer: info.buffer, revision: info.revision, selections: caret,
                                                                    command: .insert("y")))) { error in
            XCTAssertEqual(error as? CodeFailure, .stale)
        }
        try session.close(buffer: info.buffer)
        // A git action's or a push job's "stale" is still the git failure.
        XCTAssertEqual(CodeFailure.job(CodeJobFailureBody(failure: "stale", detail: nil)), .git(CodeGitError(code: "stale")))
    }

    /// Review fix (important 2): Save all re-runs only the action of the notice it is on. A dismissed "save first" notice
    /// takes its retry with it, so a later one (from another action) never re-runs the checkout the person left.
    @MainActor
    func testDismissedSaveFirstNeverRunsItsActionLater() async throws {
        let store: CodeStore = store, coordinator: CodeCoordinator = coordinator, base: URL = base
        let recent = try await coordinator.create(name: "Repo-\(UUID().uuidString.prefix(6))")
        guard case .library(let name) = recent.location else { throw XCTSkip("not a library project") }
        let root = store.library.appendingPathComponent(name, isDirectory: true)
        try CodeGitFixtures.initRepository(at: root)
        try Data("one\n".utf8).write(to: root.appendingPathComponent("a.txt"))
        let (session, _) = try await coordinator.open(recent.id)
        let git = CodeGitClient(session: session)
        _ = try await git.stage("a.txt", hunks: nil)
        _ = try await git.commit(message: "One", author: Self.author)
        _ = try await git.createBranch("x", checkout: false)
        let model = CodeGitModel(session: session, workspace: nil,
                                 settings: CodeProjectSettingsStore(root: base.appendingPathComponent("AppData", isDirectory: true)))
        await model.refresh()
        let info = try session.open(path: "a.txt")
        _ = try session.command(CodeCommandRequest(buffer: info.buffer, revision: info.revision,
                                                   selections: [CodeSel(caret: CodePos(line: 0, col: 0))], command: .insert("x")))
        await model.checkout("x")
        XCTAssertEqual(model.notice?.kind, "dirty")
        XCTAssertEqual(model.notice?.offersSaveAll, true)
        model.notice = nil  // Dismiss
        // Another action's "save first" (a pull or a resolve sets no retry of its own).
        model.handle(CodeFailure.dirty(["a.txt"]))
        try session.save(buffer: info.buffer, force: true)
        await model.saveAllAndRetry()
        let status = try await git.status()
        XCTAssertEqual(status.branch, "main", "the dismissed checkout never ran")
        try session.close(buffer: info.buffer)
    }

    /// A job whose id the engine no longer knows is lost, never a success or a failure.
    func testForgottenJobIsLost() async throws {
        let seen = await events(CodeJobStream(job: 9_999_999))
        XCTAssertEqual(seen.count, 1)
        guard case .lost? = seen.first else { return XCTFail("lost: \(seen)") }
        do {
            _ = try await CodeGitClient.finish(CodeJobStream(job: 9_999_998), as: GitFetchResult.self)
            XCTFail("lost throws")
        } catch let failure as CodeFailure {
            XCTAssertEqual(failure, .git(CodeGitError(code: "noJob")))
        }
    }

    /// The engine's codes and details reach the host as `CodeFailure` (paths of a conflict, kept files of an abort).
    func testFailureCodesCarryTheirDetail() {
        let body = Data(#"{"code":"conflict","message":"x","detail":{"paths":["a.txt","b.txt"]}}"#.utf8)
        let error = CodeNative.BridgeError(status: CodeNative.Status.invalid, body: body, revision: 0)
        XCTAssertEqual(CodeFailure.fromGit(error) as? CodeFailure, .git(CodeGitError(code: "conflict", paths: ["a.txt", "b.txt"])))
        let dirty = CodeNative.BridgeError(status: CodeNative.Status.invalid,
                                           body: Data(#"{"code":"dirty","message":"x","detail":{"paths":["a"]}}"#.utf8), revision: 0)
        XCTAssertEqual(CodeFailure.fromGit(dirty) as? CodeFailure, .dirty(["a"]))
        let incomplete = CodeJobFailureBody(failure: "checkoutIncomplete", detail: CodeFailureDetail(paths: ["m"], kept: nil, pull: true))
        XCTAssertEqual(CodeFailure.job(incomplete), .git(CodeGitError(code: "checkoutIncomplete", paths: ["m"], pull: true)))
        XCTAssertEqual(CodeFailure.job(CodeJobFailureBody(failure: "hostKeyUnknown", detail: nil)), .hostKeyUnknown)
        XCTAssertEqual(CodeFailure.job(CodeJobFailureBody(failure: "io", detail: nil)), .storage("io"))
        // The codes other actions already had keep their meaning.
        let exists = CodeNative.BridgeError(status: CodeNative.Status.invalid, body: Data(#"{"code":"exists","message":"x"}"#.utf8),
                                            revision: 0)
        XCTAssertEqual(CodeFailure.fromGit(exists) as? CodeFailure, .nameTaken)
        XCTAssertEqual(CodeFailure.from(exists) as? CodeFailure, .nameTaken)
    }
}
