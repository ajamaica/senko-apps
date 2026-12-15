package com.usesenko.app.backup

import com.usesenko.app.logging.AppLogger
import java.io.File

/** Reads stored bytes for authentication, and resolves members inside their package. */
class BackupPackageReader(private val root: File) {
    val manifestFile = File(root, "manifest.json")
    fun manifestBytes(): ByteArray {
        if (!manifestFile.exists()) throw BackupException("Package has no manifest.json")
        // Read with a limit: a crafted package could otherwise exhaust memory here, before any check.
        return manifestFile.inputStream().use { BackupRestoreLimits.readAtMost(it, BackupRestoreLimits.MAX_MANIFEST_BYTES) }
            ?: throw BackupException("The backup's manifest could not be read.")
    }
    fun readManifest(): BackupManifest {
        val raw = manifestBytes().toString(Charsets.UTF_8)
        if (!BackupRestoreLimits.nestingWithin(raw)) throw BackupException("The backup's manifest could not be read.")
        val manifest = try { BackupFormat.json.decodeFromString(BackupManifest.serializer(), raw) }
            catch (error: Exception) { throw BackupException("The backup's manifest could not be read.", error) }
        if (listOf(BackupFormat.CURRENT, BackupFormat.LEGACY).none { manifest.format == it || manifest.format.startsWith("$it.") })
            throw BackupException("This backup was created by a newer version of Senko (${manifest.format}). Please update the app.")
        return manifest
    }
    val isEncrypted: Boolean get() = runCatching { readManifest().encryption != null }.getOrDefault(false)
    fun assertNoUndeclaredEncryption(manifest: BackupManifest = readManifest()) {
        if (manifest.encryption == null && root.walkTopDown().any { it.isFile && it.name.endsWith(".enc") })
            throw BackupException("This package contains encrypted content but its manifest declares none — it may have been modified.")
    }
    fun unlock(passphrase: String, manifest: BackupManifest = readManifest()): BackupCrypto.Keys {
        val encryption = manifest.encryption ?: throw BackupException("This package is not encrypted.")
        if (BackupCrypto.labelPrefix(encryption.scheme) == null) throw BackupException("This backup uses an unsupported encryption scheme (${encryption.scheme}). Please update the app.")
        if ((encryption.kdf.iterations ?: BackupCrypto.PBKDF2_ITERATIONS) !in BackupCrypto.ACCEPTED_ITERATIONS)
            throw BackupException("The backup's manifest could not be read.")
        val keys = BackupCrypto.deriveKeys(passphrase, encryption.kdf, encryption.scheme)
        try {
            if (!BackupCrypto.verifierMatches(encryption.verifier, keys)) throw BackupCrypto.WrongPassphraseException()
            // Sidecar first; without one, the embedded MAC over iOS's canonical form; neither: refused (as iOS does).
            // An empty sidecar counts as none, as in iOS.
            val sidecarFile = File(root, "manifest.mac")
            val sidecar = if (!sidecarFile.exists()) null else (BackupRestoreLimits.readBounded(sidecarFile, BackupRestoreLimits.MAX_MAC_BYTES)
                ?: throw BackupException("The backup's manifest could not be read.")).toString(Charsets.UTF_8).trim().takeIf { it.isNotEmpty() }
            if (sidecar != null) {
                BackupCrypto.verifyManifestMac(manifestBytes(), sidecar, keys.macKey)
            } else {
                val embedded = manifest.manifestMac?.takeIf { it.isNotBlank() } ?: throw BackupCrypto.ManifestTamperedException()
                val canonical = canonicalManifest(manifestBytes()) ?: throw BackupCrypto.ManifestTamperedException()
                BackupCrypto.verifyManifestMac(canonical, embedded, keys.macKey)
            }
            return keys
        } catch (error: Exception) { keys.destroy(); throw error }
    }
    companion object {
        /**
         * The form the embedded `manifest_mac` is computed over (iOS `BackupManifestAuth.canonical(raw:)`): the raw
         * manifest without `manifest_mac`, compact, every object's keys sorted, slashes not escaped. Null when the
         * bytes are not a JSON object.
         */
        fun canonicalManifest(raw: ByteArray): ByteArray? {
            val text = BackupRestoreLimits.parsable(raw.toString(Charsets.UTF_8)) ?: return null
            val parsed = runCatching { BackupFormat.json.parseToJsonElement(text) }.getOrNull()
                as? kotlinx.serialization.json.JsonObject ?: return null
            fun sorted(value: kotlinx.serialization.json.JsonElement): kotlinx.serialization.json.JsonElement = when (value) {
                is kotlinx.serialization.json.JsonObject -> kotlinx.serialization.json.JsonObject(value.toSortedMap().mapValues { sorted(it.value) })
                is kotlinx.serialization.json.JsonArray -> kotlinx.serialization.json.JsonArray(value.map(::sorted))
                else -> value
            }
            val withoutMac = kotlinx.serialization.json.JsonObject(parsed - "manifest_mac")
            return sorted(withoutMac).toString().toByteArray(Charsets.UTF_8)
        }
    }
    private fun contained(base: File, path: String): File? {
        if (File(path).isAbsolute || path.startsWith('\\')) return null
        val file = File(base, path)
        return file.takeIf { it.canonicalPath.startsWith(base.canonicalPath + File.separator) }
    }
    fun verifyIntegrity(manifest: BackupManifest = readManifest(), onProgress: ((done: Int, total: Int) -> Unit)? = null): List<String> {
        val failures = mutableListOf<String>()
        manifest.integrity.entries.forEachIndexed { index, (path, expected) ->
            val file = contained(root, path)
            if (file == null || !file.exists() || BackupBlobStore.sha256OfFile(file) != expected) failures += path
            onProgress?.invoke(index + 1, manifest.integrity.size)
        }
        if (failures.isNotEmpty()) AppLogger.error("Backup", "[Backup] integrity check failed for ${failures.size} member(s)")
        return failures
    }
    fun materialize(logicalPath: String, keys: BackupCrypto.Keys?, scratch: File): File? {
        val plain = contained(root, logicalPath) ?: throw BackupException("Refusing unsafe package member path: $logicalPath")
        if (plain.exists()) return plain
        val encryptedPath = "$logicalPath.enc"
        val encrypted = contained(root, encryptedPath) ?: throw BackupException("Refusing unsafe package member path: $logicalPath")
        if (!encrypted.exists()) return null
        if (keys == null) throw BackupException("This backup is encrypted — a passphrase is required to read $logicalPath.")
        val output = contained(scratch, logicalPath) ?: throw BackupException("Refusing unsafe package member path: $logicalPath")
        output.parentFile?.mkdirs()
        BackupCrypto.decryptFile(encrypted, output, if (logicalPath == "secrets.json") keys.secretsKey else keys.dataKey, encryptedPath)
        return output
    }
    /** Where a restore reads the package from, and how many of the package's files it leaves unread. */
    data class Authenticated(val root: File, val ignored: Int)

