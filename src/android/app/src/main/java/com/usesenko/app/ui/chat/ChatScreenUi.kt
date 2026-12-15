package com.usesenko.app.ui.chat

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.TextFieldValue
import com.usesenko.app.ui.camera.findActivity
import com.usesenko.app.ui.chat.screen.ComposerChrome
import com.usesenko.app.ui.components.ImageGalleryItem
import com.usesenko.app.ui.preview.WebViewHolder
import java.io.File

/**
 * The chat screen's own UI state: which sheet, dialog or preview is up, and the composer's local
 * field state. One instance per mounted screen; the conversation itself lives on the ViewModel.
 *
 * Flags the composer pieces also write are plain [MutableState]s, because those composables take
 * them as parameters (their signatures are shared with Draft with Senko's tests).
 */
@Stable
internal class ChatScreenUi {
    // Sheets and menus.
    val modelPicker: MutableState<Boolean> = mutableStateOf(false)
    val attachMenu: MutableState<Boolean> = mutableStateOf(false)
    val chatMenu: MutableState<Boolean> = mutableStateOf(false)
    val skillsSheet: MutableState<Boolean> = mutableStateOf(false)
    val mcpsSheet: MutableState<Boolean> = mutableStateOf(false)
    val tokenUsageSheet: MutableState<Boolean> = mutableStateOf(false)
    val moveSheet: MutableState<Boolean> = mutableStateOf(false)
    /** An AI reply or image being reported ([com.usesenko.app.ui.report.ContentReportSheet]). */
    val contentReport: MutableState<com.usesenko.app.ui.report.ContentReportDraft?> = mutableStateOf(null)

    // Dialogs. A pending "Delete From Here" holds its target, so the two can't disagree.
    val clearChatDialog: MutableState<Boolean> = mutableStateOf(false)
    val newChatStopDialog: MutableState<Boolean> = mutableStateOf(false)
    val enhancedCacheDialog: MutableState<Boolean> = mutableStateOf(false)
    var deleteFromHereTarget by mutableStateOf<String?>(null)

    // Previews opened from links, chips and tools.
    var previewUrl by mutableStateOf<String?>(null)
    /**
     * Whether [previewUrl] came from a guest's record rather than the user's tap: travels with it
     * to the preview, whose navigations are then the agent's. True until set: an origin not
     * known is the agent's. A restored preview keeps the origin saved with it ([OpenLinkPreviews]).
     */
    var previewFromRecord by mutableStateOf(true)
    /** [previewUrl] opens in a private profile (a guest record's web page, [com.usesenko.app.terminal.RecordWebOpen]). */
    var previewIsolated by mutableStateOf(false)
    /** With [previewIsolated]: in the shared overflow profile (a chip past the cap, a restored preview). */
    var previewOverflow by mutableStateOf(false)
    /** A record chip whose page can have no private profile: the user is asked whether to open it in the browser. */
    var recordAskBrowser by mutableStateOf<String?>(null)
    /**
     * Guest records' web pages waiting for the user's tap, newest last, at most [com.usesenko.app.ui.components.RecordChipList.MAX]:
     * where the WebView has no private profiles, a record's page is never opened by itself.
     */
    val recordChips = androidx.compose.runtime.mutableStateListOf<String>()
    var htmlPreview by mutableStateOf<HtmlPreview?>(null)
    val imageGallery: MutableState<Pair<List<ImageGalleryItem>, Int>?> = mutableStateOf(null)
    var videoFile by mutableStateOf<File?>(null)
    val webAppTarget: MutableState<InputAttachment?> = mutableStateOf(null)

    // The composer field and what it remembers between edits.
    val field: MutableState<TextFieldValue> = mutableStateOf(TextFieldValue(""))
    /** When the composer last sent (IME residue suppression); UI sends only. */
    val lastSendMs: MutableState<Long> = mutableStateOf(0L)
    /** A recording started since the composer was cleared; the next send commits the voice mode. */
    val voiceUsed: MutableState<Boolean> = mutableStateOf(false)
    val inputFocused: MutableState<Boolean> = mutableStateOf(false)
    val focusRequester = FocusRequester()
    /** The composer's laid-out width: popups are their own windows and match it by hand. */
    var composerWidthPx by mutableIntStateOf(0)
    /** The chat pane's width, to keep the scroll buttons on the capped column's edge. */
    var paneWidthPx by mutableIntStateOf(0)

