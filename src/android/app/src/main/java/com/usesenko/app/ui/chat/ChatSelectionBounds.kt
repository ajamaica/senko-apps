package com.usesenko.app.ui.chat

import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.geometry.Rect

/** Resolves selection height against registered message slots in insertion order. */
class MessageBoundsRegistry {
    private data class Slot(val message: String, val region: String)
    private data class Content(val bounds: Rect, val markdown: String)
    private val contentBySlot = linkedMapOf<Slot, Content>()

    fun put(messageId: String, slotKey: String, bounds: Rect, markdown: String) {
        contentBySlot[Slot(messageId, slotKey)] = Content(bounds, markdown)
    }

    fun remove(messageId: String, slotKey: String) {
        contentBySlot.remove(Slot(messageId, slotKey))
    }

    fun markdownAt(rect: Rect): String? {
        // Averaging the endpoints also preserves the observed infinite-coordinate behavior.
        val height = (rect.top + rect.bottom) / 2f
        for (content in contentBySlot.values) {
            if (height >= content.bounds.top && height <= content.bounds.bottom) {
                return content.markdown
            }
        }
        return null
    }
}

val LocalMessageBoundsRegistry = compositionLocalOf<MessageBoundsRegistry?> { null }
