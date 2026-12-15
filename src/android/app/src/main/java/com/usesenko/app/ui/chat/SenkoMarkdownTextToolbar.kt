package com.usesenko.app.ui.chat

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.util.Log
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ContentCopy
import com.usesenko.app.ui.components.SenkoPassingNoteState
import androidx.annotation.StringRes
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.platform.TextToolbar
import androidx.compose.ui.platform.TextToolbarStatus
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupPositionProvider
import androidx.compose.ui.window.PopupProperties
import com.usesenko.app.R
import com.usesenko.app.ui.chat.text.ClipSlot
import com.usesenko.app.ui.chat.text.SelectionClipboard
import com.usesenko.app.ui.chat.text.SelectionMenus
import com.usesenko.app.ui.chat.text.SelectionMenus.Action
import com.usesenko.app.ui.chat.text.SelectionPopups

private const val TAG = "SenkoTextToolbar"

/** The system clipboard behind [SelectionClipboard]'s round trip. */
private class SystemClipSlot(private val clipboard: ClipboardManager) : ClipSlot<ClipData> {
    override fun read(): ClipData? = clipboard.primaryClip

    override fun readText(): String? {
        val clip = clipboard.primaryClip?.takeIf { it.itemCount > 0 } ?: return null
        return clip.getItemAt(0).text?.toString()
    }

    override fun write(clip: ClipData) = clipboard.setPrimaryClip(clip)

    override fun clear() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            clipboard.clearPrimaryClip()
        } else {
            clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
        }
    }
}

/**
 * The bar shown for a Compose SelectionContainer, installed as LocalTextToolbar in place of the
 * system's. It adds the Senko actions to Copy, for the message found under the selection.
 */
internal class SenkoMarkdownTextToolbar(
    private val context: Context,
    private val registry: MessageBoundsRegistry,
    private val onAddToInput: ((String) -> Unit)? = null,
    private val onReadAloud: ((String) -> Unit)? = null,
    private val onReadFromStart: ((String) -> Unit)? = null,
    private val isStreamingNow: () -> Boolean = { false },
    /** Where Copied is said: the chat's passing-note host (null only where the screen hosts none). */
    private val notes: SenkoPassingNoteState,
    private val selectionController: SelectionController? = null,
) : TextToolbar {

    /** What the last [showMenu] asked for. [markdown] is the message under [rect], when one is known. */
    class Request(val rect: Rect, val copy: (() -> Unit)?, val markdown: String?)

    var request by mutableStateOf<Request?>(null)
        private set
    var isVisible by mutableStateOf(false)
        private set

    override val status: TextToolbarStatus
        get() = if (isVisible) TextToolbarStatus.Shown else TextToolbarStatus.Hidden

    override fun showMenu(
        rect: Rect,
        onCopyRequested: (() -> Unit)?,
        onPasteRequested: (() -> Unit)?,
        onCutRequested: (() -> Unit)?,
        onSelectAllRequested: (() -> Unit)?,
    ) {
        request = Request(rect, onCopyRequested, registry.markdownAt(rect))
        isVisible = true
    }

    override fun hide() {
        isVisible = false
    }

    /** The bar's row for [shown], read while drawing, so a reply that ends brings Read from Start back. */
    fun actionsFor(shown: Request): List<Action> {
        val knowsMessage = shown.markdown != null
        return SelectionMenus.textToolbarRow(
            canAddToInput = onAddToInput != null,
            canReadAloud = onReadAloud != null,
            canReadFromStart = onReadFromStart != null && knowsMessage && !isStreamingNow(),
            knowsMessage = knowsMessage,
            hasTable = selectionController?.selectionTableActions() != null,
        )
    }

    /** Runs [action] against the latest request, then hides. */
    fun perform(action: Action) {
        val shown = request ?: return hide()
        val markdown = shown.markdown
        when (action) {
            Action.Copy -> runGuarded { shown.copy?.invoke() }
            Action.AddToInput -> selectedText(shown)?.let { onAddToInput?.invoke(it) }
            Action.ReadSelection -> selectedText(shown)?.let { onReadAloud?.invoke(it) }
            Action.ReadFromStart -> markdown?.takeIf { it.isNotBlank() }?.let { onReadFromStart?.invoke(it) }
            Action.CopyFullMarkdown -> copyWhole(markdown, R.string.selection_copied_as_markdown_toast) { writeResult(MarkdownClipboard.copyMarkdown(context, it)) }
            Action.CopyFullRichText -> copyWhole(markdown, R.string.selection_copied_as_rich_text_toast) { writeResult(MarkdownClipboard.copyRichText(context, it)) }
            Action.CopyFullPlainText -> copyWhole(markdown, R.string.selection_copied_as_plain_text_toast) { writeResult(MarkdownClipboard.copyPlain(context, it)) }
            Action.CopyTable -> selectionController?.selectionTableActions()?.copyTableMarkdown?.invoke()
            Action.CopyTableImage -> selectionController?.selectionTableActions()?.copyTableImage?.invoke()
            else -> Unit
        }
        hide()
    }

    /** A whole-message copy; nothing happens without a known message, and only a real write says copied. */
    private fun copyWhole(markdown: String?, @StringRes toast: Int, write: (String) -> Boolean) {
        val source = markdown ?: return
        SelectionClipboard.confirmWrite(write = { write(source) }, report = ::logFailure) {
            notes.show(context.getString(toast), Icons.Outlined.ContentCopy)
        }
    }

    /** Whether a [MarkdownClipboard] write landed; it reports a failure instead of throwing. */
    private fun writeResult(result: Boolean): Boolean = result

    private fun selectedText(shown: Request): String? {
        val clipboard = context.getSystemService(ClipboardManager::class.java) ?: return null
        return SelectionClipboard.selectedText(SystemClipSlot(clipboard), ::logFailure) { shown.copy?.invoke() }
    }

    private fun runGuarded(block: () -> Unit) {
        try {
            block()
        } catch (e: RuntimeException) {
            logFailure(e)
        }
    }

    private fun logFailure(e: RuntimeException) {
        Log.w(TAG, "Clipboard call failed", e)
    }
}

