package com.usesenko.app.service

import android.content.Context
import androidx.annotation.StringRes
import com.usesenko.app.R
import com.usesenko.app.i18n.LocaleWrap

/**
 * Localized tool labels plus the non-display "idle" sentinel.
 *
 * Tool status text flows through SessionActivityTracker as a plain String and is
 * both shown to the user (notification, overlay) and compared in logic. Logic must
 * only ever test [isIdle] against [IDLE]; the user-visible word comes from
 * [display], so translating it can never break a comparison.
 */
object ToolStatus {
    /** Internal sentinel meaning "no tool status". Never shown directly. */
    const val IDLE = "Idle"

    fun isIdle(status: String?): Boolean = status != null && status.equals(IDLE, ignoreCase = true)

    /** Label resource for a known tool id, or null for tools without a dedicated label. */
    @StringRes
    fun labelRes(toolId: String): Int? = when (toolId) {
        "shell_execute" -> R.string.tool_label_shell
        "file_read" -> R.string.tool_label_read_file
        "file_write" -> R.string.tool_label_editor
        "file_edit" -> R.string.tool_label_edit_file
        "browser_use" -> R.string.tool_label_browser
        "read_image" -> R.string.tool_label_read_image
        "memory_write", "memory_get" -> R.string.tool_label_memory
        "web_search" -> R.string.tool_label_search
        else -> null
    }

    /** "Senko is using Shell" etc.; unknown tools fall back to the generic template. */
    fun label(base: Context, toolId: String): String {
        val context = LocaleWrap.wrap(base)
        val res = labelRes(toolId) ?: return context.getString(R.string.tool_label_generic, toolId)
        return context.getString(res)
    }

    /** Status line for a tool that just started: the localized label, or "Running: <id>". */
    fun running(base: Context, toolId: String): String {
        val context = LocaleWrap.wrap(base)
        val res = labelRes(toolId) ?: return context.getString(R.string.tool_status_running, toolId)
        return context.getString(res)
    }

    /** User-visible form of a stored status; maps the idle sentinel to its localized word. */
    fun display(base: Context, status: String): String =
        displayWith(status) { LocaleWrap.wrap(base).getString(R.string.tool_status_idle) }

    /** Pure core of [display]: the idle word is only resolved when the status is the sentinel. */
    internal inline fun displayWith(status: String, idleWord: () -> String): String =
        if (isIdle(status)) idleWord() else status
}
