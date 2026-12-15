package com.usesenko.app.code.run

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.security.keystore.StrongBoxUnavailableException
import com.usesenko.app.BuildConfig
import java.io.File
import java.io.FileOutputStream
import java.security.KeyStore
import java.security.SecureRandom
import java.util.UUID
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Where the device key's wrapping key lives: the Android Keystore for the app ([AndroidKeystoreVault]); tests pass their
 * own. Every member throws when the store itself fails (then nothing is made or replaced).
 */
interface CodeKeyVault {
    /** The wrapping key, or null when there is none. */
    fun existing(): SecretKey?

    /** A new wrapping key, replacing any old one. */
    fun create(): SecretKey

    fun delete()
}

/**
 * This device's SSH key for build machines: a 32-byte Ed25519 seed made with [SecureRandom] on the first open of Settings ›
 * Build machines, kept only as AES-256-GCM ciphertext in [file] (`noBackupFilesDir/code/device_ed25519.bin` for the app,
 * never backed up, never under `files/`, which the runtime mounts), under a key in [vault] (the Android Keystore alias
 * `senko_code_ssh`, non-exportable). The seed is never kept: [withSeed] decrypts it into an array lent to a block and
 * zeroes it after; the credential provider ([com.usesenko.app.code.git.CodeCredentialProvider]) is the only caller that
 * passes it on, to the engine, as bytes. Never a `String`, never logged, never in an exception or [toString], never on the
 * clipboard or in an environment. Only the public half ([com.usesenko.app.code.run.BuildMachinePublicKey], made by the
 * engine) is ever shown.
 *
 * - [ensure]: an existing key is kept; no file makes one; a file whose key is positively gone (no Keystore entry, a
 *   failed GCM tag, KeyPermanentlyInvalidatedException, a malformed file: cleared data, a restore onto another phone) is
 *   replaced and reported as [Ensured.REPLACED], so the screen says "This device has a new key"; any other Keystore
 *   failure (a plain InvalidKeyException included) is refused ([Unavailable]) and nothing on disk or in the Keystore changes.
 * - [withSeed] never makes or replaces anything: no usable key is null ("none" to the engine).
 *
 * File: `SKC1` (4 bytes), the 12-byte GCM nonce the Keystore chose, then the ciphertext and its 16-byte tag; the 4 bytes and
 * [AAD] are authenticated. iOS twin: Code/Run/CodeDeviceKey.swift (Keychain, this device only).
 */
