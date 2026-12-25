package com.usesenko.app.ui.peoplechat

import android.content.res.Resources
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import com.usesenko.app.R
import com.usesenko.app.peoplechat.PeopleChat
import com.usesenko.app.peoplechat.PeopleChatActivity
import com.usesenko.app.peoplechat.PeopleChatException
import com.usesenko.app.peoplechat.PeopleChatInvitePreview
import com.usesenko.app.peoplechat.PeopleChatMessage

/** The words the group chat screens build from data. Kept apart from the screens so they can be tested. */
internal object PeopleChatText {
    /** What the person reads for a refusal. */
    fun error(error: Throwable): Int = when ((error as? PeopleChatException)?.code) {
        "invite_invalid" -> R.string.people_chat_error_invite_invalid
        "chat_full" -> R.string.people_chat_error_chat_full
        "chat_limit" -> R.string.people_chat_error_chat_limit
        "name_taken" -> R.string.people_chat_error_name_taken
        "invalid_name" -> R.string.people_chat_error_invalid_name
        "invalid_title" -> R.string.people_chat_error_invalid_title
        "slow_down" -> R.string.people_chat_error_slow_down
        "not_allowed" -> R.string.people_chat_error_not_allowed
        "chat_not_found", "member_not_found" -> R.string.people_chat_error_gone
        else -> R.string.people_chat_error_unreachable
    }

    /** Whole hours from an hour up, whole minutes below, and never less than a minute. */
    fun linkLifeParts(seconds: Int): Pair<Boolean, Int> {
        val atLeast = seconds.coerceAtLeast(60)
        return if (atLeast >= 3600) true to atLeast / 3600 else false to atLeast / 60
    }

    /** "23 hours", "40 minutes": how long a link still works. */
    fun linkLife(resources: Resources, seconds: Int): String {
        val (hours, amount) = linkLifeParts(seconds)
        return resources.getQuantityString(if (hours) R.plurals.people_chat_hours else R.plurals.people_chat_minutes, amount, amount)
    }

    fun people(resources: Resources, count: Int): String = resources.getQuantityString(R.plurals.people_chat_people_count, count, count)

    /** "Invited by Olive Paws · 3 people · Link works for 21 hours". */
    fun joinSummary(resources: Resources, preview: PeopleChatInvitePreview): String = listOfNotNull(
        preview.invitedBy?.let { resources.getString(R.string.people_chat_invited_by, it) },
        people(resources, preview.people),
        resources.getString(R.string.people_chat_link_works_for, linkLife(resources, preview.expiresIn)),
    ).joinToString(" · ")

    /** "Juniper Paws: See you there", or how many people while nothing has been said. */
    fun historyPreview(resources: Resources, chat: PeopleChat): String {
        val last = chat.lastMessage ?: return people(resources, chat.members.size)
        // A message that is only pictures or files reads as the first one's name.
        val line = last.text.lineSequence().firstOrNull { it.isNotBlank() }?.trim() ?: last.files.firstOrNull()?.name.orEmpty()
        if (last.isSenko) return "Senko: $line"
        val sender = chat.member(last.sender) ?: return line
        return if (sender.you) resources.getString(R.string.people_chat_you_said, line) else "${sender.name}: $line"
    }

    /** Whether the chat matches History's search (its title, people and last message). */
    fun matches(chat: PeopleChat, search: String): Boolean {
        val query = search.trim()
        if (query.isEmpty()) return true
        return (listOf(chat.title.orEmpty(), chat.lastMessage?.text.orEmpty()) + chat.members.map { it.name }).any { it.contains(query, ignoreCase = true) }
    }

    /** Two messages in a row from one person read as one run: the name and picture show once. */
    fun sameRun(earlier: PeopleChatMessage, later: PeopleChatMessage): Boolean = earlier.isText && later.isText && earlier.sender == later.sender

    /** Who is doing what right now. */
    sealed interface Doing {
        data class SenkoWorking(val name: String) : Doing
        data class Typing(val name: String) : Doing
        data object SeveralTyping : Doing
    }

    fun doing(states: Map<String, PeopleChatActivity>, chat: PeopleChat?): Doing? {
        val named = states.mapNotNull { (id, state) -> chat?.member(id)?.let { it.name to state } }.sortedBy { it.first }
        named.firstOrNull { it.second == PeopleChatActivity.Senko }?.let { return Doing.SenkoWorking(it.first) }
        val typing = named.filter { it.second == PeopleChatActivity.Typing }.map { it.first }
        return when (typing.size) {
            0 -> null
            1 -> Doing.Typing(typing[0])
            else -> Doing.SeveralTyping
        }
    }

    fun doingText(resources: Resources, doing: Doing): String = when (doing) {
        is Doing.SenkoWorking -> resources.getString(R.string.people_chat_senko_working, doing.name)
        is Doing.Typing -> resources.getString(R.string.people_chat_typing, doing.name)
        Doing.SeveralTyping -> resources.getString(R.string.people_chat_several_typing)
    }

    /**
     * Senko's answer with its bold and code, and list dashes as dots. Nothing in it loads or opens: this text came
     * from another person's phone, so a picture or a link in it stays as written.
     */
    fun answer(text: String): AnnotatedString = buildAnnotatedString {
        val bold = SpanStyle(fontWeight = FontWeight.SemiBold)
        val code = SpanStyle(fontFamily = FontFamily.Monospace)
        text.lines().forEachIndexed { index, raw ->
            if (index > 0) append('\n')
            val trimmed = raw.trimStart(' ')
            val line = if (trimmed.startsWith("- ") || trimmed.startsWith("* ")) "•  " + trimmed.drop(2) else raw
            var at = 0
            while (at < line.length) {
                val marker = when {
                    line.startsWith("**", at) -> "**"
                    line[at] == '`' -> "`"
                    else -> null
                }
                val end = marker?.let { line.indexOf(it, at + it.length) } ?: -1
                if (marker != null && end > at + marker.length) {
                    withStyle(if (marker == "`") code else bold) { append(line.substring(at + marker.length, end)) }
                    at = end + marker.length
                } else {
                    append(line[at])
                    at++
                }
            }
        }
    }
}

/** One row of History: the person's own chat, or a group chat. */
internal sealed interface PeopleChatHistoryEntry<out T> {
    val key: String

    data class Own<T>(val session: T, override val key: String) : PeopleChatHistoryEntry<T>
    data class Group(val chat: PeopleChat) : PeopleChatHistoryEntry<Nothing> {
        override val key get() = "people-chat-${chat.id}"
    }

    companion object {
        /**
         * Pinned chats first, as given; then the rest and the group chats together, newest first. [sessions] keep
         * their own order among themselves (History's, or the search's).
         */
        fun <T> merged(
            sessions: List<T>, groupChats: List<PeopleChat>, key: (T) -> String, pinned: (T) -> Boolean, updatedAt: (T) -> Long,
        ): List<PeopleChatHistoryEntry<T>> {
            val entries = mutableListOf<PeopleChatHistoryEntry<T>>()
            sessions.filter(pinned).mapTo(entries) { Own(it, key(it)) }
            val waiting = ArrayDeque(groupChats.sortedByDescending { it.activity })
            for (session in sessions.filterNot(pinned)) {
                while (waiting.isNotEmpty() && waiting.first().activity > updatedAt(session)) entries += Group(waiting.removeFirst())
                entries += Own(session, key(session))
            }
            waiting.mapTo(entries) { Group(it) }
            return entries
        }
    }
}
