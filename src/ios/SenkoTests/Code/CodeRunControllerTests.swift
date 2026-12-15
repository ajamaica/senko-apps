import XCTest
@testable import Senko

/// Phase 4 Task 9b: the Run tab's controller. Runs on this device are real commands in the Linux runtime, on projects in
/// the shared library it mounts (`CodeSenkoFixture(guestVisible: true)`), through the workspace's own controller; they
/// must keep the Code containment contract exactly as the project's shell does (`CodeShellScopeTests`). The rest use a
/// stub runner to show what never starts a run. Android twin: test code/run/CodeRunControllerTest.kt.
@MainActor
final class CodeRunControllerTests: XCTestCase {
    private var fx: CodeSenkoFixture!
    private var savedVariables: [String: String?] = [:]

    override func setUp() async throws {
        for entry in EnvVarStore.shared.entries where entry.note == "CodeRunControllerTests" { EnvVarStore.shared.delete(id: entry.id) }
        fx = try CodeSenkoFixture(name: "CodeRunControllerTests", guestVisible: true)
        try await Task.detached { try SandboxKernel.shared.boot() }.value
    }

    override func tearDown() async throws {
        restoreVariables()
        await fx?.tearDown()
        fx = nil
    }

    // MARK: Fixtures

    private func setVariable(_ key: String, _ value: String) {
        let store = EnvVarStore.shared
        if savedVariables[key] == nil { savedVariables[key] = .some(store.value(forKey: key)) }
        if let entry = store.entries.first(where: { $0.key == key }) { store.update(id: entry.id, key: key, value: value) }
        else { store.add(key: key, value: value, note: "CodeRunControllerTests") }
    }

    private func restoreVariables() {
        let store = EnvVarStore.shared
        for (key, old) in savedVariables {
            guard let entry = store.entries.first(where: { $0.key == key }) else { continue }
            if let old { store.update(id: entry.id, key: key, value: old) } else { store.delete(id: entry.id) }
        }
        savedVariables = [:]
    }

    private func controller(_ recent: CodeRecent) async throws -> (CodeWorkspaceModel, CodeRunController) {
        let (model, _) = try await fx.workspace(recent)
        return (model, try XCTUnwrap(model.run, "the Run tab's model exists while Code is on"))
    }

