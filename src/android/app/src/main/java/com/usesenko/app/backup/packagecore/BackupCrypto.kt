package com.usesenko.app.backup

import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.nio.ByteBuffer
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

/** The senkobak/minisbak key hierarchy and independently authenticated member segments. */
object BackupCrypto {
    const val SCHEME = "senkobak-enc/1"
    const val LEGACY_SCHEME = "minisbak-enc/1"
    const val PBKDF2_ITERATIONS = 600_000
    /**
     * The work factors a package may ask for: both exporters write [PBKDF2_ITERATIONS]; a sixth of it to about
     * sixteen times it is accepted, and anything else is refused before deriving (too weak, or minutes of work).
     */
    val ACCEPTED_ITERATIONS = 100_000..10_000_000
    const val SALT_BYTES = 16
    const val SEGMENT_SIZE = 4 * 1024 * 1024
    val MAGIC = byteArrayOf(0x4d, 0x42, 0x4b, 0x31)
    private val entropy = SecureRandom()

    class CryptoException(message: String) : Exception(message)
    class WrongPassphraseException : Exception("Incorrect passphrase.")
    class ManifestTamperedException : Exception("The backup's manifest failed authentication — it may have been modified.")
    class CorruptMemberException(path: String) : Exception("Encrypted content is damaged or was tampered with: $path")
    class UnsupportedKDFException(alg: String) : Exception("This backup uses an unsupported key-derivation algorithm ($alg). Please update the app.")

    fun labelPrefix(scheme: String): String? = when (scheme) {
        SCHEME -> "senkobak"
        LEGACY_SCHEME -> "minisbak"
        else -> null
    }
    private fun hmac(key: ByteArray, data: ByteArray): ByteArray = Mac.getInstance("HmacSHA256").run {
        init(SecretKeySpec(if (key.isEmpty()) byteArrayOf(0) else key, "HmacSHA256"))
        doFinal(data)
    }
    class Keys(private val kek: ByteArray, private val labelPrefix: String) {
        private fun derive(label: String): ByteArray {
            val extracted = hmac(ByteArray(32), kek)
            return try { hmac(extracted, "$labelPrefix/$label".toByteArray(Charsets.UTF_8) + byteArrayOf(1)) }
            finally { extracted.fill(0) }
        }
        val dataKey = derive("data")
        val secretsKey = derive("secrets")
        val macKey = derive("mac")
        val verifierKey = derive("verify")
        val verifier: String get() = Base64.getEncoder().encodeToString(hmac(verifierKey, "$labelPrefix-v1".toByteArray(Charsets.UTF_8)).copyOf(16))
        fun destroy() { listOf(kek, dataKey, secretsKey, macKey, verifierKey).forEach { it.fill(0) } }
    }
    fun makeSalt(): ByteArray = ByteArray(SALT_BYTES).also(entropy::nextBytes)
    fun currentKDF(salt: ByteArray) = BackupManifest.Encryption.KDF("pbkdf2-hmac-sha256", Base64.getEncoder().encodeToString(salt), iterations = PBKDF2_ITERATIONS)
    fun deriveKeys(passphrase: String, kdf: BackupManifest.Encryption.KDF, scheme: String = SCHEME): Keys {
        val prefix = labelPrefix(scheme) ?: throw CryptoException("This backup uses an unsupported encryption scheme ($scheme). Please update the app.")
        val salt = try { Base64.getDecoder().decode(kdf.salt) } catch (_: IllegalArgumentException) { throw CorruptMemberException("manifest.encryption.kdf.salt") }
        if (kdf.alg != "pbkdf2-hmac-sha256") throw UnsupportedKDFException(kdf.alg)
        val specification = PBEKeySpec(passphrase.toCharArray(), salt, kdf.iterations ?: PBKDF2_ITERATIONS, 256)
        val kek = try { SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(specification).encoded }
            finally { specification.clearPassword() }
        return Keys(kek, prefix)
    }
    fun manifestMac(rawBytes: ByteArray, key: ByteArray): String = Base64.getEncoder().encodeToString(hmac(key, rawBytes))
    fun verifyManifestMac(rawBytes: ByteArray, expected: String, key: ByteArray) {
        val expectedBytes = try { Base64.getDecoder().decode(expected) } catch (_: IllegalArgumentException) { throw ManifestTamperedException() }
        if (!MessageDigest.isEqual(hmac(key, rawBytes), expectedBytes)) throw ManifestTamperedException()
    }
    fun verifierMatches(stored: String, keys: Keys): Boolean = try {
        MessageDigest.isEqual(Base64.getDecoder().decode(stored), Base64.getDecoder().decode(keys.verifier))
    } catch (_: IllegalArgumentException) { false }

    private fun cipher(mode: Int, key: ByteArray, nonce: ByteArray, path: String, index: Int): Cipher =
        Cipher.getInstance("AES/GCM/NoPadding").apply {
            init(mode, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
            updateAAD("$path#$index".toByteArray(Charsets.UTF_8))
        }
    private fun fill(input: InputStream, bytes: ByteArray, start: Int = 0): Int {
        var used = start
        while (used < bytes.size) {
            val count = input.read(bytes, used, bytes.size - used)
            if (count < 0) break
            if (count == 0) {
                val next = input.read()
                if (next < 0) break
                bytes[used++] = next.toByte()
            } else used += count
        }
        return used
    }
    fun encryptFile(source: File, destination: File, key: ByteArray, path: String) {
        source.inputStream().use { input -> destination.outputStream().buffered().use { output ->
            output.write(MAGIC)
            val buffer = ByteArray(SEGMENT_SIZE)
            var index = 0
            while (true) {
                val count = fill(input, buffer)
                if (count == 0) break
                val nonce = ByteArray(12).also(entropy::nextBytes)
                val encrypted = cipher(Cipher.ENCRYPT_MODE, key, nonce, path, index++).doFinal(buffer, 0, count)
                output.write(ByteBuffer.allocate(4).putInt(nonce.size + encrypted.size).array())
                output.write(nonce)
                output.write(encrypted)
            }
        } }
    }
    fun decryptFile(source: File, destination: File, key: ByteArray, path: String) {
        source.inputStream().use { input ->
            val magic = ByteArray(4)
            if (fill(input, magic) != 4 || !magic.contentEquals(MAGIC)) throw CorruptMemberException(path)
            destination.outputStream().buffered().use { output -> decryptStream(input, output, key, path) }
        }
    }
    fun decryptStream(input: InputStream, output: OutputStream, key: ByteArray, path: String) {
        var index = 0
        while (true) {
            val first = input.read()
            if (first < 0) break
            val lengthBytes = ByteArray(4).also { it[0] = first.toByte() }
            if (fill(input, lengthBytes, 1) != 4) throw CorruptMemberException(path)
            val length = ByteBuffer.wrap(lengthBytes).int
            if (length < 28 || length > SEGMENT_SIZE + 28) throw CorruptMemberException(path)
            val segment = ByteArray(length)
            if (fill(input, segment) != length) throw CorruptMemberException(path)
            val plaintext = try { cipher(Cipher.DECRYPT_MODE, key, segment.copyOfRange(0, 12), path, index++).doFinal(segment, 12, length - 12) }
                catch (_: Exception) { throw CorruptMemberException(path) }
            try { output.write(plaintext) } catch (_: Exception) { throw CorruptMemberException(path) }
        }
    }
}
