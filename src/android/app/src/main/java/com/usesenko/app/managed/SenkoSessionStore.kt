package com.usesenko.app.managed

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import kotlinx.serialization.json.Json
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Account credentials never enter provider preferences, JSON mirrors, or backups. */
class SenkoSessionStore(context: Context) {
    private val file = File(context.noBackupFilesDir, "senko-session.enc")
    private val alias = "com.usesenko.managed.session"
    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        }.generateKey()
    }
    internal fun load(): StoredSenkoSession? = runCatching {
        if (!file.exists()) return null
        val bytes = file.readBytes()
        require(bytes.size > 28)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes.copyOfRange(0, 12)))
        Json.decodeFromString<StoredSenkoSession>(cipher.doFinal(bytes.copyOfRange(12, bytes.size)).decodeToString())
    }.getOrNull()
    internal fun save(session: StoredSenkoSession) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val atomic = android.util.AtomicFile(file)
        val output = atomic.startWrite()
        try {
            output.write(cipher.iv + cipher.doFinal(Json.encodeToString(StoredSenkoSession.serializer(), session).toByteArray()))
            atomic.finishWrite(output)
        } catch (e: Exception) { atomic.failWrite(output); throw e }
    }
    fun clear() { file.delete() }
}
