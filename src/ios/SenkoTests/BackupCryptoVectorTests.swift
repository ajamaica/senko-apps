import CryptoKit
import XCTest
@testable import Senko

/// Cross-platform vectors for the backup encryption layer. Android's
/// BackupCryptoInteropTest pins the same numbers; if one of these fails, the
/// two platforms can no longer open each other's packages. Never "fix" a
/// failure by changing a constant.
final class BackupCryptoVectorTests: XCTestCase {
    private let passphrase = "correct horse battery staple"
    private let kdf = BackupManifest.Encryption.KDF(alg: "pbkdf2-hmac-sha256", iterations: 1000, salt: "AAECAwQFBgcICQoLDA0ODw==")

    /// One member exactly as iOS sealed it (MBK1 ‖ length ‖ nonce‖ciphertext‖tag)
    /// with the legacy data key and AAD "data/sessions.jsonl.enc#0". Taken from
    /// Android's interop test, which decrypts the same bytes.
    private let sealedMember = "TUJLMQAAAD8EgVPFKPTCBDN3EmM5sEjMaXvnbYAFoh2TaHYP30AS1vzNgZXgkGPajHA0unS8EG/0xljHOifRGMXozEKsRqg="

    private func hex(_ key: SymmetricKey) -> String {
        key.withUnsafeBytes { Data($0) }.map { String(format: "%02x", $0) }.joined()
    }

