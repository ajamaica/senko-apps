package com.usesenko.app.peoplechat

import android.content.Context
import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.ToolBlockStatus
import android.content.Intent
import com.usesenko.app.BuildConfig
import com.usesenko.app.managed.SenkoApiClient
import java.util.UUID
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.flow
import org.json.JSONObject

/**
 * Which server the store talks to: the real one, or (debug builds, on request) a made-up one for screenshots of the
 * screens: `am start -n …/.MainActivity -e peopleChat history|chat|new|join|people|invite`.
 */
internal object PeopleChatLaunch {
    private const val EXTRA = "peopleChat"

    /** The screen the launch asked for; null in every ordinary launch. */
    @Volatile var screen: String? = null
        private set
    private var taken = false

    val usesFixture: Boolean get() = screen != null

    /** Call before the store is first used. Does nothing outside debug builds. */
    fun startIfAsked(intent: Intent?) {
        if (!BuildConfig.DEBUG) return
        intent?.getStringExtra(EXTRA)?.let { screen = it }
    }

    /** The requested screen, once: the first asker opens it. */
    fun takeScreen(vararg names: String): String? {
        val wanted = screen?.takeIf { it in names && !taken } ?: return null
        taken = true
        return wanted
    }

    /** What runs a `@senko` request: the app's engine, or a canned answer beside the canned server. */
    internal fun senko(context: Context): PeopleChatSenkoRunner? {
        if (usesFixture) return PeopleChatFixtureSenko()
        return (context.applicationContext as? com.usesenko.app.SenkoApp)?.let(::PeopleChatSenkoEngine)
    }

    fun service(context: Context): PeopleChatService {
        if (usesFixture) return PeopleChatFixture()
        val client = SenkoApiClient.get(context)
        return PeopleChatBackend(object : PeopleChatTransport {
            override suspend fun send(method: String, path: String, body: JSONObject?) = client.peopleChatCall(method, path, body)
            override suspend fun upload(path: String, mime: String, file: java.io.File) = client.peopleChatUpload(path, mime, file)
            override suspend fun download(path: String, into: java.io.File) = client.peopleChatDownload(path, into)
            override fun lines(path: String) = client.peopleChatLines(path)
        })
    }
}

/** Senko with sample data: it thinks for a moment, then answers the same thing. */
internal class PeopleChatFixtureSenko(
    var outcome: PeopleChatSenkoOutcome = PeopleChatSenkoOutcome.Answer(
        "Saturday looks best: **dry until 4 pm**, then light rain. Leave by 9 to beat the queue at the ferry.\n\n```table\n" +
            "{\"title\":\"Saturday\",\"columns\":[\"Time\",\"Sky\",\"Rain\"],\"rows\":[[\"9:00\",\"Sunny\",\"0%\"],[\"13:00\",\"Cloudy\",\"10%\"],[\"16:00\",\"Light rain\",\"60%\"]]}\n```",
    ),
    var thinksMs: Long = 3_000L,
) : PeopleChatSenkoRunner {
    val requests = mutableListOf<Pair<String, String>>()
    override val couldNotFinish = "Senko couldn't finish this one."

    override suspend fun answer(request: String, context: String, progress: (ChatMessage) -> Unit): PeopleChatSenkoOutcome {
        requests += request to context
        progress(ChatMessage(
            id = "fixture-senko-run", role = "assistant", content = "", isStreaming = true,
            toolBlocks = listOf(
                AssistantBlock("1", "tool_use", toolStatus = ToolBlockStatus.SUCCESS, toolTitle = "android-calendar list --day saturday", toolName = "shell_execute"),
                AssistantBlock("2", "tool_use", toolStatus = ToolBlockStatus.RUNNING, toolTitle = "weather Annecy --day saturday", toolName = "shell_execute"),
            ),
        ))
        kotlinx.coroutines.delay(thinksMs)
        return outcome
    }
}

/**
 * A small made-up server held in memory: two chats, a few people, and answers to everything the screens ask. Only
 * the store calls it, on the store's one thread.
 */
internal class PeopleChatFixture(private val now: () -> Long = System::currentTimeMillis) : PeopleChatService {
    private val chats = mutableListOf<PeopleChat>()
    private val messages = mutableMapOf<String, MutableList<PeopleChatMessage>>()
    private val events = MutableSharedFlow<PeopleChatStreamEvent>(extraBufferCapacity = 64)

