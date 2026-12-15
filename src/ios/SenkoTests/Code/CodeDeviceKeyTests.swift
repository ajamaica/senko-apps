import SenkoCode
import Security
import XCTest
@testable import Senko

/// The device's SSH key (Phase 4 Task 7a): a 32-byte seed in the Keychain for this device only, never synchronized,
/// read only inside the engine's credential callback, and never in a Code shell's environment, the environment-variable
/// store or the app's logs. Each test uses a Keychain item of its own (`CodeDeviceKey.Item`, a test account) and deletes
/// it, so no test key is left where the app's own key lives. Android twin: test code/run/CodeDeviceKeyTest.kt.
final class CodeDeviceKeyTests: XCTestCase {
    nonisolated(unsafe) private var item: CodeDeviceKey.Item!

    override func setUpWithError() throws {
        item = CodeDeviceKey.Item(service: CodeDeviceKey.service, account: "device-ed25519-test-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        CodeDeviceKey.delete(item)
        CodeDeviceKey.providerItem = nil
        CodeCredentialProvider.register()
    }

    private func seed(_ item: CodeDeviceKey.Item) -> Data? { CodeDeviceKey.withSeed(item) { Data($0) } }

    func testTheAppsItemIsTheReconciledOne() {
        XCTAssertEqual(CodeDeviceKey.service, "com.usesenko.code.ssh")
        XCTAssertEqual(CodeDeviceKey.account, "device-ed25519")
        XCTAssertEqual(CodeDeviceKey.Item.device, CodeDeviceKey.Item(service: "com.usesenko.code.ssh", account: "device-ed25519"))
    }

    func testSeedIsThisDeviceOnly() throws {
        try CodeDeviceKey.ensure(item)
        XCTAssertEqual(seed(item)?.count, 32)
        // Not a synchronizable item: a lookup for one finds nothing.
        let synced: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: item.service,
            kSecAttrAccount as String: item.account, kSecAttrSynchronizable as String: kCFBooleanTrue!,
            kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var none: CFTypeRef?
        XCTAssertEqual(SecItemCopyMatching(synced as CFDictionary, &none), errSecItemNotFound)
        // Any synchronization state: exactly one item, this device only, after first unlock, not synchronizable.
        let any: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: item.service,
            kSecAttrAccount as String: item.account, kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
            kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var found: CFTypeRef?
        XCTAssertEqual(SecItemCopyMatching(any as CFDictionary, &found), errSecSuccess)
        let items = try XCTUnwrap(found as? [[String: Any]])
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0][kSecAttrAccessible as String] as? String, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        let sync = items[0][kSecAttrSynchronizable as String]
        XCTAssertTrue(sync == nil || (sync as? NSNumber)?.boolValue == false, "\(String(describing: sync))")
    }

    func testEnsureIsIdempotent() throws {
        XCTAssertNil(seed(item))
        try CodeDeviceKey.ensure(item)
        let first = try XCTUnwrap(seed(item))
        try CodeDeviceKey.ensure(item)
        XCTAssertEqual(seed(item), first, "a second ensure keeps the key")
        XCTAssertNotEqual(first, Data(count: 32))
        try CodeDeviceKey.reset(item)
        let second = try XCTUnwrap(seed(item))
        XCTAssertEqual(second.count, 32)
        XCTAssertNotEqual(second, first, "reset makes a new one")
    }