    /** Focus the composer; a FocusRequester not attached yet (activity recreate) is ignored. */
    /** Null when focus was taken, else why the FocusRequester refused (for the skip log). */
    fun focusComposer(): String? = try {
        focusRequester.requestFocus()
        null
    } catch (e: IllegalStateException) {
        e.message ?: "IllegalStateException"
    }

    /** The local HTML preview: one WebView kept across the sheet ↔ fullscreen switch. */
    /** [fromRecord]: a guest's file record opened it, not the user. */
    class HtmlPreview(val holder: WebViewHolder, val title: String, val fullscreen: Boolean, val fromRecord: Boolean = false)

    /** True once the screen left composition; a late link must not open a preview nobody can close. */
    var isReleased = false
        private set

    /**
     * The screen left composition without the preview being dismissed, so nothing else can reach
     * its WebView. Runs only for the screen itself: the sheet ↔ fullscreen switch just replaces
     * [htmlPreview] and keeps the holder.
     */
    fun release(destroy: (WebViewHolder) -> Unit = WebViewHolder::destroy) {
        isReleased = true
        htmlPreview?.holder?.let(destroy)
        htmlPreview = null
    }
}

/**
 * @param previewKey what this screen's open link preview is kept under: the chat's session id for the chat screen; an
 *   editor's panel on the same chat keeps its own, so a preview opened in one never shows in the other.
 */
@Composable
internal fun rememberChatScreenUi(sessionId: String, previewKey: String = sessionId): ChatScreenUi {
    // The open link preview outlives a theme, font or size change; the rest is rebuilt from the VM.
    // Kept per chat in the process: saved instance state isn't restored inside the chat pane.
    val activity = LocalContext.current.findActivity()
    val ui = remember { ChatScreenUi().also { OpenLinkPreviews.restore(previewKey, it) } }
    LaunchedEffect(ui, previewKey) {
        snapshotFlow { ui.previewUrl }.collect { url ->
            // The sheet can report a dismissal while a recreation tears it down; that isn't a close.
            when {
                url != null -> OpenLinkPreviews.save(previewKey, ui)
                activity?.isChangingConfigurations != true -> OpenLinkPreviews.remove(previewKey)
            }
        }
    }
    DisposableEffect(ui, previewKey) {
        onDispose {
            // Leaving the chat closes its preview; a recreation brings the same chat straight back.
            if (activity?.isChangingConfigurations != true) OpenLinkPreviews.remove(previewKey)
            ui.release()
        }
    }
    return ui
}

/** The link preview each chat has open, across Activity recreation. */
internal object OpenLinkPreviews {
    /** A saved preview: its address and whether a guest's record opened it ([ChatScreenUi.previewFromRecord]). */
    private data class Saved(val url: String, val fromRecord: Boolean, val isolated: Boolean)
    private val saved = java.util.concurrent.ConcurrentHashMap<String, Saved>()

    fun save(key: String, ui: ChatScreenUi) { ui.previewUrl?.let { saved[key] = Saved(it, ui.previewFromRecord, ui.previewIsolated) } }

    /** The saved preview back on [ui], with its own origin; nothing when none was saved. */
    fun restore(key: String, ui: ChatScreenUi) {
        val preview = saved[key] ?: return
        ui.previewFromRecord = preview.fromRecord
        // A private preview comes back private, in a new empty profile.
        ui.previewIsolated = preview.isolated
        // Reopening a chat's private preview does not take another of the process's record profiles.
        ui.previewOverflow = preview.isolated
        ui.previewUrl = preview.url
    }

    fun remove(key: String) { saved.remove(key) }
}

/** [ComposerChrome] over the screen's menus, the VM's slash / mention menus and the keyboard. */
internal class ScreenChrome(
    private val ui: ChatScreenUi,
    private val viewModel: ChatViewModel,
    private val hideKeyboardNow: () -> Unit,
    private val clearFocusNow: () -> Unit,
) : ComposerChrome {
    override fun dismissSlashMenu() = viewModel.setInputText(viewModel.dismissSlashMenu(viewModel.inputText.value))
    override fun dismissMentionMenu() = viewModel.dismissMentionMenu()
    override fun setAttachMenu(open: Boolean) { ui.attachMenu.value = open }
    override fun setChatMenu(open: Boolean) { ui.chatMenu.value = open }
    override fun hideKeyboard() = hideKeyboardNow()
    override fun clearFocus() = clearFocusNow()
}
