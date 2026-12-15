package com.usesenko.app.ui.chat.blocks

import org.json.JSONArray
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.ZoneOffset

/**
 * Maps a JSON array leniently: entries [item] returns null for are dropped, the rest capped at [max].
 * Shared by every rich block parser (contract: src/shared/blocks/README.md).
 */
fun <T> JSONArray?.lenientList(max: Int, item: (Any?) -> T?): List<T> {
    if (this == null) return emptyList()
    return (0 until length()).mapNotNull { item(opt(it)) }.take(max)
}

/**
 * Trims the string, returns null when nothing is left, and cuts it to at most [maxCodePoints] Unicode code points
 * (never splitting a surrogate pair), matching iOS character counting for emoji.
 */
fun String.trimmedTruncated(maxCodePoints: Int): String? {
    val t = trim().takeIf { it.isNotEmpty() } ?: return null
    if (t.codePointCount(0, t.length) <= maxCodePoints) return t
    return t.substring(0, t.offsetByCodePoints(0, maxCodePoints))
}

private val LENIENT_TIME = Regex("""([0-9]{4})-([0-9]{2})-([0-9]{2})(?:T([0-9]{2}):([0-9]{2})(?::([0-9]{2})(?:\.([0-9]{1,9}))?)?(Z|[+-][0-9]{2}:[0-9]{2})?)?""")

/**
 * Epoch ms for `yyyy-MM-ddTHH:mm[:ss[.f…]][Z|±HH:MM]`, plus the date-only `yyyy-MM-dd` when [allowDateOnly]
 * (chart `time` grammar; weather date-times disallow it). No offset means [zone]; null when invalid.
 * Years 1000–9999, uppercase T/Z, ASCII digits, |offset| ≤ 18:00, fraction truncated to ms. A local time in a
 * DST gap resolves forward and an overlap takes the first occurrence (`LocalDateTime.atZone`), as on iOS.
 */
fun parseLenientTime(s: String, zone: ZoneId = ZoneId.systemDefault(), allowDateOnly: Boolean = true): Long? {
    val g = LENIENT_TIME.matchEntire(s)?.groupValues ?: return null
    if (g[4].isEmpty() && !allowDateOnly) return null
    val year = g[1].toInt()
    if (year !in 1000..9999) return null
    return runCatching {
        val millis = if (g[7].isEmpty()) 0 else g[7].padEnd(3, '0').take(3).toInt()
        val local = LocalDateTime.of(
            year, g[2].toInt(), g[3].toInt(),
            g[4].ifEmpty { "0" }.toInt(), g[5].ifEmpty { "0" }.toInt(), g[6].ifEmpty { "0" }.toInt(), millis * 1_000_000,
        )
        val z: ZoneId = when {
            g[8].isEmpty() -> zone
            g[8] == "Z" -> ZoneOffset.UTC
            else -> {
                val sign = if (g[8][0] == '-') -1 else 1
                val h = g[8].substring(1, 3).toInt()
                val m = g[8].substring(4, 6).toInt()
                if (m > 59 || h * 60 + m > 18 * 60) return null
                ZoneOffset.ofTotalSeconds(sign * (h * 3600 + m * 60))
            }
        }
        local.atZone(z).toInstant().toEpochMilli()
    }.getOrNull()
}

private val LENIENT_DATE = Regex("""[0-9]{4}-[0-9]{2}-[0-9]{2}""")

/** Exactly `yyyy-MM-dd` (ASCII digits, years 1000–9999, a real calendar day) as a zone-less date; null otherwise. */
fun parseLenientDate(s: String): LocalDate? {
    if (!LENIENT_DATE.matches(s)) return null
    return runCatching { LocalDate.parse(s) }.getOrNull()?.takeIf { it.year in 1000..9999 }
}

/**
 * The body as one complete JSON object within [maxBytes] UTF-8 bytes, else null: trailing text after the object,
 * a non-object, or a malformed/partial body is rejected (agenda/checklist top-level strictness).
 */
fun strictJsonObject(text: String, maxBytes: Int): org.json.JSONObject? {
    if (text.toByteArray(Charsets.UTF_8).size > maxBytes) return null
    return try {
        val tokener = org.json.JSONTokener(text.trim())
        val obj = org.json.JSONObject(tokener)
        if (tokener.nextClean() != 0.toChar()) null else obj
    } catch (_: Exception) {
        null
    }
}