    /// The app's provider answers the seed request with the Keychain's seed (only that request, only 32 bytes) and the
    /// real engine makes the public key from it; with no seed the engine hears "none" (`auth`).
    func testProviderLendsTheSeedToTheEngine() throws {
        let folders = CodeCoordinator.engineFolders(appData: CodeStore.applicationStore().appData)
        try CodeCoordinator.configureEngine(stateDir: folders.stateDir, testRemoteRoot: folders.testRemoteRoot)
        CodeDeviceKey.providerItem = item
        XCTAssertThrowsError(try CodeNative.call(.sshPublicKey, json: Data("{}".utf8))) { error in
            XCTAssertEqual((error as? CodeNative.BridgeError)?.code, "auth", "no seed yet")
        }
        try CodeDeviceKey.ensure(item)
        struct Key: Decodable { let openssh: String; let fingerprint: String }
        let first = try CodeNative.call(.sshPublicKey, json: Data(#"{"comment":"senko-t"}"#.utf8)).decode(Key.self)
        XCTAssertTrue(first.openssh.hasPrefix("ssh-ed25519 AAAA"), first.openssh)
        XCTAssertTrue(first.openssh.hasSuffix(" senko-t"))
        XCTAssertTrue(first.fingerprint.hasPrefix("SHA256:"))
        let again = try CodeNative.call(.sshPublicKey, json: Data(#"{"comment":"senko-t"}"#.utf8)).decode(Key.self)
        XCTAssertEqual(again.openssh, first.openssh, "the same seed, the same key")
        try CodeDeviceKey.reset(item)
        let after = try CodeNative.call(.sshPublicKey, json: Data(#"{"comment":"senko-t"}"#.utf8)).decode(Key.self)
        XCTAssertNotEqual(after.openssh, first.openssh)
    }

    /// `respond` for the seed kind: only `{"kind":"sshSeed","purpose":"ssh"}`, only exactly 32 bytes into a buffer that
    /// holds them; a token request never gets the seed, and a seed request never gets the token.
    func testRespondGivesTheSeedOnlyForTheSeedRequest() {
        let bytes = [UInt8](repeating: 7, count: 32)
        func ask(_ kind: Int, _ json: String, capacity: Int = 64, seed: [UInt8]? = bytes) -> (Int32, [UInt8]) {
            var out = [UInt8](repeating: 0, count: capacity)
            var length = -1
            let request = Array(json.utf8)
            let status = request.withUnsafeBufferPointer { req in
                out.withUnsafeMutableBufferPointer { buffer in
                    CodeCredentialProvider.respond(kind: UInt32(kind), request: req.baseAddress, length: req.count,
                                                   out: buffer.baseAddress, capacity: capacity, outLength: &length,
                                                   token: { "ghp_TOKEN_never_for_ssh" },
                                                   seed: { body in seed.map { s in s.withUnsafeBytes { body($0) } } ?? false })
                }
            }
            return (status, Array(out.prefix(max(length, 0))))
        }
        let request = #"{"kind":"sshSeed","purpose":"ssh","project":0}"#
        XCTAssertEqual(ask(SE_CRED_SSH_SEED, request).0, 0)
        XCTAssertEqual(ask(SE_CRED_SSH_SEED, request).1, bytes)
        XCTAssertEqual(ask(SE_CRED_SSH_SEED, #"{"kind":"sshSeed","purpose":"ssh","project":3}"#).1, bytes)
        XCTAssertEqual(ask(SE_CRED_SSH_SEED, request, capacity: 31).0, 1, "too small a buffer")
        XCTAssertEqual(ask(SE_CRED_SSH_SEED, request, seed: nil).0, 1, "no seed is none")
        XCTAssertEqual(ask(SE_CRED_SSH_SEED, request, seed: Array(bytes.prefix(31))).0, 1, "a seed of another size is none")
        XCTAssertEqual(ask(SE_CRED_SSH_SEED, #"{"kind":"githubToken","purpose":"ssh"}"#).0, 1)
        XCTAssertEqual(ask(SE_CRED_SSH_SEED, #"{"kind":"sshSeed","purpose":"push"}"#).0, 1)
        XCTAssertEqual(ask(SE_CRED_SSH_SEED, "not json").0, 1)
        let github = #"{"kind":"sshSeed","purpose":"ssh","url":"https://github.com/a/b.git","host":"github.com"}"#
        XCTAssertNotEqual(ask(SE_CRED_GITHUB_TOKEN, github).1, bytes, "a token request never gets the seed")
        XCTAssertEqual(ask(SE_CRED_GITHUB_TOKEN, github).0, 1)
        XCTAssertEqual(ask(99, request).0, 1)
    }

    /// A known test seed is nowhere a Code shell or the app's records can reach: not in the allowlisted environment a
    /// Code shell gets (`CodeShellEnvironment.allowed` over everything the host would hand it), not in the
    /// environment-variable store, and not in the app's log file or crash log after connecting, trusting and testing a
    /// machine (stubbed engine that asks the real provider for the seed, as the engine does).
    @MainActor
    func testDeviceKeyNeverInRuntimeOrLogs() async throws {
        let known = Data((0..<32).map { UInt8(0x40 + $0) })
        try CodeDeviceKey.store(known, in: item)
        CodeDeviceKey.providerItem = item
        let forms = [known.base64EncodedString(), known.map { String(format: "%02x", $0) }.joined(),
                     known.map { String(format: "%02X", $0) }.joined(), String(decoding: known, as: UTF8.self),
                     known.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")]
        func assertAbsent(_ text: String, _ place: String, file: StaticString = #filePath, line: UInt = #line) {
            for form in forms { XCTAssertFalse(text.contains(form), "the seed is in \(place)", file: file, line: line) }
        }

        let logging = LoggingManager.shared.isEnabled
        LoggingManager.shared.isEnabled = true
        defer { LoggingManager.shared.isEnabled = logging }

        // The flow, with the engine's seed request made through the app's real provider.
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("device-key-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = BuildMachineStore(root: base)
        let machine = BuildMachine(id: UUID(), name: "Mac", host: "127.0.0.1", port: 22, user: "me", workFolder: "~/b")
        try store.save(machine)
        let engine = StubMachineEngine()
        let asked = Asked()
        engine.onTest = { asked.add(Self.askProvider()) }
        engine.tests = [.hostKeyUnknown(BuildMachineHostKey(host: "127.0.0.1", port: 22, fingerprint: "SHA256:h")),
                        .connected(uname: "Darwin", workFolder: "/Users/me/b")]
        var copied: [String] = []
        let model = BuildMachinesModel(store: store, engine: engine, ensureKey: {}, comment: "senko-t", copy: { copied.append($0) })
        await model.load()
        model.copyKey()
        await model.test(machine.id)
        await model.trust(try XCTUnwrap(model.prompt))
        XCTAssertEqual(model.checks[machine.id], .connected(uname: "Darwin", workFolder: "/Users/me/b"))
        XCTAssertEqual(asked.values, [known, known], "the provider lent the seed for each connection")
        for text in copied { assertAbsent(text, "the pasteboard") }

        // A Code shell's environment: what the host would give it (the person's variables), filtered and isolated as
        // for a Code project, then the allowlist.
        let person = EnvVarStore.shared.allAsDict()
        assertAbsent(person.map { "\($0.key)=\($0.value)" }.joined(separator: "\n"), "the environment-variable store")
        let integrations = ServiceIntegration.catalog
        let shell = CodeShellEnvironment.allowed(CodeShellEnvironment.isolated(
            CodeShellEnvironment.filtered(person, integrations: integrations,
                                          githubToken: CodeShellEnvironment.githubToken(in: person, integrations: integrations)),
            home: "/home/senko-code/test"))
        assertAbsent(shell.map { "\($0.key)=\($0.value)" }.joined(separator: "\n"), "a Code shell's environment")
        XCTAssertFalse(shell.keys.contains { $0.uppercased().contains("SSH") }, "no SSH variable reaches a Code shell")

        // The app's logs: the day's log file (stdout and stderr while logging is on) and the crash log's ring. A probe line
        // shows the file really captured this run.
        let probe = "build-machines-log-probe-\(UUID().uuidString)"
        NSLog("%@", probe)
        fflush(stdout); fflush(stderr)
        try await Task.sleep(for: .milliseconds(500))
        var logged = CrashReporter.shared.logRingSnapshot().joined(separator: "\n")
        for entry in LoggingManager.shared.logFiles() {
            logged += (try? String(contentsOf: entry.url, encoding: .utf8)) ?? ""
        }
        XCTAssertTrue(logged.contains(probe), "the log file captured this run")
        assertAbsent(logged, "the app's logs")
        // The machine's file holds no secret either.
        assertAbsent(try String(contentsOf: base.appendingPathComponent(BuildMachineStore.fileName), encoding: .utf8),
                     "build-machines.json")
    }

    /// The engine's ask, made the way the core makes it: the registered entry with the seed request, into a buffer of
    /// its own (returned so the test can compare it; the core keeps it in a zeroizing buffer).
    private nonisolated static func askProvider() -> Data? {
        let request = Array(#"{"kind":"sshSeed","purpose":"ssh","project":0}"#.utf8)
        var out = [UInt8](repeating: 0, count: 64)
        var length = 0
        let status = request.withUnsafeBufferPointer { req in
            out.withUnsafeMutableBufferPointer { buffer in
                CodeCredentialProvider.entry(UInt32(SE_CRED_SSH_SEED), req.baseAddress, req.count, buffer.baseAddress, 64, &length)
            }
        }
        return status == 0 ? Data(out.prefix(length)) : nil
    }
}

private final class Asked: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Data?] = []
    var values: [Data?] { lock.withLock { recorded } }
    func add(_ value: Data?) { lock.withLock { recorded.append(value) } }
}
