package com.usesenko.app.peoplechat

import java.time.LocalDateTime
import java.time.OffsetDateTime
import java.time.ZoneOffset
import org.json.JSONArray
import org.json.JSONObject

// A chat with other people ("group chat" on screen; "group" alone already names a folder of chats and a set of
// models). The shapes are the server's (docs/GROUP_CHAT_API.md in the backend).

/** One person in one chat. A person has a different member in every chat, each with its own cat name and picture. */
data class PeopleChatMember(val id: String, val name: String, /** "<tint>-<fur>", drawn by PeopleCatPicture. */ val cat: String, val you: Boolean = false,
    /** Whether they have the app open right now. */ val online: Boolean = false)

/** A picture or file a Senko answer carries. Name and type come from the phone that sent it: shown, never trusted. */
data class PeopleChatFile(val id: String, val name: String, val mime: String, val size: Long) {
    /** Drawn in the answer; anything else is a tile to open. */
    val isPicture: Boolean get() = mime in PICTURES

    companion object {
        val PICTURES = setOf("image/png", "image/jpeg", "image/webp", "image/gif", "image/heic")
    }
}

data class PeopleChatMessage(
    val id: String, val seq: Int, val kind: String,
    /** A member id; null for an event the server wrote. */
    val sender: String?, val text: String, val createdAt: Long? = null,
    val files: List<PeopleChatFile> = emptyList(),
) {
    val isText get() = kind == KIND_TEXT
    val isSenko get() = kind == KIND_SENKO
    val isEvent get() = kind == KIND_EVENT

    companion object {
        const val KIND_TEXT = "text"
        const val KIND_SENKO = "senko"
        const val KIND_EVENT = "event"
    }
}

data class PeopleChat(
    val id: String, val title: String?,
    /** The member who made the chat (only they can remove someone). */
    val createdBy: String?, val createdAt: Long?, val members: List<PeopleChatMember>,
    /** People who left: their earlier messages keep a name and picture. */
    val former: List<PeopleChatMember> = emptyList(),
    val lastSeq: Int = 0, val readSeq: Int = 0, val lastMessage: PeopleChatMessage? = null,
) {
    val me: PeopleChatMember? get() = members.firstOrNull { it.you }
    val isMine: Boolean get() = me != null && me?.id == createdBy
    /** How many of the other people have the app open. */
    val othersOnline: Int get() = members.count { !it.you && it.online }
    val hasUnread: Boolean get() = lastSeq > readSeq
    val unreadCount: Int get() = (lastSeq - readSeq).coerceAtLeast(0)
    /** When something last happened here, for History's order. */
    val activity: Long get() = lastMessage?.createdAt ?: createdAt ?: 0L

    fun member(id: String?): PeopleChatMember? = id?.let { wanted -> members.firstOrNull { it.id == wanted } ?: former.firstOrNull { it.id == wanted } }

    /** The title, or the other people's names while it has none; null when the caller is alone in an untitled chat. */
    val shownTitle: String? get() = title?.takeIf(String::isNotEmpty)
        ?: members.filter { !it.you }.map { it.name }.takeIf { it.isNotEmpty() }?.joinToString(", ")
}

data class PeopleChatPage(val messages: List<PeopleChatMessage>, val lastSeq: Int)
data class PeopleChatSuggestion(val name: String, val cat: String)
data class PeopleChatInvite(val code: String, val url: String, val expiresIn: Int)

/** What an invitation link shows before joining. There is no list of people. */
data class PeopleChatInvitePreview(
    val title: String?, val people: Int, val invitedBy: String?, val expiresIn: Int,
    val suggestion: PeopleChatSuggestion, val joined: Boolean,
)

/** One line of the live stream. */
data class PeopleChatStreamEvent(
    val event: String, val chat: String? = null, val message: PeopleChatMessage? = null,
    val member: String? = null, val state: String? = null, val online: Boolean? = null,
)

enum class PeopleChatActivity(val wire: String) {
    Typing("typing"), Senko("senko"), Idle("idle");

    companion object { fun of(wire: String?) = entries.firstOrNull { it.wire == wire } }
}

/** Reads the server's JSON. Anything missing that a shape needs throws, and the caller reports an unreadable answer. */
internal object PeopleChatJson {
    private fun JSONObject.text(key: String): String? = if (isNull(key)) null else optString(key)

    fun time(text: String?): Long? {
        if (text.isNullOrBlank()) return null
        return runCatching { OffsetDateTime.parse(text).toInstant().toEpochMilli() }
            .recoverCatching { LocalDateTime.parse(text).toInstant(ZoneOffset.UTC).toEpochMilli() }.getOrNull()
    }

    fun member(json: JSONObject) = PeopleChatMember(json.getString("id"), json.getString("name"), json.text("cat").orEmpty(), json.optBoolean("you", false), json.optBoolean("online", false))