    /**
     * The members a restore may read: only those [manifest]'s integrity map lists, in the form it lists them.
     * An encrypted package's listed `.enc` members are decrypted into [scratch] (each is bound to its name and
     * key, so none can be added or swapped without the passphrase); a plaintext file in it is never used, not
     * even beside a listed `.enc` or listed itself, and [scratch] is the root to read. An unencrypted package's
     * files that the manifest does not list are deleted from the package folder (always the restore's own
     * unpacked copy), which stays the root. Anything else in the package is counted in [Authenticated.ignored].
     * The listed members' hashes are checked by [verifyIntegrity], before this. Decryption stops, throwing, before
     * the free space under [scratch] would fall under the reserve ([BackupRestoreLimits.ensureSpace]).
     */
    fun authenticatedMembers(
        manifest: BackupManifest, keys: BackupCrypto.Keys?, scratch: File,
        free: (File) -> Long = BackupRestoreLimits::extractionBudget,
    ): Authenticated {
        val listed = manifest.integrity.keys
        val files = root.walkTopDown().filter { it.isFile }.map { it.relativeTo(root).invariantSeparatorsPath }
            .filter { it != "manifest.json" && it != "manifest.mac" }.toList()
        if (manifest.encryption == null) {
            val unlisted = files.filter { it !in listed }
            unlisted.forEach { File(root, it).delete() }
            return Authenticated(root, unlisted.size)
        }
        if (keys == null) throw BackupException("This backup is encrypted. Enter its passphrase to restore.")
        scratch.mkdirs()
        for (path in listed) {
            if (!path.endsWith(".enc")) continue
            val logical = path.removeSuffix(".enc")
            val source = contained(root, path) ?: throw BackupException("Refusing unsafe package member path: $logical")
            if (!source.isFile) continue
            val output = contained(scratch, logical) ?: throw BackupException("Refusing unsafe package member path: $logical")
            output.parentFile?.mkdirs()
            // A member decrypts to fewer bytes than it holds: its own size is enough room.
            BackupRestoreLimits.ensureSpace(scratch, source.length(), free)
            BackupCrypto.decryptFile(source, output, if (logical == "secrets.json") keys.secretsKey else keys.dataKey, path)
        }
        return Authenticated(scratch, files.count { it !in listed || !it.endsWith(".enc") })
    }
    fun memberNames(): List<String> = root.walkTopDown().filter { it.isFile }.map { it.relativeTo(root).invariantSeparatorsPath.removeSuffix(".enc") }.toList()
}
