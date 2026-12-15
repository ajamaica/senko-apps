package com.usesenko.app.share

import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.data.db.AppDatabase
import com.usesenko.app.data.db.MessageEntity
import com.usesenko.app.data.repository.ChatRepository
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.util.zip.ZipInputStream

@RunWith(AndroidJUnit4::class)
class ChatSelectionExportTest {
    @Test fun exportsEverySelectedChatAcrossPagesAndKeepsDuplicateTitlesSeparate() = runBlocking {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val db = Room.inMemoryDatabaseBuilder(context, AppDatabase::class.java).build()
        try {
            val repo = ChatRepository(db.chatDao())
            val a = repo.createSession("test", "../../same title")
            val b = repo.createSession("test", "../../same title")
            repeat(125) { index -> db.chatDao().insertMessage(MessageEntity("a-$index", a.id, "user", "[]", index.toLong(), sortOrder = index)) }
            val uri = ChatExporter.exportSelectionToZip(context, listOf(a.id, b.id, a.id), repo)
            val entries = linkedMapOf<String, String>()
            context.contentResolver.openInputStream(uri)!!.use { input ->
                ZipInputStream(input).use { zip ->
                    while (true) {
                        val entry = zip.nextEntry ?: break
                        entries[entry.name] = zip.readBytes().toString(Charsets.UTF_8)
                    }
                }
            }
            assertEquals(6, entries.size)
            assertTrue(entries.keys.none { ".." in it })
            assertEquals(125, JSONArray(entries.getValue("conversation-1/messages.json")).length())
            assertEquals(0, JSONArray(entries.getValue("conversation-2/messages.json")).length())
            assertEquals(a.id, JSONObject(entries.getValue("conversation-1/session.json")).getString("id"))
            assertEquals(b.id, JSONObject(entries.getValue("conversation-2/session.json")).getString("id"))
        } finally { db.close() }
    }

    @Test fun deletedSelectionDoesNotLeavePartialArchive() = runBlocking {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val db = Room.inMemoryDatabaseBuilder(context, AppDatabase::class.java).build()
        val shared = java.io.File(context.cacheDir, "shared")
        val before = shared.list()?.toSet().orEmpty()
        try {
            try {
                ChatExporter.exportSelectionToZip(context, listOf("missing"), ChatRepository(db.chatDao()))
                fail("Expected deleted-session failure")
            } catch (_: IllegalStateException) { }
            assertEquals(before, shared.list()?.toSet().orEmpty())
        } finally { db.close() }
    }
}