    init {
        fun at(minutes: Int) = now() - minutes * 60_000L
        val me = PeopleChatMember("m-me", "Maple Whiskers", "sage-ginger", true)
        val juniper = PeopleChatMember("m-2", "Juniper Paws", "lilac-grey", online = true)
        val biscuit = PeopleChatMember("m-3", "Biscuit Mittens", "peach-cream", online = true)
        val pepper = PeopleChatMember("m-4", "Pepper Socks", "sand-black")
        fun message(seq: Int, kind: String, sender: String?, text: String, minutes: Int, files: List<PeopleChatFile> = emptyList()) =
            PeopleChatMessage("trip-$seq", seq, kind, sender, text, at(minutes), files)
        val trip = listOf(
            message(1, "event", null, "Juniper Paws joined", 190),
            message(2, "event", null, "Biscuit Mittens joined", 188),
            message(3, "text", "m-2", "Are we still on for Saturday? I can drive if we leave before 9.", 64),
            message(4, "text", "m-me", "Yes! Leaving at 8:30 works. I'll bring coffee for everyone.", 61,
                listOf(PeopleChatFile("f-flask", "flask.png", "image/png", 96_256))),
            message(5, "text", "m-3", "Perfect. Does anyone know how long the lake trail is?", 58),
            message(6, "senko", "m-3", "**Lake trail** is a 7.4 km loop with about 210 m of climbing. Most people finish in 2 to 2.5 hours.\n\n" +
                "- Start at the north car park: it fills by 10:00\n- The east side has the shade\n- Water tap at the halfway hut", 57,
                listOf(PeopleChatFile("f-map", "lake-trail.png", "image/png", 184_320), PeopleChatFile("f-route", "lake-trail.gpx", "application/gpx+xml", 24_576))),
            message(7, "text", "m-2", "Great, so we're back for lunch. I'll book the table for 1:30.", 12,
                listOf(PeopleChatFile("f-table", "terrace.png", "image/png", 142_336), PeopleChatFile("f-menu", "lunch-menu.pdf", "application/pdf", 61_440))),
            message(8, "text", "m-4", "Count me in 🙌", 3),
        )
        val supper = PeopleChatMessage("supper-1", 1, "text", "s-2", "Who's bringing dessert on Friday?", at(1500))
        chats += PeopleChat(TRIP_ID, "Weekend trip", "m-me", at(200), listOf(me, juniper, biscuit, pepper), emptyList(), 8, 6, trip[7])
        chats += PeopleChat(
            "fixture-supper", "Supper club", "s-2", at(3000),
            listOf(PeopleChatMember("s-me", "Clover Tail", "sand-white", true), PeopleChatMember("s-2", "Mochi Bean", "peach-black")),
            emptyList(), 1, 1, supper,
        )
        messages[TRIP_ID] = trip.toMutableList()
        messages["fixture-supper"] = mutableListOf(supper)
    }

    private fun index(id: String): Int = chats.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: throw PeopleChatException("chat_not_found", 404)

    /** Uploads by id: what was sent, for the tests to read. */
    val uploads = mutableMapOf<String, Pair<PeopleChatFile, ByteArray>>()

    private fun append(kind: String, sender: String?, text: String, id: String, files: List<PeopleChatFile> = emptyList()): PeopleChatMessage {
        val at = index(id)
        val message = PeopleChatMessage(UUID.randomUUID().toString(), chats[at].lastSeq + 1, kind, sender, text, now(), files)
        messages.getOrPut(id) { mutableListOf() } += message
        chats[at] = chats[at].copy(lastSeq = message.seq, lastMessage = if (kind == "event") chats[at].lastMessage else message)
        events.tryEmit(PeopleChatStreamEvent("message", id, message))
        return message
    }

    override suspend fun chats(): List<PeopleChat> = chats.toList()

    override suspend fun create(title: String?): PeopleChat {
        val chat = PeopleChat(UUID.randomUUID().toString(), title, "new-me", now(), listOf(PeopleChatMember("new-me", "Hazel Pounce", "lilac-cream", true)))
        chats += chat
        messages[chat.id] = mutableListOf()
        return chat
    }

    override suspend fun rename(chat: String, title: String): PeopleChat {
        val at = index(chat)
        chats[at] = chats[at].copy(title = title)
        append("event", null, "Group renamed to $title", chat)
        return chats[at]
    }

    override suspend fun setProfile(chat: String, name: String?, cat: String?): PeopleChat {
        val at = index(chat)
        if (name != null && chats[at].members.any { !it.you && it.name.equals(name, ignoreCase = true) }) throw PeopleChatException("name_taken", 409)
        chats[at] = chats[at].copy(members = chats[at].members.map { if (it.you) it.copy(name = name ?: it.name, cat = cat ?: it.cat) else it })
        return chats[at]
    }

    override suspend fun suggestion(chat: String) = PeopleChatSuggestion(
        listOf("Sorrel Purr", "Nutmeg Tumble", "Willow Pounce", "Fig Whisker").random(), "${PeopleCat.tints.random()}-${PeopleCat.furs.random()}",
    )

