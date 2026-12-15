import Foundation
import UIKit

/// The device key's public half as the engine gives it (`SE_SSH_PUBLIC_KEY`): the `authorized_keys` line and its
/// `SHA256:` fingerprint. The only part of the key that is ever shown or copied.
struct BuildMachinePublicKey: Decodable, Equatable, Sendable {
    let openssh: String
    let fingerprint: String
}

/// A host key the engine saw and no pin covers yet, as the person is shown it and, on Trust, as it is pinned.
struct BuildMachineHostKey: Equatable, Hashable, Sendable {
    /// Normalized by the engine (lowercase, no final dot, an IPv6 address without brackets).
    let host: String
    let port: Int
    let fingerprint: String
}

/// Why a connection test didn't connect, by the engine's stable code.
enum BuildMachineProblem: String, CaseIterable, Equatable, Sendable {
    /// No device key, or the machine refused it.
    case auth
    /// Unreachable, timed out, dropped, or not SSH.
    case network
    /// Connected, but the test command failed or there is no usable home folder.
    case invalid
    case cancelled
    /// The pinned keys' file can't be read or written.
    case io
    /// The engine isn't set up yet (SE_CONFIGURE).
    case notConfigured
    /// The machine's details broke a rule.
    case badRequest
    case limit
    case other

    init(code: String) { self = BuildMachineProblem(rawValue: code) ?? .other }
}

/// One connection test's outcome (SE_SSH_TEST's job).
enum BuildMachineCheck: Equatable, Sendable {
    /// `uname -a`'s first line and the work folder as the machine resolved it: the machine's text, untrusted.
    case connected(uname: String, workFolder: String)
    /// No pin for this host and port yet: the person checks the fingerprint, and only Trust pins it.
    case hostKeyUnknown(BuildMachineHostKey)
    /// The machine's key isn't the pinned one. Never trusted from here.
    case hostKeyChanged(host: String, port: Int, expected: String, actual: String)
    case failed(BuildMachineProblem)

    /// The job's end: `status` 0 and `{"uname","workFolder"}`, or a failure's status and `{"failure","detail"}`. A
    /// host-key failure without its detail is `.failed(.other)`: there is nothing the person could check.
    init(jobStatus: UInt32, result: Data?) {
        struct Connected: Decodable { let uname: String; let workFolder: String }
        guard let result else { self = .failed(.other); return }
        if jobStatus == CodeNative.Status.ok {
            guard let connected = try? JSONDecoder().decode(Connected.self, from: result) else { self = .failed(.other); return }
            self = .connected(uname: connected.uname, workFolder: connected.workFolder)
            return
        }
        guard let body = try? JSONDecoder().decode(CodeJobFailureBody.self, from: result) else { self = .failed(.other); return }
        self.init(code: body.failure, detail: body.detail)
    }

    /// A refusal's code and detail (a job's failure, or a call's).
    init(code: String, detail: CodeFailureDetail?) {
        switch code {
        case "hostKeyUnknown":
            guard let host = detail?.host, let port = detail?.port, let fingerprint = detail?.fingerprint else { self = .failed(.other); return }
            self = .hostKeyUnknown(BuildMachineHostKey(host: host, port: port, fingerprint: fingerprint))
        case "hostKeyChanged":
            guard let host = detail?.host, let port = detail?.port, let expected = detail?.expected,
                  let actual = detail?.actual else { self = .failed(.other); return }
            self = .hostKeyChanged(host: host, port: port, expected: expected, actual: actual)
        default:
            self = .failed(BuildMachineProblem(code: code))
        }
    }
}

/// The engine's SSH actions Settings › Build machines uses. Every one runs off the main thread; the seed never passes
/// through here (the engine asks `CodeCredentialProvider` for it inside the call or job). Tests stub it.
protocol BuildMachineEngine: Sendable {
    /// The engine configured (SE_CONFIGURE by `CodeCoordinator`), even when no project was opened this launch. The
    /// screen asks on first open; each action below also makes sure of it.
    func prepare() async -> Bool
    func publicKey(comment: String) async throws -> BuildMachinePublicKey
    func test(_ machine: BuildMachine) async -> BuildMachineCheck
    func trust(_ key: BuildMachineHostKey) async throws
    func forget(host: String, port: Int) async throws
}

/// The engine's SSH actions: `SE_SSH_PUBLIC_KEY` (112), `SE_SSH_TRUST` (113), `SE_SSH_FORGET` (114), `SE_SSH_TEST` (115),
/// all project 0. Calls run on a detached task (SE_SSH_PUBLIC_KEY asks the credential provider on its caller's thread,
/// which must never be the main one); a test's job is followed by `CodeJobStream` on its own task and cancelled when the
/// caller stops waiting. Refusals are decoded as git and SSH answers are (`CodeFailure.fromGit`), never by the shared
/// decoder.
struct CodeBuildMachineEngine: BuildMachineEngine {
    func prepare() async -> Bool { await CodeCoordinator.shared.prepareEngine() }

