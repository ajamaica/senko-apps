package com.usesenko.app.ui.chat

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.ui.chat.text.MarkdownPlainText

object MarkdownClipboard {
    private const val LOG_CATEGORY = "MarkdownClipboard"

    /** Each copy returns true only once the clipboard took the text, so success UI can wait for it. */
    fun copyPlain(context: Context, markdown: String, label: String = "Message"): Boolean =
        put(context) { ClipData.newPlainText(label, markdownToPlainText(markdown)) }

    fun copyMarkdown(context: Context, markdown: String, label: String = "Markdown"): Boolean =
        put(context) { ClipData.newPlainText(label, markdown) }

    /** Carries the readable text too, for targets that can't paste HTML. */
    fun copyRichText(context: Context, markdown: String, label: String = "Rich Text"): Boolean =
        put(context) { ClipData.newHtmlText(label, markdownToPlainText(markdown), markdownToHtml(markdown)) }

    fun markdownToPlainText(markdown: String): String = MarkdownPlainText.toPlain(markdown)

    fun markdownToHtml(markdown: String): String = MarkdownPlainText.toHtml(markdown)

    private fun put(context: Context, clip: () -> ClipData): Boolean =
        deliver(context.getSystemService(ClipboardManager::class.java)?.let { it::setPrimaryClip }, clip)

    /** False with no clipboard to write to, and for a clip that failed to build or send. */
    internal fun <T : Any> deliver(write: ((T) -> Unit)?, clip: () -> T): Boolean {
        if (write == null) return false
        return surviveClipboardFailure { write(clip()) }
    }

    /** A very long reply can exceed the Binder limit, and a copy must not crash the app. */
    internal fun surviveClipboardFailure(write: () -> Unit): Boolean = try {
        write()
        true
    } catch (error: RuntimeException) {
        AppLogger.warning(LOG_CATEGORY, "clipboard write failed: ${error.javaClass.simpleName}")
        false
    }
}
