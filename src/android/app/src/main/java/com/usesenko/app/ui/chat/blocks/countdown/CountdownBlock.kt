package com.usesenko.app.ui.chat.blocks.countdown

import com.usesenko.app.ui.chat.blocks.agenda.blockVersionIsV1
import com.usesenko.app.ui.chat.blocks.parseLenientDate
import com.usesenko.app.ui.chat.blocks.strictJsonObject
import com.usesenko.app.ui.chat.blocks.track.TrackBlock
import com.usesenko.app.ui.chat.blocks.trimmedTruncated
import java.time.Instant
import java.time.ZoneId

enum class CountdownKind(val wire: String) { EVENT("event"), TIMER("timer") }

/** Parsed ```countdown block (model-authored, untrusted). Contract and limits: src/shared/blocks/countdown/README.md. */
data class CountdownBlock(
    val title: String,
    val target: Instant,
    /** `target` was written as `yyyy-MM-dd` (local midnight): the card shows a date without a time. */
    val targetIsDay: Boolean,
    val kind: CountdownKind,
    val note: String?,
) {
    companion object {
        const val LANGUAGE = "countdown"
        const val MAX_BYTES = 4096
        const val MAX_TITLE = 80
        const val MAX_NOTE = 120

        fun parse(text: String, zone: ZoneId = ZoneId.systemDefault()): CountdownBlock? {
            val o = strictJsonObject(text, MAX_BYTES) ?: return null
            if (!blockVersionIsV1(o)) return null
            val title = (o.opt("title") as? String)?.trimmedTruncated(MAX_TITLE) ?: return null
            val raw = o.opt("target") as? String ?: return null
            val day = parseLenientDate(raw)
            val target = day?.atStartOfDay(zone)?.toInstant() ?: TrackBlock.parseInstant(raw) ?: return null
            return CountdownBlock(
                title = title,
                target = target,
                targetIsDay = day != null,
                kind = CountdownKind.entries.firstOrNull { it.wire == o.opt("kind") } ?: CountdownKind.EVENT,
                note = (o.opt("note") as? String)?.trimmedTruncated(MAX_NOTE),
            )
        }
    }
}