    func publicKey(comment: String) async throws -> BuildMachinePublicKey {
        try await Self.detached {
            try CodeNative.call(.sshPublicKey, json: CodeNative.encode(["comment": comment])).decode(BuildMachinePublicKey.self)
        }
    }

    func trust(_ key: BuildMachineHostKey) async throws {
        struct Request: Encodable { let host: String; let port: Int; let fingerprint: String }
        _ = try await Self.detached {
            try CodeNative.call(.sshTrust, json: CodeNative.encode(Request(host: key.host, port: key.port, fingerprint: key.fingerprint)))
        }
    }

    func forget(host: String, port: Int) async throws {
        struct Request: Encodable { let host: String; let port: Int }
        _ = try await Self.detached { try CodeNative.call(.sshForget, json: CodeNative.encode(Request(host: host, port: port))) }
    }

    func test(_ machine: BuildMachine) async -> BuildMachineCheck {
        struct Request: Encodable { let machine: BuildMachine.EngineForm }
        struct Answer: Decodable { let job: UInt64 }
        let job: UInt64
        do {
            job = try await Self.detached {
                try CodeNative.call(.sshTest, json: CodeNative.encode(Request(machine: machine.engineForm))).decode(Answer.self).job
            }
        } catch let error as CodeNative.BridgeError {
            return BuildMachineCheck(code: error.code, detail: error.detail)
        } catch {
            return .failed(.other)
        }
        for await event in CodeJobStream(job: job) {
            switch event {
            case .done(let status, let result): return BuildMachineCheck(jobStatus: status, result: result)
            case .lost: return .failed(.other)
            case .output, .progress: continue
            }
        }
        return .failed(.cancelled)
    }

    /// `work` on a task of its own, after making sure the engine is configured (`notConfigured` otherwise, as the engine
    /// would answer). A bridge refusal keeps its code and detail.
    private static func detached<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        guard await CodeCoordinator.shared.prepareEngine() else {
            throw CodeNative.BridgeError(status: CodeNative.Status.invalid, code: "notConfigured", message: "")
        }
        return try await Task.detached(priority: .userInitiated) { try work() }.value
    }
}

/// The host-key question a test raised, shown as its own sheet.
enum BuildMachineHostKeyPrompt: Identifiable, Equatable, Sendable {
    case unknown(machine: UUID, key: BuildMachineHostKey)
    case changed(machine: UUID, host: String, port: Int, expected: String, actual: String)

    var id: String {
        switch self {
        case .unknown(let machine, let key): "unknown-\(machine)-\(key.fingerprint)"
        case .changed(let machine, _, _, _, let actual): "changed-\(machine)-\(actual)"
        }
    }

    var machine: UUID {
        switch self {
        case .unknown(let machine, _), .changed(let machine, _, _, _, _): machine
        }
    }

    /// The question the shared host-key sheet draws.
    var question: GitHostKeyQuestion {
        switch self {
        case .unknown(_, let key): .unknown(key)
        case .changed(_, let host, let port, let expected, let actual):
            .changed(host: host, port: port, expected: expected, actual: actual)
        }
    }
}

/// A short status line under a machine after an action that isn't a test.
enum BuildMachineNote: Equatable, Sendable {
    case keyForgotten
}

/// Settings › Build machines: the device key (made on first open, `CodeDeviceKey.ensure`, off the main thread), its
/// public line for Copy, and each machine's connection test with its host-key questions. Everything here starts from the
/// person's own tap: nothing a model writes can pin a host key (a chat can ask to add a machine or test one, `senko-machines`). A host key is
/// pinned only by `trust()`, for exactly the fingerprint the person was shown (`prompt`); a changed key is explained and
/// never trusted from that flow: its sheet offers only Forget saved key, and the next test asks about the new key again.
/// Android twin: code/run/BuildMachinesScreen.kt (its model).
@MainActor
final class BuildMachinesModel: ObservableObject {
    enum KeyState: Equatable {
        case loading
        case ready(BuildMachinePublicKey)
        /// Secure storage refused or the engine couldn't make the key: no key to show or copy.
        case unavailable
    }

    @Published private(set) var key: KeyState = .loading
    @Published private(set) var copiedKey = false
    /// This session's last test of each machine.
    @Published private(set) var checks: [UUID: BuildMachineCheck] = [:]
    @Published private(set) var testing: Set<UUID> = []
    @Published private(set) var notes: [UUID: BuildMachineNote] = [:]
    @Published var prompt: BuildMachineHostKeyPrompt?

    let store: BuildMachineStore
    private let engine: BuildMachineEngine
    private let ensureKey: @Sendable () throws -> Void
    private let comment: String
    private let copy: (String) -> Void
    private var loaded = false

