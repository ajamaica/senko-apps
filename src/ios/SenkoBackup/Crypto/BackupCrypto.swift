import CryptoKit
import Security
import Foundation

/// The `senkobak-enc/1` layer (and `minisbak-enc/1` for older packages).
///
/// Key hierarchy:
///   KEK      = PBKDF2-HMAC-SHA256(passphrase bytes, 16-byte salt, iterations, 32)
///   subkeys  = HKDF-SHA256(KEK, empty salt, "<prefix>/data" | "/secrets" | "/mac" | "/verify", 32)
///   verifier = Base64(HMAC-SHA256(verify key, "<prefix>-v1")[0..<16])
///
/// A member is `MBK1` followed by segments: a 4-byte big-endian length, then
/// AES-256-GCM nonce ‖ ciphertext ‖ tag over at most 4 MiB of plaintext, with
/// `"<member path>#<segment index>"` as associated data. Android implements the
/// same bytes; the cross-platform vectors live in BackupCryptoVectorTests.
enum BackupCrypto {
    static let scheme = "senkobak-enc/1"
    static let legacyScheme = "minisbak-enc/1"
    static let kdfAlgorithm = "pbkdf2-hmac-sha256"
    static let defaultIterations = 600_000
    static let segmentSize = 4 * 1024 * 1024
    static let magic = Data([0x4D, 0x42, 0x4B, 0x31]) // "MBK1"
    static let encryptedSuffix = ".enc"

    /// Members that always stay readable without the passphrase.
    static let plaintextMembers: Set<String> = ["manifest.json", "manifest.mac", "rescue.json", "manifest.rescue.json"]
    static let secretsMember = "secrets.json"

    struct Keys {
        let data: SymmetricKey
        let secrets: SymmetricKey
        let mac: SymmetricKey
        let verify: SymmetricKey
        let labelPrefix: String

        var verifier: String {
            let tag = HMAC<SHA256>.authenticationCode(for: Data("\(labelPrefix)-v1".utf8), using: verify)
            return Data(tag).prefix(16).base64EncodedString()
        }

        func verifierMatches(_ candidate: String) -> Bool {
            BackupCrypto.constantTimeEqual(Data(verifier.utf8), Data(candidate.trimmingCharacters(in: .whitespacesAndNewlines).utf8))
        }

        /// The key for a member path as shipped (with or without `.enc`).
        func key(forMember path: String) -> SymmetricKey {
            let bare = path.hasSuffix(BackupCrypto.encryptedSuffix) ? String(path.dropLast(4)) : path
            return bare == BackupCrypto.secretsMember ? secrets : data
        }
    }

    // MARK: - Keys

    static func labelPrefix(forScheme scheme: String) throws -> String {
        switch scheme {
        case Self.scheme: return "senkobak"
        case legacyScheme: return "minisbak"
        default: throw BackupError.unsupportedScheme(scheme)
        }
    }

