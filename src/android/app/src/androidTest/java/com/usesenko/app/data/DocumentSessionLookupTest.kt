package com.usesenko.app.data

import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.data.db.AppDatabase
import com.usesenko.app.data.db.ChatSessionEntity
import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.ui.editor.host.DocumentRef
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith

/** `newestSessionForDocument` matches on the stored ref's kind+id prefix, ignoring the name. */
@RunWith(AndroidJUnit4::class)
class DocumentSessionLookupTest {
    private val db = Room.inMemoryDatabaseBuilder(
        InstrumentationRegistry.getInstrumentation().targetContext, AppDatabase::class.java,
    ).build()
    private val repo = ChatRepository(db.chatDao())

    @After fun tearDown() = db.close()

    private fun session(id: String, updatedAt: Long, ref: DocumentRef?) =
        ChatSessionEntity(id, title = id, modelId = "m", createdAt = 1, updatedAt = updatedAt, documentRef = ref?.toJson())

    @Test fun findsTheNewestSessionForTheDocument() = runBlocking {
        val tricky = "id \"q\" \\ 100%_x\n"
        listOf(
            session("old", 1, DocumentRef("slides", "A1", "Old name")),
            session("new", 5, DocumentRef("slides", "A1", "Renamed")),
            session("prefixId", 9, DocumentRef("slides", "A10", "Other")),
            session("otherKind", 9, DocumentRef("docs", "A1", "Doc")),
            session("plain", 9, null),
            session("tricky", 3, DocumentRef("sheets", tricky, "T")),
            session("wildcard", 9, DocumentRef("sheets", "id \"q\" \\ 100Z_x\n", "W")),
        ).forEach { db.chatDao().insertSession(it) }

        assertEquals("new", repo.newestSessionForDocument("slides", "A1")?.id)
        assertEquals("prefixId", repo.newestSessionForDocument("slides", "A10")?.id)
        assertEquals("otherKind", repo.newestSessionForDocument("docs", "A1")?.id)
        assertEquals("tricky", repo.newestSessionForDocument("sheets", tricky)?.id)
        assertNull(repo.newestSessionForDocument("slides", "missing"))
    }
}
