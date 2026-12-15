package com.usesenko.app.ui.sessions

import com.usesenko.app.data.db.*
import com.usesenko.app.data.repository.ChatRepository
import java.lang.reflect.Proxy
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SessionDuplicationTest {
    @get:Rule val temp = TemporaryFolder()
    private class Database {
        val sessions = mutableMapOf<String, ChatSessionEntity>()
        val messages = mutableMapOf<String, MessageEntity>()
        val markers = mutableMapOf<String, CompactMarkerEntity>()
        val dao = Proxy.newProxyInstance(ChatDao::class.java.classLoader, arrayOf(ChatDao::class.java)) { _, method, rawArgs ->
            val a = rawArgs.orEmpty()
            fun session() = sessions.getValue(a[0] as String)
            when (method.name) {
                "getSession" -> sessions[a[0]]
                "insertSession" -> { val row = a[0] as ChatSessionEntity; sessions[row.id] = row; Unit }
                "loadMessages" -> messages.values.filter { it.sessionId == a[0] }.sortedBy { it.sortOrder }
                "messageCountForSession" -> messages.values.count { it.sessionId == a[0] }
                "loadMessagesPage" -> messages.values.filter { it.sessionId == a[0] }.sortedBy { it.sortOrder }.drop(a[1] as Int).take(a[2] as Int)
                "nextSortOrder" -> (messages.values.filter { it.sessionId == a[0] }.maxOfOrNull { it.sortOrder } ?: -1) + 1
                "insertMessage" -> { val row = a[0] as MessageEntity; messages[row.id] = row; Unit }
                "updateLastMessage" -> { sessions[session().id] = session().copy(lastMessage = a[1] as String?, updatedAt = a[2] as Long); Unit }
                "touchSession" -> { sessions[session().id] = session().copy(updatedAt = a[1] as Long); Unit }
                "updateSessionTitleAndCategory" -> { sessions[session().id] = session().copy(title = a[1] as String, category = a[2] as String?); Unit }
                "updateSessionBinding" -> { sessions[session().id] = session().copy(modelBinding = a[1] as String, modelId = a[2] as String); Unit }
                "updateMemoryEnabled" -> { sessions[session().id] = session().copy(memoryEnabled = a[1] as Int); Unit }
                "updateThinkingOverride" -> { sessions[session().id] = session().copy(thinkingOverride = a[1] as String?); Unit }
                "setSessionFolder" -> { sessions[session().id] = session().copy(folderId = a[1] as String?); Unit }
                "listCompactMarkers" -> markers.values.filter { it.sessionId == a[0] }.sortedBy { it.createdAt }
                "insertCompactMarker" -> { val row = a[0] as CompactMarkerEntity; markers[row.id] = row; Unit }
                else -> error("Unexpected DAO operation ${method.name}")
            }
        } as ChatDao
    }

    @Test fun historyDuplicatePreservesSettingsAndRemapsAllCompactionAnchors() = runBlocking {
        val db = Database()
        val source = ChatSessionEntity("source", "Work", "model", 1, 2, category = "Coding", modelBinding = "binding", memoryEnabled = 0, thinkingOverride = "HIGH", folderId = "folder")
        db.sessions[source.id] = source
        db.messages["a"] = MessageEntity("a", source.id, "user", "[{\"type\":\"text\",\"value\":\"old\"}]", 1, sortOrder = 0)
        db.messages["b"] = MessageEntity("b", source.id, "assistant", "[{\"type\":\"text\",\"value\":\"new\"}]", 2, sortOrder = 1)
        db.markers["marker"] = CompactMarkerEntity("marker", source.id, "summary", 1, 1, 3, uiBoundarySortOrder = 0, boundaryMessageId = "a", firstKeptMessageId = "b", lastCompactedMessageId = "a", version = 2)
        val id = duplicateHistorySession(ChatRepository(db.dao), source.id, temp.root)!!
        val copy = db.sessions.getValue(id)
        assertEquals(source.category, copy.category)
        assertEquals(source.modelBinding, copy.modelBinding)
        assertEquals(source.memoryEnabled, copy.memoryEnabled)
        assertEquals(source.thinkingOverride, copy.thinkingOverride)
        assertEquals(source.folderId, copy.folderId)
        val rows = db.dao.loadMessages(id)
        val marker = db.dao.listCompactMarkers(id).single()
        assertEquals(rows[0].id, marker.lastCompactedMessageId)
        assertEquals(rows[0].id, marker.boundaryMessageId)
        assertEquals(rows[1].id, marker.firstKeptMessageId)
        assertEquals("summary", marker.summary)
        assertEquals(2, marker.version)
        assertEquals(source, db.sessions[source.id])
        assertEquals("a", db.markers.getValue("marker").lastCompactedMessageId)
    }

    @Test fun historyDuplicatePreservesMessageProvenanceAndErrorMetadata() = runBlocking {
        val db = Database()
        db.sessions["source"] = ChatSessionEntity("source", modelId = "current-model", createdAt = 1, updatedAt = 2)
        val source = MessageEntity("message", "source", "assistant", "[]", 1, "usage", 0, "reasoning", 2, 3, "error", "original-model", "Original", "openAI", "provider")
        db.messages[source.id] = source
        val id = duplicateHistorySession(ChatRepository(db.dao), "source", temp.root)!!
        val copy = db.dao.loadMessages(id).single()
        assertNotEquals(source.id, copy.id)
        assertEquals(source.copy(id = copy.id, sessionId = id, sortOrder = copy.sortOrder), copy)
    }
}