class CodeDeviceKey(
    val file: File,
    private val vault: CodeKeyVault,
    private val random: SecureRandom = SecureRandom(),
    /** How the Keystore cipher is opened for decryption; tests make it fail the ways the Keystore can. */
    private val openForDecrypt: (Cipher, SecretKey, GCMParameterSpec) -> Unit = { cipher, key, spec -> cipher.init(Cipher.DECRYPT_MODE, key, spec) },
) {
    enum class Ensured { EXISTING, MADE, REPLACED }

    /** Secure storage refused (a Keystore failure): no key is made, none is replaced. No detail, so nothing can leak. */
    class Unavailable : Exception("secure storage unavailable") {
        override fun toString(): String = "CodeDeviceKey.Unavailable"
    }

    private sealed interface Read {
        class Seed(val bytes: ByteArray) : Read
        data object Missing : Read
        /** The file exists but the vault's key can't open it. */
        data object Unreadable : Read
    }

    /** Makes the key if there is none, or again if the old one can't be read (see the class doc). */
    fun ensure(): Ensured = synchronized(LOCK) {
        when (val read = read()) {
            is Read.Seed -> { wipe(read.bytes); Ensured.EXISTING }
            Read.Missing -> { make(); Ensured.MADE }
            Read.Unreadable -> { make(); Ensured.REPLACED }
        }
    }

    /** A new key in place of the old one (machines must be given the new public key). */
    fun reset() = synchronized(LOCK) { make() }

    /**
     * The seed lent to [block] and zeroed after it returns or throws; null (and [block] not run) when there is no usable
     * key or secure storage fails. Keep nothing [block] is given.
     */
    fun <T> withSeed(block: (ByteArray) -> T): T? {
        val seed = synchronized(LOCK) { runCatching { read() }.getOrNull() as? Read.Seed } ?: return null
        try {
            return block(seed.bytes)
        } finally {
            wipe(seed.bytes)
        }
    }

    /** Tests only (debug builds): [seed] (32 bytes) as this key, wrapped like a made one. */
    fun importSeed(seed: ByteArray) = synchronized(LOCK) {
        check(BuildConfig.DEBUG) { "tests only" }
        require(seed.size == SEED_BYTES)
        write(seed.copyOf(), vault.existing() ?: vault.create())
    }

    /** Removes the file and the wrapping key (tests; nothing in the app forgets the key). */
    fun delete() = synchronized(LOCK) {
        file.delete()
        runCatching { vault.delete() }
    }

    override fun toString(): String = "CodeDeviceKey"

    private fun read(): Read {
        val bytes = try {
            if (!file.exists()) return Read.Missing
            file.readBytes()
        } catch (_: Exception) {
            throw Unavailable()
        }
        val key = try {
            vault.existing()
        } catch (_: Exception) {
            throw Unavailable()
        } ?: return Read.Unreadable
        if (bytes.size != FILE_BYTES || !bytes.copyOfRange(0, MAGIC.size).contentEquals(MAGIC)) return Read.Unreadable
        return try {
            val cipher = Cipher.getInstance(TRANSFORMATION)
            openForDecrypt(cipher, key, GCMParameterSpec(TAG_BITS, bytes, MAGIC.size, NONCE_BYTES))
            cipher.updateAAD(MAGIC)
            cipher.updateAAD(AAD)
            val seed = cipher.doFinal(bytes, MAGIC.size + NONCE_BYTES, bytes.size - MAGIC.size - NONCE_BYTES)
            if (seed.size != SEED_BYTES) { wipe(seed); Read.Unreadable } else Read.Seed(seed)
        } catch (_: AEADBadTagException) {
            // Not this key's file (the key was made again, or the file is damaged).
            Read.Unreadable
        } catch (_: KeyPermanentlyInvalidatedException) {
            // The Keystore says it will never open this key again (keystore2 also answers so for KEY_NOT_FOUND).
            Read.Unreadable
        } catch (_: Exception) {
            // Everything else is the Keystore failing, not the key being gone: keystore2 reports an error it doesn't
            // classify (a busy or failing backend) as a plain InvalidKeyException("Keystore operation failed"), a locked
            // or not yet initialized store as UserNotAuthenticatedException. Refused; nothing is replaced.
            throw Unavailable()
        }
    }

    /** A fresh seed under a fresh wrapping key; nothing is written when the Keystore fails. */
    private fun make() {
        val key = try {
            vault.create()
        } catch (_: Exception) {
            throw Unavailable()
        }
        val seed = ByteArray(SEED_BYTES)
        random.nextBytes(seed)
        write(seed, key)
    }

    /** [seed] (zeroed here) encrypted under [key] into [file], atomically. */
    private fun write(seed: ByteArray, key: SecretKey) {
        try {
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.ENCRYPT_MODE, key)
            cipher.updateAAD(MAGIC)
            cipher.updateAAD(AAD)
            val sealed = cipher.doFinal(seed)
            val nonce = cipher.iv
            check(nonce.size == NONCE_BYTES && sealed.size == SEED_BYTES + TAG_BITS / 8)
            val folder = file.parentFile ?: error("no folder")
            if (!folder.isDirectory && !folder.mkdirs()) error("no folder")
            val temp = File(folder, ".${file.name}.${UUID.randomUUID()}.tmp")
            try {
                FileOutputStream(temp).use { out ->
                    out.write(MAGIC); out.write(nonce); out.write(sealed)
                    out.fd.sync()
                }
                if (!temp.renameTo(file)) error("rename failed")
            } finally {
                if (temp.exists()) temp.delete()
            }
        } catch (_: Exception) {
            throw Unavailable()
        } finally {
            wipe(seed)
        }
    }

    companion object {
        const val SEED_BYTES = 32
        const val ALIAS = "senko_code_ssh"
        const val FILE_NAME = "device_ed25519.bin"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val NONCE_BYTES = 12
        private const val TAG_BITS = 128
        private val MAGIC = byteArrayOf('S'.code.toByte(), 'K'.code.toByte(), 'C'.code.toByte(), '1'.code.toByte())
        private val AAD = "senko-code-ssh-device-ed25519".toByteArray(Charsets.US_ASCII)
        const val FILE_BYTES = 4 + NONCE_BYTES + SEED_BYTES + TAG_BITS / 8
        /** One key at a time in the process: Settings' ensure and an engine job's ask never interleave. */
        private val LOCK = Any()

        @Volatile private var shared: CodeDeviceKey? = null

        /** The app's key: `noBackupFilesDir/code/device_ed25519.bin` under the Keystore alias [ALIAS]. */
        fun app(context: Context): CodeDeviceKey = shared ?: synchronized(this) {
            shared ?: run {
                val app = context.applicationContext
                val strongBox = Build.VERSION.SDK_INT >= 28 && app.packageManager.hasSystemFeature(PackageManager.FEATURE_STRONGBOX_KEYSTORE)
                CodeDeviceKey(File(app.noBackupFilesDir, "code/$FILE_NAME"), AndroidKeystoreVault(ALIAS, strongBox)).also { shared = it }
            }
        }

        /**
         * The public key line's comment: `senko-` and this device's name, reduced to `[A-Za-z0-9._]` with dashes between
         * runs, at most 64 characters, so the person can tell their devices apart on the machine. iOS twin: `comment(deviceName:)`.
         */
        fun comment(deviceName: String): String {
            val name = StringBuilder()
            var lastDash = false
            for (c in deviceName) {
                val allowed = c in 'a'..'z' || c in 'A'..'Z' || c in '0'..'9' || c == '.' || c == '_'
                if (allowed) { name.append(c); lastDash = false }
                else if (!lastDash && name.isNotEmpty()) { name.append('-'); lastDash = true }
            }
            while (name.endsWith("-")) name.setLength(name.length - 1)
            val comment = if (name.isEmpty()) "senko" else "senko-$name"
            return comment.take(64)
        }

        /** The device's name for [comment]: the one set in system settings, else the model. */
        fun deviceName(context: Context): String =
            runCatching { android.provider.Settings.Global.getString(context.contentResolver, android.provider.Settings.Global.DEVICE_NAME) }
                .getOrNull()?.takeIf { it.isNotBlank() } ?: Build.MODEL.orEmpty()

        private fun wipe(bytes: ByteArray) = java.util.Arrays.fill(bytes, 0)
    }
}