private class ToolbarPlacement(private val anchor: IntRect) : PopupPositionProvider {
    override fun calculatePosition(anchorBounds: IntRect, windowSize: IntSize, layoutDirection: LayoutDirection, popupContentSize: IntSize): IntOffset =
        SelectionPopups.textToolbar(anchor, windowSize, popupContentSize)
}

@Composable
internal fun SenkoMarkdownTextToolbarHost(toolbar: SenkoMarkdownTextToolbar) {
    val shown = toolbar.request?.takeIf { toolbar.isVisible } ?: return
    val placement = remember(shown.rect) { ToolbarPlacement(SelectionPopups.toIntAnchor(shown.rect)) }
    Popup(
        popupPositionProvider = placement,
        onDismissRequest = toolbar::hide,
        properties = PopupProperties(focusable = false, dismissOnBackPress = true, dismissOnClickOutside = true),
    ) {
        SelectionBarFrame {
            toolbar.actionsFor(shown).forEachIndexed { index, action ->
                if (index > 0) BarDivider()
                BarButton(stringResource(toolbarLabel(action)), selectionIcon(action)) { toolbar.perform(action) }
            }
        }
    }
}

@StringRes
private fun toolbarLabel(action: Action): Int = when (action) {
    Action.AddToInput -> R.string.selection_add_to_chat_input
    Action.ReadSelection -> R.string.selection_read_aloud
    Action.ReadFromStart -> R.string.selection_read_from_start
    Action.CopyFullMarkdown -> R.string.selection_copy_full_markdown
    Action.CopyFullRichText -> R.string.selection_copy_full_rich_text
    Action.CopyFullPlainText -> R.string.selection_copy_full_plain_text
    Action.CopyTable -> R.string.markdown_table_copy_table
    Action.CopyTableImage -> R.string.markdown_table_copy_table_image
    else -> R.string.selection_copy
}
