@file:JvmName("SessionForkManagerKt")
package com.usesenko.app.data

import android.content.Context
import com.usesenko.app.data.db.MessageEntity
import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.data.repository.SkillRepository
import com.usesenko.app.logging.AppLogger
import java.io.File
import java.util.UUID

class SessionForkManager(
    private val chatRepository: ChatRepository,
    private val skillRepository: SkillRepository? = null,
    private val filesDir: File,
) {
    suspend fun duplicateSession(sessionId: String): String? {
        val source = chatRepository.getSession(sessionId)
        if (source == null) {
            AppLogger.warning(TAG, "duplicateSession: source session not found: $sessionId")
            return null
        }
        val messages = chatRepository.loadMessages(sessionId)
        val title = (source.title ?: "Chat") + " (Copy)"
        val target = chatRepository.createSession(source.modelId, title)
        val dao = chatRepository.dao
        source.category?.let { chatRepository.updateSessionTitleAndCategory(target.id, title, it) }
        source.modelBinding?.let { chatRepository.updateSessionBinding(target.id, it, source.modelId) }
        if (source.memoryEnabled == 0) dao.updateMemoryEnabled(target.id, 0)
        source.thinkingOverride?.let { dao.updateThinkingOverride(target.id, it) }
        source.folderId?.let { dao.setSessionFolder(target.id, it) }
        // documentRef is deliberately not copied: a duplicate is a plain chat, not a second session of the source's document.
        // createSession leaves it null.

        val copied = mutableMapOf<String, MessageEntity>()
        for (message in messages) {
            val appended = chatRepository.appendMessage(target.id, message.role, message.partsJson, message.tokenUsage, message.reasoningContent)
            val restored = message.copy(id = appended.id, sessionId = target.id, sortOrder = appended.sortOrder)
            dao.insertMessage(restored)
            copied[message.id] = restored
        }
        val markers = dao.listCompactMarkers(sessionId)
        var copiedMarkers = 0
        for (marker in markers) {
            val references = listOfNotNull(marker.boundaryMessageId, marker.firstKeptMessageId, marker.lastCompactedMessageId)
            if (references.any { it !in copied }) {
                AppLogger.warning(TAG, "duplicateSession: skipping compact marker ${marker.id} — a referenced message id is not in the copy map (dangling source marker)")
                continue
            }
            val boundary = copied[marker.boundaryMessageId]
            val first = copied[marker.firstKeptMessageId]
            dao.insertCompactMarker(marker.copy(
                id = UUID.randomUUID().toString(), sessionId = target.id,
                boundaryMessageId = boundary?.id,
                firstKeptMessageId = first?.id,
                lastCompactedMessageId = copied[marker.lastCompactedMessageId]?.id,
                firstKeptSortOrder = first?.sortOrder ?: marker.firstKeptSortOrder,
                uiBoundarySortOrder = marker.uiBoundarySortOrder?.let { boundary?.sortOrder ?: it },
            ))
            copiedMarkers++
        }
        if (markers.isNotEmpty()) AppLogger.info(TAG, "duplicateSession: copied $copiedMarkers/${markers.size} compact marker(s) to ${target.id}")
        AppLogger.info(TAG, "duplicated session $sessionId → ${target.id} (${messages.size} msgs, category=${source.category}, modelBinding=${source.modelBinding}, memoryEnabled=${source.memoryEnabled})")
        return target.id
    }

    fun copySkill(content: String, source: SkillRepository.ImportSource = SkillRepository.ImportSource.FILE): Boolean {
        val repository = skillRepository
        if (repository == null) {
            AppLogger.warning(TAG, "copySkill: SkillRepository not injected")
            return false
        }
        return repository.importFromContent(content, source) != null
    }

    fun copyMemory(fileName: String, content: String): Boolean {
        if ('/' in fileName || ".." in fileName) {
            AppLogger.warning(TAG, "copyMemory: rejecting unsafe fileName '$fileName'")
            return false
        }
        return try {
            val directory = File(filesDir, "senko-global/memory")
            directory.mkdirs()
            File(directory, fileName).writeText(content)
            true
        } catch (error: Exception) {
            AppLogger.warning(TAG, "copyMemory: write failed: ${error.message}")
            false
        }
    }

    companion object { private const val TAG = "SessionForkManager" }
}

fun SessionForkManager(context: Context, chatRepository: ChatRepository, skillRepository: SkillRepository? = null): SessionForkManager =
    SessionForkManager(chatRepository, skillRepository, context.filesDir)