    init(store: BuildMachineStore? = nil, engine: BuildMachineEngine = CodeBuildMachineEngine(),
         ensureKey: @escaping @Sendable () throws -> Void = { try CodeDeviceKey.ensure() },
         comment: String? = nil, copy: @escaping (String) -> Void = { UIPasteboard.general.string = $0 }) {
        self.store = store ?? .shared
        self.engine = engine
        self.ensureKey = ensureKey
        self.comment = comment ?? CodeDeviceKey.comment()
        self.copy = copy
    }

    /// First open: the device key made if there is none, the engine configured, the public line read. Again is a no-op
    /// once the key showed.
    func load() async {
        guard !loaded else { return }
        let ensure = ensureKey
        let made = await Task.detached(priority: .userInitiated) { (try? ensure()) != nil }.value
        guard made, await engine.prepare() else { key = .unavailable; return }
        do {
            key = .ready(try await engine.publicKey(comment: comment))
            loaded = true
        } catch {
            key = .unavailable
        }
    }

    /// The public key's line on the clipboard: the line and nothing else.
    func copyKey() {
        guard case .ready(let publicKey) = key else { return }
        copy(publicKey.openssh)
        copiedKey = true
    }

    /// Tests the machine (SE_SSH_TEST). An unknown host key becomes `prompt` (nothing pinned); a changed one becomes
    /// the changed-key `prompt` and counts as a failed test.
    func test(_ id: UUID) async {
        guard let machine = store.machine(id), !testing.contains(id) else { return }
        testing.insert(id)
        notes[id] = nil
        defer { testing.remove(id) }
        finish(id, await engine.test(machine))
    }

    private func finish(_ id: UUID, _ check: BuildMachineCheck) {
        checks[id] = check
        switch check {
        case .connected: store.recordTest(id, passed: true)
        case .hostKeyUnknown(let key): prompt = .unknown(machine: id, key: key)
        case .hostKeyChanged(let host, let port, let expected, let actual):
            store.recordTest(id, passed: false)
            prompt = .changed(machine: id, host: host, port: port, expected: expected, actual: actual)
        case .failed(.cancelled): break
        case .failed: store.recordTest(id, passed: false)
        }
    }

    /// Trust on the unknown-key sheet: pins exactly `shown` (the prompt that was on screen, by value), and only while it
    /// is still the current prompt (another test's answer in between pins nothing: the sheet shows that one instead),
    /// then tests again. Nothing for a changed key (never trusted from here).
    func trust(_ shown: BuildMachineHostKeyPrompt) async {
        guard prompt == shown, case .unknown(let id, let key) = shown else { return }
        prompt = nil
        BuildMachineStore.hostKeysChanged()
        do {
            try await engine.trust(key)
        } catch let error as CodeNative.BridgeError {
            finish(id, BuildMachineCheck(code: error.code, detail: error.detail))
            return
        } catch {
            finish(id, .failed(.other))
            return
        }
        await test(id)
    }

    /// Cancel or ✕ on either sheet: nothing pinned, nothing forgotten.
    func dismissPrompt() { prompt = nil }

    /// Forget saved key on the changed-key sheet: the pin goes; nothing connects and nothing new is pinned until the
    /// person tests again and trusts the new key.
    func forgetFromPrompt(_ shown: BuildMachineHostKeyPrompt) async {
        guard prompt == shown, case .changed(let id, let host, let port, _, _) = shown else { return }
        prompt = nil
        await forget(id, host: host, port: port)
    }

    /// Forget saved key in the machine's settings.
    func forgetKey(_ id: UUID) async {
        guard let machine = store.machine(id), let host = BuildMachine.normalizedHost(machine.host) else { return }
        await forget(id, host: host, port: machine.port)
    }

    private func forget(_ id: UUID, host: String, port: Int) async {
        BuildMachineStore.hostKeysChanged()
        do {
            try await engine.forget(host: host, port: port)
            checks[id] = nil
            notes[id] = .keyForgotten
        } catch let error as CodeNative.BridgeError {
            finish(id, BuildMachineCheck(code: error.code, detail: error.detail))
        } catch {
            finish(id, .failed(.other))
        }
    }

    /// Deletes the machine; its pinned key goes too unless another machine uses the same host and port.
    func delete(_ id: UUID) async {
        guard let machine = store.machine(id) else { return }
        store.delete(id)
        checks[id] = nil
        notes[id] = nil
        guard let host = BuildMachine.normalizedHost(machine.host) else { return }
        let shared = store.machines.contains { BuildMachine.normalizedHost($0.host) == host && $0.port == machine.port }
        guard !shared else { return }
        BuildMachineStore.hostKeysChanged()
        try? await engine.forget(host: host, port: machine.port)
    }

    /// Saves the editor's machine (`BuildMachineStore.save`); a changed address or port drops this session's result.
    func save(_ machine: BuildMachine) throws {
        let before = store.machine(machine.id)
        try store.save(machine)
        if before?.host != machine.host || before?.port != machine.port || before?.user != machine.user {
            checks[machine.id] = nil
            notes[machine.id] = nil
        }
    }
}
