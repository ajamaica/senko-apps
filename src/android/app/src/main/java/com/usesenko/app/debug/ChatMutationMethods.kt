package com.usesenko.app.debug

import android.content.Context
import android.net.Uri
import android.util.Base64
import androidx.core.content.FileProvider
import androidx.lifecycle.ViewModelProvider
import com.usesenko.app.SenkoApp
import com.usesenko.app.data.db.ChatSessionEntity
import com.usesenko.app.data.db.CompactMarkerEntity
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.service.SessionActivityTracker
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.chat.InputAttachment
import com.usesenko.app.ui.chat.sendMessage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

/** Parameter validation and wire projections for session mutations. */
internal object ChatMutationMethods {
    private fun app(context: Context) = context.applicationContext as SenkoApp
    private fun nullable(value: Any?): Any = value ?: JSONObject.NULL
    private fun optional(params: JSONObject, name: String): String? = params.optString(name, "").ifEmpty { null }
    private fun required(params: JSONObject, name: String): String = optional(params, name)
        ?: throw RPCException(-32602, "Missing '$name' param")
    private fun timeout(params: JSONObject, seconds: Int = 600): Long = params.optInt("waitTimeout", seconds).coerceIn(1, 1800) * 1000L
    private suspend fun session(context: Context, id: String): ChatSessionEntity =
        app(context).chatRepository.dao.getSession(id) ?: throw RPCException(-32602, "Session not found")
    private fun modelName(context: Context, session: ChatSessionEntity?): String? {
        session ?: return null
        return app(context).providerRepository.config.value.modelEntries.firstOrNull { it.model.id == session.modelId }
            ?.model?.displayName ?: session.modelId
    }
    private suspend fun override(context: Context, id: String, params: JSONObject): String? =
        HeadlessChatRunner.applyModelOverride(context, id, optional(params, "modelEntryId"), optional(params, "modelGroupId"))
    private fun thinking(params: JSONObject): ThinkingLevel? {
        val raw = optional(params, "thinkingLevel")?.trim()?.lowercase()?.takeIf { it.isNotEmpty() } ?: return null
        return when (raw) {
            "off" -> ThinkingLevel.OFF
            "low" -> ThinkingLevel.LOW
            "medium" -> ThinkingLevel.MEDIUM
            "high" -> ThinkingLevel.HIGH
            "xhigh" -> ThinkingLevel.XHIGH
            "max" -> ThinkingLevel.MAX
            "ultra" -> ThinkingLevel.ULTRA
            else -> throw RPCException(-32602, "Invalid thinkingLevel: $raw (expected off/low/medium/high/xhigh/max/ultra)")
        }
    }