    override suspend fun remove(chat: String, member: String) {
        val at = index(chat)
        val gone = chats[at].members.firstOrNull { it.id == member } ?: return
        if (gone.you) { chats.removeAt(at); return }
        chats[at] = chats[at].copy(members = chats[at].members - gone, former = chats[at].former + gone)
        append("event", null, "${gone.name} was removed", chat)
    }

    override suspend fun newInvite(chat: String) = PeopleChatInvite(INVITE_CODE, "https://senko.computer/g/$INVITE_CODE", 86_400)

    override suspend fun inviteLife(chat: String) = 0

    override suspend fun preview(code: String): PeopleChatInvitePreview {
        if (code != INVITE_CODE) throw PeopleChatException("invite_invalid", 404)
        return PeopleChatInvitePreview("Book club", 3, "Olive Paws", 77_400, PeopleChatSuggestion("Hazel Pounce", "lilac-cream"), false)
    }

    override suspend fun join(code: String, name: String?, cat: String?): PeopleChat {
        if (code != INVITE_CODE) throw PeopleChatException("invite_invalid", 404)
        chats.firstOrNull { it.id == BOOK_ID }?.let { return it }
        val me = PeopleChatMember("b-me", name ?: "Hazel Pounce", cat ?: "lilac-cream", true)
        chats += PeopleChat(BOOK_ID, "Book club", "b-2", now(), listOf(PeopleChatMember("b-2", "Olive Paws", "sage-white"), me))
        messages[BOOK_ID] = mutableListOf()
        append("event", null, "${me.name} joined", BOOK_ID)
        return chats[index(BOOK_ID)]
    }

    override suspend fun send(chat: String, clientId: UUID, kind: String, text: String, files: List<String>) =
        append(kind, chats[index(chat)].me?.id, text, chat, files.map { uploads[it]?.first ?: throw PeopleChatException("invalid_files", 400) })

    override suspend fun upload(chat: String, name: String, mime: String, file: java.io.File): PeopleChatFile {
        index(chat)
        val bytes = file.readBytes()
        return PeopleChatFile(UUID.randomUUID().toString(), name, mime, bytes.size.toLong()).also { uploads[it.id] = it to bytes }
    }

    override suspend fun download(chat: String, file: String, into: java.io.File) {
        index(chat)
        into.parentFile?.mkdirs()
        into.writeBytes(uploads[file]?.second ?: PeopleChatFixturePicture.png())
    }

    override suspend fun messages(chat: String, after: Int?, before: Int?, limit: Int): PeopleChatPage {
        val at = index(chat)
        val all = messages[chat].orEmpty()
        val page = if (after != null) all.filter { it.seq > after }.take(limit) else all.filter { before == null || it.seq < before }.takeLast(limit)
        return PeopleChatPage(page, chats[at].lastSeq)
    }

    override suspend fun read(chat: String, seq: Int) {
        val at = index(chat)
        chats[at] = chats[at].copy(readSeq = maxOf(chats[at].readSeq, seq).coerceAtMost(chats[at].lastSeq))
    }

    override suspend fun activity(chat: String, state: PeopleChatActivity) = Unit

    override fun stream(since: Map<String, Int>): Flow<PeopleChatStreamEvent> = flow {
        // Someone is always about to say something in the trip chat.
        emit(PeopleChatStreamEvent("activity", TRIP_ID, member = "m-2", state = "typing"))
        emitAll(events)
    }

    companion object {
        const val TRIP_ID = "fixture-trip"
        const val BOOK_ID = "fixture-book"
        const val INVITE_CODE = "g_fixtureInviteCode0000000000000"
    }
}

/** A drawn stand-in for the sample chat's picture: a lake, a shore and a trail. Only the screens ask for it. */
internal object PeopleChatFixturePicture {
    fun png(): ByteArray {
        val bitmap = android.graphics.Bitmap.createBitmap(960, 540, android.graphics.Bitmap.Config.ARGB_8888)
        val canvas = android.graphics.Canvas(bitmap)
        val paint = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG)
        canvas.drawColor(0xFFE9E1D2.toInt())
        paint.color = 0xFF9DB7A5.toInt()
        canvas.drawOval(140f, 120f, 820f, 440f, paint)
        paint.color = 0xFF7FA3B5.toInt()
        canvas.drawOval(220f, 170f, 740f, 390f, paint)
        paint.style = android.graphics.Paint.Style.STROKE
        paint.strokeWidth = 8f
        paint.color = 0xFFB4532A.toInt()
        paint.pathEffect = android.graphics.DashPathEffect(floatArrayOf(22f, 16f), 0f)
        canvas.drawOval(180f, 145f, 780f, 415f, paint)
        return java.io.ByteArrayOutputStream().also { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
    }
}
