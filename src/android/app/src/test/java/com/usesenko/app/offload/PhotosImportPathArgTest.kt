package com.usesenko.app.offload

import android.content.ContentResolver
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.offload.OffloadArgs
import com.usesenko.app.sandbox.offload.PhotosWrites
import java.io.File
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

/**
 * Runs the real photos import handler. The paths do not exist on the test machine, so the
 * handler stops at its "no_file" answer, which names the path it resolved from the arguments.
 */
class PhotosImportPathArgTest {
    private val writes = PhotosWrites(object : ContentResolver(null) {})

    private fun resolvedPath(vararg argv: String): String? {
        val request = NativeOffloadRequest(1, listOf("android-photos") + argv, emptyMap(), "/")
        val result = writes.importFile(OffloadArgs(argv.toList()), request)
        if (result.exitCode == 2) return null
        return JSONObject(result.output).also { assertEquals("no_file", it.getString("error")) }.getString("path")
    }

    @Test
    fun pathComesFromTheFlagOrTheFirstOperandAfterTheSubcommand() {
        val cases = listOf(
            listOf("import", "/var/senko/offloads/p.jpg") to "/var/senko/offloads/p.jpg",
            listOf("import", "--path", "/var/senko/offloads/p.jpg") to "/var/senko/offloads/p.jpg",
            listOf("save", "/x/y.png") to "/x/y.png",
            listOf("import", "--path=/eq/v.jpg") to "/eq/v.jpg",
            listOf("import", "--compact", "/c/p.jpg") to "/c/p.jpg",
            listOf("import", "/p.jpg", "--album-name", "Trip") to "/p.jpg",
            listOf("import", "--album-name", "Trip", "/p.jpg") to "/p.jpg",
            listOf("import", "--path", "/flag.jpg", "/pos.jpg") to "/flag.jpg",
        )
        cases.forEach { (argv, expected) ->
            assertFalse("$expected exists on this machine", File(expected).exists())
            assertEquals(argv.toString(), expected, resolvedPath(*argv.toTypedArray()))
        }
    }

    @Test
    fun noPathIsAUsageError() {
        assertEquals(null, resolvedPath("import"))
    }
}
