package com.usesenko.app.backup

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/**
 * Decrypting members and writing restored files stop before the device's free space falls under the reserve,
 * however often one blob is referenced. Free space is simulated; made-up data.
 */
class BackupRestoreSpaceTest {
    @get:Rule val tmp = TemporaryFolder()

    @Test fun oneBlobReferencedThousandsOfTimesStopsAtTheFreeSpaceBudget() {
        val pkg = tmp.newFolder("package")
        val dest = tmp.newFolder("dest")
        val content = ByteArray(1000) { 7 }
        val sha = java.security.MessageDigest.getInstance("SHA-256").digest(content).joinToString("") { "%02x".format(it) }
        File(pkg, "blobs/${sha.take(2)}/$sha").apply { parentFile!!.mkdirs(); writeBytes(content) }
        val entries = (1..5000).map { BackupFileIndexEntry.file("shared/copy-$it.bin", 1000, sha, BackupCategory.SHARED_FILES) }
        // 3,500 bytes free above the reserve, less whatever the restore has written.
        val free = { _: File -> 3500L - dest.walkTopDown().filter { it.isFile }.sumOf { it.length() } }
        try {
            BackupRestoreFiles.restore(pkg, entries, BackupCategory.SHARED_FILES, dest, free) { File(dest, it.removePrefix("shared/")) }
            fail("expected the restore to stop")
        } catch (_: BackupZip.ZipException) { }
        assertEquals(3, dest.listFiles()!!.count { it.isFile && it.name.startsWith("copy-") })
    }

    @Test fun theBudgetOfAFolderNotYetMadeIsItsVolumes() {
        val missing = File(tmp.root, "not/made/yet")
        // Same volume; other writers on the machine may move it a little between the two reads.
        assertTrue(Math.abs(BackupRestoreLimits.extractionBudget(tmp.root) - BackupRestoreLimits.extractionBudget(missing)) < 256L * 1024 * 1024)
        assertTrue(BackupRestoreLimits.extractionBudget(missing) > 0)
    }

    @Test fun decryptingStopsAtTheFreeSpaceBudget() {
        val root = tmp.newFolder()
        val kdf = BackupManifest.Encryption.KDF("pbkdf2-hmac-sha256", "AAECAwQFBgcICQoLDA0ODw==", iterations = 100_000)
        val keys = BackupCrypto.deriveKeys("made-up", kdf)
        val integrity = linkedMapOf<String, String>()
        for (name in listOf("data/a.jsonl", "data/b.jsonl", "data/c.jsonl")) {
            val source = tmp.newFile().apply { writeBytes(ByteArray(2000) { 1 }) }
            val target = File(root, "$name.enc").apply { parentFile!!.mkdirs() }
            BackupCrypto.encryptFile(source, target, keys.dataKey, "$name.enc")
            integrity["$name.enc"] = BackupBlobStore.sha256OfFile(target)
        }
        val manifest = BackupManifest(encryption = BackupManifest.Encryption(BackupCrypto.SCHEME, kdf, keys.verifier), integrity = integrity)
        val scratch = tmp.newFolder()
        val free = { _: File -> 5000L - scratch.walkTopDown().filter { it.isFile }.sumOf { it.length() } }
        try {
            BackupPackageReader(root).authenticatedMembers(manifest, keys, scratch, free)
            fail("expected decryption to stop")
        } catch (_: BackupZip.ZipException) { }
        assertTrue(scratch.walkTopDown().count { it.isFile } <= 2)
    }
}
