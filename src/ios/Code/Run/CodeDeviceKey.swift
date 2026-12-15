import Foundation
import Security
import UIKit

/// This device's SSH key for build machines: 32 random bytes, the Ed25519 seed the engine makes the key from
/// (`SE_SSH_PUBLIC_KEY`, `SE_CRED_SSH_SEED`). It lives in one Keychain item and nowhere else: a generic password,
/// service `com.usesenko.code.ssh`, account `device-ed25519`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`,
/// `kSecAttrSynchronizable` false (unlike `EnvVarStore`'s items it never syncs, and a backup restored on another device
/// can't bring it). The seed is read only inside the engine's credential callback (`CodeCredentialProvider`), copied
/// into the engine's buffer and wiped here; it is never kept in a property, a `String`, a log, an error, a file, the
/// pasteboard or an environment. Only the public half (`SE_SSH_PUBLIC_KEY`) is ever shown. Nothing here logs.
/// Android twin: code/run/CodeDeviceKey.kt (a Keystore-wrapped file in `noBackupFilesDir`).
enum CodeDeviceKey {
    static let service = "com.usesenko.code.ssh"
    static let account = "device-ed25519"
    static let seedBytes = 32

    /// Where a seed lives: the device's item, or a test's own.
    struct Item: Equatable, Sendable {
        let service: String
        let account: String
        static let device = Item(service: CodeDeviceKey.service, account: CodeDeviceKey.account)
    }

    /// Secure storage refused (for example before the first unlock). The status is the Keychain's; no secret.
    struct Unavailable: Error, Equatable, CustomStringConvertible {
        let status: OSStatus
        var description: String { "Keychain status \(status)" }
    }

    /// Makes the device key when there is none; keeps the one there is. A read the Keychain refuses is not "no key":
    /// it throws and nothing is replaced.
    static func ensure(_ item: Item = .device) throws {
        #if DEBUG
        if item == .device, testSeed() != nil { return }
        #endif
        var query = base(item)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw Unavailable(status: status) }
        try add(item)
    }

    /// A new key in place of the old one (machines then need the new public key).
    static func reset(_ item: Item = .device) throws {
        let status = SecItemDelete(base(item) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Unavailable(status: status) }
        try add(item)
    }

    /// Calls `body` with the seed's 32 bytes, then wipes this side's copy; nil when there is no usable seed. The bytes
    /// are valid only inside `body`.
    static func withSeed<T>(_ item: Item = .device, _ body: (UnsafeRawBufferPointer) -> T) -> T? {
        #if DEBUG
        if item == .device, var seed = testSeed() {
            defer { wipe(&seed) }
            return seed.withUnsafeBytes(body)
        }
        #endif
        var query = base(item)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let found,
              CFGetTypeID(found) == CFDataGetTypeID() else { return nil }
        let data = found as! CFData // swiftlint:disable:this force_cast
        let count = CFDataGetLength(data)
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        // The Keychain's copy is ours alone (returned retained): wiped in place before it is released.
        defer { _ = memset_s(UnsafeMutableRawPointer(mutating: bytes), count, 0, count) }
        guard count == seedBytes else { return nil }
        return body(UnsafeRawBufferPointer(start: bytes, count: count))
    }

    /// The Keychain item the app's credential provider reads: the device's. Tests point it at their own.
    static var providerItem: Item? {
        get { lock.withLock { overriddenItem } }
        set {
            #if DEBUG
            lock.withLock { overriddenItem = newValue }
            #endif
        }
    }

    /// The public key line's comment: `senko-` and this device's name, reduced to what an `authorized_keys` comment
    /// may hold here (`[A-Za-z0-9._@-]`, at most 64 bytes), so the person can tell their devices apart on the machine.
    @MainActor
    static func comment(deviceName: String = DeviceIdentity.displayName) -> String {
        var name = ""
        var lastDash = false
        for scalar in deviceName.unicodeScalars {
            let allowed = scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || "._".unicodeScalars.contains(scalar))
            if allowed { name.unicodeScalars.append(scalar); lastDash = false }
            else if !lastDash, !name.isEmpty { name.append("-"); lastDash = true }
        }
        while name.hasSuffix("-") { name.removeLast() }
        let comment = name.isEmpty ? "senko" : "senko-" + name
        return String(comment.prefix(64))
    }

    #if DEBUG
    /// Tests only: `seed` as `item`'s key (exactly 32 bytes).
    static func store(_ seed: Data, in item: Item) throws {
        guard seed.count == seedBytes else { throw Unavailable(status: errSecParam) }
        delete(item)
        var bytes = [UInt8](seed)
        defer { wipe(&bytes) }
        try add(item, bytes: &bytes)
    }

    /// Tests only: removes `item`.
    static func delete(_ item: Item) {
        SecItemDelete(base(item) as CFDictionary)
    }

    /// UI tests only (`-codeTestDeviceSeed <64 hex digits>`): a test key kept in memory in place of the device's, so a
    /// test never writes the device's Keychain item. A fresh copy per call; the caller wipes it.
    private static func testSeed() -> [UInt8]? {
        guard let hex = UserDefaults.standard.string(forKey: "codeTestDeviceSeed"), hex.utf8.count == seedBytes * 2 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(seedBytes)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return bytes
    }
    #endif

    // MARK: Plumbing

    private static let lock = NSLock()
    nonisolated(unsafe) private static var overriddenItem: Item?

    private static func base(_ item: Item) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: item.service,
         kSecAttrAccount as String: item.account,
         kSecAttrSynchronizable as String: kCFBooleanFalse!]
    }

    /// A new random seed as `item`.
    private static func add(_ item: Item) throws {
        var bytes = [UInt8](repeating: 0, count: seedBytes)
        defer { wipe(&bytes) }
        let random = bytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, seedBytes, $0.baseAddress!) }
        guard random == errSecSuccess else { throw Unavailable(status: random) }
        try add(item, bytes: &bytes)
    }

    /// Adds `bytes` as `item`'s value without another copy on this side: the Keychain is handed a view of `bytes`,
    /// which the caller wipes.
    private static func add(_ item: Item, bytes: inout [UInt8]) throws {
        let status: OSStatus = bytes.withUnsafeMutableBufferPointer { buffer in
            guard let value = CFDataCreateWithBytesNoCopy(nil, buffer.baseAddress, buffer.count, kCFAllocatorNull) else {
                return errSecAllocate
            }
            var attributes = base(item)
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            attributes[kSecValueData as String] = value
            return SecItemAdd(attributes as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Unavailable(status: status) }
    }

    private static func wipe(_ bytes: inout [UInt8]) {
        bytes.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress { _ = memset_s(base, raw.count, 0, raw.count) }
        }
    }
}