    func testSenkobakSubkeysVerifierAndMACMatchAndroid() throws {
        let keys = try BackupCrypto.deriveKeys(passphrase: passphrase, kdf: kdf, scheme: "senkobak-enc/1")
        XCTAssertEqual(hex(keys.data), "0b57a06cf12504d1b7c5cbd4365bc21463e976ccce5f1f9187f6f4f65d5207b2")
        XCTAssertEqual(hex(keys.secrets), "fcc0c643ca9c96af95ccf7d33452dabdd6f072d0a1df98baa4be21f11ccc3f28")
        XCTAssertEqual(hex(keys.mac), "20e2b25e2ad275546373c714bcaefcd423bf9098d5f808b5ccac997eece31a29")
        XCTAssertEqual(hex(keys.verify), "0f3453b563a7e499257fd54d5af7be9855090a1fa41c9e15ba2b235e5ae81e51")
        XCTAssertEqual(keys.verifier, "mq8q8uPmy3rv/RHrxHEL/Q==")
        let raw = Data(#"{"format":"senkobak/1","backup_id":"vector"}"#.utf8)
        XCTAssertEqual(BackupCrypto.manifestMAC(raw, key: keys.mac), "tYTiwI0Xni/ElMe6l1J90tmw+aFhQbeWviZGvOzTaWQ=")
    }

    func testMinisbakSubkeysVerifierAndMACMatchAndroid() throws {
        let keys = try BackupCrypto.deriveKeys(passphrase: passphrase, kdf: kdf, scheme: "minisbak-enc/1")
        XCTAssertEqual(hex(keys.data), "ae303eafb0a710d3e05d5534afa94cf3fe54f6f84bee1321fa9695e69105f8d3")
        XCTAssertEqual(hex(keys.secrets), "91ca94b4dbab6c1a77a5444728cc9308823320338b487d66ab5e18ff9bcb1cf5")
        XCTAssertEqual(hex(keys.mac), "59bcc9ccbc482af8c8eb747159f3c0d1a72c45d9ff716d700e22889ab3204ef4")
        XCTAssertEqual(hex(keys.verify), "46650d28362b9ac3451420286efd1205b9ac450f7273d0bfe8466fb3b66e4d27")
        XCTAssertEqual(keys.verifier, "OOjvlVxNdfSCOrpE9JMI8A==")
        XCTAssertTrue(keys.verifierMatches("OOjvlVxNdfSCOrpE9JMI8A=="))
        XCTAssertFalse(keys.verifierMatches("AAAAAAAAAAAAAAAAAAAAAA=="))
        let raw = Data(#"{"format":"minisbak/1","backup_id":"vector"}"#.utf8)
        XCTAssertEqual(BackupCrypto.manifestMAC(raw, key: keys.mac), "14yuPzidILM2o72V74e2Nau1bMWeji2FxCXgEWVV3fI=")
        let forged = Data(#"{"format":"minisbak/1","backup_id":"forged"}"#.utf8)
        XCTAssertFalse(BackupCrypto.macMatches(forged, mac: "14yuPzidILM2o72V74e2Nau1bMWeji2FxCXgEWVV3fI=", key: keys.mac))
    }

    func testDecryptsTheSharedSealedMember() throws {
        let keys = try BackupCrypto.deriveKeys(passphrase: passphrase, kdf: kdf, scheme: "minisbak-enc/1")
        let member = try XCTUnwrap(Data(base64Encoded: sealedMember))
        let plain = try BackupCrypto.decrypt(member, key: keys.data, memberPath: "data/sessions.jsonl.enc")
        XCTAssertEqual(String(data: plain, encoding: .utf8), "hello minisbak — 跨平台备份\n")
        // The AAD binds the member to its name.
        XCTAssertThrowsError(try BackupCrypto.decrypt(member, key: keys.data, memberPath: "data/skills.jsonl.enc"))
    }

    func testPassphraseWithEmbeddedNULIsNotTruncated() throws {
        let full = try BackupCrypto.deriveKeys(passphrase: "abc\u{0}def", kdf: kdf)
        let cut = try BackupCrypto.deriveKeys(passphrase: "abc", kdf: kdf)
        XCTAssertNotEqual(full.verifier, cut.verifier)
    }

    // MARK: - Framing

    private func key() -> SymmetricKey { SymmetricKey(size: .bits256) }

    private func segments(_ member: Data) -> [Data] {
        var cursor = 4
        var out: [Data] = []
        let bytes = [UInt8](member)
        while cursor < bytes.count {
            let length = bytes[cursor..<cursor + 4].reduce(0) { ($0 << 8) | Int($1) }
            out.append(Data(bytes[cursor..<cursor + 4 + length]))
            cursor += 4 + length
        }
        return out
    }

    func testEmptyPlaintextIsMagicOnly() throws {
        let k = key()
        let sealed = try BackupCrypto.encrypt(Data(), key: k, memberPath: "data/x.enc")
        XCTAssertEqual(sealed, BackupCrypto.magic)
        XCTAssertEqual(try BackupCrypto.decrypt(sealed, key: k, memberPath: "data/x.enc"), Data())
    }

    func testSegmentBoundaries() throws {
        let k = key()
        let size = BackupCrypto.segmentSize
        for (length, expected) in [(1, 1), (size, 1), (size + 1, 2), (2 * size + 7, 3)] {
            let plain = Data((0..<length).map { UInt8(truncatingIfNeeded: $0 &* 31) })
            let sealed = try BackupCrypto.encrypt(plain, key: k, memberPath: "blobs/ab/cd.enc")
            XCTAssertEqual(segments(sealed).count, expected, "length \(length)")
            XCTAssertEqual(try BackupCrypto.decrypt(sealed, key: k, memberPath: "blobs/ab/cd.enc"), plain)
        }
    }

    func testFileRoundTripMatchesInMemoryFraming() throws {
        let k = key()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let plain = Data(repeating: 7, count: BackupCrypto.segmentSize + 12_345)
        let source = dir.appendingPathComponent("plain"), sealed = dir.appendingPathComponent("sealed"), back = dir.appendingPathComponent("back")
        try plain.write(to: source)
        try BackupCrypto.encryptFile(at: source, to: sealed, key: k, memberPath: "data/messages.jsonl.enc")
        try BackupCrypto.decryptFile(at: sealed, to: back, key: k, memberPath: "data/messages.jsonl.enc")
        XCTAssertEqual(try Data(contentsOf: back), plain)
        XCTAssertEqual(segments(try Data(contentsOf: sealed)).count, 2)
    }

    func testReorderBitFlipAndTruncation() throws {
        let k = key()
        let plain = Data(repeating: 1, count: BackupCrypto.segmentSize + 10)
        let sealed = try BackupCrypto.encrypt(plain, key: k, memberPath: "m.enc")
        let parts = segments(sealed)
        // Reordered segments fail their positional AAD.
        XCTAssertThrowsError(try BackupCrypto.decrypt(BackupCrypto.magic + parts[1] + parts[0], key: k, memberPath: "m.enc"))
        // A flipped bit fails the tag.
        var flipped = sealed
        flipped[flipped.count - 20] ^= 0x01
        XCTAssertThrowsError(try BackupCrypto.decrypt(flipped, key: k, memberPath: "m.enc"))
        // A cut inside a segment is damage.
        XCTAssertThrowsError(try BackupCrypto.decrypt(sealed.prefix(sealed.count - 3), key: k, memberPath: "m.enc"))
        // A missing magic is damage.
        XCTAssertThrowsError(try BackupCrypto.decrypt(Data(sealed.dropFirst(4)), key: k, memberPath: "m.enc"))
        // Dropping a whole trailing segment is NOT visible to framing; the
        // integrity map's ciphertext hash is what catches it.
        XCTAssertEqual(try BackupCrypto.decrypt(BackupCrypto.magic + parts[0], key: k, memberPath: "m.enc").count, BackupCrypto.segmentSize)
    }

    // MARK: - Refusals

    func testUnknownSchemeAndKDFAreRefused() {
        XCTAssertThrowsError(try BackupCrypto.deriveKeys(passphrase: "p", kdf: kdf, scheme: "senkobak-enc/99")) { error in
            XCTAssertEqual(error as? BackupError, .unsupportedScheme("senkobak-enc/99"))
        }
        let argon = BackupManifest.Encryption.KDF(alg: "argon2id", salt: kdf.salt, mKiB: 65536, t: 3, p: 1)
        XCTAssertThrowsError(try BackupCrypto.deriveKeys(passphrase: "p", kdf: argon)) { error in
            XCTAssertEqual(error as? BackupError, .unsupportedKDF("argon2id"))
        }
    }

    func testSecretsMemberUsesTheSecretsKey() throws {
        let keys = try BackupCrypto.deriveKeys(passphrase: passphrase, kdf: kdf)
        XCTAssertEqual(hex(keys.key(forMember: "secrets.json.enc")), hex(keys.secrets))
        XCTAssertEqual(hex(keys.key(forMember: "data/secrets.json.enc")), hex(keys.data))
        XCTAssertEqual(hex(keys.key(forMember: "files.index.jsonl.enc")), hex(keys.data))
    }

    func testFreshKDFHasSixteenByteSalt() {
        let fresh = BackupCrypto.newKDF()
        XCTAssertEqual(Data(base64Encoded: fresh.salt)?.count, 16)
        XCTAssertEqual(fresh.iterations, 600_000)
        XCTAssertNotEqual(fresh.salt, BackupCrypto.newKDF().salt)
    }
}
