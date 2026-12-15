package com.usesenko.app.ui.navigation

import android.view.KeyEvent
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import java.util.UUID

object SessionSearchRequest {
    val requests = MutableStateFlow(0)
    fun focusSearch() { requests.update { it + 1 } }
}

fun newDraftSessionId() = "__new__${UUID.randomUUID()}"
fun isDraftSessionId(id: String?) = id?.startsWith("__new__") == true

internal object ChatPanePolicy {
    const val preferences = "ui_prefs"
    const val widthKey = "tablet_list_pane_width_dp"
    const val collapsedKey = "tablet_list_pane_collapsed"
    fun maximumWidth(window: Float) = (window - 380f).coerceIn(280f, 500f)
    fun width(window: Float, saved: Float? = null): Float {
        val validWindow = window.takeIf { it.isFinite() && it > 0 } ?: 1000f
        val requested = saved?.takeIf(Float::isFinite) ?: validWindow * 0.28f
        return requested.coerceIn(280f, maximumWidth(validWindow))
    }
    enum class Shortcut { Draft, Search }
    fun shortcut(code: Int, down: Boolean, ctrl: Boolean, meta: Boolean): Shortcut? =
        if (!down || !(ctrl || meta)) null else when (code) {
            KeyEvent.KEYCODE_N -> Shortcut.Draft
            KeyEvent.KEYCODE_F -> Shortcut.Search
            else -> null
        }
}
