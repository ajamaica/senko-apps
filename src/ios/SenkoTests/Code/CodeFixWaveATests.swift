import Foundation
import XCTest
@testable import Senko

/// The Phase 4 final fix wave on iOS (part A): the Git tab's model over the real engine (Stage all in one call, the
/// form's Commit bound to the index, branch and parents it shows, a failed first read that offers Retry, "Use this
/// remote?" storing exactly what it showed, host-key Trust pinning only the question on screen, jobs that outlive the
/// tab), the shared decoder leaving SSH codes to git and job answers, and a local run's output kept off the main queue.
/// Nothing leaves the device. Android twin: code/CodeFixWaveATest.kt (part B).
@MainActor
final class CodeFixWaveATests: XCTestCase {
    private var base: URL!
    private var coordinator: CodeCoordinator!
    private var store: CodeStore!

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("code-fixa-\(UUID().uuidString)", isDirectory: true)
        let remotes = base.appendingPathComponent("Remotes", isDirectory: true)
        try FileManager.default.createDirectory(at: remotes, withIntermediateDirectories: true)
        try CodeCoordinator.configureEngine(stateDir: base.appendingPathComponent("State", isDirectory: true), testRemoteRoot: remotes)
        store = CodeStore(library: base.appendingPathComponent("Library", isDirectory: true),
                          appData: base.appendingPathComponent("AppData", isDirectory: true),
                          trash: base.appendingPathComponent("Trash", isDirectory: true))
        coordinator = CodeCoordinator(store: store)
    }

    override func tearDown() async throws {
        await coordinator.closeAll()
        let folders = CodeCoordinator.engineFolders(appData: CodeStore.applicationStore().appData)
        try? CodeCoordinator.configureEngine(stateDir: folders.stateDir, testRemoteRoot: folders.testRemoteRoot)
        try? FileManager.default.removeItem(at: base)
    }

    private static let author = CodeCommitIdentity(name: "Test Person", email: "test@example.com")

    /// A library project made a repository with one commit of `files`, and the Git tab's model for it (author set).
    private func model(_ files: [String: String] = ["a.txt": "one\n"]) async throws -> (CodeGitModel, CodeGitClient, URL) {
        let recent = try await coordinator.create(name: "Fix-\(UUID().uuidString.prefix(6))")
        guard case .library(let name) = recent.location else { throw XCTSkip("not a library project") }
        let root = store.library.appendingPathComponent(name, isDirectory: true)
        try CodeGitFixtures.initRepository(at: root)
        for (rel, text) in files { try CodeGitFixtures.write(text, rel, in: root) }
        let (session, _) = try await coordinator.open(recent.id)
        try CodeGitFixtures.stage(session, Array(files.keys))
        _ = try CodeGitFixtures.commit(session, "init")
        let settings = CodeProjectSettingsStore(root: base.appendingPathComponent("Settings", isDirectory: true))
        settings.update(recent.id) { $0.commitIdentity = Self.author }
        let model = CodeGitModel(session: session, workspace: nil, settings: settings)
        return (model, CodeGitClient(session: session), root)
    }

    // MARK: Ruling 15: Stage all / Unstage all

    func testStageAllIsOneCallForTheWholeList() async throws {
        let (git, _, root) = try await model()
        for index in 0..<300 { try CodeGitFixtures.write("\(index)\n", "file\(index).txt", in: root) }
        await git.refresh()
        XCTAssertEqual(git.status?.unstaged.count, 300)
        await git.stageAll()
        XCTAssertEqual(git.status?.staged.count, 300)
        XCTAssertTrue(git.status?.unstaged.isEmpty == true)
        await git.unstageAll()
        XCTAssertTrue(git.status?.staged.isEmpty == true)
        XCTAssertEqual(git.status?.unstaged.count, 300)
        XCTAssertNil(git.notice)
    }

    // MARK: Rulings 2 and 6: the form's Commit is bound to what it shows

    func testFormCommitIsBoundToTheShownIndex() async throws {
        let (git, client, root) = try await model()
        let before = try await client.status().head
        try CodeGitFixtures.write("two\n", "a.txt", in: root)
        await git.refresh()
        await git.stage("a.txt")
        XCTAssertEqual(git.status?.staged.map(\.path), ["a.txt"])
        XCTAssertNotNil(git.commitPlan, "a dry run of what the form shows")
        // The agent's shell stages another file after the form was drawn.
        try CodeGitFixtures.write("sneaky\n", "b.txt", in: root)
        _ = try await client.stage("b.txt", hunks: nil)
        git.message = "Change a"
        await git.commit()
        let unchanged = try await client.status().head
        XCTAssertEqual(unchanged, before, "nothing committed")
        XCTAssertEqual(git.notice?.kind, "stale")
        XCTAssertEqual(git.message, "Change a", "the message stays for the next try")
        // Read again, the form shows both; the commit goes for exactly that.
        XCTAssertEqual(Set(git.status?.staged.map(\.path) ?? []), ["a.txt", "b.txt"])
        await git.commit()
        let log = try await client.log(skip: 0, limit: 1)
        XCTAssertEqual(log.first?.summary, "Change a")
        XCTAssertEqual(log.first?.parents, [before].compactMap { $0 })
    }

    func testFormCommitIsBoundToTheShownBranch() async throws {
        let (git, client, root) = try await model()
        let before = try await client.status().head
        _ = try await client.createBranch("other", checkout: false)
        try CodeGitFixtures.write("two\n", "a.txt", in: root)
        await git.refresh()
        await git.stage("a.txt")
        XCTAssertEqual(git.commitPlan?.branch, "main")
        // The shell points HEAD at another branch at the same commit.
        try Data("ref: refs/heads/other\n".utf8).write(to: root.appendingPathComponent(".git/HEAD"))
        git.message = "On main"
        await git.commit()
        let status = try await client.status()
        XCTAssertEqual(status.head, before, "nothing committed on either branch")
        XCTAssertEqual(status.branch, "other")
        XCTAssertEqual(git.notice?.kind, "stale")
    }

    // MARK: Ruling 14: a failed first read offers Retry

    func testFailedFirstStatusOffersRetry() async throws {
        let (git, _, root) = try await model()
        let index = root.appendingPathComponent(".git/index")
        let saved = try Data(contentsOf: index)
        try Data("not an index".utf8).write(to: index)
        await git.refresh()
        XCTAssertEqual(git.phase, .failed, "never a spinner that waits forever")
        XCTAssertNotNil(git.notice, "the tab says why")
        try saved.write(to: index)
        await git.refresh()
        XCTAssertEqual(git.phase, .ready)
    }

    // MARK: Ruling 12: "Use this remote?" stores exactly what it showed

    func testRemotePartsAreExactOrNothing() {
        let https = GitRemoteParts("https://github.com/o/r.git")
        XCTAssertEqual(https?.scheme, "https")
        XCTAssertEqual(https?.host, "github.com")
        XCTAssertEqual(https?.path, "/o/r.git")
        XCTAssertEqual(https?.user, "")
        XCTAssertEqual(https?.port, "")
        let ssh = GitRemoteParts("ssh://git@example.com:2222/srv/r.git")
        XCTAssertEqual(ssh.map { [$0.scheme, $0.user, $0.host, $0.port, $0.path] },
                       ["ssh", "git", "example.com", "2222", "/srv/r.git"])
        let scp = GitRemoteParts("git@github.com:o/r.git")
        XCTAssertEqual(scp.map { [$0.scheme, $0.user, $0.host, $0.port, $0.path] }, ["ssh", "git", "github.com", "", "o/r.git"])
        XCTAssertEqual(scp?.url, "git@github.com:o/r.git")
        let v6 = GitRemoteParts("ssh://me@[::1]:22/x")
        XCTAssertEqual(v6?.host, "[::1]")
        XCTAssertEqual(v6?.port, "22")
        for address in ["https://github.com/o/r", "ssh://me@[::1]:22/x", "git@host:p", "ssh://a@@b/c"] {
            XCTAssertEqual(GitRemoteParts(address)?.url, address, "shown parts put back are the address itself")
        }
        // Not shown exactly part by part: never offered.
        XCTAssertNil(GitRemoteParts("ssh://host:/p"))
        XCTAssertNil(GitRemoteParts("/local/path"))
        // No host: not usable (file:// only in DEBUG UI test runs with -codeTestRemotes).
        XCTAssertEqual(GitRemoteParts("ssh:///path")?.usable, false)
        XCTAssertEqual(GitRemoteParts("file:///tmp/x.git")?.usable, false)
        XCTAssertEqual(GitRemoteParts("ssh://git@example.com:2222/srv/r.git")?.usable, true)
    }

    func testUseRemoteStoresExactlyWhatWasShown() async throws {
        let (git, _, _) = try await model()
        let shown = GitRemote(name: "origin", url: "ssh://git@example.com:2222/srv/r.git", host: "example.com", kind: "ssh",
                              source: "repoConfig")
        git.askRemote = shown
        // A different remote than the one the sheet shows: nothing stored.
        git.useRemote(GitRemote(name: "origin", url: "ssh://git@evil.example:22/x", host: "evil.example", kind: "ssh",
                                source: "repoConfig"))
        XCTAssertTrue(git.storedRemotes.isEmpty)
        git.useRemote(shown)
        XCTAssertEqual(git.storedRemotes, ["origin": "ssh://git@example.com:2222/srv/r.git"])
        // An address with no host is never stored.
        let hostless = GitRemote(name: "up", url: "ssh:///srv/r.git", host: "", kind: "ssh", source: "repoConfig")
        git.askRemote = hostless
        git.useRemote(hostless)
        XCTAssertNil(git.storedRemotes["up"])
    }

    // MARK: Rulings 8 and 10: the Git tab's host-key sheet pins only the question on screen

    func testGitHostKeyTrustPinsOnlyTheShownQuestion() async throws {
        let (git, _, _) = try await model()
        let engine = StubMachineEngine()
        git.hostKeys = engine
        let shown = GitHostKeyQuestion.unknown(BuildMachineHostKey(host: "github.com", port: 22, fingerprint: "SHA256:" + String(repeating: "A", count: 43)))
        let other = GitHostKeyQuestion.unknown(BuildMachineHostKey(host: "github.com", port: 22, fingerprint: "SHA256:" + String(repeating: "B", count: 43)))
        git.hostKey = other
        await git.trustHostKey(shown)
        XCTAssertTrue(engine.calls.isEmpty, "a question that is no longer on screen pins nothing")
        XCTAssertEqual(git.hostKey, other, "the sheet shows the current question")
        git.hostKey = shown
        await git.trustHostKey(shown)
        XCTAssertEqual(engine.calls, ["trust github.com 22 SHA256:" + String(repeating: "A", count: 43)])
        XCTAssertNil(git.hostKey)
        XCTAssertEqual(git.notice?.kind, "hostKeyTrusted")
        // A changed key is never trusted; Forget pins nothing new.
        let changed = GitHostKeyQuestion.changed(host: "github.com", port: 22, expected: "SHA256:old", actual: "SHA256:new")
        git.hostKey = changed
        await git.trustHostKey(changed)
        XCTAssertEqual(engine.calls.count, 1)
        await git.forgetHostKey(changed)
        XCTAssertEqual(engine.calls.last, "forget github.com 22")
    }

    /// A git job's host-key failure carries what the person checks (not the shared decoder's bare case), and the words
    /// name a server, never a build machine.
    func testGitJobHostKeyFailureIsTheQuestion() {
        let detail = CodeFailureDetail(host: "github.com", port: 22, fingerprint: "SHA256:f")
        XCTAssertEqual(GitHostKeyQuestion(code: "hostKeyUnknown", detail: detail),
                       .unknown(BuildMachineHostKey(host: "github.com", port: 22, fingerprint: "SHA256:f")))
        XCTAssertNil(GitHostKeyQuestion(code: "hostKeyUnknown", detail: nil), "nothing to check without the detail")
        XCTAssertNil(GitHostKeyQuestion(code: "network", detail: detail))
        for question in [GitHostKeyQuestion.unknown(BuildMachineHostKey(host: "h", port: 22, fingerprint: "f")),
                         .changed(host: "h", port: 22, expected: "a", actual: "b")] {
            XCTAssertFalse(CodeGitMessages.hostKey(question).lowercased().contains("build machine"))
        }
    }

    // MARK: Ruling 7: SSH codes only for git, SSH and job answers

    func testSharedDecoderLeavesSSHCodesToGitAndJobs() {
        for code in ["hostKeyUnknown", "hostKeyChanged", "notMirror"] {
            let body = Data(#"{"code":"\#(code)","message":"m"}"#.utf8)
            let error = CodeNative.BridgeError(status: CodeNative.Status.invalid, body: body, revision: 0)
            let shared = CodeFailure.from(error) as? CodeFailure
            XCTAssertNotEqual(shared, CodeFailure.code(code), "\(code) is not decoded by the shared decoder")
            XCTAssertEqual(CodeFailure.fromGit(error) as? CodeFailure, CodeFailure.code(code))
            XCTAssertEqual(CodeFailure.job(CodeJobFailureBody(failure: code, detail: nil)), CodeFailure.code(code))
        }
    }

    // MARK: Ruling 9: leaving the tab never stops a tapped job

    func testOnlyClosingTheProjectStopsAJob() async throws {
        // The tab no longer has a way to cancel: the model's job stops only in `close`.
        let source = try String(contentsOf: Self.source("Code/Git/CodeGitTabView.swift"), encoding: .utf8)
        XCTAssertFalse(source.contains("cancelJobs"), "the tab cancels nothing on disappear")
        XCTAssertFalse(source.contains(".onDisappear"), "nothing runs when the tab goes away")
    }

    private static func source(_ rel: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(rel)
    }

    // MARK: Ruling 16: a local run's output never queues the main thread without bound

    func testOutputPumpBoundsWhatWaitsAndKeepsTheExitLast() async throws {
        final class Seen: @unchecked Sendable {
            var deliveries: [(Int, Bool)] = []
            var exit: Int?
            var exitAfter = 0
        }
        let seen = Seen()
        let pump = CodeRunOutputPump(deliver: { data, skipped in seen.deliveries.append((data.count, skipped)) },
                                     exited: { status in seen.exit = status; seen.exitAfter = seen.deliveries.count })
        let chunk = Data(repeating: 0x79, count: 4096)
        // 16 MiB printed while the main thread is busy (this test holds it until the producer ends).
        let producer = Thread {
            for _ in 0..<4096 { pump.output(chunk) }
            pump.exited(0)
        }
        producer.start()
        while !producer.isFinished { usleep(1000) }
        let end = Date().addingTimeInterval(20)
        while seen.exit == nil && Date() < end { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(seen.exit, 0)
        XCTAssertEqual(seen.exitAfter, seen.deliveries.count, "the exit comes after the last output")
        let total = seen.deliveries.reduce(0) { $0 + $1.0 }
        XCTAssertLessThanOrEqual(total, CodeRunOutputPump.cap, "at most the cap waited: the oldest went")
        XCTAssertTrue(seen.deliveries.contains { $0.1 }, "the terminal is told output was skipped")
        XCTAssertTrue(seen.deliveries.allSatisfy { $0.0 <= CodeRunOutputPump.chunk }, "each drain is bounded")
    }

    // MARK: Ruling 11: Run again compares the work folder too

    func testRunAgainIsOffWhenTheWorkFolderChanged() async throws {
        final class Box: @unchecked Sendable { var machines: [BuildMachine] = [] }
        let box = Box()
        box.machines = [BuildMachine(name: "Box", host: "10.0.0.1", port: 22, user: "me", workFolder: "~/a")]
        let run = CodeRunController(project: CodeProjectID(), title: "P", session: nil, guestRoot: nil,
                                    settings: CodeProjectSettingsStore(root: base), machines: { box.machines },
                                    save: {}, variables: { [:] }, prepareEngine: { false })
        let id = box.machines[0].id
        await run.run(CodeRunCommand(label: "m", command: "make test", target: .machine(id)), on: .machine(id))
        XCTAssertNil(run.againBlock())
        box.machines[0].workFolder = "~/b"
        XCTAssertEqual(run.againBlock(), .machineChanged, "another mirror is another place")
        box.machines[0].workFolder = "~/a"
        box.machines[0].user = "root"
        XCTAssertEqual(run.againBlock(), .machineChanged)
    }

    /// Ruling 18: a stop while the command was being started says it may still be running, never "Nothing ran".
    func testStopWhileStartingNeverSaysNothingRan() {
        let text = CodeRunMessages.message(.stoppedWhileStarting, machine: "Box")
        XCTAssertFalse(text.contains("Nothing ran"), text)
    }
}

/// 7a-M2: saving a machine with another host, port or account drops its stored "Connected".
@MainActor
final class CodeFixWaveAMachineTests: XCTestCase {
    func testChangedAddressDropsTheLastResult() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fixa-machines-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BuildMachineStore(root: root)
        var machine = BuildMachine(name: "Mac", host: "mac.local", port: 22, user: "me", workFolder: "~/b")
        try store.save(machine)
        store.recordTest(machine.id, passed: true)
        machine.name = "Renamed"
        try store.save(machine)
        XCTAssertEqual(store.lastTests[machine.id]?.passed, true, "a new name is the same connection")
        machine.host = "other.local"
        try store.save(machine)
        XCTAssertNil(store.lastTests[machine.id])
        XCTAssertNil(BuildMachineStore(root: root).lastTests[machine.id], "and on disk")
    }
}

