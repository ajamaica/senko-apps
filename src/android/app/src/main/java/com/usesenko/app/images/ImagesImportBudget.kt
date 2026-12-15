package com.usesenko.app.images

import kotlin.math.sqrt

/** PhotoCraft's working budget (workspace.rs MAX_PIXELS / MAX_DIMENSION). */
object ImagesImportBudget {
    const val MAX_PIXELS = 24_000_000L
    const val MAX_DIMENSION = 16_384

    /** The size that fits [width]×[height] inside the budget, or null when it already fits. */
    fun fitted(width: Int, height: Int): Pair<Int, Int>? {
        require(width > 0 && height > 0) { "This photo could not be decoded." }
        val pixels = width.toLong() * height
        if (pixels <= MAX_PIXELS && width <= MAX_DIMENSION && height <= MAX_DIMENSION) return null
        val scale = minOf(sqrt(MAX_PIXELS.toDouble() / pixels), MAX_DIMENSION.toDouble() / maxOf(width, height))
        return (width * scale).toInt().coerceAtLeast(1) to (height * scale).toInt().coerceAtLeast(1)
    }
}
