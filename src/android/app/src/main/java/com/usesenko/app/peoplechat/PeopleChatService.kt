package com.usesenko.app.peoplechat

import java.io.File
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.mapNotNull
import org.json.JSONObject

/** A refusal from the server, or no answer at all. */
class PeopleChatException(
    /** The server's code (`chat_full`, `name_taken`, …); `unavailable` when nothing answered. */
    val code: String, val status: Int,
) : Exception(code) {
    /** Every route answers 404 `not_found` while group chat is switched off on the server. */
    val isSwitchedOff get() = status == 404 && code == "not_found"

    companion object { fun unavailable() = PeopleChatException("unavailable", 0) }
}

/**
 * What the app needs from the group chat server. The store talks to this, so tests and the screenshot fixture can
 * stand in for the network. Every call throws [PeopleChatException].
 */
interface PeopleChatService {
    suspend fun chats(): List<PeopleChat>
    suspend fun create(title: String?): PeopleChat
    suspend fun rename(chat: String, title: String): PeopleChat
    suspend fun setProfile(chat: String, name: String?, cat: String?): PeopleChat
    suspend fun suggestion(chat: String): PeopleChatSuggestion
    suspend fun remove(chat: String, member: String)
    suspend fun newInvite(chat: String): PeopleChatInvite
    suspend fun inviteLife(chat: String): Int
    suspend fun preview(code: String): PeopleChatInvitePreview
    suspend fun join(code: String, name: String?, cat: String?): PeopleChat
    /** [files]: ids of this person's uploads the message carries (a Senko answer only). */
    suspend fun send(chat: String, clientId: UUID, kind: String, text: String, files: List<String> = emptyList()): PeopleChatMessage
    /** Keeps [file] on the server for a message of [chat] to carry. */
    suspend fun upload(chat: String, name: String, mime: String, file: File): PeopleChatFile
    /** Writes a file of [chat] to [into]. Only people in the chat can read it. */
    suspend fun download(chat: String, file: String, into: File)
    suspend fun messages(chat: String, after: Int?, before: Int?, limit: Int): PeopleChatPage
    suspend fun read(chat: String, seq: Int)
    suspend fun activity(chat: String, state: PeopleChatActivity)
    /** The live stream from the given positions (chat id to last seq held). It ends when the server closes it. */
    fun stream(since: Map<String, Int>): Flow<PeopleChatStreamEvent>
}

internal class PeopleChatReply(val status: Int, val body: String)

/** Sends with the install's own Senko session (there is no sign-in). */
internal interface PeopleChatTransport {
    /** Null means no reply at all: offline, timed out, or no Senko session. */
    suspend fun send(method: String, path: String, body: JSONObject?): PeopleChatReply?
    /** Sends [file] as the whole body. */
    suspend fun upload(path: String, mime: String, file: File): PeopleChatReply?
    /** Writes the answer's bytes to [into]; a refusal comes back with its body and writes nothing. */
    suspend fun download(path: String, into: File): PeopleChatReply?
    /** The lines of a streamed answer. Fails with [PeopleChatException] when the server refuses. */
    fun lines(path: String): Flow<String>
}

