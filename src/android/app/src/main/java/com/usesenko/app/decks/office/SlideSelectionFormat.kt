package com.usesenko.app.decks.office

import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale

/** The Aa sheet's tabs (spec §4.3). iOS twin: SlidesFormatTab in SlideSelectionFormat.swift. */
enum class SlidesFormatTab(val tag: String) {
    TEXT("text"), SHAPE("shape"), ARRANGE("arrange"), TABLE("table"), PICTURE("picture"), CHART("chart"),
    SLIDE("slide"), DESIGN("design"), ANIMATE("animate");

    val testTag: String get() = "slides.format.tab.$tag"

    companion object {
        /** The Aa tab kept for the next phone opening when the window turns narrow, or null (iOS: init?(carrying:)). */
        fun carrying(ribbon: SlideRibbon.Tab): SlidesFormatTab? = when (ribbon) {
            SlideRibbon.Tab.HOME -> TEXT
            SlideRibbon.Tab.DESIGN -> DESIGN
            SlideRibbon.Tab.ANIMATE -> ANIMATE
            SlideRibbon.Tab.SHAPE -> SHAPE
            SlideRibbon.Tab.PICTURE -> PICTURE
            SlideRibbon.Tab.TABLE -> TABLE
            SlideRibbon.Tab.CHART -> CHART
            SlideRibbon.Tab.INSERT, SlideRibbon.Tab.SLIDE_SHOW, SlideRibbon.Tab.REVIEW, SlideRibbon.Tab.VIEW -> null
        }

        /** The open tab after the selection changed: kept when the new selection has it, else the first. */
        fun resolve(current: SlidesFormatTab?, tabs: List<SlidesFormatTab>): SlidesFormatTab =
            if (current != null && current in tabs) current else tabs.firstOrNull() ?: SLIDE
    }
}

/**
 * The selection as the ribbon and the Aa sheet show it (spec §6): kind, context tab, Aa tabs, and the text state
 * from `format.state` (only for text, shapes and tables) plus the one selected shape's solid fill. Unknown values
 * stay null (neutral). Pure; pinned by src/shared/decks/ui/selection-cases.json. iOS twin: SlideSelectionFormat.swift.
 */
