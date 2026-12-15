package com.usesenko.app.ui.chat

import android.database.Cursor
import android.provider.OpenableColumns
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.lang.reflect.Proxy

class ChatScreenHelpersTest {
    private var closed = false

    private fun cursor(name: String?, hasRow: Boolean = true): Cursor =
        Proxy.newProxyInstance(Cursor::class.java.classLoader, arrayOf(Cursor::class.java)) { _, method, args ->
            when (method.name) {
                "getColumnIndex" -> if (args[0] == OpenableColumns.DISPLAY_NAME && name != null) 3 else -1
                "moveToFirst" -> hasRow
                "getString" -> name
                "close" -> { closed = true; null }
                else -> error("unexpected ${method.name}")
            }
        } as Cursor

    @Test fun `the reported name comes back and the cursor closes`() {
        assertEquals("photo.jpg", displayNameFrom { cursor("photo.jpg") })
        assertTrue(closed)
    }

    @Test fun `no provider, no row and no column all read as no name`() {
        assertNull(displayNameFrom { null })
        assertNull(displayNameFrom { cursor("photo.jpg", hasRow = false) })
        assertNull(displayNameFrom { cursor(null) })
    }

    @Test fun `a revoked grant reads as no name`() {
        assertNull(displayNameFrom { throw SecurityException("Permission Denial") })
    }

    @Test fun `every pending selection exposes the names the warning shows`() {
        val pending = listOf(
            PendingNonTextSelection.Group("g", "Model", "images"),
            PendingNonTextSelection.GroupEntry("g", "e", "Model", "images"),
            PendingNonTextSelection.Entry("e", "Model", "images"),
        )
        pending.forEach {
            assertEquals("Model", it.modelDisplayName)
            assertEquals("images", it.modalityLabel)
        }
    }
}