/// 9b-M3: a Code run starts only in a project folder of Code's library (defence in depth under the confinement).
final class CodeFixWaveARunRootTests: XCTestCase {
    func testRunOutsideTheLibraryIsRefused() {
        for root in ["/", "/var/senko/shared", CodeProject.guestLibrary, CodeProject.guestLibrary + "..",
                     CodeProject.guestLibrary + "a/b", "/root"] {
            XCTAssertThrowsError(try SandboxKernel.shared.startCodeRun(
                runID: "fixa-root", projectRoot: root, home: "/root/x", command: "true", environment: [:],
                columns: 80, rows: 24, output: { _ in }, onExit: { _ in }), root)
        }
    }
}

/// 4a-M1: a redirect to the API's host name on another port is another server: the token goes no further.
final class CodeFixWaveAGitHubTests: XCTestCase {
    func testOnlyTheAPIOnItsOwnPortKeepsTheToken() {
        XCTAssertTrue(GitHubClient.isAPI(URL(string: "https://api.github.com/repos/o/r")!))
        XCTAssertTrue(GitHubClient.isAPI(URL(string: "https://API.github.com:443/x")!))
        XCTAssertFalse(GitHubClient.isAPI(URL(string: "https://api.github.com:8443/x")!))
        XCTAssertFalse(GitHubClient.isAPI(URL(string: "http://api.github.com/x")!))
        XCTAssertFalse(GitHubClient.isAPI(URL(string: "https://github.com/x")!))
    }
}