    static func deriveKeys(passphrase: String, kdf: BackupManifest.Encryption.KDF, scheme: String = Self.scheme) throws -> Keys {
        let prefix = try labelPrefix(forScheme: scheme)
        guard kdf.alg == kdfAlgorithm else { throw BackupError.unsupportedKDF(kdf.alg) }
        guard let salt = Data(base64Encoded: kdf.salt), !salt.isEmpty else {
            throw BackupError.unreadablePackage("invalid KDF salt")
        }
        guard kdf.iterations > 0 else { throw BackupError.unreadablePackage("invalid KDF iterations") }
        let kek = try pbkdf2(password: Data(passphrase.utf8), salt: salt, iterations: kdf.iterations)
        func subkey(_ label: String) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: kek, salt: Data(), info: Data("\(prefix)/\(label)".utf8), outputByteCount: 32)
        }
        return Keys(data: subkey("data"), secrets: subkey("secrets"), mac: subkey("mac"), verify: subkey("verify"),
                    labelPrefix: prefix)
    }

    /// A fresh KDF block with a random 16-byte salt.
    static func newKDF(iterations: Int = defaultIterations) -> BackupManifest.Encryption.KDF {
        var salt = Data(count: 16)
        let status = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        precondition(status == errSecSuccess, "system random generator failed")
        return .init(alg: kdfAlgorithm, iterations: iterations, salt: salt.base64EncodedString())
    }

    /// PBKDF2 through CommonCrypto (imported by the bridging header). The
    /// password is passed with its length, so an embedded NUL does not cut it short.
    static func pbkdf2(password: Data, salt: Data, iterations: Int) throws -> SymmetricKey {
        var derived = Data(count: 32)
        let status = derived.withUnsafeMutableBytes { out in
            password.withUnsafeBytes { pass in
                salt.withUnsafeBytes { saltBytes in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        pass.baseAddress?.assumingMemoryBound(to: CChar.self), password.count,
                        saltBytes.baseAddress?.assumingMemoryBound(to: UInt8.self), salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations),
                        out.baseAddress?.assumingMemoryBound(to: UInt8.self), 32)
                }
            }
        }
        guard status == 0 else { throw BackupError.unreadablePackage("key derivation failed (\(status))") }
        return SymmetricKey(data: derived)
    }

    // MARK: - Manifest MAC

    /// Base64 HMAC-SHA256 over the manifest's exact stored bytes.
    static func manifestMAC(_ raw: Data, key: SymmetricKey) -> String {
        Data(HMAC<SHA256>.authenticationCode(for: raw, using: key)).base64EncodedString()
    }

    static func macMatches(_ raw: Data, mac: String, key: SymmetricKey) -> Bool {
        constantTimeEqual(Data(manifestMAC(raw, key: key).utf8), Data(mac.trimmingCharacters(in: .whitespacesAndNewlines).utf8))
    }

    static func constantTimeEqual(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var difference: UInt8 = 0
        for (x, y) in zip(a, b) { difference |= x ^ y }
        return difference == 0
    }

    // MARK: - Members

    static func aad(path: String, segment: Int) -> Data { Data("\(path)#\(segment)".utf8) }

    /// Encrypts `source` into `destination` as the member `memberPath` (the
    /// package-relative name it will ship under, `.enc` included).
    static func encryptFile(at source: URL, to destination: URL, key: SymmetricKey, memberPath: String) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        // Writing empty data replaces whatever was at the destination.
        try Data().write(to: destination)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        try output.write(contentsOf: magic)
        var index = 0
        while true {
            let chunk = try autoreleasepool { try input.read(upToCount: segmentSize) ?? Data() }
            if chunk.isEmpty { break }
            try output.write(contentsOf: try sealSegment(chunk, key: key, path: memberPath, index: index))
            index += 1
            if chunk.count < segmentSize { break }
        }
    }

    /// Decrypts a member file written by `encryptFile` (or by Android).
    static func decryptFile(at source: URL, to destination: URL, key: SymmetricKey, memberPath: String) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        try Data().write(to: destination)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        guard try input.read(upToCount: 4) == magic else { throw BackupError.memberDamaged(memberPath) }
        var index = 0
        let maxSegment = 12 + segmentSize + 16
        while true {
            let header = try input.read(upToCount: 4) ?? Data()
            if header.isEmpty { break }
            guard header.count == 4 else { throw BackupError.memberDamaged(memberPath) }
            let length = header.reduce(0) { ($0 << 8) | Int($1) }
            guard length >= 28, length <= maxSegment else { throw BackupError.memberDamaged(memberPath) }
            let body = try input.read(upToCount: length) ?? Data()
            guard body.count == length else { throw BackupError.memberDamaged(memberPath) }
            try output.write(contentsOf: try openSegment(body, key: key, path: memberPath, index: index))
            index += 1
        }
    }

    static func sealSegment(_ plaintext: Data, key: SymmetricKey, path: String, index: Int) throws -> Data {
        guard let combined = try AES.GCM.seal(plaintext, using: key, authenticating: aad(path: path, segment: index)).combined else {
            throw BackupError.writeFailed("encryption failed")
        }
        var length = UInt32(combined.count).bigEndian
        var framed = Data(bytes: &length, count: 4)
        framed.append(combined)
        return framed
    }

    static func openSegment(_ combined: Data, key: SymmetricKey, path: String, index: Int) throws -> Data {
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            return try AES.GCM.open(box, using: key, authenticating: aad(path: path, segment: index))
        } catch {
            throw BackupError.memberDamaged(path)
        }
    }

    /// In-memory forms, for small members and tests.
    static func encrypt(_ plaintext: Data, key: SymmetricKey, memberPath: String) throws -> Data {
        var out = magic
        var offset = 0
        var index = 0
        while offset < plaintext.count {
            let end = min(offset + segmentSize, plaintext.count)
            out.append(try sealSegment(plaintext.subdata(in: offset..<end), key: key, path: memberPath, index: index))
            offset = end
            index += 1
        }
        return out
    }

    static func decrypt(_ member: Data, key: SymmetricKey, memberPath: String) throws -> Data {
        let bytes = [UInt8](member)
        guard bytes.count >= 4, Data(bytes[0..<4]) == magic else { throw BackupError.memberDamaged(memberPath) }
        var cursor = 4
        var index = 0
        var out = Data()
        while cursor < bytes.count {
            guard bytes.count - cursor >= 4 else { throw BackupError.memberDamaged(memberPath) }
            let length = bytes[cursor..<cursor + 4].reduce(0) { ($0 << 8) | Int($1) }
            cursor += 4
            guard length >= 28, bytes.count - cursor >= length else { throw BackupError.memberDamaged(memberPath) }
            out.append(try openSegment(Data(bytes[cursor..<cursor + length]), key: key, path: memberPath, index: index))
            cursor += length
            index += 1
        }
        return out
    }
}
