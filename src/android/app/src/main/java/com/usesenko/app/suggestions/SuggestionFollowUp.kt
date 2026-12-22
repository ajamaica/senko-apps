package com.usesenko.app.suggestions

import android.content.SharedPreferences
import org.json.JSONArray
import org.json.JSONObject
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.ResolverStyle

/**
 * A dated offer the agent attached to a note it saved, such as a packing list the day before a trip.
 *
 * Kept in the app's own storage, never in the memory folder: commands in the sandbox can write there, and a
 * notification must not come from them. It lives only as long as its note and its chat do.
 */
data class SuggestionFollowUp(
    /** Short stable name; a newer follow-up with the same topic replaces the older one. */
    val topic: String,
    /** Epoch milliseconds. */
    val fireAt: Long,
    /** The notification's words, in the person's language. */
    val text: String,
    /** Put in the composer on tap. Never sent without the person. */
    val prompt: String,
    /** The note it came from, as written, and the daily log that holds it. */
    val note: String,
    val noteFile: String,
    val sessionId: String,
) {
    fun toJson(): JSONObject = JSONObject().put("topic", topic).put("fireAt", fireAt).put("text", text)
        .put("prompt", prompt).put("note", note).put("noteFile", noteFile).put("sessionId", sessionId)

    companion object {
        fun fromJson(o: JSONObject): SuggestionFollowUp? = runCatching {
            SuggestionFollowUp(o.getString("topic"), o.getLong("fireAt"), o.getString("text"), o.getString("prompt"),
                o.getString("note"), o.getString("noteFile"), o.getString("sessionId"))
        }.getOrNull()
    }
}

/**
 * The checks a follow-up must pass before it is kept. Pure. When in doubt, the answer is no: a missed suggestion
 * costs nothing, a useless one costs trust. The same rules as iOS `SuggestionFollowUpRule`.
 */
object SuggestionFollowUpRule {
    const val TOPIC = "follow_up_topic"
    const val AT = "follow_up_at"
    const val TEXT = "follow_up_text"
    const val PROMPT = "follow_up_prompt"
    const val QUOTE = "follow_up_quote"
    val fields = listOf(TOPIC, AT, TEXT, PROMPT, QUOTE)

    const val MAX_KEPT = 5
    /** Limits can hold a follow-up back, so the model must not speak of it as a reminder. */
    const val NO_PROMISE = "It may not be shown, so do not promise it. If the user asked to be reminded, schedule a real reminder."
    private const val TEXT_LIMIT = 140
    private const val PROMPT_LIMIT = 600
    private const val MINIMUM_QUOTE = 8
    /** Longer messages are mostly pasted documents, which are not the person speaking. */
    private const val LONGEST_SPOKEN_MESSAGE = 1_500
    private const val HOUR_MS = 3_600_000L
    private const val FURTHEST_MS = 60 * 24 * HOUR_MS
    private val time = DateTimeFormatter.ofPattern("uuuu-MM-dd HH:mm").withResolverStyle(ResolverStyle.STRICT)

    enum class Refusal(val reason: String) {
        INCOMPLETE("topic, at, text, prompt and quote are all needed"),
        BAD_TIME("follow_up_at must be a local time written YYYY-MM-DD HH:MM"),
        OUT_OF_RANGE("follow_up_at must be between 3 hours and 60 days from now"),
        TOO_LONG("the text or prompt is too long"),
        NOT_SAID("follow_up_quote is not something the user typed in this chat"),
        DECLINED("the user does not want suggestions about this topic"),
        FULL("enough follow-ups are waiting already"),
    }

    sealed class Outcome {
        data class Kept(val followUp: SuggestionFollowUp) : Outcome()
        data class Refused(val refusal: Refusal) : Outcome()
    }

