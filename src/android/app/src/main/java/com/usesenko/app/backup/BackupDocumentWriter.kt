package com.usesenko.app.backup

import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.security.MessageDigest
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive

/** Verify the provider's saved bytes before the caller removes its recovery copy. */
object BackupDocumentWriter {
    suspend fun write(source: File, openOutput: () -> OutputStream, openInput: () -> InputStream) {
        val expected = MessageDigest.getInstance("SHA-256")
        openOutput().use { output ->
            source.inputStream().use { input ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    currentCoroutineContext().ensureActive()
                    val count = input.read(buffer)
                    if (count < 0) break
                    output.write(buffer, 0, count)
                    expected.update(buffer, 0, count)
                }
            }
        }
        val actual = MessageDigest.getInstance("SHA-256")
        openInput().use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                currentCoroutineContext().ensureActive()
                val count = input.read(buffer)
                if (count < 0) break
                actual.update(buffer, 0, count)
            }
        }
        check(expected.digest().contentEquals(actual.digest())) { "The saved backup could not be verified." }
    }
}
