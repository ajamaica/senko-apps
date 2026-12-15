package com.usesenko.app.backup

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.Base64
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Fixed vectors produced by the iOS implementation. Both platforms must read each other's encrypted
 * backups, so a failure here means the formats drifted apart: fix the code, never these constants.
 */
class BackupCryptoInteropTest {
    private val pbkdf2 = BackupManifest.Encryption.KDF(
        alg = "pbkdf2-hmac-sha256",
        salt = "AAECAwQFBgcICQoLDA0ODw==",
        iterations = 1000,
    )

    private fun keys(scheme: String = BackupCrypto.LEGACY_SCHEME) =
        BackupCrypto.deriveKeys("correct horse battery staple", pbkdf2, scheme)

    private fun ByteArray.hex(): String = joinToString("") { "%02x".format(it) }

    private fun BackupCrypto.Keys.subkeysHex() = mapOf(
        "data" to dataKey.hex(), "secrets" to secretsKey.hex(), "mac" to macKey.hex(), "verifier" to verifierKey.hex(),
    )

    @Test fun legacySchemeSubkeysMatchIos() {
        assertEquals(
            mapOf(
                "data" to "ae303eafb0a710d3e05d5534afa94cf3fe54f6f84bee1321fa9695e69105f8d3",
                "secrets" to "91ca94b4dbab6c1a77a5444728cc9308823320338b487d66ab5e18ff9bcb1cf5",
                "mac" to "59bcc9ccbc482af8c8eb747159f3c0d1a72c45d9ff716d700e22889ab3204ef4",
                "verifier" to "46650d28362b9ac3451420286efd1205b9ac450f7273d0bfe8466fb3b66e4d27",
            ),
            keys().subkeysHex(),
        )
    }

    @Test fun currentSchemeKeysVerifierAndManifestMacMatchIos() {
        val current = keys(BackupCrypto.SCHEME)
        assertEquals(
            mapOf(
                "data" to "0b57a06cf12504d1b7c5cbd4365bc21463e976ccce5f1f9187f6f4f65d5207b2",
                "secrets" to "fcc0c643ca9c96af95ccf7d33452dabdd6f072d0a1df98baa4be21f11ccc3f28",
                "mac" to "20e2b25e2ad275546373c714bcaefcd423bf9098d5f808b5ccac997eece31a29",
                "verifier" to "0f3453b563a7e499257fd54d5af7be9855090a1fa41c9e15ba2b235e5ae81e51",
            ),
            current.subkeysHex(),
        )
        assertEquals("mq8q8uPmy3rv/RHrxHEL/Q==", current.verifier)
        assertEquals(
            "tYTiwI0Xni/ElMe6l1J90tmw+aFhQbeWviZGvOzTaWQ=",
            BackupCrypto.manifestMac("""{"format":"senkobak/1","backup_id":"vector"}""".toByteArray(), current.macKey),
        )
    }

    @Test(expected = BackupCrypto.CryptoException::class)
    fun anUnknownSchemeIsRefused() {
        keys("minisbak-enc/99")
    }

    @Test fun legacyVerifierMatchesOnlyItsOwnValue() {
        val legacy = keys()
        assertEquals("OOjvlVxNdfSCOrpE9JMI8A==", legacy.verifier)
        assertTrue(BackupCrypto.verifierMatches("OOjvlVxNdfSCOrpE9JMI8A==", legacy))
        assertFalse(BackupCrypto.verifierMatches("AAAAAAAAAAAAAAAAAAAAAA==", legacy))
    }

    @Test fun legacyManifestMacVerifiesAndCatchesAForgedManifest() {
        val legacy = keys()
        val expected = "14yuPzidILM2o72V74e2Nau1bMWeji2FxCXgEWVV3fI="
        val original = """{"format":"minisbak/1","backup_id":"vector"}""".toByteArray()
        assertEquals(expected, BackupCrypto.manifestMac(original, legacy.macKey))
        BackupCrypto.verifyManifestMac(original, expected, legacy.macKey)

        val forged = """{"format":"minisbak/1","backup_id":"forged"}""".toByteArray()
        try {
            BackupCrypto.verifyManifestMac(forged, expected, legacy.macKey)
            throw AssertionError("a forged manifest must fail its MAC")
        } catch (_: BackupCrypto.ManifestTamperedException) {
        }
    }

    private val iosSealedMember: ByteArray = Base64.getDecoder().decode(
        "TUJLMQAAAD8EgVPFKPTCBDN3EmM5sEjMaXvnbYAFoh2TaHYP30AS1vzNgZXgkGPajHA0unS8EG/0xljHOifRGMXozEKsRqg=",
    )

    @Test fun aMemberSealedOnIosDecryptsHere() {
        assertArrayEquals(BackupCrypto.MAGIC, iosSealedMember.copyOfRange(0, 4))
        val output = ByteArrayOutputStream()
        BackupCrypto.decryptStream(
            ByteArrayInputStream(iosSealedMember, 4, iosSealedMember.size - 4), output, keys().dataKey, "data/sessions.jsonl.enc",
        )
        assertEquals("hello minisbak — 跨平台备份\n", output.toString(Charsets.UTF_8.name()))
    }

    @Test(expected = BackupCrypto.CorruptMemberException::class)
    fun theMemberIsBoundToItsPath() {
        BackupCrypto.decryptStream(
            ByteArrayInputStream(iosSealedMember, 4, iosSealedMember.size - 4), ByteArrayOutputStream(), keys().dataKey, "data/skills.jsonl.enc",
        )
    }

    @Test fun aMultiSegmentFileSurvivesEncryptAndDecrypt() {
        val plaintext = ByteArray(BackupCrypto.SEGMENT_SIZE + 12_345) { (it % 251).toByte() }
        val source = File.createTempFile("plain", ".bin").apply { deleteOnExit(); writeBytes(plaintext) }
        val sealed = File.createTempFile("sealed", ".enc").apply { deleteOnExit() }
        val opened = File.createTempFile("opened", ".bin").apply { deleteOnExit() }
        try {
            val key = keys().dataKey
            BackupCrypto.encryptFile(source, sealed, key, "blobs/ab/deadbeef")
            BackupCrypto.decryptFile(sealed, opened, key, "blobs/ab/deadbeef")
            assertArrayEquals(plaintext, opened.readBytes())
        } finally {
            listOf(source, sealed, opened).forEach { it.delete() }
        }
    }

    @Test(expected = BackupCrypto.UnsupportedKDFException::class)
    fun argon2IsRefusedRatherThanSilentlyFallingBack() {
        BackupCrypto.deriveKeys(
            "correct horse battery staple",
            BackupManifest.Encryption.KDF(alg = "argon2id", salt = pbkdf2.salt, mKib = 65536, t = 3, p = 1),
            BackupCrypto.LEGACY_SCHEME,
        )
    }
}
