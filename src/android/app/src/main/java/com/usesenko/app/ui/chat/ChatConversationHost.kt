package com.usesenko.app.ui.chat

import android.content.SharedPreferences
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import com.usesenko.app.speech.correction.VoiceCorrection
import com.usesenko.app.ui.chat.blocks.RichBlockActionRequest
import com.usesenko.app.ui.chat.screen.ComposerChromeRules
import com.usesenko.app.ui.chat.screen.ComposerEdit
import com.usesenko.app.ui.chat.screen.ComposerSend
import com.usesenko.app.ui.chat.screen.ComposerSendEffects
import com.usesenko.app.ui.chat.screen.FloatingTools
import com.usesenko.app.ui.chat.screen.InputModeEffects
import com.usesenko.app.ui.chat.screen.InputModeNote
import com.usesenko.app.ui.sandbox.FileItem
import com.usesenko.app.ui.settings.KEY_FONT_MESSAGE
import com.usesenko.app.ui.settings.KEY_TOOL_PREVIEW
import com.usesenko.app.ui.settings.fontScaleForLevel
import com.usesenko.app.ui.settings.getAppearancePrefs
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.flowOf

/** What a conversation hosted by [ChatConversationHost] hands its list and composer. */
internal class ChatConversationScope(
    /** The transcript's scroll state and follow rules. */
    val scroll: ChatScrollController,
    /** The replies' tool calls, live ones too: the floating bar, the tool sheet and the docked panel. */
    val toolBlocks: List<AssistantBlock>,
    /** Send or queue, the input-mode note, releasing the composer, the mic permission and the pickers. */
    val hooks: ComposerHooks,
    val chrome: ScreenChrome,
    /** Where a tapped link goes ([rememberChatLinkHandler]). */
    val openLink: (String) -> Unit,
    /** Opens a chat file by its own path ([rememberChatFileOpener]); a guest record's file goes here. */
    val openFile: (com.usesenko.app.ui.sandbox.FileItem, Boolean) -> Unit,
    val coroutineScope: CoroutineScope,
)

/**
 * The test tags of the composer's controls. The chat keeps its own (`chat.composer.*`); an embedding (the editor's
 * Ask Senko panel) provides its ids through [LocalComposerTags]. A null tag leaves the control untagged.
 */
internal data class ComposerTags(
    val field: String = "chat.composer.field",
    val send: String = "chat.composer.send",
    val stop: String = "chat.composer.stop",
    val attach: String = "chat.composer.attach",
    val mic: String = "chat.composer.mic",
    val editExit: String? = null,
)

internal val LocalComposerTags = staticCompositionLocalOf { ComposerTags() }

/**
 * The composer on one row: "+", the field, then the mic and Send beside it, instead of the field over its button row. An
 * embedding with little height sets it (the editor's Ask Senko sheet in a short window, so its collapsed detent stays
 * small). The voice panel and a recording's waveform keep the two rows. The chat itself never sets it.
 */
internal val LocalComposerInline = androidx.compose.runtime.compositionLocalOf { false }

/**
 * The text a composer send hands the ViewModel, from what was typed (after a slash command had its chance). The chat
 * sends it unchanged; the editor's panel adds its chip's "About:" line. Read by every send path: the send circle,
 * swipe-to-send, the voice panel and Return.
 */
internal val LocalComposerOutgoingText = staticCompositionLocalOf<(String) -> String> { { it } }

/**
 * One chat's conversation setup, shared by [ChatScreen] and the editor's Ask Senko panel: the scroll controller and its
 * follow effects, the field ↔ ViewModel text sync, the composer's send hooks, the tool blocks, and the CompositionLocals
 * the transcript renders with (browser tabs, Appearance's message size and tool previews, links, images, rich blocks).
 * [content] lays out the list and composer with what [ChatConversationScope] gives it.
 *
 * Two hosts can show one chat at once (the chat screen and an editor's panel): each has its own list state, link
 * handler and card-action link handler, so neither moves or takes over the other.
 *
 * @param listState the transcript's scroll state: the chat screen's lives on the ViewModel ([ChatViewModel.listState]);
 *   another host passes its own.
 * @param outgoingText what a send hands the ViewModel for the typed text (the panel's chip line); the chat's is
 *   unchanged text.
 */
