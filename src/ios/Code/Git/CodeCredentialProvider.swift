import Foundation
import SenkoCode

/// The engine's credential provider (`se_set_credential_provider`, src/shared/core/include/senko_code.h): the one way
/// a secret reaches the engine. The core calls `entry` on one of its job threads (and, for SE_SSH_PUBLIC_KEY, on the
/// caller's, which is why hosts make that call off the main thread), so it touches no main-actor state: the token is
/// read from the Keychain at the moment of use (`EnvVarStore.loadValueSync`, the GitHub integration's keys, GH_TOKEN
/// first), never kept, and given only for https on github.com's default port. Its bytes are wiped from this side's
/// buffer after the copy (Swift's own String copies can't be). The SSH seed (`SE_CRED_SSH_SEED`) is read from the
/// device key's Keychain item (`CodeDeviceKey`) at the moment of the request, copied straight into the engine's buffer
/// and wiped on this side; it never becomes a `String`, a property or a log line.
/// Nothing here logs. Registered once by `CodeCoordinator` with SE_CONFIGURE. Android twin: code/git/CodeCredentialProvider.kt.
enum CodeCredentialProvider {
    /// The GitHub integration's credential keys, in the order the integration uses them (catalog.json).
    static let tokenKeys = ["GH_TOKEN", "GITHUB_TOKEN"]
    static let githubHost = "github.com"
    /// A request is a short JSON object; anything longer is refused unread.
    static let maxRequestBytes = 8192
    static let purposes: Set<String> = ["clone", "fetch", "pull", "push"]

    /// Registers `entry` with the core (again is fine).
    static func register() { install(entry) }

    /// Registers `provider` (nil removes it). Tests install their own and put `entry` back.
    static func install(_ provider: SeCredentialFn?) { se_set_credential_provider(provider) }

    /// The C function the core calls.
    static let entry: SeCredentialFn = { kind, request, length, out, capacity, outLength in
        CodeCredentialProvider.respond(kind: kind, request: request, length: length, out: out, capacity: capacity,
                                       outLength: outLength, token: CodeCredentialProvider.storedToken,
                                       seed: CodeCredentialProvider.storedSeed)
    }

    /// Lends the device key's seed to `body` (the Keychain read now, wiped after); false without one.
    static func storedSeed(_ body: (UnsafeRawBufferPointer) -> Bool) -> Bool {
        CodeDeviceKey.withSeed(CodeDeviceKey.providerItem ?? .device, body) ?? false
    }

    /// The token stored for the GitHub integration, read now.
    static func storedToken() -> String? {
        for key in tokenKeys {
            if let value = EnvVarStore.loadValueSync(forKey: key)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                return value
            }
        }
        return nil
    }

    /// The first non-blank value of `tokenKeys` in `values`, trimmed (the integration's rule, `effectiveKey`).
    static func token(from values: [String: String]) -> String? {
        for key in tokenKeys {
            if let value = values[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty { return value }
        }
        return nil
    }

    /// The provider's answer: 0 with the token in `out` for a GitHub token request that `allowsToken`, or with the
    /// seed's 32 bytes for the SSH seed request (`{"kind":"sshSeed","purpose":"ssh"}`); 1 ("none") otherwise, with
    /// nothing written. `token` and `seed` are read only once their request passed; `seed` lends the bytes to the copy
    /// and wipes its own after.
    static func respond(kind: UInt32, request: UnsafePointer<UInt8>?, length: Int, out: UnsafeMutablePointer<UInt8>?,
                        capacity: Int, outLength: UnsafeMutablePointer<Int>?, token: () -> String?,
                        seed: ((UnsafeRawBufferPointer) -> Bool) -> Bool = { _ in false }) -> Int32 {
        outLength?.pointee = 0
        guard let request, let out, let outLength, (1...maxRequestBytes).contains(length) else { return 1 }
        let data = Data(bytes: request, count: length)
        if kind == UInt32(SE_CRED_SSH_SEED) {
            guard capacity >= CodeDeviceKey.seedBytes,
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  object["kind"] as? String == "sshSeed", object["purpose"] as? String == "ssh" else { return 1 }
            let lent = seed { bytes in
                guard bytes.count == CodeDeviceKey.seedBytes, let base = bytes.baseAddress else { return false }
                out.update(from: base.assumingMemoryBound(to: UInt8.self), count: bytes.count)
                outLength.pointee = bytes.count
                return true
            }
            if !lent { outLength.pointee = 0 }
            return lent ? 0 : 1
        }
        guard kind == UInt32(SE_CRED_GITHUB_TOKEN) else { return 1 }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["kind"] as? String == "githubToken", let purpose = object["purpose"] as? String, purposes.contains(purpose),
              let url = object["url"] as? String, let host = object["host"] as? String,
              allowsToken(url: url, host: host),
              let value = token() else { return 1 }
        var bytes = Array(value.utf8)
        defer { wipe(&bytes) }
        guard !bytes.isEmpty, bytes.count <= capacity, bytes.allSatisfy({ (33...126).contains($0) }) else { return 1 }
        bytes.withUnsafeBufferPointer { source in out.update(from: source.baseAddress!, count: source.count) }
        outLength.pointee = bytes.count
        return 0
    }

    /// Whether a token may go with `url`: `https://`, no user name or password, query, fragment, space, backslash,
    /// control or non-ASCII character, an authority that is exactly github.com (any case, one final dot dropped) on
    /// the default port (none or 443), and `host` naming the same.
    static func allowsToken(url: String, host: String) -> Bool {
        guard url.utf8.count <= 2048, url.utf8.allSatisfy({ (33...126).contains($0) }),
              !url.contains("?"), !url.contains("#"), !url.contains("\\"), !url.contains("%"),
              url.lowercased().hasPrefix("https://"), normalized(host) == githubHost else { return false }
        let rest = url.dropFirst("https://".count)
        let authority = rest.prefix { $0 != "/" }
        guard !authority.contains("@"), !authority.contains("["), rest.count > authority.count else { return false }
        var name = authority
        if let colon = authority.lastIndex(of: ":") {
            guard authority[authority.index(after: colon)...] == "443" else { return false }
            name = authority[..<colon]
        }
        return normalized(String(name)) == githubHost
    }

    /// Lowercase ASCII without one final dot; nil for anything else (non-ASCII, empty labels).
    static func normalized(_ host: String) -> String? {
        guard host.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
        var name = host.lowercased()
        if name.hasSuffix(".") { name.removeLast() }
        guard !name.isEmpty, !name.hasPrefix("."), !name.hasSuffix("."), !name.contains("..") else { return nil }
        return name
    }

    private static func wipe(_ bytes: inout [UInt8]) {
        bytes.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress { _ = memset_s(base, raw.count, 0, raw.count) }
        }
    }
}
