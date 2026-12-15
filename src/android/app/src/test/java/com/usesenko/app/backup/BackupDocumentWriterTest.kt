package com.usesenko.app.backup

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class BackupDocumentWriterTest {
    @Test fun verifiesProviderBytesBeforeSuccess() = runBlocking {
        val source = File.createTempFile("backup", ".senkobak")
        try {
            val bytes = ByteArray(200_000) { (it % 251).toByte() }
            source.writeBytes(bytes)
            val output = ByteArrayOutputStream()
            BackupDocumentWriter.write(source, { output }, { ByteArrayInputStream(output.toByteArray()) })
            assertArrayEquals(bytes, output.toByteArray())
        } finally { source.delete() }
    }

    @Test fun rejectsProviderCorruptionEvenWhenSizeMatches() = runBlocking {
        val source = File.createTempFile("backup", ".senkobak")
        try {
            source.writeBytes(byteArrayOf(1, 2, 3))
            val error = runCatching {
                BackupDocumentWriter.write(source, { ByteArrayOutputStream() }, { ByteArrayInputStream(byteArrayOf(1, 9, 3)) })
            }.exceptionOrNull()
            assertTrue(error is IllegalStateException)
            assertTrue(source.exists())
        } finally { source.delete() }
    }
}
