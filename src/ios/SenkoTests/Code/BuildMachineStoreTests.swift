import XCTest
@testable import Senko

/// Settings › Build machines (Phase 4 Task 7a): the machines' rules and their file in Code's app data, and the screen's
/// model against a stubbed engine: a first connection shows the host's fingerprint and pins it only on Trust, a changed
/// key never offers Trust, and Copy copies the public key's line and nothing else. Android twin:
/// test code/run/BuildMachineStoreTest.kt.
@MainActor
final class BuildMachineStoreTests: XCTestCase {
    nonisolated(unsafe) private var base: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("BuildMachineStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    private func machine(name: String = "Mac mini", host: String = "mac.local", port: Int = 22, user: String = "me",
                         workFolder: String = "~/senko-builds") -> BuildMachine {
        BuildMachine(id: UUID(), name: name, host: host, port: port, user: user, workFolder: workFolder)
    }

    // MARK: Rules

    func testValidateWorkFolder() {
        let store = BuildMachineStore(root: base)
        for unsafe in ["/", "~", "~/", "$HOME", "relative/x", "", "/.", "~/./", "/a/../b", "~/..", "/a\u{0}b", "~/a\nb"] {
            XCTAssertEqual(store.validate(machine(workFolder: unsafe)), [.workFolderUnsafe], unsafe)
        }
        for safe in ["~/senko-builds", "/Users/me/builds", "~/a/./b", "/srv/build machines"] {
            XCTAssertEqual(store.validate(machine(workFolder: safe)), [], safe)
        }
        XCTAssertEqual(store.validate(machine(workFolder: "/" + String(repeating: "a", count: 1024))), [.workFolderUnsafe])
    }

    func testValidateHostAndPort() {
        let store = BuildMachineStore(root: base)
        for bad in ["", "a b", "host:22", "me@host", "-oProxyCommand=x", "a..b", "-a.b", "a-.b", "[mac.local]", "mäc.local",
                    String(repeating: "a", count: 64) + ".com", String(repeating: "a.", count: 127) + "ab"] {
            XCTAssertEqual(store.validate(machine(host: bad)), [.badHost], bad)
        }
        for good in ["mac.local", "MAC.Local.", "192.168.1.20", "::1", "[fe80::1]", "build-1.example.com", "localhost"] {
            XCTAssertEqual(store.validate(machine(host: good)), [], good)
        }
        for port in [0, 70000, -1, 65536] { XCTAssertEqual(store.validate(machine(port: port)), [.badPort], "\(port)") }
        for port in [1, 22, 2222, 65535] { XCTAssertEqual(store.validate(machine(port: port)), [], "\(port)") }
    }

    func testValidateNameAndUser() {
        let store = BuildMachineStore(root: base)
        XCTAssertEqual(store.validate(machine(name: "  ")), [.emptyName])
        XCTAssertEqual(store.validate(machine(name: "a\u{7}b")), [.badName])
        XCTAssertEqual(store.validate(machine(name: String(repeating: "é", count: 65))), [.badName], "over 128 bytes")
        XCTAssertEqual(store.validate(machine(user: "")), [.emptyUser])
        for bad in ["-me", "me you", "me@host", "mé", String(repeating: "a", count: 65)] {
            XCTAssertEqual(store.validate(machine(user: bad)), [.badUser], bad)
        }
        XCTAssertEqual(store.validate(machine(user: "build_bot.2-x")), [])
        XCTAssertEqual(Set(store.validate(BuildMachine(id: UUID(), name: "", host: "", port: 0, user: "", workFolder: "/"))),
                       [.emptyName, .badHost, .badPort, .emptyUser, .workFolderUnsafe])
    }

    // MARK: File

