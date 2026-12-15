#if DEBUG
import CryptoKit
import Foundation
import Security
import UIKit

/// Debug-only pairing and authenticated envelopes. Protocol behavior is specified
/// in docs/cleanroom/ios/debug-tooling-ios.md and exercised by the native probe.
final class DebugAuthenticator: @unchecked Sendable {
    static let shared = DebugAuthenticator()

    struct AuthFailure: Error {
        let code: String
        let message: String
    }

    private struct Grant: Codable {
        let tokId: String
        let keyHex: String
        let clientName: String
        let grantedAt: Date
        var lastUsed: Date
    }

    private let mutex = NSLock()
    private let store: URL
    private let diskQueue = DispatchQueue(label: "com.usesenko.debug-auth.persistence")
    private var grants: [String: Grant] = [:]
    private var savedAt: [String: Date] = [:]
    private var approvals: [String: Date] = [:]
    private var pairing = false
    private var nonceOrder: [Data] = []
    private var nonces = Set<Data>()
    private static let idleLifetime: TimeInterval = 30 * 86400

    private init() {
        store = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DebugAuth/tokens.json")
        if let bytes = try? Data(contentsOf: store), let records = try? JSONDecoder().decode([Grant].self, from: bytes) {
            for record in records { grants[record.tokId] = record }
        }
    }

    var authRequired: Bool {
        UserDefaults.standard.object(forKey: "debug.auth.required") == nil
            ? true : UserDefaults.standard.bool(forKey: "debug.auth.required")
    }

    func setAuthRequired(_ required: Bool) {
        UserDefaults.standard.set(required, forKey: "debug.auth.required")
    }

    func listTokens() -> [[String: Any]] {
        let snapshot = locked { Array(grants.values) }
        let formatter = ISO8601DateFormatter()
        return snapshot.sorted { $0.grantedAt < $1.grantedAt }.map { grant in
            ["tok": grant.tokId, "clientName": grant.clientName,
             "grantedAt": formatter.string(from: grant.grantedAt),
             "lastUsed": formatter.string(from: grant.lastUsed)]
        }
    }

    func revoke(tokId: String) -> Bool {
        let write = locked { () -> DispatchWorkItem? in
            guard grants.removeValue(forKey: tokId) != nil else { return nil }
            savedAt.removeValue(forKey: tokId)
            return scheduleSave()
        }
        write?.wait()
        return write != nil
    }

    func revokeAll() -> Int {
        let (count, write) = locked {
            let count = grants.count
            grants.removeAll()
            savedAt.removeAll()
            approvals.removeAll()
            return (count, scheduleSave())
        }
        write.wait()
        return count
    }

