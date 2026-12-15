package com.usesenko.app.sandbox.offload

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

/** Calls without a runtime owner cannot select a chat through request fields. */
class OffloadSessionTest {
    @Test fun anUnownedCallHasNoChat() {
        val files = Files.createTempDirectory("offload-origin").toFile()
        try {
            val request = com.usesenko.app.sandbox.NativeOffloadRequest(
                1, listOf("senko-docs"), mapOf("SENKO_CHAT_SESSION_ID" to "forged"), "/", sessionId = "forged")
            assertEquals(OffloadSession.Origin.Unknown, OffloadSession.originOf(request, files))
        } finally { files.deleteRecursively() }
    }

    @Test fun onlyAUuidWithAChatFolderIsPlausible() {
        val files = Files.createTempDirectory("files").toFile()
        val id = "0f8fad5b-d9cb-469f-a165-70867728950e"
        assertFalse(OffloadSession.plausible(files, id))
        File(files, "senko-sessions/$id").mkdirs()
        assertTrue(OffloadSession.plausible(files, id))
        assertFalse(OffloadSession.plausible(files, "../$id"))
        assertFalse(OffloadSession.plausible(files, "docs-test"))
    }
}