    func testMachinesHoldNoSecret() throws {
        let store = BuildMachineStore(root: base)
        let saved = machine()
        try store.save(saved)
        let file = base.appendingPathComponent(BuildMachineStore.fileName)
        XCTAssertEqual(file.lastPathComponent, "build-machines.json")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]])
        XCTAssertEqual(json.count, 1)
        XCTAssertEqual(Set(json[0].keys), ["id", "name", "host", "port", "user", "workFolder"])
        XCTAssertEqual(json[0]["id"] as? String, saved.id.uuidString)
        XCTAssertEqual(json[0]["port"] as? Int, 22)
        XCTAssertEqual(json[0]["workFolder"] as? String, "~/senko-builds")
        // A test result lives in its own file, never beside the machine.
        store.recordTest(saved.id, passed: true)
        let again = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]])
        XCTAssertEqual(Set(again[0].keys), ["id", "name", "host", "port", "user", "workFolder"])
    }

    /// The app's machines file is in Code's own app data, under none of the folders the runtime binds into a shell (the
    /// App Group's shared folders, MCP servers, a chat's own folders, the person's mounts) and not in the temporary folder
    /// a Code shell's /tmp comes from.
    func testMachinesFileIsOutsideEveryShellMount() throws {
        let file = BuildMachineStore.shared.root.appendingPathComponent(BuildMachineStore.fileName).resolvingSymlinksInPath().path
        XCTAssertEqual(BuildMachineStore.shared.root.standardizedFileURL, CodeStore.applicationStore().appData.standardizedFileURL)
        let session = "t7a-mount-probe"
        defer { try? FileManager.default.removeItem(at: SenkoPaths.sessionsRoot.appendingPathComponent(session)) }
        let mounts = try SandboxKernel.shared.mounts(sessionID: session)
        XCTAssertFalse(mounts.isEmpty)
        for mount in mounts {
            let source = mount.source.resolvingSymlinksInPath().path
            XCTAssertFalse(file == source || file.hasPrefix(source + "/"), "\(mount.target) would show build-machines.json")
        }
        let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        XCTAssertFalse(file.hasPrefix(temporary + "/"))
    }

    func testSaveRefusesInvalidAndReloads() throws {
        let store = BuildMachineStore(root: base)
        XCTAssertThrowsError(try store.save(machine(workFolder: "/"))) { error in
            XCTAssertEqual(error as? BuildMachineStore.Failure, .invalid([.workFolderUnsafe]))
        }
        XCTAssertTrue(store.machines.isEmpty)
        var first = machine(name: "B box")
        try store.save(first)
        try store.save(machine(name: "A box"))
        first.name = "B box renamed"
        try store.save(first)
        XCTAssertEqual(store.machines.map(\.name), ["B box renamed", "A box"], "kept in the order added; an edit stays in place")
        store.recordTest(first.id, passed: false)

        let reopened = BuildMachineStore(root: base)
        XCTAssertEqual(reopened.machines, store.machines)
        XCTAssertEqual(reopened.lastTests[first.id]?.passed, false)
        reopened.delete(first.id)
        XCTAssertEqual(BuildMachineStore(root: base).machines.map(\.name), ["A box"])
        XCTAssertNil(BuildMachineStore(root: base).lastTests[first.id], "a deleted machine's result goes with it")
    }

    func testDamagedFileLoadsNothingAndIsNotOverwrittenBlindly() throws {
        let file = base.appendingPathComponent(BuildMachineStore.fileName)
        try Data("not json".utf8).write(to: file)
        let store = BuildMachineStore(root: base)
        XCTAssertTrue(store.machines.isEmpty)
        // Entries a newer or a hand-edited file holds that break the rules are dropped, never connected to.
        let good = machine()
        let rows: [[String: Any]] = [
            ["id": good.id.uuidString, "name": good.name, "host": good.host, "port": 22, "user": "me", "workFolder": "~/b"],
            ["id": UUID().uuidString, "name": "Bad", "host": "a b", "port": 22, "user": "me", "workFolder": "~/b"],
            ["id": UUID().uuidString, "name": "Root", "host": "h", "port": 22, "user": "me", "workFolder": "/"],
        ]
        try JSONSerialization.data(withJSONObject: rows).write(to: file)
        XCTAssertEqual(BuildMachineStore(root: base).machines.map(\.name), ["Mac mini"])
    }

    func testAddressAndEngineForm() throws {
        let m = BuildMachine(id: UUID(uuidString: "6F1C2D3E-0000-4000-8000-000000000001")!, name: "Mac", host: "fe80::1",
                             port: 2222, user: "me", workFolder: "~/b")
        XCTAssertEqual(m.address, "me@[fe80::1]:2222")
        XCTAssertEqual(BuildMachine(id: UUID(), name: "M", host: "mac.local", port: 22, user: "me", workFolder: "/b").address,
                       "me@mac.local:22")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(m.engineForm)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["id", "name", "host", "port", "user", "workFolder"])
        XCTAssertEqual(object["id"] as? String, "6f1c2d3e-0000-4000-8000-000000000001")
    }

    // MARK: Model (stubbed engine)

    private func model(_ engine: StubMachineEngine, store: BuildMachineStore? = nil,
                       copied: @escaping (String) -> Void = { _ in }) -> BuildMachinesModel {
        BuildMachinesModel(store: store ?? BuildMachineStore(root: base), engine: engine, ensureKey: {}, comment: "senko-test",
                           copy: copied)
    }

    func testCopyCopiesOnlyThePublicLine() async throws {
        let engine = StubMachineEngine()
        var copied: [String] = []
        let model = model(engine, copied: { copied.append($0) })
        await model.load()
        XCTAssertEqual(engine.calls, ["prepare", "publicKey senko-test"])
        guard case .ready(let key) = model.key else { return XCTFail("\(model.key)") }
        XCTAssertEqual(key.openssh, StubMachineEngine.openssh)
        model.copyKey()
        XCTAssertEqual(copied, [StubMachineEngine.openssh])
        XCTAssertEqual(model.keyCopies, 1)
    }

    func testKeyUnavailableWhenSecureStorageFails() async {
        struct Locked: Error {}
        let engine = StubMachineEngine()
        let model = BuildMachinesModel(store: BuildMachineStore(root: base), engine: engine, ensureKey: { throw Locked() },
                                       comment: "senko-test", copy: { _ in XCTFail("nothing to copy") })
        await model.load()
        XCTAssertEqual(model.key, .unavailable)
        XCTAssertFalse(engine.calls.contains { $0.hasPrefix("publicKey") }, "no key is asked for when none could be made")
        model.copyKey()
        XCTAssertEqual(model.keyCopies, 0, "nothing copied, nothing to confirm")
    }

    func testFirstConnectAsksThenTrustsWhatWasShown() async throws {
        let store = BuildMachineStore(root: base)
        let saved = machine(host: "MAC.local")
        try store.save(saved)
        let engine = StubMachineEngine()
        let hostKey = BuildMachineHostKey(host: "mac.local", port: 22, fingerprint: "SHA256:" + String(repeating: "A", count: 43))
        engine.tests = [.hostKeyUnknown(hostKey), .connected(uname: "Darwin mac 25.0", workFolder: "/Users/me/senko-builds")]
        let model = model(engine, store: store)
        await model.test(saved.id)
        XCTAssertEqual(model.prompt, .unknown(machine: saved.id, key: hostKey))
        XCTAssertEqual(engine.calls, ["test \(saved.id)"], "nothing is pinned before the tap")
        XCTAssertNil(store.lastTests[saved.id], "an unanswered host key is no result yet")

        await model.trust(try XCTUnwrap(model.prompt))
        XCTAssertNil(model.prompt)
        XCTAssertEqual(engine.calls, ["test \(saved.id)", "trust mac.local 22 \(hostKey.fingerprint)", "test \(saved.id)"])
        XCTAssertEqual(model.checks[saved.id], .connected(uname: "Darwin mac 25.0", workFolder: "/Users/me/senko-builds"))
        XCTAssertEqual(store.lastTests[saved.id]?.passed, true)
    }

    func testCancelPinsNothing() async throws {
        let store = BuildMachineStore(root: base)
        let saved = machine()
        try store.save(saved)
        let engine = StubMachineEngine()
        engine.tests = [.hostKeyUnknown(BuildMachineHostKey(host: "mac.local", port: 22, fingerprint: "SHA256:x"))]
        let model = model(engine, store: store)
        await model.test(saved.id)
        let shown = try XCTUnwrap(model.prompt)
        model.dismissPrompt()
        await model.trust(shown)
        XCTAssertEqual(engine.calls, ["test \(saved.id)"], "Trust after Cancel does nothing")
    }

    func testChangedKeyNeverOffersTrust() async throws {
        let store = BuildMachineStore(root: base)
        let saved = machine()
        try store.save(saved)
        let engine = StubMachineEngine()
        engine.tests = [.hostKeyChanged(host: "mac.local", port: 22, expected: "SHA256:old", actual: "SHA256:new")]
        let model = model(engine, store: store)
        await model.test(saved.id)
        XCTAssertEqual(model.prompt, .changed(machine: saved.id, host: "mac.local", port: 22, expected: "SHA256:old", actual: "SHA256:new"))
        XCTAssertEqual(store.lastTests[saved.id]?.passed, false)
        let shown = try XCTUnwrap(model.prompt)
        await model.trust(shown)
        XCTAssertEqual(engine.calls, ["test \(saved.id)"], "Trust is never sent for a changed key")

        // Forget saved key is its own action; it doesn't connect or pin anything by itself.
        await model.forgetFromPrompt(shown)
        XCTAssertNil(model.prompt)
        XCTAssertEqual(engine.calls, ["test \(saved.id)", "forget mac.local 22"])
        XCTAssertEqual(model.notes[saved.id], .keyForgotten)
    }

    /// Final fix wave (ruling 10): Trust pins exactly the prompt that was on screen. Another machine's test answering in
    /// between replaces the prompt: the tap pins nothing, and the sheet now shows the other question.
    func testTrustPinsOnlyThePromptOnScreen() async throws {
        let store = BuildMachineStore(root: base)
        let a = machine(host: "a.local"), b = machine(host: "b.local")
        try store.save(a)
        try store.save(b)
        let engine = StubMachineEngine()
        let keyA = BuildMachineHostKey(host: "a.local", port: 22, fingerprint: "SHA256:" + String(repeating: "A", count: 43))
        let keyB = BuildMachineHostKey(host: "b.local", port: 22, fingerprint: "SHA256:" + String(repeating: "B", count: 43))
        engine.tests = [.hostKeyUnknown(keyB), .hostKeyUnknown(keyA)]
        let model = model(engine, store: store)
        await model.test(b.id)
        let shown = try XCTUnwrap(model.prompt)
        XCTAssertEqual(shown, .unknown(machine: b.id, key: keyB))
        await model.test(a.id)
        XCTAssertEqual(model.prompt, .unknown(machine: a.id, key: keyA), "A's answer replaced the prompt")
        await model.trust(shown)
        XCTAssertFalse(engine.calls.contains { $0.hasPrefix("trust") }, "nothing pinned: \(engine.calls)")
        XCTAssertEqual(model.prompt, .unknown(machine: a.id, key: keyA), "the sheet shows the current question")
    }

    func testFailuresAreRecorded() async throws {
        let store = BuildMachineStore(root: base)
        let saved = machine()
        try store.save(saved)
        let engine = StubMachineEngine()
        engine.tests = [.failed(.auth)]
        let model = model(engine, store: store)
        await model.test(saved.id)
        XCTAssertEqual(model.checks[saved.id], .failed(.auth))
        XCTAssertEqual(store.lastTests[saved.id]?.passed, false)
        XCTAssertNil(model.prompt)
        for problem in BuildMachineProblem.allCases { XCTAssertFalse(problem.message(user: "me").isEmpty) }
    }

    func testDeleteForgetsTheKeyOnlyWhenNoOtherMachineUsesIt() async throws {
        let store = BuildMachineStore(root: base)
        let a = machine(name: "A"), b = machine(name: "B", host: "MAC.LOCAL."), c = machine(name: "C", host: "other.local")
        for m in [a, b, c] { try store.save(m) }
        let engine = StubMachineEngine()
        let model = model(engine, store: store)
        await model.delete(a.id)
        XCTAssertEqual(engine.calls, [], "B still uses mac.local:22")
        await model.delete(b.id)
        XCTAssertEqual(engine.calls, ["forget mac.local 22"])
        XCTAssertEqual(store.machines.map(\.name), ["C"])
    }

    /// The SSH answers' codes: decoded for git and SSH answers only, never by the shared decoder.
    func testSSHCodesDecodeOnlyForSSHAnswers() {
        let error = CodeNative.BridgeError(status: CodeNative.Status.invalid, code: "notConfigured", message: "")
        XCTAssertEqual(CodeFailure.fromGit(error) as? CodeFailure, .git(CodeGitError(code: "notConfigured")))
        XCTAssertNil(CodeFailure.from(error) as? CodeFailure, "the shared decoder leaves it alone")
        XCTAssertEqual(CodeFailure.job(CodeJobFailureBody(failure: "notConfigured", detail: nil)), .git(CodeGitError(code: "notConfigured")))
        XCTAssertEqual(BuildMachineCheck(code: "notConfigured", detail: nil), .failed(.notConfigured))
        for code in ["hostKeyUnknown", "hostKeyChanged", "notMirror"] {
            XCTAssertNotNil(CodeFailure.fromGit(CodeNative.BridgeError(status: CodeNative.Status.invalid, code: code, message: "")) as? CodeFailure)
        }
        let body = Data(#"{"failure":"hostKeyChanged","message":"m","detail":{"host":"h","port":22,"expected":"SHA256:a","actual":"SHA256:b"}}"#.utf8)
        let decoded = try? JSONDecoder().decode(CodeJobFailureBody.self, from: body)
        XCTAssertEqual(decoded?.detail?.expected, "SHA256:a")
        XCTAssertEqual(decoded?.detail?.actual, "SHA256:b")
        XCTAssertEqual(decoded?.detail?.port, 22)
        XCTAssertEqual(BuildMachineCheck(jobStatus: 1, result: body),
                       .hostKeyChanged(host: "h", port: 22, expected: "SHA256:a", actual: "SHA256:b"))
        let unknown = Data(#"{"failure":"hostKeyUnknown","message":"m","detail":{"host":"h","port":2222,"fingerprint":"SHA256:c"}}"#.utf8)
        XCTAssertEqual(BuildMachineCheck(jobStatus: 1, result: unknown),
                       .hostKeyUnknown(BuildMachineHostKey(host: "h", port: 2222, fingerprint: "SHA256:c")))
        XCTAssertEqual(BuildMachineCheck(jobStatus: 0, result: Data(#"{"uname":"Darwin x","workFolder":"/w"}"#.utf8)),
                       .connected(uname: "Darwin x", workFolder: "/w"))
        XCTAssertEqual(BuildMachineCheck(jobStatus: 1, result: Data(#"{"failure":"auth","message":"m"}"#.utf8)), .failed(.auth))
        XCTAssertEqual(BuildMachineCheck(jobStatus: 5, result: Data(#"{"failure":"io","message":"m"}"#.utf8)), .failed(.io))
        XCTAssertEqual(BuildMachineCheck(jobStatus: 1, result: Data(#"{"failure":"hostKeyUnknown","message":"m"}"#.utf8)),
                       .failed(.other), "a host-key answer without its detail can't be trusted from")
        XCTAssertEqual(BuildMachineCheck(jobStatus: 1, result: nil), .failed(.other))
    }
}

/// The SSH engine stand-in: records every call (no secret ever reaches it) and answers `tests` in order.
final class StubMachineEngine: BuildMachineEngine, @unchecked Sendable {
    static let openssh = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINdamAGCsQq31Uv+08lkBzoO4XLz2qYjJa8CGmj3B1Ea senko-test"
    private let lock = NSLock()
    private var recorded: [String] = []
    private var answers: [BuildMachineCheck] = []
    var calls: [String] { lock.withLock { recorded } }
    var tests: [BuildMachineCheck] {
        get { lock.withLock { answers } }
        set { lock.withLock { answers = newValue } }
    }
    /// Run inside each test before it answers (the real engine asks the provider for the seed there).
    var onTest: (@Sendable () -> Void)?

    private func record(_ call: String) { lock.withLock { recorded.append(call) } }

    func prepare() async -> Bool { record("prepare"); return true }

    func publicKey(comment: String) async throws -> BuildMachinePublicKey {
        record("publicKey \(comment)")
        return BuildMachinePublicKey(openssh: Self.openssh, fingerprint: "SHA256:device")
    }

    func test(_ machine: BuildMachine) async -> BuildMachineCheck {
        record("test \(machine.id)")
        onTest?()
        return lock.withLock { answers.isEmpty ? .failed(.network) : answers.removeFirst() }
    }

    func trust(_ key: BuildMachineHostKey) async throws { record("trust \(key.host) \(key.port) \(key.fingerprint)") }

    func forget(host: String, port: Int) async throws { record("forget \(host) \(port)") }
}