@Composable
internal fun ChatConversationHost(
    sessionId: String,
    vm: ChatViewModel,
    ui: ChatScreenUi,
    onPreviewAttachment: (FileItem) -> Unit = {},
    listState: LazyListState = vm.listState,
    outgoingText: (String) -> String = { it },
    content: @Composable ChatConversationScope.() -> Unit,
) {
    val context = LocalContext.current
    val keyboard = LocalSoftwareKeyboardController.current
    val focus = LocalFocusManager.current
    // The loaded tail of a long session (the VM's full list is for sends, compaction and forks).
    val messages by vm.uiMessages.collectAsState()
    val streaming by vm.isStreaming.collectAsState()
    val inputText by vm.inputText.collectAsState()
    val coroutineScope = rememberCoroutineScope()

    // The field mirrors the VM's text; a slash flow may ask for its caret once (pendingCaret).
    LaunchedEffect(inputText) {
        if (ui.field.value.text == inputText) return@LaunchedEffect
        ComposerEdit.synced(ui.field.value.text, inputText, vm.consumePendingCaret())?.let { ui.field.value = it }
    }

    val pickers = rememberChatPickers(vm, sessionId)
    val scroll = rememberChatScrollController(listState, sessionId)
    // A hardware keyboard keeps focus after a send: its user goes on typing.
    val configuration = LocalConfiguration.current
    val hardwareKeyboard = ComposerChromeRules.hasHardwareKeyboard(configuration.keyboard, configuration.hardKeyboardHidden)
    val chrome = ScreenChrome(ui, vm, hideKeyboardNow = { keyboard?.hide() }, clearFocusNow = { focus.clearFocus() })
    val releaseComposer: () -> Unit = { ComposerChromeRules.releaseAfterSend(hardwareKeyboard, chrome) }
    val noteInputMode: () -> Unit = {
        InputModeNote.onSend(ui.voiceUsed.value, object : InputModeEffects {
            override fun saveMode(voice: Boolean) = ComposerInputModePrefs.save(context, voice = voice)
            override fun resetVoiceUsed() { ui.voiceUsed.value = false }
            override fun mineVocabulary() = VoiceCorrection.mineVocabularyIfNeeded(context)
        })
    }
    val outgoing by rememberUpdatedState(outgoingText)
    // The send circle, swipe-to-send and the voice panel's send (queued while a reply streams).
    val sendOrEnqueue: (String) -> Unit = { text ->
        ComposerSend.sendOrEnqueue(text, object : ComposerSendEffects {
            override fun runAsSlashCommand(text: String) = vm.tryExecuteInputAsSlashCommand(text)
            override fun stampSendTime() { ui.lastSendMs.value = System.currentTimeMillis() }
            override fun endSlashSession() = vm.endSlashSessionForSend()
            override fun clearInput() = vm.setInputText("")
            override fun releaseComposer() = releaseComposer()
            override fun sendMessage(text: String) = vm.sendPersonMessage(outgoing(text))
            override fun noteInputMode() = noteInputMode()
            override fun followNewTurn(source: String) = scroll.followNewTurn(coroutineScope, source)
        })
    }
    val hooks = ComposerHooks(sendOrEnqueue, noteInputMode, releaseComposer, rememberMicPermission(), pickers)

    val hasMessages = rememberUpdatedState(messages.isNotEmpty())
    ChatItemSizeCacheEffect(scroll)
    LaunchedEffect(messages.size) { scroll.lastJumpedUserId.value = null }
    ChatScrollButtonsTraceEffect(scroll, hasMessages)
    ChatDragTrackingEffect(scroll)
    ChatReachedBottomEffect(scroll)
    ChatImeMovedEffect(scroll, WindowInsets.ime.getBottom(LocalDensity.current))
    ChatForcedFollowEffect(scroll, vm)
    ChatUserMessageLandedEffect(scroll, messages)
    ChatStreamingAutoFollowEffect(scroll, vm)
    ChatStreamEndRepinEffect(scroll, streaming)
    ChatLayoutPinSafetyNetEffect(scroll)
    ChatSettleAfterDragEffect(scroll, vm)
    ChatScrollAwayArmEffect(scroll, vm)

    val appearance = rememberChatAppearance()
    val openLink = rememberChatLinkHandler(ui, vm, onPreviewAttachment)
    val openFile = rememberChatFileOpener(ui, vm, onPreviewAttachment)
    val imageTap = rememberMarkdownImageTap(ui, messages, sessionId, openLink)

    // The bar, the tool sheet and the docked panel all show the replies' tool calls, live ones too.
    var toolBlocks by remember(vm) { mutableStateOf<List<AssistantBlock>>(emptyList()) }
    LaunchedEffect(vm, messages) {
        combine(flowOf(messages), vm.streamingById) { msgs, stream -> FloatingTools.blocks(msgs, stream) }.collect { toolBlocks = it }
    }
    // A card's link opens through this host's handler; nothing is left on the ViewModel for another host to overwrite
    // or a dead activity to keep.
    val cardLinks by rememberUpdatedState(openLink)
    val cardBrowser by rememberUpdatedState(LocalCardBrowserOpener.current ?: vm::openBrowserSheetForCheckout)
    val richBlockAction: suspend (RichBlockActionRequest) -> com.usesenko.app.ui.chat.blocks.RichBlockActionResult =
        remember(vm) {
            { request -> vm.performRichBlockAction(request, openUrl = { url -> cardLinks(url) }, openInBrowser = { url -> cardBrowser(url) }) }
        }

    CompositionLocalProvider(
        LocalBrowserTabPool provides vm.browserTabPool,
        LocalMarkdownFontScale provides fontScaleForLevel(appearance.messageFontLevel),
        LocalToolPreviewEnabled provides appearance.toolPreviews,
        LocalMarkdownUrlClickHandler provides openLink,
        LocalMarkdownImageTapHandler provides imageTap,
        // senko://attachments/* resolve against this chat, not the last-mounted session.
        LocalMarkdownSessionId provides sessionId,
        LocalRichBlockActionHandler provides richBlockAction,
        LocalRichBlockHistoryCheck provides vm::isHistoryMessage,
        LocalComposerOutgoingText provides { text -> outgoing(text) },
    ) {
        ChatConversationScope(scroll, toolBlocks, hooks, chrome, openLink, openFile, coroutineScope).content()
    }
}

private data class ChatAppearance(val messageFontLevel: Int, val toolPreviews: Boolean)

/** The Appearance settings the conversation renders with, live while it is on screen. */
@Composable
private fun rememberChatAppearance(): ChatAppearance {
    val context = LocalContext.current
    val prefs = remember { getAppearancePrefs(context) }
    var appearance by remember {
        mutableStateOf(ChatAppearance(prefs.getInt(KEY_FONT_MESSAGE, 0), prefs.getBoolean(KEY_TOOL_PREVIEW, true)))
    }
    DisposableEffect(prefs) {
        // Preferences hold listeners weakly; onDispose below keeps this one alive.
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { sp, key ->
            when (key) {
                KEY_FONT_MESSAGE -> appearance = appearance.copy(messageFontLevel = sp.getInt(key, 0))
                KEY_TOOL_PREVIEW -> appearance = appearance.copy(toolPreviews = sp.getBoolean(key, true))
            }
        }
        prefs.registerOnSharedPreferenceChangeListener(listener)
        onDispose { prefs.unregisterOnSharedPreferenceChangeListener(listener) }
    }
    return appearance
}
