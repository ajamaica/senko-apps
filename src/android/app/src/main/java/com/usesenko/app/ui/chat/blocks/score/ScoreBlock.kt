package com.usesenko.app.ui.chat.blocks.score

import com.usesenko.app.ui.chat.blocks.agenda.blockVersionIsV1
import com.usesenko.app.ui.chat.blocks.lenientList
import com.usesenko.app.ui.chat.blocks.strictJsonObject
import com.usesenko.app.ui.chat.blocks.track.TrackBlock
import com.usesenko.app.ui.chat.blocks.trimmedTruncated
import org.json.JSONObject
import java.time.Instant
import kotlin.math.floor

enum class ScoreSport(val wire: String) {
    SOCCER("soccer"), BASEBALL("baseball"), BASKETBALL("basketball"), FOOTBALL("football"), HOCKEY("hockey"), RUGBY("rugby"), OTHER("other")
}

enum class ScoreStatus(val wire: String) {
    SCHEDULED("scheduled"), LIVE("live"), HALFTIME("halftime"), FINAL("final"), POSTPONED("postponed"), CANCELLED("cancelled"), UNKNOWN("unknown")
}

enum class ScoreSide(val wire: String) { HOME("home"), AWAY("away") }

data class ScoreTeam(val name: String, val abbr: String?, val score: Int?) {
    /** Contract "Label shown". */
    val label: String get() = abbr ?: name
}

data class ScorePeriod(val label: String, val home: Int?, val away: Int?)

data class ScoreEvent(val time: String?, val team: ScoreSide?, val text: String)

/** Parsed ```score block (model-authored, untrusted). Contract and limits: src/shared/blocks/score/README.md. */
data class ScoreBlock(
    val sport: ScoreSport,
    val league: String?,
    val status: ScoreStatus,
    val clock: String?,
    val home: ScoreTeam,
    val away: ScoreTeam,
    val start: Instant?,
    val venue: String?,
    val periods: List<ScorePeriod>,
    val events: List<ScoreEvent>,
    val sourceUrl: String?,
    val checkedAt: Instant?,
) {
    /** Only for a final with two different scores. */
    val winner: ScoreSide?
        get() {
            val h = home.score ?: return null
            val a = away.score ?: return null
            if (status != ScoreStatus.FINAL || h == a) return null
            return if (h > a) ScoreSide.HOME else ScoreSide.AWAY
        }

    /** What "Refresh" sends (same text on iOS). */
    val refreshPrompt: String get() = "Check the latest score of ${away.name} vs ${home.name} and show it as a score card."

    fun team(side: ScoreSide): ScoreTeam = if (side == ScoreSide.HOME) home else away

    companion object {
        const val LANGUAGE = "score"
        const val MAX_BYTES = 8192
        const val MAX_PERIODS = 20
        const val MAX_EVENTS = 20

        fun parse(text: String): ScoreBlock? {
            val o = strictJsonObject(text, MAX_BYTES) ?: return null
            if (!blockVersionIsV1(o)) return null
            val home = team(o.opt("home")) ?: return null
            val away = team(o.opt("away")) ?: return null
            return ScoreBlock(
                sport = ScoreSport.entries.firstOrNull { it != ScoreSport.OTHER && it.wire == o.opt("sport") } ?: ScoreSport.OTHER,
                league = (o.opt("league") as? String)?.trimmedTruncated(40),
                status = ScoreStatus.entries.firstOrNull { it != ScoreStatus.UNKNOWN && it.wire == o.opt("status") } ?: ScoreStatus.UNKNOWN,
                clock = (o.opt("clock") as? String)?.trimmedTruncated(16),
                home = home,
                away = away,
                start = TrackBlock.parseInstant(o.opt("start") as? String),
                venue = (o.opt("venue") as? String)?.trimmedTruncated(80),
                periods = o.optJSONArray("periods").lenientList(MAX_PERIODS) { p ->
                    (p as? JSONObject)?.let { po ->
                        (po.opt("label") as? String)?.trimmedTruncated(6)?.let { ScorePeriod(it, score(po.opt("home")), score(po.opt("away"))) }
                    }
                },
                events = o.optJSONArray("events").lenientList(MAX_EVENTS) { e ->
                    (e as? JSONObject)?.let { eo ->
                        (eo.opt("text") as? String)?.trimmedTruncated(120)?.let { text ->
                            ScoreEvent((eo.opt("time") as? String)?.trimmedTruncated(10), ScoreSide.entries.firstOrNull { it.wire == eo.opt("team") }, text)
                        }
                    }
                },
                sourceUrl = TrackBlock.safeUrl(o.opt("source_url") as? String),
                checkedAt = TrackBlock.parseInstant(o.opt("checked_at") as? String),
            )
        }

        private fun team(v: Any?): ScoreTeam? {
            val o = v as? JSONObject ?: return null
            val name = (o.opt("name") as? String)?.trimmedTruncated(40) ?: return null
            return ScoreTeam(name, (o.opt("abbr") as? String)?.trimmedTruncated(5), score(o.opt("score")))
        }

        /** Contract "Score": an integer in [0, 999], never a boolean. */
        fun score(v: Any?): Int? = (v as? Number)?.toDouble()?.takeIf { it == floor(it) && it in 0.0..999.0 }?.toInt()
    }
}
