package com.usesenko.app.ui.chat.blocks.contact

import com.usesenko.app.ui.chat.blocks.agenda.blockVersionIsV1
import com.usesenko.app.ui.chat.blocks.strictJsonObject
import com.usesenko.app.ui.chat.blocks.track.TrackBlock
import com.usesenko.app.ui.chat.blocks.trimmedTruncated
import java.util.Locale

enum class ContactKind(val wire: String) { PERSON("person"), PLACE("place") }

data class ContactCoordinates(val lat: Double, val lon: Double)

/** Parsed ```contact block (model-authored, untrusted). Contract and limits: src/shared/blocks/contact/README.md. */
data class ContactBlock(
    val kind: ContactKind,
    val name: String,
    val subtitle: String?,
    val phone: String?,
    val email: String?,
    val address: String?,
    val hours: String?,
    val url: String?,
    val coordinates: ContactCoordinates?,
) {
    /** `tel:` + optional `+` + the phone's digits. */
    val dialUrl: String?
        get() = phone?.let { p -> "tel:" + (if (p.startsWith("+")) "+" else "") + p.filter { it in '0'..'9' } }

    val mailtoUrl: String? get() = email?.let { "mailto:$it" }

    /** Contract "Directions", Android column; null when there is neither an address nor coordinates. */
    val mapsUrl: String?
        get() {
            val c = coordinates
            return when {
                address != null && c != null -> "geo:${coord(c.lat)},${coord(c.lon)}?q=${percentEncode(address)}"
                address != null -> "geo:0,0?q=${percentEncode(address)}"
                c != null -> "geo:0,0?q=${coord(c.lat)},${coord(c.lon)}(${percentEncode(name)})"
                else -> null
            }
        }

    companion object {
        const val LANGUAGE = "contact"
        const val MAX_BYTES = 4096
        const val MAX_NAME = 80
        const val MAX_SUBTITLE = 80
        const val MAX_ADDRESS = 200
        const val MAX_HOURS = 120

        fun parse(text: String): ContactBlock? {
            val o = strictJsonObject(text, MAX_BYTES) ?: return null
            if (!blockVersionIsV1(o)) return null
            val name = (o.opt("name") as? String)?.trimmedTruncated(MAX_NAME) ?: return null
            val lat = (o.opt("lat") as? Number)?.toDouble()?.takeIf { it in -90.0..90.0 }
            val lon = (o.opt("lon") as? Number)?.toDouble()?.takeIf { it in -180.0..180.0 }
            return ContactBlock(
                kind = ContactKind.entries.firstOrNull { it.wire == o.opt("kind") } ?: ContactKind.PLACE,
                name = name,
                subtitle = (o.opt("subtitle") as? String)?.trimmedTruncated(MAX_SUBTITLE),
                phone = validPhone(o.opt("phone") as? String),
                email = validEmail(o.opt("email") as? String),
                address = (o.opt("address") as? String)?.trimmedTruncated(MAX_ADDRESS),
                hours = (o.opt("hours") as? String)?.trimmedTruncated(MAX_HOURS),
                url = TrackBlock.safeUrl(o.opt("url") as? String),
                coordinates = if (lat != null && lon != null) ContactCoordinates(lat, lon) else null,
            )
        }

        /** Contract "Phone": the trimmed phone as written, or null. */
        fun validPhone(s: String?): String? {
            val t = s?.trimmedTruncated(Int.MAX_VALUE) ?: return null
            if (t.length > 32) return null
            for ((i, c) in t.withIndex()) {
                val ok = c in '0'..'9' || c in " -.()" || (c == '+' && i == 0)
                if (!ok) return null
            }
            return t.takeIf { it.count { c -> c in '0'..'9' } in 3..20 }
        }

        private fun isAsciiAlnum(c: Char) = c in 'A'..'Z' || c in 'a'..'z' || c in '0'..'9'

        /** Contract "Email": the trimmed address, or null. */
        fun validEmail(s: String?): String? {
            val t = s?.trimmedTruncated(Int.MAX_VALUE) ?: return null
            if (t.length > 254 || t.count { it == '@' } != 1) return null
            val local = t.substringBefore('@')
            val domain = t.substringAfter('@')
            if (local.length !in 1..64 || local.any { !isAsciiAlnum(it) && it !in "._+-" }) return null
            val labels = domain.split('.')
            if (labels.size < 2 || labels.any { l -> l.isEmpty() || l.any { !isAsciiAlnum(it) && it != '-' } }) return null
            return t
        }

        /** Percent-encodes UTF-8 bytes, keeping only `A-Z a-z 0-9 - . _ ~` (uppercase hex). */
        fun percentEncode(s: String): String = buildString {
            for (b in s.toByteArray(Charsets.UTF_8)) {
                val c = (b.toInt() and 0xFF).toChar()
                if (isAsciiAlnum(c) || c in "-._~") append(c) else append("%%%02X".format(b.toInt() and 0xFF))
            }
        }

        /** Exactly 6 decimals with a `.` separator. */
        fun coord(v: Double): String = String.format(Locale.ROOT, "%.6f", v)
    }
}
