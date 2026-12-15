package com.usesenko.app.backup

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/**
 * An encrypted package's manifest must be authenticated before anything in it is trusted: by the `manifest.mac`
 * sidecar, or, when there is none, by the manifest's embedded `manifest_mac` over the canonical form iOS writes
 * (compact, sorted keys, slashes unescaped, without the MAC itself). Neither → refused.
 */
class BackupManifestAuthTest {
    @get:Rule val tmp = TemporaryFolder()

    /** The iOS exporter's own package (SenkoTests golden fixture): a sidecar and an embedded MAC. */
    private fun iosPackage(): File {
        val zip = File(javaClass.getResource("/backup/ios-encrypted-wrapped.senkobak")!!.toURI())
        val folder = tmp.newFolder()
        BackupZip.extract(zip, folder)
        return BackupZip.packageRoot(folder)
    }
    private val iosPassphrase = "senko-fixture-passphrase"

    @Test fun aPackageFromBeforeTheRenameUnlocksWithItsSidecar() {
        val zip = File(javaClass.getResource("/backup/ios-legacy-encrypted.minisbak")!!.toURI())
        val folder = tmp.newFolder()
        BackupZip.extract(zip, folder)
        val root = BackupZip.packageRoot(folder)
        val reader = BackupPackageReader(root)
        val keys = reader.unlock(iosPassphrase)
        assertEquals(emptyList<String>(), reader.verifyIntegrity(reader.readManifest()))
        keys.destroy()
    }

    private fun refused(root: File, passphrase: String) {
        try {
            BackupPackageReader(root).unlock(passphrase); fail("expected a refusal")
        } catch (_: BackupCrypto.ManifestTamperedException) { }
    }

    @Test fun anIosPackageUnlocksWithItsSidecar() {
        val root = iosPackage()
        assertTrue(File(root, "manifest.mac").isFile)
        BackupPackageReader(root).unlock(iosPassphrase).destroy()
    }

    @Test fun anIosPackageWithoutItsSidecarUnlocksWithItsEmbeddedMac() {
        val root = iosPackage()
        File(root, "manifest.mac").delete()
        BackupPackageReader(root).unlock(iosPassphrase).destroy()
    }

    @Test fun anEmptySidecarCountsAsNoneAndTheEmbeddedMacIsChecked() {
        val root = iosPackage()
        File(root, "manifest.mac").writeText(" \n")
        BackupPackageReader(root).unlock(iosPassphrase).destroy()
        val android = androidPackage()
        File(android, "manifest.mac").writeText("")
        refused(android, "made-up passphrase")
    }

    @Test fun anEditedManifestWithoutTheSidecarIsRefused() {
        val root = iosPackage()
        File(root, "manifest.mac").delete()
        val manifest = File(root, "manifest.json")
        manifest.writeText(manifest.readText().replace("\"platform\" : \"ios\"", "\"platform\" : \"made-up\""))
        refused(root, iosPassphrase)
    }

    /** An Android package as the exporter writes it: the manifest's bytes, then a sidecar MAC over them; no embedded MAC. */
    private fun androidPackage(): File {
        val root = tmp.newFolder()
        val kdf = BackupManifest.Encryption.KDF("pbkdf2-hmac-sha256", "AAECAwQFBgcICQoLDA0ODw==", iterations = 100_000)
        val keys = BackupCrypto.deriveKeys("made-up passphrase", kdf)
        val manifest = BackupManifest(backupId = "made-up", encryption = BackupManifest.Encryption(BackupCrypto.SCHEME, kdf, keys.verifier))
        val bytes = BackupFormat.json.encodeToString(BackupManifest.serializer(), manifest).toByteArray()
        File(root, "manifest.json").writeBytes(bytes)
        File(root, "manifest.mac").writeText(BackupCrypto.manifestMac(bytes, keys.macKey))
        return root
    }

    @Test fun anAndroidPackageUnlocksWithItsSidecar() {
        BackupPackageReader(androidPackage()).unlock("made-up passphrase").destroy()
    }

    @Test fun anAndroidPackageWhoseSidecarWasRemovedIsRefused() {
        val root = androidPackage()
        File(root, "manifest.mac").delete()
        refused(root, "made-up passphrase")
    }

    @Test fun aPackageWhoseEncryptionWasStrippedRestoresNothing() {
        val root = iosPackage()
        val manifest = BackupPackageReader(root).readManifest()
        val stripped = manifest.copy(encryption = null, manifestMac = null)
        File(root, "manifest.json").writeText(BackupFormat.json.encodeToString(BackupManifest.serializer(), stripped))
        File(root, "manifest.mac").delete()
        val reader = BackupPackageReader(root)
        try {
            reader.assertNoUndeclaredEncryption(); fail("expected a refusal")
        } catch (error: BackupException) {
            assertTrue(error.message!!, "encrypted content" in error.message!!)
        }
        // Even past that check, an unencrypted reading of it finds nothing a restore reads: the listed data members
        // are all `.enc` (iOS's plaintext rescue index is listed too, but no restore reads it).
        val restored = reader.authenticatedMembers(stripped, null, tmp.newFolder())
        val plaintext = restored.root.walkTopDown().filter { it.isFile && !it.name.endsWith(".enc") }
            .map { it.relativeTo(restored.root).invariantSeparatorsPath }.toSet()
        assertEquals(setOf("manifest.json", "rescue.json"), plaintext)
    }
}
