package com.usesenko.app.providers

import android.content.Context
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.io.FileNotFoundException
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class SenkoDocumentsProviderDeviceTest {
    private val context: Context = InstrumentationRegistry.getInstrumentation().targetContext
    private val resolver = context.contentResolver
    private val authority = "${context.packageName}.documents"
    private val root = File(context.filesDir, "senko-global")
    private val name = "provider-test-${System.nanoTime()}"
    private val memoryFile = File(root, "memory/$name.md")
    private val sharedFolder = File(root, "shared/$name")

    private fun uri(id: String): Uri = DocumentsContract.buildDocumentUri(authority, id)

    private fun children(id: String): List<String> =
        resolver.query(DocumentsContract.buildChildDocumentsUri(authority, id), null, null, null, null)!!.use { cursor ->
            val column = cursor.getColumnIndexOrThrow(Document.COLUMN_DISPLAY_NAME)
            generateSequence { if (cursor.moveToNext()) cursor.getString(column) else null }.toList()
        }

    @Before fun setUp() {
        memoryFile.apply { parentFile!!.mkdirs(); writeText("remember") }
        sharedFolder.mkdirs()
    }

    @After fun tearDown() {
        memoryFile.delete()
        sharedFolder.deleteRecursively()
    }

    @Test fun rootListsOnlyTheTopLevelFolders() {
        File(root, "mounted-folders.json").also { it.writeText("{}") }
        try {
            val listed = children("root")
            assertTrue(listed.containsAll(listOf("memory", "shared")))
            assertFalse("mounted-folders.json" in listed)
        } finally {
            File(root, "mounted-folders.json").delete()
        }
    }

    @Test fun memoryOpensForReadingButNotWriting() {
        val text = resolver.openInputStream(uri("memory/$name.md"))!!.bufferedReader().use { it.readText() }
        assertEquals("remember", text)
        assertThrows(Exception::class.java) { resolver.openOutputStream(uri("memory/$name.md"), "w") }
        assertEquals("remember", memoryFile.readText())
    }

    @Test fun createKeepsExistingFilesAndRenameRefusesToOverwrite() {
        val parent = uri("shared/$name")
        val first = DocumentsContract.createDocument(resolver, parent, "text/plain", "a.txt")
        val second = DocumentsContract.createDocument(resolver, parent, "text/plain", "a.txt")
        assertNotNull(first)
        assertEquals("shared/$name/a (1).txt", DocumentsContract.getDocumentId(second!!))

        File(sharedFolder, "a.txt").writeText("first")
        assertThrows(Exception::class.java) { DocumentsContract.renameDocument(resolver, second, "a.txt") }
        assertEquals("first", File(sharedFolder, "a.txt").readText())
    }

    @Test fun sharedItselfCannotBeDeletedButItsChildrenCan() {
        assertThrows(Exception::class.java) { DocumentsContract.deleteDocument(resolver, uri("shared")) }
        assertTrue(File(root, "shared").isDirectory)

        assertTrue(DocumentsContract.deleteDocument(resolver, uri("shared/$name")))
        assertFalse(sharedFolder.exists())
    }

    @Test fun idsThatLeaveTheirFolderDoNotOpen() {
        File(sharedFolder, "a.txt").writeText("a")
        assertThrows(FileNotFoundException::class.java) {
            resolver.openInputStream(Uri.parse("content://$authority/document/" + Uri.encode("shared/$name/../$name/a.txt")))
        }
    }
}