data class SlideSelectionFormat(
    val kind: Kind = Kind.NONE,
    val editingText: Boolean = false,
    val font: String? = null,
    val size: Double? = null,
    val bold: Boolean = false,
    val italic: Boolean = false,
    val underline: Boolean = false,
    val strike: Boolean = false,
    val align: Align? = null,
    val bullets: Boolean = false,
    val numbering: Boolean = false,
    /** `RRGGBB`, or null. */
    val fill: String? = null,
) {
    enum class Kind(val value: String) {
        NONE("none"), TEXT("text"), SHAPE("shape"), LINE("line"), PICTURE("picture"), MEDIA("media"),
        TABLE("table"), CHART("chart"), MIXED("mixed"), OTHER("other"),
    }
    enum class Context(val value: String) { SHAPE("shape"), PICTURE("picture"), TABLE("table"), CHART("chart") }
    enum class Align(val value: String) { LEFT("left"), CENTER("center"), RIGHT("right"), JUSTIFY("justify") }

    val context: Context? get() = when (kind) {
        Kind.TEXT, Kind.SHAPE, Kind.LINE, Kind.MIXED -> Context.SHAPE
        Kind.PICTURE, Kind.MEDIA -> Context.PICTURE
        Kind.TABLE -> Context.TABLE
        Kind.CHART -> Context.CHART
        Kind.NONE, Kind.OTHER -> null
    }

    val phoneTabs: List<SlidesFormatTab> get() = when (kind) {
        Kind.NONE -> listOf(SlidesFormatTab.SLIDE, SlidesFormatTab.DESIGN, SlidesFormatTab.ANIMATE)
        Kind.TEXT, Kind.SHAPE -> listOf(SlidesFormatTab.TEXT, SlidesFormatTab.SHAPE, SlidesFormatTab.ARRANGE)
        Kind.LINE, Kind.MIXED -> listOf(SlidesFormatTab.SHAPE, SlidesFormatTab.ARRANGE)
        Kind.PICTURE, Kind.MEDIA -> listOf(SlidesFormatTab.PICTURE, SlidesFormatTab.ARRANGE)
        Kind.TABLE -> listOf(SlidesFormatTab.TABLE, SlidesFormatTab.TEXT)
        Kind.CHART -> listOf(SlidesFormatTab.CHART, SlidesFormatTab.ARRANGE)
        Kind.OTHER -> listOf(SlidesFormatTab.ARRANGE)
    }

    /** The Aa tab a new opening starts on: Text while editing text, else the first. */
    val phoneTab: SlidesFormatTab get() = if (editingText && SlidesFormatTab.TEXT in phoneTabs) SlidesFormatTab.TEXT else phoneTabs.first()

    companion object {
        private val ALIGNS = mapOf("l" to Align.LEFT, "ctr" to Align.CENTER, "r" to Align.RIGHT, "just" to Align.JUSTIFY)

        // Strict reads, as iOS DeckValue: a value of the wrong JSON type reads as unknown, never coerced.
        private fun JSONObject.str(key: String): String? = opt(key) as? String
        private fun JSONObject.num(key: String): Double? = (opt(key) as? Number)?.toDouble()
        private fun JSONObject.flag(key: String): Boolean = opt(key) as? Boolean == true

        /** Numeric ids only (a string or missing id never matches). */
        private fun JSONArray?.numbers(): List<Double> =
            if (this == null) emptyList() else (0 until length()).mapNotNull { (opt(it) as? Number)?.toDouble() }

        private fun isHex(c: Char) = c in '0'..'9' || c in 'a'..'f' || c in 'A'..'F'

        fun of(state: JSONObject, format: JSONObject?): SlideSelectionFormat {
            val selection = state.optJSONObject("document")?.optJSONObject("selection") ?: return SlideSelectionFormat()
            val ids = selection.optJSONArray("shapes").numbers()
            val all = state.optJSONObject("slide")?.optJSONArray("shapes")
            val shapes = if (all == null) emptyList() else (0 until all.length()).mapNotNull { all.optJSONObject(it) }.filter { s -> s.num("id")?.let { it in ids } == true }
            if (shapes.isEmpty()) return SlideSelectionFormat()
            val editing = !selection.isNull("text")
            // Shapes, text boxes and placeholders are one family, as video and audio are: two of them are not mixed.
            val families = shapes.map {
                when (val k = it.str("kind") ?: "") {
                    "shape", "textBox", "placeholder" -> "shape"
                    "video", "audio" -> "media"
                    else -> k
                }
            }.toSet()
            val kind = if (families.size > 1) Kind.MIXED else when (families.first()) {
                "shape" -> if (editing) Kind.TEXT else Kind.SHAPE
                "connector" -> Kind.LINE
                "picture" -> Kind.PICTURE
                "media" -> Kind.MEDIA
                "table" -> Kind.TABLE
                "chart" -> Kind.CHART
                else -> Kind.OTHER
            }
            var result = SlideSelectionFormat(kind = kind, editingText = editing && (kind == Kind.TEXT || kind == Kind.TABLE))
            if (format != null && (kind == Kind.TEXT || kind == Kind.SHAPE || kind == Kind.TABLE)) {
                result = result.copy(
                    font = format.str("font")?.takeIf { it.isNotEmpty() },
                    size = format.num("size")?.takeIf { it > 0 },
                    bold = format.flag("bold"), italic = format.flag("italic"),
                    underline = format.flag("underline"), strike = format.flag("strike"),
                    align = format.str("align")?.let { ALIGNS[it] },
                    bullets = format.flag("bullets"), numbering = format.flag("numbering"),
                )
            }
            if (shapes.size == 1 && (kind == Kind.TEXT || kind == Kind.SHAPE)) {
                val fill = shapes[0].str("fill") ?: ""
                if (fill.length == 7 && fill[0] == '#' && fill.drop(1).all(::isHex)) {
                    result = result.copy(fill = fill.drop(1).uppercase(Locale.ROOT))
                }
            }
            return result
        }
    }
}