    /** [spoken] is what the person typed in this chat; [declined] holds topics they turned away. */
    fun make(
        arguments: JSONObject, note: String, noteFile: String, sessionId: String, spoken: List<String>,
        declined: Set<String>, waiting: List<SuggestionFollowUp>, now: Long, zone: ZoneId,
    ): Outcome {
        fun value(key: String) = (arguments.opt(key) as? String).orEmpty().split(Regex("\\s+")).filter { it.isNotEmpty() }.joinToString(" ")
        fun no(refusal: Refusal) = Outcome.Refused(refusal)
        val topic = normalizedTopic(value(TOPIC))
        val text = value(TEXT)
        val prompt = value(PROMPT)
        val quote = value(QUOTE)
        if (topic.isEmpty() || text.isEmpty() || prompt.isEmpty() || quote.isEmpty()) return no(Refusal.INCOMPLETE)
        if (text.length > TEXT_LIMIT || prompt.length > PROMPT_LIMIT) return no(Refusal.TOO_LONG)
        val fireAt = localTime(value(AT), zone) ?: return no(Refusal.BAD_TIME)
        if (fireAt - now !in 3 * HOUR_MS..FURTHEST_MS) return no(Refusal.OUT_OF_RANGE)
        if (!isSaid(quote, spoken)) return no(Refusal.NOT_SAID)
        if (topic in declined) return no(Refusal.DECLINED)
        if (waiting.count { it.topic != topic && it.fireAt > now } >= MAX_KEPT) return no(Refusal.FULL)
        return Outcome.Kept(SuggestionFollowUp(topic, fireAt, text, prompt, note, noteFile, sessionId))
    }

    /** Whether the person typed [quote], ignoring case, punctuation and spacing. */
    fun isSaid(quote: String, spoken: List<String>): Boolean {
        val wanted = letters(quote)
        // Scripts written without spaces say as much in fewer characters.
        val dense = wanted.any { it.code >= 0x2E80 }
        if (wanted.length < if (dense) 4 else MINIMUM_QUOTE) return false
        return spoken.any { message ->
            message.length <= LONGEST_SPOKEN_MESSAGE &&
                if (dense) wanted in letters(message) else " $wanted " in " ${letters(message)} "
        }
    }

    fun normalizedTopic(raw: String): String = letters(raw).replace(' ', '-').take(40)

    /** "2026-12-27 10:00" in [zone]; null for a date that does not exist. */
    fun localTime(raw: String, zone: ZoneId): Long? =
        runCatching { LocalDateTime.parse(raw.replace('T', ' '), time).atZone(zone).toInstant().toEpochMilli() }.getOrNull()

    /** Follow-ups that still hold: the note is still there as written, and the chat still exists. */
    fun valid(all: List<SuggestionFollowUp>, noteExists: (SuggestionFollowUp) -> Boolean, chatExists: (String) -> Boolean) =
        all.filter { chatExists(it.sessionId) && noteExists(it) }

    private val marker = Regex("(?m)^<!-- .*-->\\n")

    /** Whether a daily log still has [note] as one whole entry, as `memory_write` wrote it. */
    fun logHolds(log: String, note: String): Boolean {
        val wanted = note.trim()
        if (wanted.isEmpty()) return false
        val marks = marker.findAll(log).toList()
        return marks.indices.any { i ->
            log.substring(marks[i].range.last + 1, marks.getOrNull(i + 1)?.range?.first ?: log.length).trim() == wanted
        }
    }

    // Combining marks count as letters: Hindi, Thai and Arabic words hold them.
    private val separators = Regex("[^\\p{L}\\p{M}\\p{N}]+")
    private fun letters(text: String): String = text.lowercase().replace(separators, " ").trim()
}

/** The follow-ups waiting on this device. Not synced. Use under [SuggestionSettings.lock]. */
class SuggestionFollowUpStore(private val prefs: SharedPreferences) {
    var all: List<SuggestionFollowUp>
        get() = runCatching {
            val rows = JSONArray(prefs.getString(KEY, null) ?: return@runCatching emptyList())
            (0 until rows.length()).mapNotNull { rows.optJSONObject(it)?.let(SuggestionFollowUp::fromJson) }
        }.getOrDefault(emptyList())
        set(value) { prefs.edit().putString(KEY, JSONArray(value.map { it.toJson() }).toString()).apply() }

    fun save(followUp: SuggestionFollowUp) { all = all.filter { it.topic != followUp.topic } + followUp }

    fun remove(topic: String) { all = all.filter { it.topic != topic } }

    private companion object { const val KEY = "follow_ups_v1" }
}
