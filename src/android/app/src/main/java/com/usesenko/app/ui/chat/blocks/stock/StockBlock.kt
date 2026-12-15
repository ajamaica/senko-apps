package com.usesenko.app.ui.chat.blocks.stock

import com.usesenko.app.ui.chat.blocks.agenda.blockVersionIsV1
import com.usesenko.app.ui.chat.blocks.lenientList
import com.usesenko.app.ui.chat.blocks.strictJsonObject
import com.usesenko.app.ui.chat.blocks.track.TrackBlock
import com.usesenko.app.ui.chat.blocks.trimmedTruncated
import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import kotlin.math.abs

enum class StockKind(val wire: String) { STOCK("stock"), CRYPTO("crypto"), INDEX("index"), FUND("fund"), FX("fx") }

enum class StockMarket(val wire: String) { OPEN("open"), CLOSED("closed"), PRE("pre"), POST("post") }

enum class StockDirection(val wire: String) { UP("up"), DOWN("down"), FLAT("flat") }

data class StockPoint(val time: Instant, val value: Double)

/** Parsed ```stock block (model-authored, untrusted). Contract and limits: src/shared/blocks/stock/README.md. */
data class StockBlock(
    val kind: StockKind,
    val symbol: String,
    val name: String?,
    val exchange: String?,
    val currency: String?,
    val price: Double,
    val change: Double?,
    val changePercent: Double?,
    val market: StockMarket?,
    val range: String?,
    /** Oldest first. */
    val points: List<StockPoint>,
    val stats: List<Pair<String, String>>,
    val sourceUrl: String?,
    val checkedAt: Instant,
) {
    /** Contract "Direction": from `change`, else `change_percent`, else flat. */
    val direction: StockDirection
        get() {
            val d = change ?: changePercent ?: return StockDirection.FLAT
            return when {
                d > 0 -> StockDirection.UP
                d < 0 -> StockDirection.DOWN
                else -> StockDirection.FLAT
            }
        }

    /** Fraction digits of `price` and `change`. */
    val decimals: Int get() = if (price >= 1) 2 else 6

    /** What "Refresh" sends (same text on iOS). */
    val refreshPrompt: String get() = "Check the latest price of $symbol and show it as a stock card."

    companion object {
        const val LANGUAGE = "stock"
        const val MAX_BYTES = 16384
        const val MAX_POINTS = 200
        const val MAX_STATS = 8

        fun parse(text: String): StockBlock? {
            val o = strictJsonObject(text, MAX_BYTES) ?: return null
            if (!blockVersionIsV1(o)) return null
            val symbol = (o.opt("symbol") as? String)?.trimmedTruncated(12) ?: return null
            val price = number(o.opt("price"))?.takeIf { it >= 0 && it < 1e12 } ?: return null
            val checkedAt = TrackBlock.parseInstant(o.opt("checked_at") as? String) ?: return null
            // Order matters: drop invalid entries, sort oldest first (stable), then keep the last 200.
            val points = o.optJSONArray("points").lenientList(Int.MAX_VALUE) { e ->
                (e as? JSONArray)?.takeIf { it.length() == 2 }?.let { pair ->
                    val time = TrackBlock.parseInstant(pair.opt(0) as? String)
                    val value = number(pair.opt(1))?.takeIf { it >= 0 && it < 1e12 }
                    if (time != null && value != null) StockPoint(time, value) else null
                }
            }.sortedBy { it.time }.takeLast(MAX_POINTS)
            val stats = o.optJSONArray("stats").lenientList(MAX_STATS) { s ->
                (s as? JSONObject)?.let { so ->
                    val label = (so.opt("label") as? String)?.trimmedTruncated(24)
                    val value = (so.opt("value") as? String)?.trimmedTruncated(24)
                    if (label != null && value != null) label to value else null
                }
            }
            return StockBlock(
                kind = StockKind.entries.firstOrNull { it.wire == o.opt("kind") } ?: StockKind.STOCK,
                symbol = symbol,
                name = (o.opt("name") as? String)?.trimmedTruncated(60),
                exchange = (o.opt("exchange") as? String)?.trimmedTruncated(20),
                currency = (o.opt("currency") as? String)?.takeIf { c -> c.length == 3 && c.all { it in 'A'..'Z' } },
                price = price,
                change = number(o.opt("change"))?.takeIf { abs(it) < 1e12 },
                changePercent = number(o.opt("change_percent"))?.takeIf { abs(it) <= 10_000 },
                market = StockMarket.entries.firstOrNull { it.wire == o.opt("market") },
                range = (o.opt("range") as? String)?.trimmedTruncated(8),
                points = points,
                stats = stats,
                sourceUrl = TrackBlock.safeUrl(o.opt("source_url") as? String),
                checkedAt = checkedAt,
            )
        }

        /** A JSON number (never a boolean) as a finite double. */
        private fun number(v: Any?): Double? = (v as? Number)?.toDouble()?.takeIf { it.isFinite() }
    }
}
