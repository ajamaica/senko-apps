import CryptoKit
import SenkoCode
import XCTest
@testable import Senko

/// The engine's configuration and the credential provider through the real core (Phase 4 Task 4a): SE_CONFIGURE
/// takes the state folder (and the test remotes' folder only when asked), and an engine call that needs a credential
/// (SE_SSH_PUBLIC_KEY, which asks for the seed on the calling thread; no network) reaches the provider registered with
/// se_set_credential_provider and gets its answer. Android twin: androidTest code/git/CodeCredentialProviderDeviceTest.kt.
final class CodeCredentialProviderTests: XCTestCase {
    nonisolated(unsafe) private var base: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("code-cred-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        SeedProvider.reset()
    }

    override func tearDownWithError() throws {
        // The app's provider and folders again, as CodeCoordinator configures them.
        CodeCredentialProvider.register()
        let folders = CodeCoordinator.engineFolders(appData: CodeStore.applicationStore().appData)
        try? CodeCoordinator.configureEngine(stateDir: folders.stateDir, testRemoteRoot: folders.testRemoteRoot)
        try? FileManager.default.removeItem(at: base)
    }

    /// RFC 8032 test 1: the seed and its Ed25519 public key.
    static let seed: [UInt8] = hex("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60")
    static let publicKey: [UInt8] = hex("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a")

    func testEngineAsksTheProviderThroughTheBridge() throws {
        let state = base.appendingPathComponent("state", isDirectory: true)
        let remotes = base.appendingPathComponent("remotes", isDirectory: true)
        try CodeCoordinator.configureEngine(stateDir: state, testRemoteRoot: remotes)
        XCTAssertTrue(FileManager.default.fileExists(atPath: state.path))

        CodeCredentialProvider.install(SeedProvider.entry)
        struct Key: Decodable { let openssh: String; let fingerprint: String }
        let key = try CodeNative.call(.sshPublicKey, json: Data(#"{"comment":"senko-test"}"#.utf8)).decode(Key.self)
        var blob = Data([0, 0, 0, 11]) + Data("ssh-ed25519".utf8) + Data([0, 0, 0, 32])
        blob += Data(Self.publicKey)
        XCTAssertEqual(key.openssh, "ssh-ed25519 " + blob.base64EncodedString() + " senko-test")
        let digest = Data(SHA256.hash(data: blob)).base64EncodedString().replacingOccurrences(of: "=", with: "")
        XCTAssertEqual(key.fingerprint, "SHA256:" + digest)
        XCTAssertEqual(SeedProvider.asks.map(\.kind), [UInt32(SE_CRED_SSH_SEED)])
        let request = try XCTUnwrap(JSONSerialization.jsonObject(with: SeedProvider.asks[0].request) as? NSDictionary)
        XCTAssertEqual(request, ["kind": "sshSeed", "purpose": "ssh", "project": 0] as NSDictionary)

        // The app's provider, pointed at a Keychain item that holds no key (Task 7a's device key, a test account here so
        // the device's own item is never read or written): the engine hears "none".
        CodeDeviceKey.providerItem = CodeDeviceKey.Item(service: CodeDeviceKey.service, account: "device-ed25519-absent-\(UUID())")
        defer { CodeDeviceKey.providerItem = nil }
        CodeCredentialProvider.register()
        XCTAssertThrowsError(try CodeNative.call(.sshPublicKey, json: Data("{}".utf8))) { error in
            XCTAssertEqual((error as? CodeNative.BridgeError)?.code, "auth")
        }
        XCTAssertEqual(SeedProvider.asks.count, 1, "the test provider is gone")
    }

    /// The state folder is in Application Support (never in the App Group, a chat's folders or the temporary folder,
    /// which the runtime mounts or binds for shells), and the test remotes exist only when the launch asks for them.
    func testConfigurationFolders() throws {
        let appData = base.appendingPathComponent("AppData", isDirectory: true)
        let plain = CodeCoordinator.engineFolders(appData: appData, arguments: ["Senko"])
        XCTAssertEqual(plain.stateDir, appData.appendingPathComponent("Engine", isDirectory: true))
        XCTAssertNil(plain.testRemoteRoot)
        let asked = CodeCoordinator.engineFolders(appData: appData, arguments: ["Senko", "-codeTestRemotes", "YES"])
        #if DEBUG
        XCTAssertEqual(asked.testRemoteRoot, appData.appendingPathComponent("TestRemotes", isDirectory: true))
        // An app data folder with a space (Application Support): file:// remotes can't hold one, so they live elsewhere.
        let spaced = base.appendingPathComponent("Application Support/Code/CodeTests/T1/AppData", isDirectory: true)
        let moved = try XCTUnwrap(CodeCoordinator.engineFolders(appData: spaced, arguments: ["-codeTestRemotes"]).testRemoteRoot)
        XCTAssertFalse(moved.path.contains(" "))
        XCTAssertEqual(moved.lastPathComponent, "T1")
        #else
        XCTAssertNil(asked.testRemoteRoot)
        #endif

        let app = CodeStore.applicationStore().appData
        let state = CodeCoordinator.engineFolders(appData: app, arguments: []).stateDir.standardizedFileURL.path
        for shared in [SenkoPaths.filesRoot, SenkoPaths.configRoot, SenkoPaths.sessionsRoot, FileManager.default.temporaryDirectory] {
            XCTAssertFalse(state.hasPrefix(shared.standardizedFileURL.path), shared.path)
        }
    }
}

/// A provider answering the RFC 8032 seed, recording each ask (kind and request).
private enum SeedProvider {
    struct Ask { let kind: UInt32; let request: Data }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var recorded: [Ask] = []
    static var asks: [Ask] { lock.withLock { recorded } }
    static func reset() { lock.withLock { recorded = [] } }

    static let entry: SeCredentialFn = { kind, request, length, out, capacity, outLength in
        let bytes = request.map { Data(bytes: $0, count: length) } ?? Data()
        SeedProvider.lock.withLock { SeedProvider.recorded.append(Ask(kind: kind, request: bytes)) }
        guard kind == UInt32(SE_CRED_SSH_SEED), let out, let outLength, capacity >= 32 else { return 1 }
        for (index, byte) in CodeCredentialProviderTests.seed.enumerated() { out[index] = byte }
        outLength.pointee = 32
        return 0
    }
}

private func hex(_ text: String) -> [UInt8] {
    var bytes: [UInt8] = []
    var index = text.startIndex
    while index < text.endIndex {
        let next = text.index(index, offsetBy: 2)
        bytes.append(UInt8(text[index..<next], radix: 16)!)
        index = next
    }
    return bytes
}