    private fun members(array: JSONArray?): List<PeopleChatMember> =
        if (array == null) emptyList() else (0 until array.length()).map { member(array.getJSONObject(it)) }

    fun message(json: JSONObject) = PeopleChatMessage(
        json.getString("id"), json.getInt("seq"), json.getString("kind"), json.text("sender"),
        json.text("text").orEmpty(), time(json.text("created_at")), files(json.optJSONArray("files")),
    )

    fun file(json: JSONObject) = PeopleChatFile(json.getString("id"), json.text("name") ?: "file", json.text("mime") ?: "application/octet-stream", json.optLong("size"))

    /** Unreadable entries are left out: the answer's words still show. */
    private fun files(array: JSONArray?): List<PeopleChatFile> =
        if (array == null) emptyList() else (0 until array.length()).mapNotNull { at -> array.optJSONObject(at)?.let { runCatching { file(it) }.getOrNull() } }

    fun chat(json: JSONObject) = PeopleChat(
        json.getString("id"), json.text("title"), json.text("created_by"), time(json.text("created_at")),
        members(json.optJSONArray("members")), members(json.optJSONArray("former")),
        json.optInt("last_seq"), json.optInt("read_seq"), json.optJSONObject("last_message")?.let(::message),
    )

    fun chats(json: JSONObject): List<PeopleChat> = json.getJSONArray("chats").let { list -> (0 until list.length()).map { chat(list.getJSONObject(it)) } }

    fun page(json: JSONObject) = PeopleChatPage(
        json.getJSONArray("messages").let { list -> (0 until list.length()).map { message(list.getJSONObject(it)) } },
        json.optInt("last_seq"),
    )

    fun suggestion(json: JSONObject) = PeopleChatSuggestion(json.getString("name"), json.getString("cat"))
    fun invite(json: JSONObject) = PeopleChatInvite(json.getString("code"), json.getString("url"), json.optInt("expires_in"))

    fun preview(json: JSONObject) = PeopleChatInvitePreview(
        json.text("title"), json.optInt("people"), json.text("invited_by"), json.optInt("expires_in"),
        suggestion(json.getJSONObject("suggestion")), json.optBoolean("joined", false),
    )

    /** One stream line: `data: {json}`. Comments (`: keep-alive`) and anything unreadable are null. */
    fun streamEvent(line: String): PeopleChatStreamEvent? {
        if (!line.startsWith("data:")) return null
        return runCatching {
            val json = JSONObject(line.substring(5).trim())
            PeopleChatStreamEvent(
                json.getString("event"), json.text("chat"), json.optJSONObject("message")?.let(::message),
                json.text("member"), json.text("state"), if (json.has("online")) json.optBoolean("online") else null,
            )
        }.getOrNull()
    }
}

/** The picture's two parts and their allowed values (the server refuses others). */
object PeopleCat {
    val tints = listOf("sage", "lilac", "peach", "sand")
    val furs = listOf("white", "cream", "grey", "ginger", "black")

    fun parts(cat: String): Pair<String, String> {
        val pieces = cat.split("-", limit = 2)
        val tint = pieces.firstOrNull()?.takeIf { it in tints } ?: tints[0]
        val fur = pieces.getOrNull(1)?.takeIf { it in furs } ?: furs[0]
        return tint to fur
    }
}

/**
 * The code inside an invitation, however it arrived: the bare code, the web link (`…/g/<code>`) or the app link
 * (`senko://group/<code>`), alone or inside a shared message. Null for anything else.
 */
object PeopleChatInviteCode {
    const val MAX_LENGTH = 64
    /** The server's limits on what a person types. */
    const val TITLE_LENGTH = 60
    const val NAME_LENGTH = 40
    const val MESSAGE_LENGTH = 8000
    private val code = Regex("g_[A-Za-z0-9_-]+")
    private val link = Regex("^(?:(https?)://[^/?#]+/g/|(senko)://group/)?(g_[A-Za-z0-9_-]+)$")

    /** The first invitation in [text], which may be a whole shared message ("Join my group chat… https://…"). */
    fun find(text: String): String? = text.split(Regex("\\s+")).firstNotNullOfOrNull(::one)

    private fun one(word: String): String? {
        // A link at the end of a sentence, or with tracking added by whatever shared it.
        val token = word.trimStart('(', '<', '"').substringBefore('?').substringBefore('#').trimEnd('.', ',', ')', '>', '"', '!', ';', ':')
        val found = link.matchEntire(token)?.groupValues?.get(3) ?: return null
        return found.takeIf { code.matches(it) && it.length > 2 && it.length <= MAX_LENGTH }
    }

    /** The link that opens the app on the join sheet. */
    fun appLink(code: String) = "senko://group/$code"
}