/** The real server. */
internal class PeopleChatBackend(private val transport: PeopleChatTransport) : PeopleChatService {
    override suspend fun chats() = PeopleChatJson.chats(call("GET", "/v1/chats"))
    override suspend fun create(title: String?) = PeopleChatJson.chat(call("POST", "/v1/chats", body("title" to title)))
    override suspend fun rename(chat: String, title: String) = PeopleChatJson.chat(call("PATCH", "/v1/chats/$chat", body("title" to title)))
    override suspend fun setProfile(chat: String, name: String?, cat: String?) =
        PeopleChatJson.chat(call("PUT", "/v1/chats/$chat/me", body("name" to name, "cat" to cat)))
    override suspend fun suggestion(chat: String) = PeopleChatJson.suggestion(call("POST", "/v1/chats/$chat/me/suggestion", JSONObject()))
    override suspend fun remove(chat: String, member: String) { call("DELETE", "/v1/chats/$chat/members/$member") }
    override suspend fun newInvite(chat: String) = PeopleChatJson.invite(call("POST", "/v1/chats/$chat/invites", JSONObject()))
    override suspend fun inviteLife(chat: String) = call("GET", "/v1/chats/$chat/invites").optInt("expires_in")
    override suspend fun preview(code: String) = PeopleChatJson.preview(call("POST", "/v1/chats/invites/preview", body("code" to code)))
    override suspend fun join(code: String, name: String?, cat: String?) =
        PeopleChatJson.chat(call("POST", "/v1/chats/join", body("code" to code, "name" to name, "cat" to cat)))
    override suspend fun send(chat: String, clientId: UUID, kind: String, text: String, files: List<String>) = PeopleChatJson.message(
        call("POST", "/v1/chats/$chat/messages", body("client_id" to clientId.toString(), "kind" to kind, "text" to text).apply {
            if (files.isNotEmpty()) put("files", org.json.JSONArray(files))
        }),
    )
    override suspend fun upload(chat: String, name: String, mime: String, file: File): PeopleChatFile {
        val path = "/v1/chats/$chat/files?name=" + java.net.URLEncoder.encode(name, "UTF-8").replace("+", "%20")
        return PeopleChatJson.file(read(transport.upload(path, mime, file)))
    }
    override suspend fun download(chat: String, file: String, into: File) {
        val reply = transport.download("/v1/chats/$chat/files/$file", into) ?: throw PeopleChatException.unavailable()
        if (reply.status !in 200..299) throw refusal(reply)
    }
    override suspend fun messages(chat: String, after: Int?, before: Int?, limit: Int): PeopleChatPage {
        val query = listOfNotNull("limit=$limit", after?.let { "after=$it" }, before?.let { "before=$it" }).joinToString("&")
        return PeopleChatJson.page(call("GET", "/v1/chats/$chat/messages?$query"))
    }
    override suspend fun read(chat: String, seq: Int) { call("POST", "/v1/chats/$chat/read", JSONObject().put("seq", seq)) }
    override suspend fun activity(chat: String, state: PeopleChatActivity) { call("POST", "/v1/chats/$chat/activity", body("state" to state.wire)) }

    override fun stream(since: Map<String, Int>): Flow<PeopleChatStreamEvent> {
        // Chat ids are UUIDs and seqs are numbers: nothing here needs escaping.
        val positions = since.toSortedMap().entries.joinToString(",") { "${it.key}:${it.value}" }
        val path = if (positions.isEmpty()) "/v1/chats/stream" else "/v1/chats/stream?since=$positions"
        return transport.lines(path).mapNotNull(PeopleChatJson::streamEvent)
    }

    /** A JSON body from the values that are set. */
    private fun body(vararg fields: Pair<String, String?>) = JSONObject().apply { fields.forEach { (key, value) -> if (value != null) put(key, value) } }

    private suspend fun call(method: String, path: String, body: JSONObject? = null): JSONObject = read(transport.send(method, path, body))

    private fun read(answer: PeopleChatReply?): JSONObject {
        val reply = answer ?: throw PeopleChatException.unavailable()
        if (reply.status !in 200..299) throw refusal(reply)
        if (reply.body.isBlank()) return JSONObject()
        return try { JSONObject(reply.body) } catch (error: CancellationException) { throw error } catch (_: Exception) {
            throw PeopleChatException("unreadable", reply.status)
        }
    }

    companion object {
        fun refusal(reply: PeopleChatReply): PeopleChatException {
            val code = runCatching { JSONObject(reply.body).getJSONObject("error").getString("code") }.getOrNull()
            return PeopleChatException(code?.takeIf(String::isNotEmpty) ?: "unavailable", reply.status)
        }
    }
}
