package com.usesenko.app.backup

import java.io.File
import java.nio.file.Files
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test

/** Opening an extracted package: format gate, unlocking, integrity, downgrade guard and member lookup. */
class BackupPackageReaderTest {
    private lateinit var root: File
    private lateinit var scratch: File

    // 100,000 is the lowest iteration count a package may ask for; it keeps these tests quick.
    private val kdf = BackupManifest.Encryption.KDF(alg = "pbkdf2-hmac-sha256", salt = "AAECAwQFBgcICQoLDA0ODw==", iterations = 100_000)

    @Before fun makeFolders() {
        val base = Files.createTempDirectory("package-reader").toFile()
        root = File(base, "package").apply { mkdirs() }
        scratch = File(base, "scratch").apply { mkdirs() }
    }

    @After fun removeFolders() {
        root.parentFile.deleteRecursively()
    }

    private fun writeManifest(text: String): File = File(root, "manifest.json").apply { writeText(text) }

    private fun member(path: String, text: String): File =
        File(root, path).apply { parentFile?.mkdirs(); writeText(text) }

    private fun plainManifest(format: String, backupId: String) =
        buildJsonObject { put("format", format); put("backup_id", backupId) }.toString()

    private fun encryptedManifest(format: String, scheme: String, verifier: String, extra: (JsonObject) -> JsonObject = { it }): String =
        extra(buildJsonObject {
            put("format", format)
            putJsonObject("encryption") {
                put("scheme", scheme)
                putJsonObject("kdf") { put("alg", kdf.alg); put("salt", kdf.salt); put("iterations", kdf.iterations!!) }
                put("verifier", verifier)
            }
        }).toString()

    /** Writes the manifest and a sidecar MAC over its exact bytes. */
    private fun sealedPackage(manifestText: String, keys: BackupCrypto.Keys) {
        val manifest = writeManifest(manifestText)
        File(root, "manifest.mac").writeText(BackupCrypto.manifestMac(manifest.readBytes(), keys.macKey))
    }

    private inline fun <reified T : Throwable> expectThrows(block: () -> Unit): T {
        try {
            block()
        } catch (error: Throwable) {
            if (error is T) return error
            throw AssertionError("expected ${T::class.simpleName}, got $error", error)
        }
        fail("expected ${T::class.simpleName}")
        throw IllegalStateException()
    }

    @Test fun aNewerMajorFormatAsksForAnUpdate() {
        writeManifest(plainManifest("senkobak/2", "future"))
        val error = expectThrows<BackupException> { BackupPackageReader(root).readManifest() }
        assertTrue(error.message.orEmpty().contains("update"))
    }

    @Test fun aNewerMinorFormatStillReads() {
        writeManifest(plainManifest("senkobak/1.4", "newer-minor"))
        assertEquals("newer-minor", BackupPackageReader(root).readManifest().backupId)
    }

    @Test fun thePreRenameFormatStillReads() {
        writeManifest(plainManifest("minisbak/1", "legacy"))
        assertEquals("legacy", BackupPackageReader(root).readManifest().backupId)
    }

    @Test fun aLegacyPackageUnlocksWithLegacyKeys() {
        val legacy = BackupCrypto.deriveKeys("pass", kdf, BackupCrypto.LEGACY_SCHEME)
        sealedPackage(encryptedManifest("minisbak/1", BackupCrypto.LEGACY_SCHEME, legacy.verifier), legacy)

        val unlocked = BackupPackageReader(root).unlock("pass")
        assertArrayEquals(legacy.dataKey, unlocked.dataKey)
        assertFalse(unlocked.dataKey.contentEquals(BackupCrypto.deriveKeys("pass", kdf, BackupCrypto.SCHEME).dataKey))
    }

    @Test fun aWrongPassphraseIsRefusedAndTheRightOneStillWorks() {
        val right = BackupCrypto.deriveKeys("right passphrase", kdf, BackupCrypto.SCHEME)
        sealedPackage(encryptedManifest("senkobak/1", BackupCrypto.SCHEME, right.verifier), right)
        val reader = BackupPackageReader(root)

        expectThrows<BackupCrypto.WrongPassphraseException> { reader.unlock("wrong passphrase") }
        assertEquals(right.verifier, reader.unlock("right passphrase").verifier)
    }