/**
 * The wrapping key in the Android Keystore: AES-256, GCM only, no padding, randomized encryption (the Keystore picks each
 * nonce), encrypt and decrypt only, no user authentication (an engine job asks while the screen may be off; like iOS's
 * AfterFirstUnlockThisDeviceOnly, the Keystore itself keeps keys from before the first unlock). Never exportable: the
 * Keystore hands out no key material. StrongBox when the device has one ([strongBox]), else the TEE (or software where
 * the device has neither, as the emulator).
 */
class AndroidKeystoreVault(private val alias: String, private val strongBox: Boolean) : CodeKeyVault {
    private fun store(): KeyStore = KeyStore.getInstance(PROVIDER).apply { load(null) }

    override fun existing(): SecretKey? = (store().getEntry(alias, null) as? KeyStore.SecretKeyEntry)?.secretKey

    override fun create(): SecretKey {
        val keys = store()
        if (keys.containsAlias(alias)) keys.deleteEntry(alias)
        fun generate(strong: Boolean): SecretKey {
            val spec = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .setRandomizedEncryptionRequired(true)
                .setUserAuthenticationRequired(false)
                .apply { if (strong && Build.VERSION.SDK_INT >= 28) setIsStrongBoxBacked(true) }
                .build()
            return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER).apply { init(spec) }.generateKey()
        }
        if (strongBox && Build.VERSION.SDK_INT >= 28) {
            try {
                return generate(true)
            } catch (_: StrongBoxUnavailableException) {
                // Advertised but not usable now: the TEE.
            }
        }
        return generate(false)
    }

    override fun delete() {
        val keys = store()
        if (keys.containsAlias(alias)) keys.deleteEntry(alias)
    }

    companion object {
        const val PROVIDER = "AndroidKeyStore"
    }
}
