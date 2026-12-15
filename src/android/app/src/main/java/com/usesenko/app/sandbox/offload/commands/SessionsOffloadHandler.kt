package com.usesenko.app.sandbox.offload

import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

class SessionsOffloadHandler(private val repo: ChatRepository) : NativeOffloadHandler {
    companion object { private val dates = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US) }

    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        val args = OffloadArgs(request.argv.drop(1), OffloadOutput.OUTPUT_FLAGS + setOf("full", "help", "h"))
        val action = args.positional.firstOrNull() ?: "list"
        if (args.hasFlag("help", "h")) return NativeOffloadResult(0, CommandHelp.sessions + "\n")
        fun reply(code: Int, data: JSONObject, help: Boolean = false): NativeOffloadResult {
            val envelope = JSONObject().put("tool", "senko-sessions-cli").put("action", action).put("ok", code == 0).put("data", data)
            val body = OffloadOutput.formatBody(envelope.toString(2), args) + "\n" + if (help) CommandHelp.sessions else ""
            return NativeOffloadResult(code, body)
        }
        fun invalid(message: String) = reply(2, JSONObject().put("error", "INVALID_ARGS").put("message", message), true)
        val limit = (args.getInt("limit") ?: 50).coerceIn(1, 100)
        val start = dateBoundary(args.get("start"), false)
        val end = dateBoundary(args.get("end"), true)
        val ids = args.get("ids")?.split(',')?.map(String::trim)?.filter(String::isNotEmpty)?.takeIf(List<String>::isNotEmpty)
        val words = args.get("keywords")?.trim()?.split(Regex("\\s+"))?.filter(String::isNotEmpty)?.takeIf(List<String>::isNotEmpty)
        fun stamp(time: Long) = synchronized(dates) { dates.format(Date(time)) }
        return try {
            runBlocking {
                when (action) {
                    "list" -> {
                        val rows = repo.querySessionsMeta(ids, words, limit, start, end)
                        val items = JSONArray()
                        rows.forEach { row -> items.put(JSONObject().put("session_id", row.id).put("title", row.title)
                            .put("preview", row.preview).put("started_at", stamp(row.startedAt))
                            .put("last_active", stamp(row.lastActive)).put("source", row.source).put("message_count", row.messageCount)) }
                        reply(0, JSONObject().put("sessions", items).put("count", rows.size))
                    }
                    "search" -> {
                        if (words == null) return@runBlocking invalid("--keywords is required for search. Example: senko-sessions-cli search --keywords \"API error\"")
                        val rows = repo.searchMessages(ids, words, limit, start, end)
                        val items = JSONArray()
                        rows.forEach { row -> items.put(JSONObject().put("session_id", row.sessionId).put("message_id", row.messageId)
                            .put("role", row.role).put("created_at", stamp(row.createdAt)).put("snippet", row.snippet)) }
                        reply(0, JSONObject().put("messages", items).put("count", rows.size))
                    }
                    "messages" -> {
                        val id = args.get("id")?.takeIf(String::isNotBlank)
                            ?: return@runBlocking invalid("--id <session_id> is required. Use 'list' first to find session IDs.")
                        val offset = (args.getInt("offset") ?: 0).coerceAtLeast(0)
                        val full = args.hasFlag("full")
                        val maxChars = if (full) ChatRepository.MESSAGE_TEXT_MAX_FULL else ChatRepository.MESSAGE_TEXT_MAX
                        val rows = repo.loadMessagePage(id, offset, limit, maxChars, start, end)
                        val total = repo.messageCountInRange(id, start, end)
                        val items = JSONArray()
                        rows.forEach { row ->
                            val item = JSONObject().put("message_id", row.messageId).put("role", row.role)
                                .put("created_at", stamp(row.createdAt)).put("text", row.text)
                            if (row.truncated) item.put("truncated", true)
                            items.put(item)
                        }
                        reply(0, JSONObject().put("session_id", id).put("offset", offset).put("limit", limit)
                            .put("full", full).put("max_chars", maxChars).put("total", total).put("count", rows.size).put("messages", items))
                    }
                    else -> invalid("Unknown command '$action'. Valid: list, search, messages. Use --help for details.")
                }
            }
        } catch (error: Exception) {
            reply(1, JSONObject().put("error", "INTERNAL").put("message", error.message ?: ""))
        }
    }

    private fun dateBoundary(value: String?, end: Boolean): Long? {
        if (value.isNullOrBlank()) return null
        val date = try { SimpleDateFormat("yyyy-MM-dd", Locale.US).apply { isLenient = false }.parse(value) } catch (_: Exception) { null }
            ?: return null
        return if (!end) date.time else Calendar.getInstance().apply { time = date; add(Calendar.DAY_OF_MONTH, 1); add(Calendar.MILLISECOND, -1) }.timeInMillis
    }
}
