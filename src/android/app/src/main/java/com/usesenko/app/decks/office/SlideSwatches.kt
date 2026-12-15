package com.usesenko.app.decks.office

import androidx.annotation.StringRes
import com.usesenko.app.R
import java.util.Locale

/** The colour swatches (spec §4.4): Office colour choices + Custom…. First choice is automatic / none. iOS twin SlideSwatches.swift. */
object SlideSwatches {
    enum class Kind { TEXT, HIGHLIGHT, FILL, LINE, SHADING, BACKGROUND }

    data class Choice(@StringRes val name: Int, val hex: String?)

    private val STANDARD = listOf(
        Choice(R.string.office_color_black, "000000"), Choice(R.string.office_color_gray, "595959"), Choice(R.string.office_color_red, "C00000"),
        Choice(R.string.office_color_orange, "ED7D31"), Choice(R.string.office_color_gold, "FFC000"), Choice(R.string.office_color_green, "70AD47"),
        Choice(R.string.office_color_blue, "4472C4"), Choice(R.string.office_color_navy, "1F3864"), Choice(R.string.office_color_purple, "7030A0"),
    )
    private val LIGHT = listOf(Choice(R.string.deck_color_white, "FFFFFF"), Choice(R.string.deck_color_light_gray, "D9D9D9"))

    fun choices(kind: Kind): List<Choice> = when (kind) {
        Kind.TEXT -> listOf(Choice(R.string.office_color_automatic, null)) + STANDARD
        Kind.HIGHLIGHT -> listOf(
            Choice(R.string.office_color_none, null), Choice(R.string.office_color_yellow, "FFFF00"), Choice(R.string.office_color_green, "00FF00"),
            Choice(R.string.office_color_cyan, "00FFFF"), Choice(R.string.office_color_pink, "FF00FF"), Choice(R.string.office_color_red, "FF0000"),
            Choice(R.string.office_color_blue, "0000FF"), Choice(R.string.office_color_gray, "C0C0C0"),
        )
        Kind.FILL, Kind.SHADING -> listOf(Choice(R.string.deck_color_no_fill, null)) + LIGHT + STANDARD
        Kind.LINE -> listOf(Choice(R.string.deck_color_no_outline, null)) + LIGHT + STANDARD
        Kind.BACKGROUND -> listOf(Choice(R.string.office_color_automatic, null)) + LIGHT + STANDARD
    }

    fun command(kind: Kind): String = when (kind) {
        Kind.TEXT -> "format.color"; Kind.HIGHLIGHT -> "format.highlight"; Kind.FILL -> "shape.fill"
        Kind.LINE -> "shape.line"; Kind.SHADING -> "table.cellFill"; Kind.BACKGROUND -> "design.background"
    }

    fun params(kind: Kind, hex: String?): Map<String, Any> = when {
        hex != null -> mapOf("color" to "#$hex")
        kind == Kind.TEXT -> mapOf("color" to "tx1")
        kind == Kind.HIGHLIGHT -> emptyMap()
        kind == Kind.BACKGROUND -> mapOf("reset" to true)
        else -> mapOf("none" to true)
    }

    /** The controls.json `label` of the entry Custom… opens. */
    fun customLabel(kind: Kind): String = when (kind) {
        Kind.TEXT -> "Font Color"; Kind.HIGHLIGHT -> "Text Highlight Color"; Kind.FILL -> "Solid fill"
        Kind.LINE -> "Shape Outline"; Kind.SHADING -> "Shading"; Kind.BACKGROUND -> "Solid background"
    }

    fun normalized(text: String): String? {
        val hex = text.trim().removePrefix("#")
        return if (hex.length == 6 && hex.all { it in '0'..'9' || it in 'a'..'f' || it in 'A'..'F' }) hex.uppercase(Locale.ROOT) else null
    }
}