    func handlePair(body: [String: Any], isLoopback: Bool) async -> (status: String, json: String) {
        guard let name = body["client_name"] as? String, !name.isEmpty else {
            return pairError("400 Bad Request", "bad_request", "client_name is required")
        }
        let plain = body["plain"] as? Bool == true
        if plain && !isLoopback {
            return pairError("403 Forbidden", "plain_forbidden", "Plain grant is localhost/USB only; use X25519 mode")
        }
        var peerBytes: Data?
        if !plain {
            guard let text = body["pub"] as? String, let decoded = Data(base64Encoded: text), decoded.count == 32 else {
                return pairError("400 Bad Request", "bad_request", "Provide plain:true or pub (base64 raw 32B X25519)")
            }
            peerBytes = decoded
        }
        let acquired = locked { () -> Bool in
            guard !pairing else { return false }
            pairing = true
            return true
        }
        guard acquired else { return pairError("429 Too Many Requests", "pair_busy", "Pairing already in progress") }
        defer { locked { pairing = false } }
        let trusted = locked { approvals[name].map { Date().timeIntervalSince($0) < 600 } ?? false }
        if !trusted {
            let fingerprint = peerBytes.map { Self.hex(Data(SHA256.hash(data: $0).prefix(4))) }
            guard await Self.requestConsent(client: name, fingerprint: fingerprint) else {
                return pairError("403 Forbidden", "pair_denied", "Pairing was denied")
            }
        }
        var key = Data(count: 32)
        let status = key.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else { return pairError("500 Internal Server Error", "internal", "Unable to generate token") }
        let now = Date()
        var result: [String: Any] = ["expires": Int(now.timeIntervalSince1970 + Self.idleLifetime)]
        if let peerBytes {
            do {
                let privateKey = Curve25519.KeyAgreement.PrivateKey()
                let publicKey = privateKey.publicKey.rawRepresentation
                let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerBytes)
                let shared = try privateKey.sharedSecretFromKeyAgreement(with: peer).withUnsafeBytes { Data($0) }
                let wrapKey = Self.mac(shared, Data("senko-dbg-pair".utf8) + peerBytes + publicKey)
                let pad = Self.mac(wrapKey, Data("senko-dbg-wrap".utf8))
                result["pub"] = publicKey.base64EncodedString()
                result["token_ct"] = Self.hex(Data(zip(key, pad).map { $0.0 ^ $0.1 }))
            } catch {
                return pairError("400 Bad Request", "bad_request", "X25519 key agreement failed")
            }
        } else {
            result["token"] = Self.hex(key)
        }
        let id = Self.hex(Data(SHA256.hash(data: key).prefix(4)))
        let write = locked {
            grants[id] = Grant(tokId: id, keyHex: Self.hex(key), clientName: name, grantedAt: now, lastUsed: now)
            approvals[name] = now
            return scheduleSave()
        }
        write.wait()
        return ("200 OK", Self.json(result))
    }

    static func looksLikeEnvelope(_ obj: [String: Any]) -> Bool {
        obj["v"] as? Int == 1 && obj["tok"] is String && obj["ct"] is String
    }

    func openEnvelope(_ obj: [String: Any]) throws -> (plaintext: String, sealResponse: (String) -> String) {
        guard let token = obj["tok"] as? String, let tokenBytes = Self.unhex(token), tokenBytes.count == 4,
              let timestamp = obj["ts"] as? Int, timestamp >= 0,
              let nonceText = obj["nonce"] as? String, let nonce = Self.unhex(nonceText), nonce.count == 16,
              let text = obj["ct"] as? String, let ciphertext = Data(base64Encoded: text),
              let tagText = obj["tag"] as? String, let tag = Self.unhex(tagText), tag.count == 32 else {
            throw AuthFailure(code: "bad_envelope", message: "Malformed envelope fields")
        }
        let now = Date()
        let (lookup, expiryWrite) = locked { activeGrant(token, now: now) }
        expiryWrite?.wait()
        let snapshot = try lookup.get()
        guard let key = Self.unhex(snapshot.keyHex), key.count == 32 else {
            throw AuthFailure(code: "token_unknown", message: "Corrupt token record")
        }
        guard abs(now.timeIntervalSince1970 - Double(timestamp)) <= 120 else {
            throw AuthFailure(code: "ts_skew", message: "Timestamp outside ±120s window")
        }
        let macKey = Self.mac(key, Data("senko-dbg-v1|mac".utf8) + nonce)
        let signed = Data("v1".utf8) + tokenBytes + Self.bigEndian(UInt64(timestamp)) + nonce + ciphertext
        let expected = Self.mac(macKey, signed)
        var difference: UInt8 = 0
        for index in expected.indices { difference |= expected[index] ^ tag[index] }
        guard difference == 0 else { throw AuthFailure(code: "bad_tag", message: "MAC verification failed") }
        let requestKey = Self.mac(key, Data("senko-dbg-v1|enc-req".utf8) + nonce)
        let plaintext = String(data: Self.crypt(requestKey, nonce: nonce, input: ciphertext), encoding: .utf8)
        // Cryptography uses an immutable snapshot. Revalidate the grant before
        // committing so revocation during expensive work cannot revive a token.
        let (committed, write) = locked { () -> (Result<String, AuthFailure>, DispatchWorkItem?) in
            let committedAt = Date()
            let (current, expiredWrite) = activeGrant(token, now: committedAt)
            switch current {
            case .failure(let error): return (.failure(error), expiredWrite)
            case .success(var grant):
                guard grant.keyHex == snapshot.keyHex, grant.grantedAt == snapshot.grantedAt else {
                    return (.failure(AuthFailure(code: "token_unknown", message: "Unknown token id")), nil)
                }
                // Cache decoded bytes so alternate hex casing cannot bypass replay checks.
                guard nonces.insert(nonce).inserted else {
                    return (.failure(AuthFailure(code: "nonce_replayed", message: "Duplicate nonce")), nil)
                }
                nonceOrder.append(nonce)
                if nonceOrder.count > 1024 { nonces.remove(nonceOrder.removeFirst()) }
                guard let plaintext else {
                    return (.failure(AuthFailure(code: "bad_tag", message: "Decrypted payload is not UTF-8")), nil)
                }
                grant.lastUsed = committedAt
                grants[token] = grant
                var write: DispatchWorkItem?
                if savedAt[token].map({ committedAt.timeIntervalSince($0) >= 3600 }) ?? true {
                    savedAt[token] = committedAt
                    write = scheduleSave()
                }
                return (.success(plaintext), write)
            }
        }
        write?.wait()
        let opened = try committed.get()
        let responseKey = Self.mac(key, Data("senko-dbg-v1|enc-resp".utf8) + nonce)
        return (opened, { response in
            let encrypted = Self.crypt(responseKey, nonce: nonce, input: Data(response.utf8))
            return Self.json(["v": 1, "nonce": nonceText, "ct": encrypted.base64EncodedString(),
                              "tag": Self.hex(Self.mac(macKey, Data("resp".utf8) + nonce + encrypted))])
        })
    }

    /// Caller holds mutex; expiration and its persisted snapshot are one update.
    private func activeGrant(_ token: String, now: Date) -> (Result<Grant, AuthFailure>, DispatchWorkItem?) {
        guard let grant = grants[token] else {
            return (.failure(AuthFailure(code: "token_unknown", message: "Unknown token id")), nil)
        }
        guard now.timeIntervalSince(grant.lastUsed) <= Self.idleLifetime else {
            grants.removeValue(forKey: token)
            savedAt.removeValue(forKey: token)
            return (.failure(AuthFailure(code: "token_expired", message: "Token idle for over 30 days")), scheduleSave())
        }
        return (.success(grant), nil)
    }

    static func authErrorJSON(_ code: String, _ message: String) -> String {
        json(["error": ["code": code, "message": message, "server_ts": Int(Date().timeIntervalSince1970)]])
    }

    private func pairError(_ status: String, _ code: String, _ message: String) -> (status: String, json: String) {
        (status, Self.authErrorJSON(code, message))
    }

    private func locked<T>(_ work: () throws -> T) rethrows -> T {
        mutex.lock()
        defer { mutex.unlock() }
        return try work()
    }

    /// Enqueue immutable snapshots while holding mutex, preserving mutation order.
    /// Callers wait only after releasing mutex. Encoding and I/O use another queue.
    private func scheduleSave() -> DispatchWorkItem {
        let snapshot = Array(grants.values)
        let destination = store
        let write = DispatchWorkItem {
            do {
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                let data = try JSONEncoder().encode(snapshot)
                try data.write(to: destination, options: .atomic)
            } catch {
                // Never log token material.
                NSLog("Debug authentication token persistence failed: %@", String(describing: error))
            }
        }
        diskQueue.async(execute: write)
        return write
    }

    private static func json(_ value: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    private static func hex(_ bytes: Data) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func unhex(_ text: String) -> Data? {
        let chars = Array(text.utf8)
        guard chars.count.isMultiple(of: 2) else { return nil }
        var bytes = Data()
        bytes.reserveCapacity(chars.count / 2)
        for index in stride(from: 0, to: chars.count, by: 2) {
            guard let high = nibble(chars[index]), let low = nibble(chars[index + 1]) else { return nil }
            bytes.append(high * 16 + low)
        }
        return bytes
    }

    private static func nibble(_ char: UInt8) -> UInt8? {
        switch char {
        case 48...57: return char - 48
        case 65...70: return char - 55
        case 97...102: return char - 87
        default: return nil
        }
    }

    private static func mac(_ key: Data, _ message: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: key)))
    }

    private static func bigEndian<T: FixedWidthInteger>(_ value: T) -> Data {
        var number = value.bigEndian
        return withUnsafeBytes(of: &number) { Data($0) }
    }

    private static func crypt(_ key: Data, nonce: Data, input: Data) -> Data {
        var result = Data(count: input.count)
        for start in stride(from: 0, to: input.count, by: 32) {
            let block = mac(key, nonce + bigEndian(UInt32(start / 32)))
            for offset in 0..<min(32, input.count - start) { result[start + offset] = input[start + offset] ^ block[offset] }
        }
        return result
    }

    @MainActor private static func requestConsent(client: String, fingerprint: String?) async -> Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              let window = scene.windows.first(where: \.isKeyWindow), var presenter = window.rootViewController else { return false }
        while let presented = presenter.presentedViewController { presenter = presented }
        return await withCheckedContinuation { continuation in
            let message = "Allow \(client) to use debug RPC?" + (fingerprint.map { "\nFingerprint: \($0)" } ?? "")
            let alert = UIAlertController(title: "Debug pairing", message: message, preferredStyle: .alert)
            let decision = PairDecision(continuation)
            alert.addAction(UIAlertAction(title: "Deny", style: .cancel) { _ in decision.finish(false) })
            alert.addAction(UIAlertAction(title: "Allow", style: .default) { _ in decision.finish(true) })
            presenter.present(alert, animated: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
                if decision.finish(false) { alert.dismiss(animated: true) }
            }
        }
        #endif
    }

    @MainActor private final class PairDecision {
        private var continuation: CheckedContinuation<Bool, Never>?
        init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = continuation }
        @discardableResult func finish(_ allowed: Bool) -> Bool {
            guard let pending = continuation else { return false }
            continuation = nil
            pending.resume(returning: allowed)
            return true
        }
    }
}
#endif