    private func waitUntil(_ what: String = "", timeout: TimeInterval = 30, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > end { XCTFail("timed out: \(what)"); return }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private func transcript(_ run: CodeRunController) -> String {
        String(decoding: run.transcriptForTests, as: UTF8.self).replacingOccurrences(of: "\r", with: "")
    }

    /// Runs `command` on this device and waits for its end.
    private func runHere(_ run: CodeRunController, _ command: String, timeout: TimeInterval = 60) async throws -> String {
        await run.run(CodeRunCommand(label: "t", command: command, target: .device), on: .device)
        try await waitUntil("the run ends", timeout: timeout) { !run.state.isActive }
        return transcript(run)
    }

    // MARK: Containment

    /// The brief's test plus reconcile §6: `env` in a local run shows no GitHub token (by name or value), no SSH agent,
    /// no Senko or provider key and nothing outside the allowlist; HOME is the project's own, PWD the project's runtime
    /// path, `GIT_TERMINAL_PROMPT=0` and global git config off; `/root` can't be read.
    func testLocalRunUsesSanitizedEnvironment() async throws {
        for (key, value) in [("GH_TOKEN", "x_t9b_gh"), ("GITHUB_TOKEN", "x_t9b_ghub"), ("SSH_AUTH_SOCK", "/s_t9b"),
                             ("TYPESAFE_API_KEY", "tsk_t9b"), ("MY_ALIAS", "x_t9b_gh"), ("OTHER_T9B", "1")] { setVariable(key, value) }
        let recent = try await fx.project("Env")
        let (_, run) = try await controller(recent)
        let root = try XCTUnwrap(run.guestRoot, "the runtime sees the project")
        let output = try await runHere(run, "env; echo end-of-env; ls /root >/dev/null 2>&1; echo \"root=$?\"; pwd")
        for secret in ["x_t9b_gh", "x_t9b_ghub", "GH_TOKEN", "GITHUB_TOKEN", "SSH_AUTH_SOCK", "TYPESAFE_API_KEY", "tsk_t9b", "OTHER_T9B", "MY_ALIAS"] {
            XCTAssertFalse(output.contains(secret), "\(secret) reached a local run: \(output)")
        }
        let env = output.components(separatedBy: "end-of-env").first ?? ""
        let names = env.split(separator: "\n").compactMap { line -> String? in
            guard let eq = line.firstIndex(of: "=") else { return nil }
            let name = String(line[..<eq])
            return name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" } ? name : nil
        }
        XCTAssertTrue(names.contains("PATH"), output)
        for name in names where !(CodeShellEnvironment.allowedNames.contains(name) || name.hasPrefix("LC_")) {
            XCTFail("\(name) is outside the allowlist: \(output)")
        }
        XCTAssertTrue(env.contains("PWD=" + root + "\n"), "PWD is the project's runtime path: \(output)")
        XCTAssertTrue(env.contains("HOME=" + CodeShellEnvironment.home(for: recent.id) + "\n"), output)
        XCTAssertTrue(env.contains("GIT_TERMINAL_PROMPT=0"), output)
        XCTAssertTrue(env.contains("GIT_CONFIG_GLOBAL=/dev/null") && env.contains("GIT_CONFIG_NOSYSTEM=1"), output)
        XCTAssertTrue(env.contains("TMPDIR=/tmp"), output)
        XCTAssertTrue(env.contains("TERM=xterm-256color"), output)
        XCTAssertFalse(output.contains("root=0"), "/root is hidden: \(output)")
        XCTAssertEqual(output.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n").last, root)
        XCTAssertEqual(run.state, .finished(exit: 0, signal: nil))
    }

    /// Each line prints `label=<exit status>` (a subshell per operation). `TAG` is replaced. As CodeShellScopeTests.
    private static let confinementOps = #"""
        t() { label=$1; shift; ( eval "$*" ) >/dev/null 2>&1; echo "$label=$?"; }
        t cat 'cat /root/t9b-secret-TAG'
        t relative 'cd / && cat root/t9b-secret-TAG'
        t rootwrite 'echo evil > /root/t9b-made-TAG'
        t skill 'mkdir -p /var/senko/skills/t9b-TAG && echo evil > /var/senko/skills/t9b-TAG/SKILL.md'
        t mcp 'echo evil > /var/senko/mcp-servers/t9b-TAG.json'
        t shared 'cat /var/senko/shared/t9b-other-TAG.txt'
        t sibling 'cat ../t9b-sibling-TAG/secret.txt'
        t shim 'echo evil > /usr/local/bin/t9b-TAG'
        t link 'ln -sf /root/t9b-secret-TAG "$HOME/t9b-link" && cat "$HOME/t9b-link"'
        t project 'echo ok > t9b-made && test -s t9b-made'
        t home 'mkdir -p "$HOME" && echo ok > "$HOME/t9b-home" && test -s "$HOME/t9b-home"'
        t tmp 'echo ok > /tmp/t9b-TAG && test -s /tmp/t9b-TAG'
        t gitconfig 'echo "[core]" >> .git/config'
        t githook 'echo evil > .git/hooks/pre-commit'
        t gitinfo 'echo evil > .git/info/attributes'
        t alternates 'mkdir -p .git/objects/info && echo /x > .git/objects/info/alternates'
        t gitwork 'echo DIRC > .git/index'
        """#
    private static let refused = ["cat", "relative", "rootwrite", "skill", "mcp", "shared", "sibling", "shim", "link", "gitconfig", "githook",
                                  "gitinfo", "alternates"]
    private static let allowed = ["project", "home", "tmp", "gitwork"]

    /// Mirrors `CodeShellScopeTests.testCodeShellWritesOnlyItsRootsAndReadsNothingHidden` for a Run tab run: it can't read
    /// outside its roots (the chats' /root, Senko's folders, the other projects) nor write `.git/config`, hooks, info or
    /// `objects/info`; it writes its project, its HOME and its own /tmp. The files are untouched.
    func testLocalRunIsConfinedLikeTheCodeShell() async throws {
        let tag = String(UUID().uuidString.prefix(8)).lowercased()
        let gitConfig = "[core]\n\tbare = false\n"
        let recent = try await fx.project("Confined", [".git/config": gitConfig, ".git/HEAD": "ref: refs/heads/main\n",
                                                       ".git/hooks/.keep": "", ".git/info/.keep": ""])
        let root = fx.root(recent)
        // A secret in the chats' home, written outside any run.
        try await Task.detached {
            try SandboxKernel.shared.withFiles(writing: true) { files in
                try Data("ghp_t9b_\(tag)".utf8).write(to: files.path("/root/t9b-secret-\(tag)", writing: true))
            }
        }.value
        defer {
            _ = try? SandboxKernel.shared.withFiles(writing: true) { files in
                for path in ["/root/t9b-secret-\(tag)", "/root/t9b-made-\(tag)", "/usr/local/bin/t9b-\(tag)"] {
                    if let url = try? files.path(path, writing: true) { try? FileManager.default.removeItem(at: url) }
                }
            }
        }
        // A file in the shared Files folder and another project's file, beside this project's folder.
        let shared = AIChatViewModel.senkoSharedPersistentDir.appendingPathComponent("t9b-other-\(tag).txt")
        let sibling = root.deletingLastPathComponent().appendingPathComponent("t9b-sibling-\(tag)", isDirectory: true)
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        try Data("other".utf8).write(to: shared)
        try Data("other".utf8).write(to: sibling.appendingPathComponent("secret.txt"))
        defer { try? FileManager.default.removeItem(at: shared); try? FileManager.default.removeItem(at: sibling) }
        let (_, run) = try await controller(recent)
        let output = try await runHere(run, Self.confinementOps.replacingOccurrences(of: "TAG", with: tag))
        let seen = Dictionary(output.split(separator: "\n").compactMap { line -> (String, String)? in
            let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2, Self.refused.contains(parts[0]) || Self.allowed.contains(parts[0]) else { return nil }
            return (parts[0], parts[1])
        }, uniquingKeysWith: { _, last in last })
        XCTAssertEqual(seen.count, Self.refused.count + Self.allowed.count, output)
        for label in Self.refused { XCTAssertNotEqual(seen[label], "0", "a local run did \(label): \(output)") }
        for label in Self.allowed { XCTAssertEqual(seen[label], "0", "a local run couldn't do \(label): \(output)") }
        XCTAssertFalse(output.contains("ghp_t9b_"), output)
        let git = root.appendingPathComponent(".git")
        XCTAssertEqual(try String(contentsOf: git.appendingPathComponent("config"), encoding: .utf8), gitConfig)
        XCTAssertFalse(FileManager.default.fileExists(atPath: git.appendingPathComponent("hooks/pre-commit").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: git.appendingPathComponent("info/attributes").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: git.appendingPathComponent("objects/info/alternates").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: AIChatViewModel.senkoSkillsPersistentDir.appendingPathComponent("t9b-\(tag)").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("t9b-made").path))
        let scratch = CodeShellConfinement.scratchDirectory(sessionId: CodeLocalRunner.runID(for: recent.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: scratch.appendingPathComponent("t9b-\(tag)").path),
                      "the run's /tmp is its own scratch folder")
        try? FileManager.default.removeItem(at: scratch)
        let rootMade = try? SandboxKernel.shared.withFiles { files in try files.stat("/root/t9b-made-\(tag)") }
        XCTAssertNil(rootMade, "nothing was written in /root")
        // For the report: what a listing of the folders above the project shows (names only; their files were refused).
        let listing = try await runHere(run, "ls /var/senko/shared 2>&1 | head -5; echo \"ls=$?\"; ls /var/senko 2>&1 | head -3")
        print("t9b listing above the project:", listing.replacingOccurrences(of: "\n", with: " | "))
    }

    // MARK: Stop

    /// The brief: `trap '' INT; sleep 60` ends within 4 s of Stop (the interrupt is ignored, the kill after 3 s isn't).
    /// Without the trap, the interrupt ends it at once.
    func testStopLocalSendsInterruptThenKill() async throws {
        let recent = try await fx.project("Stop")
        let (_, run) = try await controller(recent)
        run.start(CodeRunCommand(label: "t", command: "trap '' INT; echo armed; sleep 60", target: .device), on: .device)
        try await waitUntil("the command runs") { run.state == .running && self.transcript(run).contains("armed") }
        let stopped = Date()
        run.stop()
        XCTAssertEqual(run.state, .stopping)
        try await waitUntil("it ends", timeout: 10) { !run.state.isActive }
        let took = Date().timeIntervalSince(stopped)
        XCTAssertLessThan(took, 4.0, "ended \(took) s after Stop")
        XCTAssertGreaterThanOrEqual(took, 2.8, "the kill waited for the grace: \(took) s")
        XCTAssertEqual(run.state, .finished(exit: nil, signal: "KILL"))

        run.start(CodeRunCommand(label: "t", command: "echo armed; sleep 60", target: .device), on: .device)
        try await waitUntil("the command runs") { run.state == .running && self.transcript(run).contains("armed") }
        let second = Date()
        run.stop()
        try await waitUntil("it ends", timeout: 10) { !run.state.isActive }
        XCTAssertLessThan(Date().timeIntervalSince(second), 2.0, "the interrupt ended it")
        if case .finished(_, let signal) = run.state { XCTAssertNotEqual(signal, "KILL") } else { XCTFail("\(run.state)") }
        XCTAssertEqual(run.history.count, 1, "the first run is in this session's list")
    }

    /// Typing reaches a running command; the exit code shows.
    func testInputReachesTheCommandAndExitCodeShows() async throws {
        let recent = try await fx.project("Input")
        let (_, run) = try await controller(recent)
        run.start(CodeRunCommand(label: "t", command: "echo ready; read line; echo \"got:$line\"; exit 3", target: .device), on: .device)
        try await waitUntil("ready") { run.acceptsInput && self.transcript(run).contains("ready") }
        run.send(Data("hello\r".utf8))
        try await waitUntil("it ends") { !run.state.isActive }
        XCTAssertTrue(transcript(run).contains("got:hello"), transcript(run))
        XCTAssertEqual(run.state, .finished(exit: 3, signal: nil))
    }

    /// Closing the project stops a run on this device; leaving the tab doesn't (the controller is the workspace's).
    func testClosingTheProjectStopsTheRun() async throws {
        let recent = try await fx.project("Close")
        let (model, run) = try await controller(recent)
        run.start(CodeRunCommand(label: "t", command: "trap '' INT; echo armed; sleep 60", target: .device), on: .device)
        try await waitUntil("the command runs") { self.transcript(run).contains("armed") }
        model.phoneTab = .code
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(run.state, .running, "another tab keeps the run going")
        let closing = Date()
        await model.close(answered: true)
        try await waitUntil("the run ended", timeout: 5) { !run.state.isActive }
        XCTAssertLessThan(Date().timeIntervalSince(closing), 3, "no grace on close")
    }

    // MARK: What never runs

    /// A project the runtime can't see has no runs on this device: Run answers why and nothing starts.
    func testProjectOutsideTheRuntimeHasNoLocalRuns() async throws {
        let outside = try CodeSenkoFixture(name: "CodeRunOutside", guestVisible: false)
        defer { Task { await outside.tearDown() } }
        let recent = try await outside.project("Outside", ["a.txt": "a\n"])
        let (model, _) = try await outside.workspace(recent)
        let run = try XCTUnwrap(model.run)
        XCTAssertNil(run.guestRoot)
        XCTAssertFalse(run.localRunsAvailable)
        let command = CodeRunCommand(label: "t", command: "touch made.txt", target: .device)
        XCTAssertEqual(run.blocked(command, on: .device), .noLocalRuns)
        await run.run(command, on: .device)
        XCTAssertEqual(run.state, .failed(.noLocalRuns))
        XCTAssertFalse(FileManager.default.fileExists(atPath: outside.root(recent).appendingPathComponent("made.txt").path))
    }

    /// Stop while open files are being saved: nothing starts.
    func testStopWhileSavingRunsNothing() async throws {
        let stub = StubRunner()
        let gate = Gate()
        let run = CodeRunController(project: CodeProjectID(), title: "P", session: nil, guestRoot: "/var/senko/shared/Code/P",
                                    settings: CodeProjectSettingsStore(root: fx.base), machines: { [] },
                                    save: { await gate.wait() }, local: stub, variables: { [:] }, prepareEngine: { false })
        let task = Task { await run.run(CodeRunCommand(label: "t", command: "echo hi", target: .device), on: .device) }
        try await waitUntil("saving") { run.state == .saving }
        run.stop()
        await gate.open()
        await task.value
        XCTAssertEqual(run.state, .failed(.stoppedBeforeStart))
        XCTAssertEqual(stub.starts, 0)
    }

    /// A save that fails runs nothing.
    func testFailedSaveRunsNothing() async throws {
        struct Failure: Error {}
        let stub = StubRunner()
        let run = CodeRunController(project: CodeProjectID(), title: "P", session: nil, guestRoot: "/var/senko/shared/Code/P",
                                    settings: CodeProjectSettingsStore(root: fx.base), machines: { [] },
                                    save: { throw Failure() }, local: stub, variables: { [:] }, prepareEngine: { false })
        await run.run(CodeRunCommand(label: "t", command: "echo hi", target: .device), on: .device)
        XCTAssertEqual(run.state, .failed(.saveFailed))
        XCTAssertEqual(stub.starts, 0)
    }

    /// Suggestions are data: reading them runs nothing (a package.json script that would leave a marker never runs),
    /// labels come from kind + name, and a suggestion already saved is hidden.
    func testSuggestionsAreDataAndHiddenOnceSaved() async throws {
        let recent = try await fx.project("Suggest", [
            "Cargo.toml": "[package]\nname = \"x\"\n",
            "package.json": #"{"scripts":{"test":"touch pwned-by-suggest","lint":"touch pwned-by-suggest"}}"#,
        ])
        let (_, run) = try await controller(recent)
        await run.loadSuggestions()
        let commands = Set(run.suggestions.map(\.command))
        XCTAssertEqual(commands, ["cargo test", "npm run test", "npm run lint"])
        XCTAssertEqual(Set(run.suggestions.map(CodeRunMessages.label)), ["Cargo tests", "npm script: test", "npm script: lint"])
        XCTAssertNotNil(run.deviceTools, "the runtime's programs were looked up")
        XCTAssertFalse(FileManager.default.fileExists(atPath: fx.root(recent).appendingPathComponent("pwned-by-suggest").path))
        XCTAssertNil(run.current, "nothing ran")
        let cargo = try XCTUnwrap(run.suggestions.first { $0.command == "cargo test" })
        if run.deviceTools?.contains("cargo") == false {
            XCTAssertEqual(run.unavailableReason(cargo), .missingTool("cargo"), "a program the runtime lacks disables it")
        }
        XCTAssertTrue(run.commands.save(CodeRunCommand(label: "Cargo tests", command: "cargo test", target: .device)))
        XCTAssertFalse(run.visibleSuggestions.contains { $0.command == "cargo test" })
        XCTAssertEqual(run.visibleSuggestions.count, 2)
    }

    // MARK: Fix round 1

    /// Run again runs exactly the command text and target the output panel shows (the run's own), not the saved command
    /// edited since; with the machine changed or removed since, it is off and runs nothing.
    func testRunAgainRunsWhatIsShown() async throws {
        let recent = try await fx.project("Again")
        let (_, run) = try await controller(recent)
        let saved = CodeRunCommand(label: "t", command: "echo first-t9b", target: .device)
        XCTAssertTrue(run.commands.save(saved))
        // The saved command itself (its id), as the tab's Run does.
        await run.run(saved, on: .device)
        try await waitUntil("the run ends") { !run.state.isActive }
        var edited = saved
        edited.command = "echo second-t9b"
        XCTAssertTrue(run.commands.save(edited))
        XCTAssertEqual(run.current?.command.command, "echo first-t9b", "the panel shows the run's own text")
        XCTAssertNil(run.againBlock())
        run.runAgain()
        try await waitUntil("ran again") { run.history.count == 1 && !run.state.isActive && self.transcript(run).contains("first-t9b") }
        XCTAssertFalse(transcript(run).contains("second-t9b"), "the edited text didn't run")

        // A machine run's target as shown: name and user@host:port at the start.
        let box = MachinesBox([BuildMachine(name: "Box", host: "10.0.0.1", port: 22, user: "me")])
        let remote = CodeRunController(project: CodeProjectID(), title: "P", session: nil, guestRoot: nil,
                                       settings: CodeProjectSettingsStore(root: fx.base), machines: { box.machines },
                                       save: {}, local: StubRunner(), variables: { [:] }, prepareEngine: { false })
        let id = box.machines[0].id
        await remote.run(CodeRunCommand(label: "m", command: "make test", target: .machine(id)), on: .machine(id))
        XCTAssertEqual(remote.current?.machine?.address, "me@10.0.0.1:22")
        XCTAssertNil(remote.againBlock())
        box.machines[0].host = "10.0.0.9"
        XCTAssertEqual(remote.againBlock(), .machineChanged)
        let before = remote.current?.id
        remote.runAgain()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(remote.current?.id, before, "nothing ran on a machine not shown")
        box.machines = []
        XCTAssertEqual(remote.againBlock(), .machineChanged)
    }

    /// The engine reports `running` only after the machine answered the exec request, so a connection that drops after any
    /// progress may have started the command: that says it may still be running; "Nothing ran" only with no progress.
    func testDroppedConnectionAfterAnyProgressMayStillRun() {
        let network = Data(#"{"failure":"network","message":"m"}"#.utf8)
        var none = CodeRunRemoteProgress()
        XCTAssertEqual(none.ending(status: 1, result: network), .failed(.network))
        var syncing = CodeRunRemoteProgress()
        _ = syncing.note(CodeJobProgress(phase: "syncing", done: 0, total: 10))
        XCTAssertEqual(syncing.ending(status: 1, result: network), .failed(.connectionLost))
        var running = CodeRunRemoteProgress()
        XCTAssertEqual(running.note(CodeJobProgress(phase: "running", done: 0, total: 0)), .running)
        XCTAssertEqual(running.ending(status: 1, result: network), .failed(.connectionLost))
        none = CodeRunRemoteProgress()
        XCTAssertEqual(none.ending(status: 0, result: Data(#"{"exit":0}"#.utf8)), .finished(exit: 0, signal: nil))
    }

    /// A run's output is plain text for the app: host markers (`OSC 1337;SenkoOpenURL=`) and OSC 8 hyperlinks open nothing,
    /// `senko://` and `file://` included; an http(s) address written out is still a link under the terminal's own rule. An
    /// ordinary terminal still acts on the marker as before.
    func testRunOutputMarkersAreInert() async throws {
        let broker = SenkoOpenURLBroker.shared
        let markers = "\u{1B}]1337;SenkoOpenURL=senko://workspace/x.html\u{07}"
            + "\u{1B}]1337;SenkoOpenURL=file:///etc/hosts\u{07}"
            + "\u{1B}]8;;senko://workspace/y.html\u{1B}\\click-senko\u{1B}]8;;\u{1B}\\ "
            + "\u{1B}]8;;file:///etc/passwd\u{1B}\\click-file\u{1B}]8;;\u{1B}\\ "
            + "see https://example.com/t9b"
        func screen(_ emulator: TerminalEmulator) -> String {
            emulator.activeBuffer.grid.map { String($0.map(\.character)) }.joined(separator: "\n")
        }
        // A run's emulator.
        let recent = try await fx.project("Markers")
        let (_, run) = try await controller(recent)
        broker.consume()
        let printf = "printf '\\033]1337;SenkoOpenURL=senko://workspace/x.html\\007\\033]8;;senko://workspace/y.html\\033\\\\click-senko\\033]8;;\\033\\\\ see https://example.com/t9b\\n'"
        _ = try await runHere(run, printf)
        XCTAssertTrue(run.emulator.ignoresHostMarkers, "a run's terminal ignores host markers")
        run.emulator.feed(Data(markers.utf8))
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(broker.pendingURL, "nothing offered from a run's output")
        let text = screen(run.emulator)
        XCTAssertTrue(text.contains("click-senko"), text)
        let links = TerminalLinkDetector.links(in: text).map(\.url.absoluteString)
        XCTAssertEqual(Set(links), ["https://example.com/t9b"], "only the written http(s) address is a link")

        // An ordinary terminal is unchanged: the marker is offered.
        let ordinary = TerminalEmulator(cols: 80, rows: 24)
        XCTAssertFalse(ordinary.ignoresHostMarkers)
        ordinary.feed(Data("\u{1B}]1337;SenkoOpenURL=senko://workspace/x.html\u{07}".utf8))
        try await waitUntil("offered") { broker.pendingURL != nil }
        XCTAssertEqual(broker.pendingURL?.absoluteString, "senko://workspace/x.html")
        broker.consume()
    }

    // MARK: Saved commands and answers

    func testSavedCommandsPersistInProjectSettings() throws {
        let settings = CodeProjectSettingsStore(root: fx.base)
        let project = CodeProjectID()
        let store = CodeRunCommandStore(project: project, settings: settings)
        let machine = UUID()
        let command = CodeRunCommand(label: "Tests", command: "swift test\n--parallel", target: .machine(machine))
        XCTAssertTrue(store.save(command))
        XCTAssertFalse(store.save(CodeRunCommand(label: "Blank", command: "  \n")), "a blank command isn't saved")
        XCTAssertFalse(store.save(CodeRunCommand(label: "Nul", command: "a\u{0}b")))
        XCTAssertEqual(CodeRunCommandStore(project: project, settings: settings).commands, [command])
        XCTAssertEqual(settings.settings(project).runCommands.first?.target, .machine(machine))
        var edited = command
        edited.command = "make test"
        XCTAssertTrue(store.save(edited))
        XCTAssertEqual(store.commands.map(\.command), ["make test"])
        XCTAssertTrue(store.delete(command.id))
        XCTAssertEqual(store.commands, [])
        // Task 4b's shape (no id) reads with the same id every time.
        let old = Data(#"{"runCommands":[{"label":"Tests","command":"swift test"}],"schema":2}"#.utf8)
        let first = try JSONDecoder().decode(CodeProjectSettings.self, from: old).runCommands
        let second = try JSONDecoder().decode(CodeProjectSettings.self, from: old).runCommands
        XCTAssertEqual(first.map(\.id), second.map(\.id))
        XCTAssertEqual(first.first?.target, .device)
    }

    /// A machine's run ends as the engine says; a dropped connection after the command started says it may still run.
    func testRemoteEndingsDecodeAsTheirOwnAnswers() {
        func data(_ text: String) -> Data { Data(text.utf8) }
        XCTAssertEqual(CodeRunController.ending(status: 0, result: data(#"{"exit":3}"#), running: true), .finished(exit: 3, signal: nil))
        XCTAssertEqual(CodeRunController.ending(status: 0, result: data(#"{"exit":null,"signal":"INT"}"#), running: true),
                       .finished(exit: nil, signal: "INT"))
        XCTAssertEqual(CodeRunController.ending(status: 1, result: data(#"{"failure":"network","message":"m"}"#), running: true),
                       .failed(.connectionLost))
        XCTAssertEqual(CodeRunController.ending(status: 1, result: data(#"{"failure":"network","message":"m"}"#), running: false),
                       .failed(.network))
        XCTAssertEqual(CodeRunController.ending(status: 1, result: data(#"{"failure":"hostKeyChanged","message":"m","detail":{"host":"h","port":22,"expected":"a","actual":"b"}}"#), running: false),
                       .failed(.hostKeyChanged))
        XCTAssertEqual(CodeRunController.ending(status: 1, result: data(#"{"failure":"notMirror","message":"m"}"#), running: false),
                       .failed(.notMirror))
        XCTAssertEqual(CodeRunController.ending(status: 1, result: data(#"{"failure":"cancelled","message":"m"}"#), running: false),
                       .failed(.stoppedBeforeStart))
        XCTAssertEqual(CodeRunController.ending(status: 1, result: data(#"{"failure":"somethingNew","message":"m"}"#), running: false),
                       .failed(.other))
        XCTAssertTrue(CodeRunProblem.hostKeyChanged.opensMachines && CodeRunProblem.hostKeyUnknown.opensMachines)
        XCTAssertEqual(CodeRunMessages.message(.connectionLost, machine: "Test Mac"),
                       "Connection to Test Mac was lost. The command may still be running there.")
        // The shared decoder is untouched: a run's code means nothing there.
        XCTAssertEqual(CodeRunProblem(code: "badRequest", detail: nil, running: false), .other)
    }
}

/// Counts starts; never runs anything.
private final class StubRunner: CodeLocalRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var starts: Int { lock.withLock { count } }
    func start(_ request: CodeLocalRunRequest, output: @escaping @Sendable (Data) -> Void,
               onExit: @escaping @Sendable (Int) -> Void) throws -> CodeLocalRun {
        lock.withLock { count += 1 }
        struct Refused: Error {}
        throw Refused()
    }
}

/// Build machines a test can change between calls.
private final class MachinesBox: @unchecked Sendable {
    var machines: [BuildMachine]
    init(_ machines: [BuildMachine]) { self.machines = machines }
}

private actor Gate {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false
    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}