    private fun attachments(context: Context, params: JSONObject): List<InputAttachment> {
        val array = params.optJSONArray("attachments") ?: return emptyList()
        val directory = File(context.cacheDir, "debug-attachments").apply { mkdirs() }
        return (0 until array.length()).mapNotNull { index ->
            val item = array.optJSONObject(index) ?: return@mapNotNull null
            val encoded = optional(item, "data") ?: return@mapNotNull null
            val bytes = runCatching { Base64.decode(encoded, Base64.DEFAULT) }.getOrNull() ?: return@mapNotNull null
            val name = optional(item, "name") ?: "attachment"
            val mime = optional(item, "mime") ?: when (name.substringAfterLast('.', "").lowercase()) {
                "txt", "md", "log" -> "text/plain"
                "json" -> "application/json"
                "pdf" -> "application/pdf"
                "png" -> "image/png"
                "jpg", "jpeg" -> "image/jpeg"
                "gif" -> "image/gif"
                "webp" -> "image/webp"
                "heic" -> "image/heic"
                else -> "application/octet-stream"
            }
            // Keep caller names as metadata; the disk path is generated inside the cache.
            val file = File(directory, UUID.randomUUID().toString() + "-" + File(name).name)
            file.writeBytes(bytes)
            val uri = runCatching { FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file) }
                .getOrElse { Uri.fromFile(file) }
            InputAttachment(fileName = name, uri = uri, mimeType = mime,
                kind = if (mime.startsWith("image/")) InputAttachment.Kind.IMAGE else InputAttachment.Kind.DOCUMENT)
        }
    }

    suspend fun uiPrompt(context: Context, params: JSONObject): JSONObject {
        val prompt = required(params, "prompt")
        val id = optional(params, "sessionId") ?: ChatViewModelStore.activeSessionId
            ?: throw RPCException(-32000, "No chat is on screen (activeSessionId is null) and no sessionId was given")
        return withContext(Dispatchers.Main) {
            val app = app(context)
            val factory = ChatViewModel.factory(id, app.chatRepository, app.providerRepository, app,
                app.memoryRepository, app.skillRepository, app.mcpRepository)
            val vm = ViewModelProvider(ChatViewModelStore.ownerFor(id), factory)[ChatViewModel::class.java]
            vm.sendMessage(prompt)
            JSONObject().put("ok", true).put("sessionId", id).put("isStreaming", vm.isStreaming.value)
        }
    }

    suspend fun prompt(context: Context, params: JSONObject): JSONObject {
        val prompt = required(params, "prompt")
        val existing = optional(params, "sessionId")
        val id = existing ?: HeadlessChatRunner.ensureSession(context)
        val chosen = override(context, id, params)
        val files = attachments(context, params)
        val result = HeadlessChatRunner.prompt(context, id, prompt, files, thinking(params), params.optBoolean("wait", false), timeout(params))
        val repo = app(context).chatRepository
        return JSONObject().put("sessionId", id).put("isNewSession", existing == null)
            .put("modelName", nullable(chosen ?: modelName(context, repo.dao.getSession(id))))
            .put("status", result.status).put("prompt", prompt).put("responseText", nullable(result.responseText))
            .put("userMessageId", nullable(repo.dao.loadMessages(id).lastOrNull { it.role == "user" }?.id))
            .apply { if (result.timedOut) put("timedOut", true) }
    }

    suspend fun retry(context: Context, params: JSONObject): JSONObject {
        val id = required(params, "sessionId")
        val session = session(context, id)
        val chosen = override(context, id, params)
        val result = HeadlessChatRunner.retry(context, id, optional(params, "messageId"), params.optBoolean("wait", false), timeout(params))
        return JSONObject().put("sessionId", id).put("status", result.status)
            .put("retriedMessageId", nullable(result.retriedMessageId)).put("deletedMessageCount", result.deletedMessageCount)
            .put("modelName", nullable(chosen ?: modelName(context, session))).put("responseText", nullable(result.responseText))
            .apply { if (result.timedOut) put("timedOut", true) }
    }

    suspend fun rerunFromToolBlock(context: Context, params: JSONObject): JSONObject {
        val id = required(params, "sessionId")
        val assistant = required(params, "assistantMessageId")
        val block = required(params, "blockId")
        session(context, id)
        val result = HeadlessChatRunner.rerunFromToolBlock(context, id, assistant, block, params.optBoolean("wait", false), timeout(params))
        return JSONObject().put("sessionId", id).put("status", result.status)
            .put("deletedMessageCount", result.deletedMessageCount).put("responseText", nullable(result.responseText))
            .apply { if (result.timedOut) put("timedOut", true) }
    }

    suspend fun status(context: Context, params: JSONObject): JSONObject {
        val id = required(params, "sessionId")
        val session = session(context, id)
        val messages = app(context).chatRepository.dao.loadMessages(id)
        return JSONObject().put("sessionId", id).put("title", nullable(session.title))
            .put("modelName", nullable(modelName(context, session))).put("isRunning", SessionActivityTracker.isActive(id))
            .put("messageCount", messages.size).put("lastMessageRole", nullable(messages.lastOrNull()?.role)).put("updatedAt", session.updatedAt)
    }

    suspend fun cancel(context: Context, params: JSONObject): JSONObject {
        val id = required(params, "sessionId")
        val running = HeadlessChatRunner.cancel(context, id)
        return JSONObject().put("sessionId", id).put("wasRunning", running).put("cancelled", running)
    }

    suspend fun selectModel(context: Context, params: JSONObject): JSONObject {
        val id = required(params, "sessionId")
        val entry = required(params, "modelEntryId")
        val (name, thinking) = HeadlessChatRunner.selectModel(context, id, entry)
        return JSONObject().put("sessionId", id).put("modelEntryId", entry).put("modelName", name).put("thinkingLevel", thinking)
    }

    private fun marker(marker: CompactMarkerEntity): JSONObject = JSONObject().put("id", marker.id)
        .put("version", marker.version).put("anchorMessageId", nullable(marker.lastCompactedMessageId))
        .put("summaryLength", marker.summary.length).put("compactedCount", marker.compactedCount).put("createdAt", marker.createdAt)

    suspend fun compactBefore(context: Context, params: JSONObject): JSONObject {
        val id = required(params, "sessionId")
        session(context, id)
        val inclusive = params.optBoolean("includesBoundary", false)
        val message = optional(params, "messageId")
        if (!inclusive && message == null) throw RPCException(-32602, "Missing 'messageId' param (required when includesBoundary=false)")
        val dao = app(context).chatRepository.dao
        val before = dao.listCompactMarkers(id)
        val result = HeadlessChatRunner.compact(context, id, true, timeout(params, 120), message, inclusive)
        val after = dao.listCompactMarkers(id)
        return JSONObject().put("sessionId", id).put("messageId", nullable(message)).put("includesBoundary", inclusive)
            .put("beforeMarkerCount", before.size).put("afterMarkerCount", after.size)
            .put("wrote", after.any { candidate -> before.none { it.id == candidate.id } }).put("status", result.status)
            .put("latestMarker", nullable(after.lastOrNull()?.let { marker(it) })).apply {
                if (result.timedOut) put("timedOut", true)
                result.error?.let { put("error", it) }
            }
    }

    suspend fun compactMarkersList(context: Context, params: JSONObject): JSONObject {
        val id = required(params, "sessionId")
        session(context, id)
        val rows = app(context).chatRepository.dao.listCompactMarkers(id)
        val markers = JSONArray()
        rows.forEach { row -> markers.put(marker(row).put("firstKeptMessageId", nullable(row.firstKeptMessageId))
            .put("summaryPreview", row.summary.take(120)).apply { if (params.optBoolean("includeFullSummary", false)) put("summary", row.summary) }) }
        return JSONObject().put("sessionId", id).put("count", rows.size).put("markers", markers)
    }

    suspend fun compactRevert(context: Context, params: JSONObject): JSONObject {
        val id = required(params, "sessionId")
        session(context, id)
        val dao = app(context).chatRepository.dao
        val before = dao.listCompactMarkers(id)
        HeadlessChatRunner.revertCompact(context, id)
        var after = dao.listCompactMarkers(id)
        // The view model launches its database deletion asynchronously.
        withTimeoutOrNull(5_000) {
            while (after.size >= before.size) {
                delay(50)
                after = dao.listCompactMarkers(id)
            }
        }
        val removed = before.lastOrNull { candidate -> after.none { it.id == candidate.id } }?.id
        return JSONObject().put("sessionId", id).put("beforeMarkerCount", before.size).put("afterMarkerCount", after.size)
            .put("removedMarkerId", nullable(removed)).put("newLatestMarkerId", nullable(after.lastOrNull()?.id))
    }

    suspend fun delete(context: Context, params: JSONObject): JSONObject {
        val id = required(params, "sessionId")
        if (!params.optBoolean("confirm", false)) throw RPCException(-32602, "Pass confirm=true to delete a session")
        session(context, id)
        HeadlessChatRunner.cancel(context, id)
        app(context).chatRepository.deleteSession(id)
        HeadlessChatRunner.forget(id)
        return JSONObject().put("sessionId", id).put("deleted", true)
    }
}
