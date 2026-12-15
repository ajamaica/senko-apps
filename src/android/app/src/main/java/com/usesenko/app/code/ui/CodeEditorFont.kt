package com.usesenko.app.code.ui

import android.content.Context

/**
 * The editor's font size: its 14 sp base at the person's font size (Settings › Display › Font size), times the pinch
 * zoom saved on this device (app preferences, never the project), kept between 12 and 28 (in dp, the size on screen
 * whatever the font scale). The line height is 1.5 times it, the gutter 12/14 of it. iOS twin: Code/UI/CodeEditorFont.swift.
 */
object CodeEditorFont {
    const val BASE = 14f
    const val MIN = 12f
    const val MAX = 28f
    private const val PREFS = "code_editor"
    private const val ZOOM = "zoom"

    /** The size on screen for a font scale and a zoom, within [MIN]..[MAX]. */
    fun size(fontScale: Float, zoom: Float): Float = (BASE * fontScale * zoom).coerceIn(MIN, MAX)

    /** The zoom that gives [size] (a pinch's result, kept within the range) at [fontScale]. */
    fun zoom(size: Float, fontScale: Float): Float = size.coerceIn(MIN, MAX) / (BASE * fontScale)

    fun savedZoom(context: Context): Float =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getFloat(ZOOM, 1f).takeIf { it > 0f } ?: 1f

    fun save(context: Context, zoom: Float) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putFloat(ZOOM, zoom).apply()
    }
}
