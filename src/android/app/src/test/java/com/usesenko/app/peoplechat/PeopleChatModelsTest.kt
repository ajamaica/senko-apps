package com.usesenko.app.peoplechat

import java.util.UUID
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class PeopleChatModelsTest {
    private val chatJson = """
        {"id":"c1","title":null,"created_by":"m1","created_at":"2026-12-23T10:00:00Z",
         "members":[{"id":"m1","name":"Maple Whiskers","cat":"sage-ginger","you":true},{"id":"m2","name":"Juniper Paws","cat":"lilac-grey"}],
         "former":[{"id":"m3","name":"Fig Whisker","cat":"sand-black"}],
         "last_seq":4,"read_seq":2,
         "last_message":{"id":"x4","seq":4,"kind":"text","sender":"m2","text":"hi","created_at":"2026-12-23T11:00:00.250000"}}
    """.trimIndent()

    @Test fun `a chat reads the server's shape`() {
        val chat = PeopleChatJson.chat(JSONObject(chatJson))
        assertNull(chat.title)
        assertEquals("Juniper Paws", chat.shownTitle)
        assertEquals("m1", chat.me?.id)
        assertTrue(chat.isMine)
        assertTrue(chat.hasUnread)
        assertEquals(2, chat.unreadCount)
        assertEquals("Fig Whisker", chat.member("m3")?.name)
        assertNull(chat.member(null))
        // A time without a zone is the server's UTC.
        assertEquals(PeopleChatJson.time("2026-12-23T11:00:00.250Z"), chat.lastMessage?.createdAt)
        assertEquals(chat.lastMessage?.createdAt, chat.activity)
    }

    @Test fun `a chat alone and untitled has no title to show`() {
        val json = JSONObject(chatJson).put("members", org.json.JSONArray().put(JSONObject("""{"id":"m1","name":"A","cat":"sage-white","you":true}""")))
        assertNull(PeopleChatJson.chat(json).shownTitle)
    }

    @Test fun `stream lines are events and anything else is skipped`() {
        val event = PeopleChatJson.streamEvent("""data: {"event":"activity","chat":"c1","member":"m2","state":"typing"}""")
        assertEquals(PeopleChatStreamEvent("activity", "c1", null, "m2", "typing"), event)
        assertEquals("x9", PeopleChatJson.streamEvent("""data:{"event":"message","chat":"c1","message":{"id":"x9","seq":9,"kind":"event","sender":null,"text":"A joined"}}""")?.message?.id)
        assertNull(PeopleChatJson.streamEvent(": keep-alive"))
        assertNull(PeopleChatJson.streamEvent(""))
        assertNull(PeopleChatJson.streamEvent("data: not json"))
    }

    @Test fun `an invitation is found however it arrives`() {
        val code = "g_" + "a".repeat(32)
        assertEquals(code, PeopleChatInviteCode.find(code))
        assertEquals(code, PeopleChatInviteCode.find("https://senko.computer/g/$code"))
        assertEquals(code, PeopleChatInviteCode.find("senko://group/$code"))
        assertEquals(code, PeopleChatInviteCode.find("Join my group chat in Senko. The link works for 24 hours.\nhttps://senko.computer/g/$code"))
        assertEquals(code, PeopleChatInviteCode.find("Here: https://senko.computer/g/$code."))
        assertEquals(code, PeopleChatInviteCode.find("(https://senko.computer/g/$code?utm_source=share#top)"))
        assertNull(PeopleChatInviteCode.find("https://senko.computer/apps/$code"))
        assertNull(PeopleChatInviteCode.find("g_"))
        assertNull(PeopleChatInviteCode.find("g_" + "a".repeat(80)))
        assertNull(PeopleChatInviteCode.find("hello there"))
        assertNull(PeopleChatInviteCode.find("javascript://group/$code"))
    }

    @Test fun `an unknown cat falls back to the first tint and fur`() {
        assertEquals("peach" to "black", PeopleCat.parts("peach-black"))
        assertEquals("sage" to "white", PeopleCat.parts("neon-plaid"))
        assertEquals("sage" to "white", PeopleCat.parts(""))
    }

    private class Wire(var reply: PeopleChatReply?) : PeopleChatTransport {
        val sent = mutableListOf<Triple<String, String, String?>>()
        var streamed: String? = null
        override suspend fun send(method: String, path: String, body: JSONObject?): PeopleChatReply? {
            sent += Triple(method, path, body?.toString())
            return reply
        }
        override suspend fun upload(path: String, mime: String, file: java.io.File): PeopleChatReply? {
            sent += Triple("UPLOAD", path, mime)
            return reply
        }
        override suspend fun download(path: String, into: java.io.File): PeopleChatReply? {
            sent += Triple("DOWNLOAD", path, null)
            return reply
        }
        override fun lines(path: String): Flow<String> {
            streamed = path
            return flowOf(": hello", """data: {"event":"gone","chat":"c1"}""")
        }
    }

    @Test fun `files go to the documented routes and a message lists what it carries`() = runBlocking {
        val wire = Wire(PeopleChatReply(201, """{"id":"f1","name":"a b.png","mime":"image/png","size":3}"""))
        val backend = PeopleChatBackend(wire)
        val file = backend.upload("c1", "a b&c.png", "image/png", java.io.File("unused"))
        assertEquals(PeopleChatFile("f1", "a b.png", "image/png", 3), file)
        assertEquals(Triple("UPLOAD", "/v1/chats/c1/files?name=a%20b%26c.png", "image/png"), wire.sent.single())
        wire.reply = PeopleChatReply(404, """{"error":{"code":"file_not_found"}}""")
        val refused = runCatching { backend.download("c1", "f1", java.io.File("unused")) }.exceptionOrNull() as PeopleChatException
        assertEquals("file_not_found", refused.code)
        wire.reply = PeopleChatReply(201, """{"id":"m","seq":2,"kind":"senko","sender":"a","text":"x","files":[{"id":"f1","name":"a.png","mime":"image/png","size":3},{"nope":1}]}""")
        val sent = backend.send("c1", java.util.UUID.randomUUID(), "senko", "x", listOf("f1"))
        assertEquals(listOf("f1"), sent.files.map { it.id })
        assertTrue(wire.sent.last().third!!.contains("\"files\":[\"f1\"]"))
    }

    @Test fun `calls go to the documented routes`() = runBlocking {
        val wire = Wire(PeopleChatReply(200, chatJson))
        val backend = PeopleChatBackend(wire)
        backend.create(null)
        backend.setProfile("c1", "New Name", null)
        backend.join("g_code", null, "sand-white")
        assertEquals(Triple("POST", "/v1/chats", "{}"), wire.sent[0])
        assertEquals(Triple("PUT", "/v1/chats/c1/me", """{"name":"New Name"}"""), wire.sent[1])
        assertEquals("/v1/chats/join", wire.sent[2].second)
        assertEquals("sand-white", JSONObject(wire.sent[2].third!!).getString("cat"))

        wire.reply = PeopleChatReply(200, """{"messages":[],"last_seq":3}""")
        assertEquals(3, backend.messages("c1", after = 2, before = null, limit = 100).lastSeq)
        assertEquals("/v1/chats/c1/messages?limit=100&after=2", wire.sent.last().second)

        wire.reply = PeopleChatReply(204, "")
        backend.read("c1", 7)
        assertEquals("""{"seq":7}""", wire.sent.last().third)
        backend.remove("c1", "m2")
        assertEquals(Triple<String, String, String?>("DELETE", "/v1/chats/c1/members/m2", null), wire.sent.last())
        backend.activity("c1", PeopleChatActivity.Typing)
        assertEquals(Triple("POST", "/v1/chats/c1/activity", """{"state":"typing"}"""), wire.sent.last())

        wire.reply = PeopleChatReply(200, """{"id":"x5","seq":5,"kind":"text","sender":"m1","text":null}""")
        val id = UUID.randomUUID()
        assertEquals("", backend.send("c1", id, "text", "hello").text)
        assertEquals("/v1/chats/c1/messages", wire.sent.last().second)
        val sent = JSONObject(wire.sent.last().third!!)
        assertEquals(listOf(id.toString(), "text", "hello"), listOf(sent.getString("client_id"), sent.getString("kind"), sent.getString("text")))

        assertEquals(listOf(PeopleChatStreamEvent("gone", "c1")), backend.stream(mapOf("b" to 2, "a" to 5)).toList())
        assertEquals("/v1/chats/stream?since=a:5,b:2", wire.streamed)
    }

    @Test fun `a refusal carries the server's code and no reply is unavailable`() = runBlocking {
        val wire = Wire(PeopleChatReply(409, """{"error":{"code":"name_taken","message":"x"}}"""))
        val backend = PeopleChatBackend(wire)
        try { backend.setProfile("c1", "A", null); fail() } catch (error: PeopleChatException) {
            assertEquals("name_taken", error.code)
            assertFalse(error.isSwitchedOff)
        }
        wire.reply = PeopleChatReply(404, """{"error":{"code":"not_found"}}""")
        try { backend.chats(); fail() } catch (error: PeopleChatException) { assertTrue(error.isSwitchedOff) }
        wire.reply = PeopleChatReply(502, "<html>")
        try { backend.chats(); fail() } catch (error: PeopleChatException) { assertEquals("unavailable", error.code) }
        wire.reply = PeopleChatReply(200, "<html>")
        try { backend.chats(); fail() } catch (error: PeopleChatException) { assertEquals("unreadable", error.code) }
        wire.reply = null
        try { backend.chats(); fail() } catch (error: PeopleChatException) { assertEquals(0, error.status) }
    }
}
