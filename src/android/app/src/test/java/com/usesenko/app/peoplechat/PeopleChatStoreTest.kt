package com.usesenko.app.peoplechat

import java.util.UUID
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class PeopleChatStoreTest {
    /** The made-up server, with the failures a real one has. */
    private class Server(private val inner: PeopleChatFixture) : PeopleChatService by inner {
        var failing: PeopleChatException? = null
        var failSends = false
        var listed = 0
        var streams = mutableListOf<Map<String, Int>>()
        var activity = mutableListOf<PeopleChatActivity>()
        var sends = mutableListOf<UUID>()
        val pushed = MutableSharedFlow<PeopleChatStreamEvent>(extraBufferCapacity = 16)

        override suspend fun chats(): List<PeopleChat> {
            listed++
            failing?.let { throw it }
            return inner.chats()
        }
        var failUploads = 0
        var uploaded = mutableListOf<String>()
        override suspend fun send(chat: String, clientId: UUID, kind: String, text: String, files: List<String>): PeopleChatMessage {
            sends += clientId
            if (failSends) throw PeopleChatException.unavailable()
            return inner.send(chat, clientId, kind, text, files)
        }
        override suspend fun upload(chat: String, name: String, mime: String, file: java.io.File): PeopleChatFile {
            if (failUploads-- > 0) throw PeopleChatException.unavailable()
            uploaded += name
            return inner.upload(chat, name, mime, file)
        }
        var readDelay = 0L
        override suspend fun read(chat: String, seq: Int) {
            kotlinx.coroutines.delay(readDelay)
            runCatching { inner.read(chat, seq) }
        }
        override suspend fun activity(chat: String, state: PeopleChatActivity) { activity += state }
        override fun stream(since: Map<String, Int>): Flow<PeopleChatStreamEvent> {
            streams += since
            return flow { emitAll(pushed) }
        }
    }

    private class Saved(override var available: Boolean = false) : PeopleChatSaved

    private val trip = PeopleChatFixture.TRIP_ID

    private fun TestScope.world(
        saved: Saved = Saved(), senko: PeopleChatSenkoRunner? = null,
        slim: suspend (List<PeopleChatSenkoFile>) -> List<PeopleChatSenkoFile> = { it }, prepare: (Server) -> Unit = {},
    ): Pair<PeopleChatStore, Server> {
        val server = Server(PeopleChatFixture { testScheduler.currentTime + 1_000_000_000L }).also(prepare)
        return PeopleChatStore(server, backgroundScope, saved, { testScheduler.currentTime }, senko, slim = slim) to server
    }

    private suspend fun TestScope.opened(senko: PeopleChatSenkoRunner): Pair<PeopleChatStore, Server> {
        val world = world(senko = senko)
        world.first.start()
        runCurrent()
        world.first.show(trip)
        runCurrent()
        return world
    }

    @Test fun `only a mention with a request calls senko`() {
        assertEquals("what's the weather on Saturday?", PeopleChatSenko.request("@senko what's the weather on Saturday?"))
        assertEquals("Can you check, , when the ferry leaves", PeopleChatSenko.request("Can you check, @Senko, when the ferry leaves"))
        for (text in listOf("@senko", "  @SENKO  ", "ask senko", "mail me@senko.computer", "@senkoish idea", "@@senko hi")) {
            assertNull(text, PeopleChatSenko.request(text))
        }
        assertEquals(PeopleChatSenko.ANSWER_LENGTH, PeopleChatSenko.posted("a".repeat(9000)).length)
        assertTrue(PeopleChatSenko.runsAnotherModel("shell_execute", "{\"command\":\"senko-model-use list\"}"))
        assertFalse(PeopleChatSenko.runsAnotherModel("shell_execute", "{\"command\":\"ls\"}"))
    }

    @Test fun `senko is told the chat, its people and all its messages`() {
        val me = PeopleChatMember("a", "Maple Whiskers", "sage-ginger", true)
        val chat = PeopleChat("c", "Annecy", "a", null, listOf(me, PeopleChatMember("b", "Juniper Paws", "lilac-grey")))
        fun text(seq: Int, sender: String, words: String) = PeopleChatMessage("m$seq", seq, PeopleChatMessage.KIND_TEXT, sender, words)
        val few = (1..60).map { text(it, if (it % 2 == 0) "a" else "b", "message $it") }
        val context = PeopleChatSenko.context(few, chat, 61)
        assertTrue(context.startsWith("This group chat is named \"Annecy\". The people in it: Maple Whiskers (the user of this phone, who called you), Juniper Paws."))
        assertTrue(context.contains("All its messages before the request, oldest first:"))
        assertEquals(60, context.lines().count { it.contains(": message ") })
        assertTrue(PeopleChatSenko.context(emptyList(), chat.copy(title = null), 1).contains("has no name"))
        assertTrue(PeopleChatSenko.context(emptyList(), chat, 1).endsWith("Nothing was written in it before the request."))
        // A chat longer than the room for it keeps its newest messages.
        val long = (1..20).map { text(it, "b", "$it " + "x".repeat(7990)) }
        val cut = PeopleChatSenko.context(long, chat, 21)
        assertTrue(cut.contains("older ones are left out"))
        assertTrue(cut.contains("Juniper Paws: 20 x"))
        assertFalse(cut.contains("Juniper Paws: 1 x"))
        assertTrue(cut.length < PeopleChatSenko.CONTEXT_LENGTH + 500)
    }

    @Test fun `an answer's pictures and files are sent with it and then removed from this phone`() = runTest {
        val folder = java.nio.file.Files.createTempDirectory("answer").toFile()
        val map = java.io.File(folder, "map.png").apply { writeBytes(byteArrayOf(1, 2, 3)) }
        val plan = java.io.File(folder, "plan.pdf").apply { writeBytes(byteArrayOf(4, 5)) }
        val lost = java.io.File(folder, "lost.txt").apply { writeBytes(byteArrayOf(6)) }
        val senko = PeopleChatFixtureSenko(thinksMs = 100, outcome = PeopleChatSenkoOutcome.Answer("Here you go.", listOf(
            PeopleChatSenkoFile("map.png", "image/png", map), PeopleChatSenkoFile("lost.txt", "text/plain", lost),
            PeopleChatSenkoFile("plan.pdf", "application/pdf", plan),
        )))
        val (store, server) = opened(senko)
        store.send("@senko share the plan", trip)
        runCurrent()
        advanceTimeBy(100)
        runCurrent()
        val answer = store.now.messages.getValue(trip).last()
        assertEquals("senko", answer.kind)
        assertEquals(listOf("map.png", "lost.txt", "plan.pdf"), answer.files.map { it.name })
        assertTrue(answer.files.first().isPicture)
        assertFalse(answer.files.last().isPicture)
        assertFalse(map.exists() || plan.exists() || lost.exists())
        folder.deleteRecursively()
    }

    @Test fun `a file that cannot be sent is left out of the answer`() = runTest {
        val folder = java.nio.file.Files.createTempDirectory("answer").toFile()
        val map = java.io.File(folder, "map.png").apply { writeBytes(byteArrayOf(1)) }
        val plan = java.io.File(folder, "plan.pdf").apply { writeBytes(byteArrayOf(2)) }
        val senko = PeopleChatFixtureSenko(thinksMs = 100, outcome = PeopleChatSenkoOutcome.Answer("Here.", listOf(
            PeopleChatSenkoFile("map.png", "image/png", map), PeopleChatSenkoFile("plan.pdf", "application/pdf", plan),
        )))
        val (store, server) = opened(senko)
        server.failUploads = 2
        store.send("@senko share", trip)
        advanceTimeBy(200)
        runCurrent()
        val answer = store.now.messages.getValue(trip).last()
        assertEquals(listOf("plan.pdf"), answer.files.map { it.name })
        assertEquals("Here.", answer.text)
        folder.deleteRecursively()
    }

    @Test fun `what an answer points at on this phone is found and taken out of its words`() {
        val answer = "Map: ![the lake](senko://attachments/lake%20map.png) and [plan.pdf](senko://workspace/plan.pdf), see [site](https://example.com) ![x](https://a/b.png) ![the lake](senko://attachments/lake%20map.png)"
        val found = PeopleChatSenko.references(answer)
        assertEquals(listOf("senko://attachments/lake%20map.png", "senko://workspace/plan.pdf"), found.map { it.url })
        assertEquals(listOf(true, false), found.map { it.picture })
        assertEquals(
            "Map:  and plan.pdf, see [site](https://example.com) ![x](https://a/b.png) ",
            PeopleChatSenko.withoutReferences(answer, found.map { it.url }.toSet()),
        )
        // Not shared: the words stay, the pointer into this phone goes.
        assertEquals("![a](senko://x/y.png) [b](senko://x/z)".let { PeopleChatSenko.withoutReferences(it, emptySet()) }, "a b")
    }

    @Test fun `a message's files are read from the server once and kept under a safe name`() = runTest {
        val folder = java.nio.file.Files.createTempDirectory("kept").toFile()
        val inner = PeopleChatFixture { testScheduler.currentTime }
        val source = java.io.File(folder, "source").apply { writeBytes(byteArrayOf(9, 9)) }
        val file = inner.upload(trip, "../../evil/na\\me.png", "image/png", source)
        val store = PeopleChatStore(inner, backgroundScope, object : PeopleChatSaved { override var available = true }, { testScheduler.currentTime }, files = folder)
        val kept = store.localFile(trip, file)!!
        assertTrue(kept.canonicalPath.startsWith(java.io.File(folder, "$trip/${file.id}").canonicalPath))
        assertEquals(listOf<Byte>(9, 9), kept.readBytes().toList())
        inner.uploads.clear()
        assertEquals(kept, store.localFile(trip, file))
        assertNull(store.localFile(trip, file.copy(id = "../x")))
        assertNull(store.localFile("no-such-chat", file.copy(id = "other")))
        folder.deleteRecursively()
    }

    @Test fun `senko and people called with an at sign are found`() {
        val names = listOf("Juniper Paws", "Juniper", "Pepper Socks")
        fun found(text: String) = PeopleChatSenko.mentions(text, names).map { text.substring(it) }
        assertEquals(listOf("@senko", "@juniper paws", "@Pepper Socks"), found("@senko and @juniper paws, see @Pepper Socks!"))
        assertEquals(listOf("@Juniper"), found("@Juniper said hi"))
        assertEquals(emptyList<String>(), found("mail me@senko.computer, @Junipers, @@senko, @nobody"))
        assertEquals(emptyList<String>(), found("@"))
    }

    @Test fun `an answer keeps only cards that draw what is written in them`() {
        val cards = setOf("table", "home", "artifact", "weather")
        val answer = "Here:\n```table\n{\"columns\":[\"a\"]}\n```\n```home\n{\"x\":1}\n```\nand ![a cat](https://example.com/c.png) plus\n```kotlin\nval a = 1\n```\n~~~artifact\n{}\n~~~\nend"
        val shared = PeopleChatSenko.shareable(answer, cards)
        assertTrue(shared.contains("```table\n{\"columns\":[\"a\"]}\n```"))
        assertTrue(shared.contains("```kotlin\nval a = 1\n```"))
        assertFalse(shared.contains("home"))
        assertFalse(shared.contains("artifact"))
        assertFalse(shared.contains("example.com"))
        assertTrue(shared.contains("and a cat plus"))
        val pieces = PeopleChatSenko.pieces(answer, cards)
        assertEquals(listOf("Words", "Card", "Words"), pieces.map { it::class.simpleName })
        assertEquals(PeopleChatSenko.Piece.Card("table", "{\"columns\":[\"a\"]}"), pieces[1])
        assertTrue((pieces[2] as PeopleChatSenko.Piece.Words).text.endsWith("end"))
    }

    @Test fun `what senko does is shown only while it runs and never posted`() = runTest {
        val (store, _) = opened(PeopleChatFixtureSenko(thinksMs = 200))
        store.send("@senko when should we leave?", trip)
        runCurrent()
        assertEquals(2, store.now.senkoRun[trip]?.toolBlocks?.size)
        advanceTimeBy(300)
        runCurrent()
        assertNull(store.now.senkoRun[trip])
        assertFalse(store.now.messages.getValue(trip).any { it.text.contains("calendar") })
    }

    @Test fun `calling senko posts the question then its answer`() = runTest {
        val senko = PeopleChatFixtureSenko(thinksMs = 50)
        val (store, server) = opened(senko)
        store.send("@senko when should we leave?", trip)
        runCurrent()
        assertTrue(trip in store.now.senkoWorking)
        assertEquals("when should we leave?", senko.requests.single().first)
        assertFalse("the request is not its own context", senko.requests.single().second.contains("when should we leave?"))
        assertTrue(senko.requests.single().second.contains("Juniper Paws: "))
        assertTrue(PeopleChatActivity.Senko in server.activity)
        advanceTimeBy(100)
        runCurrent()
        assertFalse(trip in store.now.senkoWorking)
        val last = store.now.messages.getValue(trip).takeLast(2)
        assertEquals(listOf("text", "senko"), last.map { it.kind })
        assertEquals(store.now.chat(trip)?.me?.id, last.last().sender)
        assertEquals(PeopleChatActivity.Idle, server.activity.last())
        assertNull(store.now.senkoNotice[trip])
    }

    @Test fun `a message without the mention runs nothing`() = runTest {
        val senko = PeopleChatFixtureSenko()
        val (store, _) = opened(senko)
        store.send("senko would know", trip)
        runCurrent()
        assertTrue(senko.requests.isEmpty())
        assertFalse(trip in store.now.senkoWorking)
    }

    @Test fun `a used up allowance is told privately and nothing is posted`() = runTest {
        val (store, _) = opened(PeopleChatFixtureSenko(PeopleChatSenkoOutcome.Allowance, thinksMs = 20))
        store.send("@senko plan the day", trip)
        advanceTimeBy(100)
        runCurrent()
        assertEquals(PeopleChatSenkoNotice.Allowance, store.now.senkoNotice[trip])
        assertEquals("text", store.now.messages.getValue(trip).last().kind)
        assertFalse(trip in store.now.senkoWorking)
        store.dismissSenkoNotice(trip)
        assertNull(store.now.senkoNotice[trip])
    }

    @Test fun `one request at a time and a stopped run says senko could not finish`() = runTest {
        val senko = PeopleChatFixtureSenko(thinksMs = 30_000)
        val (store, _) = opened(senko)
        store.send("@senko plan the day", trip)
        runCurrent()
        store.send("@senko and the evening", trip)
        runCurrent()
        assertEquals(PeopleChatSenkoNotice.Busy, store.now.senkoNotice[trip])
        assertEquals(1, senko.requests.size)
        store.stopSenko(trip)
        runCurrent()
        assertFalse(trip in store.now.senkoWorking)
        val last = store.now.messages.getValue(trip).last()
        assertTrue(last.isSenko)
        assertEquals(senko.couldNotFinish, last.text)
    }

    private val PeopleChatStore.now get() = state.value

    @Test fun `starting loads the chats newest first and remembers group chat is on`() = runTest {
        val saved = Saved()
        val (store, server) = world(saved)
        assertFalse(store.now.available)
        store.start()
        store.start()
        runCurrent()
        assertTrue(store.now.available)
        assertTrue(saved.available)
        assertEquals(listOf(trip, "fixture-supper"), store.now.chats.map { it.id })
        assertEquals(1, store.now.unreadChats)
        assertEquals(1, server.listed)
        // A chat that was never opened streams from the list's last message.
        assertEquals(mapOf(trip to 8, "fixture-supper" to 1), server.streams.single())
    }

    @Test fun `a server with group chat off hides it and is not asked again`() = runTest {
        val saved = Saved(available = true)
        val (store, server) = world(saved) { it.failing = PeopleChatException("not_found", 404) }
        store.start()
        advanceTimeBy(120_000)
        assertFalse(store.now.available)
        assertFalse(saved.available)
        assertEquals(1, server.listed)
        assertTrue(server.streams.isEmpty())
    }

    @Test fun `a server never reached is not asked again until the next start`() = runTest {
        val (store, server) = world { it.failing = PeopleChatException.unavailable() }
        store.start()
        advanceTimeBy(120_000)
        assertEquals(1, server.listed)
        server.failing = null
        store.start()
        runCurrent()
        assertTrue(store.now.available)
    }

    @Test fun `once group chat is known a lost connection is retried with longer waits`() = runTest {
        val (store, server) = world(Saved(available = true)) { it.failing = PeopleChatException.unavailable() }
        store.start()
        runCurrent()
        assertEquals(1, server.listed)
        advanceTimeBy(4_001)
        assertEquals(2, server.listed)
        advanceTimeBy(8_001)
        assertEquals(3, server.listed)
        store.stop()
        advanceTimeBy(120_000)
        assertEquals(3, server.listed)
    }

    @Test fun `someone in no group chat keeps no connection open`() = runTest {
        val (store, server) = world()
        store.start()
        runCurrent()
        store.leave(trip)
        store.leave("fixture-supper")
        store.stop()
        store.start()
        runCurrent()
        assertTrue(store.now.chats.isEmpty())
        assertEquals(1, server.streams.size)
        // An invitation opens the join sheet and listens again.
        store.openInvite(PeopleChatFixture.INVITE_CODE)
        runCurrent()
        assertEquals(PeopleChatRoute.Join(PeopleChatFixture.INVITE_CODE), store.now.route)
        assertEquals(2, server.streams.size)
    }

    @Test fun `opening a chat loads it and reads it`() = runTest {
        val (store, _) = world()
        store.start()
        runCurrent()
        store.show(trip)
        assertEquals((1..8).toList(), store.now.messages[trip]?.map { it.seq })
        assertTrue(trip in store.now.reachedStart)
        assertFalse(store.now.chat(trip)!!.hasUnread)
        assertEquals(trip, store.visibleChat)
        store.hide(trip)
        assertNull(store.visibleChat)
    }

    @Test fun `a chat that is gone when the app comes back closes its screen`() = runTest {
        val (store, server) = world()
        store.start()
        runCurrent()
        store.present(PeopleChatRoute.Chat(trip))
        store.show(trip)
        store.stop()
        // Removed while the app was away.
        server.remove(trip, "m-me")
        store.start()
        runCurrent()
        assertNull(store.now.route)
        assertNull(store.now.messages[trip])

        // A chat that never existed does not wait forever.
        store.present(PeopleChatRoute.Chat("nowhere"))
        store.show("nowhere")
        assertNull(store.now.route)
        assertNull(store.visibleChat)
    }

    @Test fun `a backlog in an open chat arrives without waiting on the server for each read`() = runTest {
        val (store, server) = world()
        store.start()
        runCurrent()
        store.show(trip)
        server.readDelay = 10_000
        (9..20).forEach { seq -> server.pushed.emit(PeopleChatStreamEvent("message", trip, PeopleChatMessage("b$seq", seq, "text", "m-2", "n$seq", 5_000_000_000L + seq))) }
        runCurrent()
        assertEquals(20, store.now.messages[trip]!!.last().seq)
        assertFalse(store.now.chat(trip)!!.hasUnread)
    }

    @Test fun `a message from the stream moves the chat up and counts as unread`() = runTest {
        val (store, server) = world()
        store.start()
        runCurrent()
        val message = PeopleChatMessage("s2", 2, "text", "s-2", "Me!", 5_000_000_000L)
        server.pushed.emit(PeopleChatStreamEvent("message", "fixture-supper", message))
        runCurrent()
        assertEquals("fixture-supper", store.now.chats.first().id)
        assertEquals(message, store.now.chats.first().lastMessage)
        assertEquals(1, store.now.chats.first().unreadCount)
        // An event line counts as unread but is not the preview.
        server.pushed.emit(PeopleChatStreamEvent("message", "fixture-supper", PeopleChatMessage("s3", 3, "event", null, "X joined", 5_000_000_001L)))
        runCurrent()
        assertEquals(message, store.now.chats.first().lastMessage)
        assertEquals(2, store.now.chats.first().unreadCount)
    }

    @Test fun `a gap in an open chat is filled from the server`() = runTest {
        val (store, server) = world()
        store.start()
        runCurrent()
        store.show(trip)
        val first = server.send(trip, UUID.randomUUID(), "text", "nine")
        val second = server.send(trip, UUID.randomUUID(), "text", "ten")
        // Only the later one arrives on the stream.
        server.pushed.emit(PeopleChatStreamEvent("message", trip, second))
        runCurrent()
        assertEquals(listOf(first.id, second.id), store.now.messages[trip]!!.takeLast(2).map { it.id })
        // On screen: read as it arrives.
        assertFalse(store.now.chat(trip)!!.hasUnread)
    }

    @Test fun `a sent message waits then is stored once`() = runTest {
        val (store, server) = world()
        store.start()
        runCurrent()
        store.show(trip)
        store.send("  ", trip)
        assertTrue(store.now.outgoing[trip].isNullOrEmpty())
        store.send(" On my way ", trip)
        assertEquals(listOf("On my way"), store.now.outgoing[trip]?.map { it.text })
        runCurrent()
        assertTrue(store.now.outgoing[trip]!!.isEmpty())
        val last = store.now.messages[trip]!!.last()
        assertEquals("On my way", last.text)
        // The stream repeats what the send returned: still one copy.
        server.pushed.emit(PeopleChatStreamEvent("message", trip, last))
        runCurrent()
        assertEquals(1, store.now.messages[trip]!!.count { it.id == last.id })
        assertEquals(last, store.now.chat(trip)!!.lastMessage)
    }

    @Test fun `the same words sent twice stay two messages`() = runTest {
        val (store, _) = world()
        store.start()
        runCurrent()
        store.show(trip)
        store.send("ok", trip)
        store.send("ok", trip)
        assertEquals(2, store.now.outgoing[trip]!!.size)
        runCurrent()
        assertTrue(store.now.outgoing[trip]!!.isEmpty())
        assertEquals(2, store.now.messages[trip]!!.count { it.text == "ok" })
    }

    @Test fun `a message that fails stays to retry with the same id or delete`() = runTest {
        val (store, server) = world { it.failSends = true }
        store.start()
        runCurrent()
        store.show(trip)
        store.send("hello", trip)
        runCurrent()
        val failed = store.now.outgoing[trip]!!.single()
        assertTrue(failed.failed)
        server.failSends = false
        store.retry(failed, trip)
        assertFalse(store.now.outgoing[trip]!!.single().failed)
        runCurrent()
        assertTrue(store.now.outgoing[trip]!!.isEmpty())
        assertEquals(listOf(failed.id, failed.id), server.sends)

        server.failSends = true
        store.send("again", trip)
        runCurrent()
        store.discard(store.now.outgoing[trip]!!.single(), trip)
        assertTrue(store.now.outgoing[trip]!!.isEmpty())
    }

    @Test fun `a message's pictures and files go with it and a retry sends only what is missing`() = runTest {
        val folder = java.nio.file.Files.createTempDirectory("outgoing").toFile()
        val photo = java.io.File(folder, "photo.png").apply { writeBytes(byteArrayOf(1, 2, 3)) }
        val notes = java.io.File(folder, "notes.pdf").apply { writeBytes(byteArrayOf(4, 5)) }
        // The picture is made smaller once: the smaller copy is what is sent, kept for a retry, and removed at the end.
        val small = java.io.File(folder, "photo-sent.jpg")
        val slim: suspend (List<PeopleChatSenkoFile>) -> List<PeopleChatSenkoFile> = { files ->
            files.map { file ->
                if (file.file != photo) file else { photo.delete(); small.writeBytes(byteArrayOf(1)); PeopleChatSenkoFile("photo.jpg", "image/jpeg", small) }
            }
        }
        val (store, server) = world(slim = slim) { it.failSends = true }
        store.start()
        runCurrent()
        store.show(trip)
        store.send("", trip, listOf(PeopleChatSenkoFile("photo.png", "image/png", photo), PeopleChatSenkoFile("notes.pdf", "application/pdf", notes)))
        runCurrent()
        val failed = store.now.outgoing[trip]!!.single()
        assertTrue(failed.failed)
        assertEquals(2, failed.kept.size)
        assertTrue(small.exists() && notes.exists())

        server.failSends = false
        store.retry(failed, trip)
        runCurrent()
        assertTrue(store.now.outgoing[trip]!!.isEmpty())
        assertEquals(listOf("photo.jpg", "notes.pdf"), server.uploaded)
        val stored = store.now.messages.getValue(trip).last()
        assertEquals("", stored.text)
        assertEquals(listOf("photo.jpg", "notes.pdf"), stored.files.map { it.name })
        assertFalse(photo.exists() || small.exists() || notes.exists())
        folder.deleteRecursively()
    }

    @Test fun `typing tells the others at most every few seconds`() = runTest {
        val (store, server) = world()
        store.typed(trip, empty = true)
        store.typed(trip, empty = false)
        store.typed(trip, empty = false)
        runCurrent()
        assertEquals(listOf(PeopleChatActivity.Typing), server.activity)
        advanceTimeBy(PeopleChatStore.TYPING_EVERY_MS)
        store.typed(trip, empty = false)
        store.typed(trip, empty = true)
        runCurrent()
        assertEquals(listOf(PeopleChatActivity.Typing, PeopleChatActivity.Typing, PeopleChatActivity.Idle), server.activity)
    }

    @Test fun `people go online and offline live`() = runTest {
        val (store, server) = world()
        store.start()
        runCurrent()
        assertEquals(2, store.now.chat(trip)!!.othersOnline)
        server.pushed.emit(PeopleChatStreamEvent("activity", trip, member = "m-2", state = "typing"))
        server.pushed.emit(PeopleChatStreamEvent("presence", trip, member = "m-2", online = false))
        runCurrent()
        assertEquals(1, store.now.chat(trip)!!.othersOnline)
        // Someone who closed the app is not typing any more.
        assertTrue(store.now.activity[trip].orEmpty().isEmpty())
        server.pushed.emit(PeopleChatStreamEvent("presence", trip, member = "m-4", online = true))
        // The person's own flag never counts.
        server.pushed.emit(PeopleChatStreamEvent("presence", trip, member = "m-me", online = true))
        runCurrent()
        assertEquals(2, store.now.chat(trip)!!.othersOnline)
        val line = PeopleChatJson.streamEvent("""data: {"event":"presence","chat":"c","member":"m","online":true}""")
        assertEquals(true, line?.online)
        assertEquals(null, PeopleChatJson.streamEvent("""data: {"event":"activity","chat":"c","member":"m","state":"typing"}""")?.online)
    }

    @Test fun `someone typing shows until they send or go quiet`() = runTest {
        val (store, server) = world()
        store.start()
        runCurrent()
        server.pushed.emit(PeopleChatStreamEvent("activity", trip, member = "m-2", state = "typing"))
        // The person's own typing is not shown to them.
        server.pushed.emit(PeopleChatStreamEvent("activity", trip, member = "m-me", state = "typing"))
        runCurrent()
        assertEquals(mapOf("m-2" to PeopleChatActivity.Typing), store.now.activity[trip])
        advanceTimeBy(PeopleChatStore.TYPING_LIFE_MS + 1)
        assertTrue(store.now.activity[trip]!!.isEmpty())

        server.pushed.emit(PeopleChatStreamEvent("activity", trip, member = "m-2", state = "senko"))
        runCurrent()
        assertEquals(PeopleChatActivity.Senko, store.now.activity[trip]!!["m-2"])
        server.pushed.emit(PeopleChatStreamEvent("message", trip, PeopleChatMessage("t9", 9, "senko", "m-2", "Answer", 5_000_000_000L)))
        runCurrent()
        assertTrue(store.now.activity[trip]!!.isEmpty())
    }

    @Test fun `a new chat is listed streamed from its start and can be left`() = runTest {
        val (store, server) = world()
        store.start()
        runCurrent()
        val chat = store.create("  Picnic ")
        assertEquals("Picnic", chat.title)
        store.present(PeopleChatRoute.Chat(chat.id))
        store.show(chat.id)
        runCurrent()
        assertEquals(2, server.streams.size)
        // Opened and empty: the stream starts from the beginning, so a first message cannot be missed.
        assertEquals(0, store.streamPositions[chat.id])
        store.leave(chat.id)
        assertNull(store.now.chat(chat.id))
        assertNull(store.now.route)
        assertNull(store.now.messages[chat.id])
    }

    @Test fun `joining with a link adds the chat and a removed chat goes away`() = runTest {
        val (store, server) = world()
        store.start()
        runCurrent()
        val preview = store.preview(PeopleChatFixture.INVITE_CODE)
        val chat = store.join(PeopleChatFixture.INVITE_CODE, preview.suggestion.name, preview.suggestion.cat)
        assertEquals("Hazel Pounce", store.now.chat(chat.id)?.me?.name)
        store.present(PeopleChatRoute.Chat(chat.id))
        runCurrent()
        server.pushed.emit(PeopleChatStreamEvent("gone", chat.id))
        runCurrent()
        assertNull(store.now.chat(chat.id))
        assertNull(store.now.route)
    }

    @Test fun `a link is kept for this run until it ends or someone is removed`() = runTest {
        val (store, _) = world()
        store.start()
        runCurrent()
        assertNull(store.invite(trip))
        assertEquals(0, store.inviteLife(trip))
        store.makeInvite(trip)
        assertEquals("https://senko.computer/g/${PeopleChatFixture.INVITE_CODE}", store.invite(trip)?.url)
        assertEquals(86_400, store.inviteSecondsLeft(trip))
        advanceTimeBy(3_600_000)
        assertEquals(82_800, store.inviteSecondsLeft(trip))
        store.remove(store.now.chat(trip)!!.members.first { !it.you }, trip)
        assertNull(store.invite(trip))
        assertEquals(3, store.now.chat(trip)!!.members.size)
        store.makeInvite(trip)
        advanceTimeBy(86_400_000)
        assertNull(store.invite(trip))
    }

    @Test fun `the profile is per chat and a taken name is refused`() = runTest {
        val (store, _) = world()
        store.start()
        runCurrent()
        store.setProfile(trip, " Sorrel Purr ", "sand-black")
        assertEquals("Sorrel Purr", store.now.chat(trip)!!.me!!.name)
        assertEquals("Clover Tail", store.now.chat("fixture-supper")!!.me!!.name)
        val refused = runCatching { store.setProfile(trip, "juniper paws", null) }.exceptionOrNull()
        assertEquals("name_taken", (refused as PeopleChatException).code)
        store.rename(trip, "Lake day")
        assertEquals("Lake day", store.now.chat(trip)!!.title)
    }

    @Test fun `signing out clears everything but whether group chat is on`() = runTest {
        val (store, server) = world()
        store.start()
        runCurrent()
        store.show(trip)
        store.present(PeopleChatRoute.Chat(trip))
        store.signedOut()
        runCurrent()
        assertEquals(PeopleChatStore.State(available = true), store.now)
        val before = server.listed
        advanceTimeBy(120_000)
        assertEquals(before, server.listed)
    }
}