    @Test fun anUnknownSchemeIsRefusedByName() {
        writeManifest(encryptedManifest("senkobak/1", "senkobak-enc/99", "x"))
        val error = expectThrows<BackupException> { BackupPackageReader(root).unlock("whatever") }
        assertTrue(error.message.orEmpty().contains("unsupported encryption scheme"))
    }

    @Test fun anEditedManifestFailsItsMac() {
        val keys = BackupCrypto.deriveKeys("pass", kdf, BackupCrypto.SCHEME)
        val original = encryptedManifest("senkobak/1", BackupCrypto.SCHEME, keys.verifier)
        sealedPackage(original, keys)
        writeManifest(original.replaceFirst("\"format\":\"senkobak/1\"", "\"format\":\"senkobak/1\",\"device_name\":\"forged\""))

        expectThrows<BackupCrypto.ManifestTamperedException> { BackupPackageReader(root).unlock("pass") }
    }

    @Test fun integrityListsMissingAndAlteredMembersWithoutThrowing() {
        val good = member("data/good.jsonl", "good")
        member("data/bad.jsonl", "tampered")
        writeManifest(buildJsonObject {
            put("format", "senkobak/1")
            putJsonObject("integrity") {
                put("data/good.jsonl", BackupBlobStore.sha256OfFile(good))
                put("data/bad.jsonl", "0".repeat(64))
                put("data/missing.jsonl", "1".repeat(64))
            }
        }.toString())

        assertEquals(setOf("data/bad.jsonl", "data/missing.jsonl"), BackupPackageReader(root).verifyIntegrity().toSet())
    }

    @Test fun encryptedMembersInAPlainPackageAreRefused() {
        writeManifest("""{"format":"senkobak/1"}""")
        File(root, "data").mkdirs()
        File(root, "data/sessions.jsonl.enc").writeBytes(BackupCrypto.MAGIC + ByteArray(16))

        val error = expectThrows<BackupException> { BackupPackageReader(root).assertNoUndeclaredEncryption() }
        assertTrue(error.message.orEmpty().contains("declares none"))
    }

    @Test fun aPlainPackageWithPlainMembersPassesTheGuard() {
        writeManifest("""{"format":"senkobak/1"}""")
        member("data/sessions.jsonl", "{}")
        BackupPackageReader(root).assertNoUndeclaredEncryption()
    }

    @Test fun anAbsentMemberMaterializesAsNull() {
        writeManifest("""{"format":"senkobak/1"}""")
        assertNull(BackupPackageReader(root).materialize("data/absent.jsonl", null, scratch))
    }

    @Test fun aPlainMemberIsReturnedAsItIs() {
        writeManifest("""{"format":"senkobak/1"}""")
        member("data/plain.jsonl", "plain content")
        val keys = BackupCrypto.deriveKeys("pass", kdf, BackupCrypto.SCHEME)

        val file = BackupPackageReader(root).materialize("data/plain.jsonl", keys, scratch)
        assertEquals("plain content", file?.readText())
    }

    @Test fun anEncryptedMemberIsDecryptedWithTheDataKey() {
        writeManifest("""{"format":"senkobak/1"}""")
        val keys = BackupCrypto.deriveKeys("pass", kdf, BackupCrypto.SCHEME)
        val clear = File(scratch.parentFile, "clear.txt").apply { writeText("secret content") }
        File(root, "data").mkdirs()
        BackupCrypto.encryptFile(clear, File(root, "data/enc.jsonl.enc"), keys.dataKey, "data/enc.jsonl.enc")

        val file = BackupPackageReader(root).materialize("data/enc.jsonl", keys, scratch)
        assertNotNull(file)
        assertEquals("secret content", file!!.readText())
    }

    @Test fun secretsAreDecryptedWithTheirOwnKey() {
        writeManifest("""{"format":"senkobak/1"}""")
        val keys = BackupCrypto.deriveKeys("pass", kdf, BackupCrypto.SCHEME)
        val secrets = """{"v":1,"providers":[]}"""
        val clear = File(scratch.parentFile, "secrets.txt").apply { writeText(secrets) }
        BackupCrypto.encryptFile(clear, File(root, "secrets.json.enc"), keys.secretsKey, "secrets.json.enc")

        assertEquals(secrets, BackupPackageReader(root).materialize("secrets.json", keys, scratch)?.readText())
    }
}
