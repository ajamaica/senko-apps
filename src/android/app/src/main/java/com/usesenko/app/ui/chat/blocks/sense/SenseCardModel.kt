package com.usesenko.app.ui.chat.blocks.sense

import java.text.NumberFormat
import java.util.Locale

/** Fixed card geometry and what the inline card shows. Contract: src/shared/blocks/sense/README.md. */
object SenseCardLayout {
    /** 12dp padding + 20dp title + 8dp + 56dp tiles + 12dp padding. */
    const val BODY_HEIGHT_DP = 108
    const val MAX_TILES = 4

    /** Readings shown as inline tiles: the first four present, in contract order. */
    fun tiles(block: SenseBlock): List<SenseReading> = block.readings.take(MAX_TILES)
}

/** Locale-aware number text for the numeric readings; enum readings are localized by the card. */
object SenseFormat {
    private const val FEET_PER_METRE = 3.280839895

    /** Feet for US, Liberia, Myanmar or an imperial measurement-system preference. */
    fun usesFeet(locale: Locale): Boolean = when (locale.getUnicodeLocaleType("ms")) {
        "ussystem", "uksystem" -> true
        "metric" -> false
        else -> locale.country.uppercase(Locale.ROOT) in setOf("US", "LR", "MM")
    }

    fun altitude(metres: Double, locale: Locale = Locale.getDefault()): String =
        if (usesFeet(locale)) "${whole(metres * FEET_PER_METRE, locale)} ft" else "${whole(metres, locale)} m"

    fun heading(deg: Int, locale: Locale = Locale.getDefault()): String =
        "${whole(deg.toDouble(), locale)}° ${SenseBlock.compassPoint(deg.toDouble())}"

    fun pressure(hpa: Double, locale: Locale = Locale.getDefault()): String = "${whole(hpa, locale)} hPa"

    fun light(lux: Double, locale: Locale = Locale.getDefault()): String = "${whole(lux, locale)} lx"

    private fun whole(v: Double, locale: Locale): String =
        NumberFormat.getIntegerInstance(locale).apply { isGroupingUsed = true }.format(Math.round(v))
}
