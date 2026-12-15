package com.usesenko.app.ui.chat.blocks.clock

import com.usesenko.app.ui.chat.blocks.agenda.blockVersionIsV1
import com.usesenko.app.ui.chat.blocks.strictJsonObject
import com.usesenko.app.ui.chat.blocks.trimmedTruncated
import org.json.JSONArray
import org.json.JSONObject
import java.time.ZoneId
import java.time.ZoneOffset

/** One row of a clock card. [zoneId] null = the device time zone. */
data class ClockPlace(val zoneId: String?, val label: String?) {
    /** Contract "Label shown"; null for a local place without a label (the card shows "Here"). */
    val displayLabel: String? get() = label ?: zoneId?.substringAfterLast('/')?.replace('_', ' ')

    fun zone(device: ZoneId): ZoneId = when (zoneId) {
        null -> device
        "UTC", "GMT" -> ZoneOffset.UTC
        else -> ZoneId.of(zoneId)
    }
}

/** Parsed ```clock block (model-authored, untrusted). Contract and limits: src/shared/blocks/clock/README.md. */
data class ClockBlock(val title: String?, val places: List<ClockPlace>) {
    companion object {
        const val LANGUAGE = "clock"
        const val MAX_BYTES = 4096
        const val MAX_PLACES = 6
        const val MAX_TITLE = 80
        const val MAX_LABEL = 40
        private val ZONE_SHAPE = Regex("[A-Za-z]+(/[A-Za-z0-9_+-]+){0,2}")

        fun parse(text: String): ClockBlock? {
            val o = strictJsonObject(text, MAX_BYTES) ?: return null
            if (!blockVersionIsV1(o)) return null
            val raw = o.opt("places") as? JSONArray ?: return null
            // Order matters: drop non-objects, validate, then cap.
            val places = (0 until raw.length()).mapNotNull { (raw.opt(it) as? JSONObject)?.let(::place) }.take(MAX_PLACES)
            if (places.isEmpty()) return null
            return ClockBlock((o.opt("title") as? String)?.trimmedTruncated(MAX_TITLE), places)
        }

        private fun place(o: JSONObject): ClockPlace? {
            val label = (o.opt("label") as? String)?.trimmedTruncated(MAX_LABEL)
            val tz = o.opt("tz") as? String ?: return ClockPlace(null, label)
            return if (isValidZone(tz)) ClockPlace(tz, label) else null
        }

        /** Contract "Time zone". */
        fun isValidZone(tz: String): Boolean {
            if (tz.length > 64 || !ZONE_SHAPE.matches(tz)) return false
            return tz == "UTC" || tz == "GMT" || tz in ZoneId.getAvailableZoneIds()
        }
    }
}
