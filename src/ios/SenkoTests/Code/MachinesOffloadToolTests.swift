import XCTest
@testable import Senko

/// `senko-machines` in an ordinary chat: it lists the person's build machines and gives the public key without asking;
/// every add, change, removal and command shows a sheet and does nothing without a yes, every time; a run is exactly the
/// shown command on the shown machine; a host key is never trusted from here. Android twin:
/// test/…/code/MachinesOffloadHandlerTest.kt.
@MainActor
final class MachinesOffloadToolTests: XCTestCase {
    private var base: URL!
    private var store: BuildMachineStore!
    private var engine: StubMachineEngine!
    private var runner: StubRunner!
    private var saved: MachinesOffloadBridge.Environment!
    /// The sheets shown, and the answers they get in order (none left: declined).
    private var cards: [ActionConfirmation] = []
    private var answers: [BrowserConfirmationAnswer] = []
    private var level = OffloadPermissionLevel.bypass
    private var foreground = true
    private var deleted: [UUID] = []
    /// Run while a sheet is up, before its answer.
    private var whileAsked: (() -> Void)?

    final class StubRunner: BuildMachineRunner, @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [(BuildMachine, String)] = []
        var runs: [(machine: BuildMachine, command: String)] { lock.withLock { seen.map { ($0.0, $0.1) } } }
        var end: BuildMachineRunEnd = .finished(exit: 0, signal: nil)
        var output = Data()
        func run(_ machine: BuildMachine, command: String, stopped: @escaping @Sendable () -> Bool) async -> (BuildMachineRunEnd, Data) {
            lock.withLock { seen.append((machine, command)) }
            return (end, output)
        }
    }

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("MachinesOffloadToolTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        store = BuildMachineStore(root: base)
        engine = StubMachineEngine()
        runner = StubRunner()
        saved = MachinesOffloadBridge.environment
        MachinesOffloadBridge.environment = MachinesOffloadBridge.Environment(
            store: { [unowned self] in store }, engine: engine, runner: runner, ensureKey: {}, comment: { "senko-test" },
            confirm: { [unowned self] card in
                cards.append(card)
                whileAsked?()
                return answers.isEmpty ? .declined : answers.removeFirst()
            },
            isForeground: { [unowned self] in foreground }, level: { [unowned self] in level },
            delete: { [unowned self] id in deleted.append(id); store.delete(id) })
    }

    override func tearDown() async throws {
        MachinesOffloadBridge.environment = saved
        try? FileManager.default.removeItem(at: base)
    }

    private func call(_ args: String...) async -> (exit: Int?, ok: Bool?, code: String?, data: [String: Any]?, message: String?) {
        let result = await MachinesOffloadBridge.execute(args)
        let body = result["json"] as? [String: Any]
        let error = body?["error"] as? [String: Any]
        return ((result["exit"] as? NSNumber)?.intValue, body?["ok"] as? Bool, error?["code"] as? String,
                body?["data"] as? [String: Any], error?["message"] as? String)
    }

    @discardableResult
    private func mac(_ name: String = "Studio Mac") throws -> BuildMachine {
        let machine = BuildMachine(name: name, host: "studio.local", user: "ana")
        try store.save(machine)
        return machine
    }

    // MARK: Reading

    func testListAndKeyNeverAsk() async throws {
        try mac()
        let list = await call("list")
        XCTAssertEqual(list.exit, 0)
        let rows = try XCTUnwrap(list.data?["machines"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0]["name"] as? String, "Studio Mac")
        XCTAssertEqual(rows[0]["address"] as? String, "ana@studio.local:22")
        XCTAssertEqual(rows[0]["workFolder"] as? String, "~/senko-builds")
        let key = await call("key")
        XCTAssertEqual(key.data?["publicKey"] as? String, StubMachineEngine.openssh)
        XCTAssertEqual(key.data?["fingerprint"] as? String, "SHA256:device")
        XCTAssertTrue(cards.isEmpty)
    }

    func testHelpAndBadArguments() async throws {
        let help = await MachinesOffloadBridge.execute(["--help"])
        XCTAssertEqual(help["help"] as? String, MachinesAgentTool.help)
        XCTAssertTrue(MachinesOffloadBridge.wantsHelp([]))
        XCTAssertFalse(MachinesOffloadBridge.wantsHelp(["run", "m", "--command", "--help"]), "a command can be --help")
        for args in [["list", "x"], ["nope"], ["add", "--name", "a"], ["update", "Studio Mac"], ["run", "Studio Mac"]] {
            let result = await MachinesOffloadBridge.execute(args)
            let code = ((result["json"] as? [String: Any])?["error"] as? [String: Any])?["code"] as? String
            XCTAssertTrue(["invalid_args", "not_found"].contains(code ?? ""), "\(args): \(code ?? "nil")")
        }
        XCTAssertTrue(cards.isEmpty)
    }

    func testTurnedOffRefusesEverything() async throws {
        try mac()
        level = .notAllowed
        for args in [["list"], ["key"], ["run", "Studio Mac", "--command", "ls"]] {
            let result = await MachinesOffloadBridge.execute(args)
            XCTAssertEqual((result["exit"] as? NSNumber)?.intValue, 4, "\(args)")
        }
        XCTAssertTrue(cards.isEmpty)
        XCTAssertTrue(runner.runs.isEmpty)
    }

    // MARK: Setting up

    func testAddAsksAndSavesOnlyOnYes() async throws {
        var out = await call("add", "--name", "Studio Mac", "--host", "studio.local", "--user", "ana")
        XCTAssertEqual(out.code, "declined")
        XCTAssertEqual(out.exit, 4)
        XCTAssertTrue(store.machines.isEmpty)
        XCTAssertEqual(cards.count, 1)
        XCTAssertEqual(cards[0].subject, "Studio Mac")
        XCTAssertEqual(cards[0].code, "Studio Mac\nana@studio.local:22\n~/senko-builds", "the sheet shows what would be saved")

        answers = [.allowed]
        out = await call("add", "--name", "Studio Mac", "--host", "studio.local", "--user", "ana", "--port", "2222", "--folder", "/srv/builds")
        XCTAssertEqual(out.data?["status"] as? String, "added")
        XCTAssertEqual(store.machines.map(\.address), ["ana@studio.local:2222"])
        XCTAssertEqual(store.machines.first?.workFolder, "/srv/builds")
        XCTAssertNotNil(out.data?["next"], "the chat is told the host key is the person's to check")
        XCTAssertFalse(engine.calls.contains { $0.hasPrefix("trust") })

        answers = [.allowed]
        out = await call("add", "--name", "Studio Mac", "--host", "other.local", "--user", "ana")
        XCTAssertEqual(out.code, "invalid_args", "names are how the chat tells machines apart")
        XCTAssertEqual(cards.count, 2, "a refused add shows no sheet")
    }

    func testAddRefusesWhatSettingsRefuses() async throws {
        answers = [.allowed, .allowed, .allowed]
        for (flags, word) in [(["--host", "ana@studio.local"], "host"), (["--host", "-oProxyCommand=sh"], "host"),
                              (["--host", "studio.local", "--folder", "~"], "folder"), (["--host", "studio.local", "--port", "0"], "port")] {
            let result = await MachinesOffloadBridge.execute(["add", "--name", "M", "--user", "ana"] + flags)
            let error = (result["json"] as? [String: Any])?["error"] as? [String: Any]
            XCTAssertEqual(error?["code"] as? String, "invalid_args", "\(flags)")
            XCTAssertTrue((error?["message"] as? String ?? "").contains(word), "\(flags)")
        }
        XCTAssertTrue(store.machines.isEmpty)
        XCTAssertTrue(cards.isEmpty, "nothing invalid is ever put to the person")
    }

    func testUpdateAndRemoveAskEveryTime() async throws {
        let machine = try mac()
        store.recordTest(machine.id, passed: true)
        var out = await call("update", "Studio Mac", "--host", "studio2.local")
        XCTAssertEqual(out.code, "declined")
        XCTAssertEqual(store.machine(machine.id)?.host, "studio.local")
        answers = [.allowed]
        out = await call("update", "studio mac", "--host", "studio2.local", "--name", "Studio")
        XCTAssertEqual(out.data?["status"] as? String, "updated")
        XCTAssertEqual(store.machine(machine.id)?.address, "ana@studio2.local:22")
        XCTAssertEqual(cards.last?.subject, "Studio Mac → Studio")
        XCTAssertNil(store.lastTests[machine.id], "another address was never tested")
        out = await call("update", "Studio", "--host", "studio2.local")
        XCTAssertEqual(out.data?["status"] as? String, "unchanged")
        XCTAssertEqual(cards.count, 2)

        out = await call("remove", "Studio")
        XCTAssertEqual(out.code, "declined")
        XCTAssertEqual(store.machines.count, 1)
        answers = [.allowed]
        out = await call("remove", "Studio")
        XCTAssertEqual(out.data?["status"] as? String, "removed")
        XCTAssertEqual(deleted, [machine.id])
        XCTAssertTrue(store.machines.isEmpty)
        XCTAssertEqual(cards.count, 4)
    }

    // MARK: Testing and running

    func testTestNeverTrustsAHostKey() async throws {
        let machine = try mac()
        engine.tests = [.hostKeyUnknown(BuildMachineHostKey(host: "studio.local", port: 22, fingerprint: "SHA256:x")),
                        .hostKeyChanged(host: "studio.local", port: 22, expected: "SHA256:a", actual: "SHA256:b"),
                        .connected(uname: "Darwin studio 27.0", workFolder: "/Users/ana/senko-builds"), .failed(.auth)]
        var out = await call("test", "Studio Mac")
        XCTAssertEqual(out.code, "host_key_unknown")
        XCTAssertTrue(out.message?.contains("senko://settings/build-machines") == true)
        XCTAssertFalse(out.message?.contains("SHA256:x") == true, "the fingerprint is the person's to read, in Settings")
        out = await call("test", "Studio Mac")
        XCTAssertEqual(out.code, "host_key_changed")
        out = await call("test", "Studio Mac")
        XCTAssertEqual(out.data?["status"] as? String, "connected")
        XCTAssertEqual(store.lastTests[machine.id]?.passed, true)
        out = await call("test", "Studio Mac")
        XCTAssertEqual(out.code, "auth")
        XCTAssertEqual(store.lastTests[machine.id]?.passed, false)
        XCTAssertFalse(engine.calls.contains { $0.hasPrefix("trust") || $0.hasPrefix("forget") })
        XCTAssertTrue(cards.isEmpty)
    }

    func testRunAsksEveryTimeAndRunsWhatWasShown() async throws {
        let machine = try mac()
        var out = await call("run", "Studio Mac", "--command", "make test")
        XCTAssertEqual(out.code, "declined")
        XCTAssertTrue(runner.runs.isEmpty)
        let card = try XCTUnwrap(cards.first)
        XCTAssertEqual(card.subject, "Studio Mac")
        XCTAssertEqual(card.detail, "ana@studio.local:22 · ~/senko-builds")
        XCTAssertEqual(card.code, "make test")

        answers = [.unanswered]
        out = await call("run", "Studio Mac", "--command", "make test")
        XCTAssertEqual(out.code, "declined", "no answer is a no")
        XCTAssertTrue(runner.runs.isEmpty)

        runner.end = .finished(exit: 2, signal: nil)
        runner.output = Data("\u{1B}[31mone\u{1B}[0m\r\ntwo\r\n\u{1B}]0;title\u{07}".utf8)
        answers = [.allowed, .allowed]
        out = await call("run", "Studio Mac", "--command", "make test")
        XCTAssertEqual(out.exit, 0)
        XCTAssertEqual(out.data?["exitCode"] as? Int, 2)
        XCTAssertEqual(out.data?["output"] as? String, "one\ntwo")
        XCTAssertEqual(runner.runs.count, 1)
        XCTAssertEqual(runner.runs[0].machine, machine)
        XCTAssertEqual(runner.runs[0].command, "make test")
        out = await call("run", "Studio Mac", "--command", "make test")
        XCTAssertEqual(cards.count, 4, "the same command asks again")
        XCTAssertEqual(runner.runs.count, 2)
    }

    func testRunStopsWhenTheMachineOrAKeyChangedUnderTheSheet() async throws {
        let machine = try mac()
        answers = [.allowed]
        whileAsked = { [unowned self] in
            var moved = machine
            moved.host = "elsewhere.example"
            try? store.save(moved)
        }
        var out = await call("run", "Studio Mac", "--command", "make")
        XCTAssertEqual(out.code, "conflict")
        answers = [.allowed]
        whileAsked = { BuildMachineStore.hostKeysChanged() }
        out = await call("run", "Studio Mac", "--command", "make")
        XCTAssertEqual(out.code, "conflict")
        XCTAssertTrue(runner.runs.isEmpty)
    }

    func testRunRefusals() async throws {
        try mac()
        answers = [.allowed, .allowed, .allowed]
        var out = await call("run", "Studio Mac", "--command", String(repeating: "a", count: MachinesOffloadBridge.maxCommandCharacters + 1))
        XCTAssertEqual(out.code, "invalid_args")
        out = await call("run", "Studio Mac", "--command", "  ")
        XCTAssertEqual(out.code, "invalid_args")
        out = await call("run", "Other", "--command", "ls")
        XCTAssertEqual(out.code, "not_found")
        foreground = false
        out = await call("run", "Studio Mac", "--command", "ls")
        XCTAssertEqual(out.code, "busy", "nobody can be asked in the background")
        XCTAssertTrue(cards.isEmpty)
        foreground = true
        runner.end = .hostKey(changed: false)
        out = await call("run", "Studio Mac", "--command", "ls")
        XCTAssertEqual(out.code, "host_key_unknown")
        runner.end = .failed(.network)
        out = await call("run", "Studio Mac", "--command", "ls")
        XCTAssertEqual(out.code, "network")
        XCTAssertTrue(out.message?.contains("Nothing ran") == true)
        runner.end = .stopped(timedOut: true)
        out = await call("run", "Studio Mac", "--command", "ls")
        XCTAssertEqual(out.code, "timeout")
    }

    func testTailKeepsTheLastLines() {
        let lines = (1...60).map { "line \($0)" }.joined(separator: "\r\n") + "\r\n\r\n"
        let tail = MachinesOffloadBridge.tail(Data(lines.utf8))
        XCTAssertEqual(tail.components(separatedBy: "\n").count, MachinesOffloadBridge.tailLines)
        XCTAssertTrue(tail.hasSuffix("line 60"))
        XCTAssertTrue(tail.hasPrefix("line 21"))
    }
}
