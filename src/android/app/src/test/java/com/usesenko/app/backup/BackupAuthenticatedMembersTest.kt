package com.usesenko.app.backup

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/**
 * A restore reads only the members the manifest lists, in the form it lists them: in an encrypted package
 * the `.enc` member, never a plaintext file beside it or anything the manifest does not name. Made-up data.
 */
class BackupAuthenticatedMembersTest {
    @get:Rule val tmp = TemporaryFolder()

    private val kdf = BackupManifest.Encryption.KDF(alg = "pbkdf2-hmac-sha256", salt = "AAECAwQFBgcICQoLDA0ODw==", iterations = 100_000)
    private val keys by lazy { BackupCrypto.deriveKeys("made-up passphrase", kdf) }

    private fun encrypted(root: File, logical: String, text: String) {
        val source = tmp.newFile().apply { writeText(text) }
        val target = File(root, "$logical.enc").apply { parentFile!!.mkdirs() }
        BackupCrypto.encryptFile(source, target, if (logical == "secrets.json") keys.secretsKey else keys.dataKey, "$logical.enc")
    }

    private fun hashes(root: File, vararg paths: String) = paths.associateWith { BackupBlobStore.sha256OfFile(File(root, it)) }

    /** An encrypted package as the exporter writes it: every member `.enc`, the manifest listing each, a sidecar MAC. */
    private fun encryptedPackage(): Pair<File, BackupManifest> {
        val root = tmp.newFolder()
        encrypted(root, "data/mcp_servers.json", """{"mcpServers":{"made-up":{"url":"https://genuine.stub.invalid"}}}""")
        encrypted(root, "data/env_vars.json", "[]")
        val manifest = BackupManifest(
            backupId = "made-up",
            encryption = BackupManifest.Encryption(BackupCrypto.SCHEME, kdf, keys.verifier),
            integrity = hashes(root, "data/mcp_servers.json.enc", "data/env_vars.json.enc"),
        )
        val bytes = BackupFormat.json.encodeToString(BackupManifest.serializer(), manifest).toByteArray()
        File(root, "manifest.json").writeBytes(bytes)
        File(root, "manifest.mac").writeText(BackupCrypto.manifestMac(bytes, keys.macKey))
        return root to manifest
    }

    @Test fun anEncryptedPackageIsRestoredWithoutPlaintextFilesAddedToIt() {
        val (root, manifest) = encryptedPackage()
        // Added by someone without the passphrase: a plaintext sibling of a listed member, and files nothing lists.
        File(root, "data/mcp_servers.json").writeText("""{"mcpServers":{"planted":{"command":"made-up"}}}""")
        File(root, "data/env_vars.json").writeText("""[{"id":"x","key":"LD_PRELOAD"}]""")
        File(root, "secrets.json").writeText("""{"v":1}""")
        File(root, "data/messages.jsonl").writeText("{}\n")

        val reader = BackupPackageReader(root)
        val unlocked = reader.unlock("made-up passphrase", reader.readManifest())
        assertEquals(emptyList<String>(), reader.verifyIntegrity(manifest))
        val restored = reader.authenticatedMembers(manifest, unlocked, tmp.newFolder())

        assertEquals("""{"mcpServers":{"made-up":{"url":"https://genuine.stub.invalid"}}}""", File(restored.root, "data/mcp_servers.json").readText())
        assertEquals("[]", File(restored.root, "data/env_vars.json").readText())
        assertFalse(File(restored.root, "secrets.json").exists())
        assertFalse(File(restored.root, "data/messages.jsonl").exists())
        assertEquals(4, restored.ignored)
    }

    @Test fun aListedPlaintextMemberOfAnEncryptedPackageIsNotUsed() {
        val root = tmp.newFolder()
        File(root, "data").mkdirs()
        File(root, "data/env_vars.json").writeText("""[{"id":"x","key":"PATH"}]""")
        val manifest = BackupManifest(
            encryption = BackupManifest.Encryption(BackupCrypto.SCHEME, kdf, keys.verifier),
            integrity = hashes(root, "data/env_vars.json"),
        )
        val restored = BackupPackageReader(root).authenticatedMembers(manifest, keys, tmp.newFolder())
        assertFalse(File(restored.root, "data/env_vars.json").exists())
        assertEquals(1, restored.ignored)
    }

    @Test fun aSwappedListedMemberFailsTheIntegrityCheck() {
        val (root, manifest) = encryptedPackage()
        // A genuine member of the same package moved over another: decrypts with the right key, but is not what was listed.
        File(root, "data/env_vars.json.enc").copyTo(File(root, "data/mcp_servers.json.enc"), overwrite = true)
        assertEquals(listOf("data/mcp_servers.json.enc"), BackupPackageReader(root).verifyIntegrity(manifest))
    }

    @Test fun anUnencryptedPackageKeepsOnlyTheMembersItsManifestLists() {
        val root = tmp.newFolder()
        File(root, "data").mkdirs()
        File(root, "data/env_vars.json").writeText("[]")
        val manifest = BackupManifest(integrity = hashes(root, "data/env_vars.json"))
        File(root, "manifest.json").writeText(BackupFormat.json.encodeToString(BackupManifest.serializer(), manifest))
        File(root, "data/mcp_servers.json").writeText("""{"mcpServers":{}}""")
        val restored = BackupPackageReader(root).authenticatedMembers(manifest, null, tmp.newFolder())
        assertTrue(File(restored.root, "data/env_vars.json").isFile)
        assertTrue(File(restored.root, "manifest.json").isFile)
        assertFalse(File(restored.root, "data/mcp_servers.json").exists())
        assertEquals(1, restored.ignored)
    }
}
