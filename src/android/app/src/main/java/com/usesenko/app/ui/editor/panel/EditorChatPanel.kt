package com.usesenko.app.ui.editor.panel

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.absoluteOffset
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.CloseFullscreen
import androidx.compose.material.icons.outlined.ExpandLess
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Memory
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.ProcessLifecycleOwner
import androidx.lifecycle.ViewModelProvider
import androidx.window.layout.FoldingFeature
import androidx.window.layout.WindowInfoTracker
import com.usesenko.app.R
import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.data.repository.MCPRepository
import com.usesenko.app.data.repository.MemoryRepository
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.data.repository.SkillRepository
import com.usesenko.app.ui.chat.ChatComposerArea
import com.usesenko.app.ui.chat.ChatConversationHost
import com.usesenko.app.ui.chat.ChatConversationScope
import com.usesenko.app.ui.chat.ChatListActions
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.ChatMessageList
import com.usesenko.app.ui.chat.ChatScreenSheets
import com.usesenko.app.ui.chat.ChatScreenUi
import com.usesenko.app.ui.chat.ChatSnackbarEffects
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.chat.ComposerTags
import com.usesenko.app.ui.chat.LocalComposerInline
import com.usesenko.app.ui.chat.LocalComposerTags
import com.usesenko.app.ui.chat.ShowChatPrompt
import com.usesenko.app.ui.chat.compactBeforeSendPrompt
import com.usesenko.app.ui.chat.rememberChatScreenUi
import com.usesenko.app.ui.components.LocalSenkoPassingNotes
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoPassingNoteHost
import com.usesenko.app.ui.components.detectSettleDrags
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import com.usesenko.app.ui.direction.startsOnRight
import com.usesenko.app.ui.sandbox.FileItem
import com.usesenko.app.ui.sandbox.FilePreviewScreen
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSettle
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.theme.senkoSettleTo
import kotlin.math.max
import kotlin.math.min
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.launch

/** The "Earlier in this document · N messages" fold (iOS twin: EditorChatEarlier). */
object EditorChatEarlier {
    /**
     * The messages before the latest user message (queued prompts aside): what the half sheet folds away above the
     * current exchange. 0 when there is no user message.
     */
    fun count(messages: List<ChatMessage>): Int = messages.indexOfLast { it.role == "user" && !it.isQueued }.coerceAtLeast(0)
}

/** What the panel keeps apart from the chat screen on the same chat. */
internal object EditorChatPanelKeys {
    /** The panel's open link preview, beside the chat screen's (kept under the bare session id). */
    fun preview(sessionId: String) = "editor-panel:$sessionId"
}

/** The collapsed sheet's line (iOS twin: EditorChatReplyLine). */
object EditorChatReplyLine {
    /**
     * The first non-empty line of the latest reply's first visible text block (the internal bridge row is never the
     * reply). A turn's `content` runs its text parts together with no separator, so it is read only when the reply has
     * no text blocks. Null when there is no such line: the panel shows its title.
     */
    fun line(messages: List<ChatMessage>): String? {
        val reply = messages.lastOrNull { it.role == "assistant" && !it.isInternalBridge } ?: return null
        val texts = reply.toolBlocks.filter { it.isText }
        val text = if (texts.isEmpty()) reply.content else texts.firstOrNull { it.content.isNotBlank() }?.content ?: return null
        return text.lineSequence().map { it.trim() }.firstOrNull { it.isNotEmpty() }
    }
}

/**
 * How much of the panel's container the keyboard covers, so the panel rides up by exactly that: a container that stops
 * above the window's bottom (a bottom toolbar) is covered less than the keyboard's height (iOS twin: EditorChatKeyboard).
 */
object EditorChatKeyboard {
    /** All in window px; [keyboardTop] is null with no keyboard. 0 when the keyboard doesn't reach the container. */
    fun overlap(keyboardTop: Float?, containerTop: Float, containerBottom: Float): Float {
        keyboardTop ?: return 0f
        val height = containerBottom - containerTop
        return min(height, max(0f, containerBottom - keyboardTop))
    }

    /**
     * Whether the sheet collapsing for Senko's first edit puts the keyboard away: yes, unless the composer holds a
     * follow-up the user is typing ([draft] not blank); short of room ([shortOfRoom], large text) it always goes, as Send
     * does (iOS twin: EditorChatEditKeyboard.dismissesOnEdit).
     */
    fun dismissesOnEdit(draft: String, shortOfRoom: Boolean = false): Boolean = shortOfRoom || draft.isBlank()
}

/** The empty-state suggestion rows (spec 2026-11-25 §4.5; iOS twin: EditorChatPanelBody's suggestions). */
object EditorChatSuggestions {
    /** What a tap on a row does. */
    enum class Tap { SEND, PREFILL, NONE }

    /** The rows show while the chat has no messages and the composer holds no draft, so a tap never overwrites one. */
    fun shows(hasMessages: Boolean, suggestions: List<EditorPanelSuggestion>, draft: String): Boolean =
        !hasMessages && suggestions.isNotEmpty() && draft.isBlank()

    /** Sends the prompt, or fills the composer for one that needs finishing; nothing over a draft or a running reply. */
    fun tap(suggestion: EditorPanelSuggestion, draft: String, busy: Boolean): Tap = when {
        busy || draft.isNotBlank() -> Tap.NONE
        suggestion.sends -> Tap.SEND
        else -> Tap.PREFILL
    }
}

/** The panel's way to Settings when a send finds no model set up (Task 8 fix round 1). */
object EditorChatSettings {
    /** Where "Open AI Settings" goes: Settings › Providers. */
    const val URI = "senko://settings/providers"

    /** Whether the chat's [error] is the no-model one ([noProvider], chat_error_no_provider in the user's language). */
    fun needsSetup(error: String?, noProvider: String): Boolean = error != null && error == noProvider

    /** Opens Settings › Providers in Senko's own window. */
    fun open(context: Context) {
        runCatching {
            context.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse(URI))
                .setPackage(context.packageName).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }
}

/** The least the half sheet leaves for the Earlier pill and the transcript (R11). */
private val MIN_CONVERSATION = 160.dp
private val GRABBER_HEIGHT = 20.dp
private val REPLY_LINE_MIN = 52.dp
/**
 * One transcript line at the current text size (it scales with the font, as iOS's @ScaledMetric): a transcript with less
 * room than this is left out, so a cut row of glyphs never shows; a short window's half keeps at least one.
 */
// style: exception (Chat content: one line of the transcript's message text, so a cut row of glyphs never shows)
private val TRANSCRIPT_LINE = 22.sp

/** Font scales at which the header's buttons take their own row and the Earlier pill gives its room to the transcript. */
private const val LARGE_TEXT_SCALE = 1.3f

/**
 * The window's separating vertical hinge, in window px, from androidx.window's FoldingFeature (as ImagesActivity and
 * DeckActivity read folds); null without one. An open book-style fold gives one; a tabletop (horizontal) fold doesn't.
 */
@Composable
fun rememberVerticalHinge(): IntRange? {
    val context = LocalContext.current
    val activity = remember(context) { context.findActivity() }
    var hinge by remember { mutableStateOf<IntRange?>(null) }
    LaunchedEffect(activity) {
        val window = activity ?: return@LaunchedEffect
        WindowInfoTracker.getOrCreate(window).windowLayoutInfo(window).collect { info ->
            val fold = info.displayFeatures.filterIsInstance<FoldingFeature>().firstOrNull {
                it.orientation == FoldingFeature.Orientation.VERTICAL &&
                    (it.isSeparating || it.occlusionType == FoldingFeature.OcclusionType.FULL)
            }
            val next = fold?.let { it.bounds.left until it.bounds.right }
            if (next != hinge) hinge = next
        }
    }
    return hinge
}

/**
 * The Ask Senko chat panel an editor hosts over or beside its document (iOS twin: EditorChatPanel): header (ember Senko
 * mark, "Ask Senko", the context line, model, expand / collapse, close), the "Earlier" fold, the chat's own transcript
 * ([ChatMessageList]) in the chat's [ChatConversationHost], "Updated by Senko" with Undo, the selection chip and the
 * chat's composer ([ChatComposerArea]), whose sends carry the chip's "About:" line ([EditorChatSend]).
 *
 * Its container comes from [EditorChatPanelPlacement.resolve]: the phone's three-detent sheet, a side panel on the
 * trailing edge of a tablet-sized window, or the window area beyond a vertical hinge. It opens [session] when it appears;
 * close (or the app going to the background) closes the session, and the session closing calls [onClose] so the editor
 * takes the panel away. It never marks the chat active ([ChatViewModelStore.setActiveSession] is the chat screen's).
 *
 * @param verticalHinge the window's separating vertical hinge in window px ([rememberVerticalHinge]).
 * @param windowSize the window's size; null reads the configuration (tests pass a tablet size).
 * @param initialDetent the sheet's detent when the panel appears: half (spec), unless a playground asks for another.
 * @param onOpenSettings "Open AI Settings" after a send found no model set up; by default it opens Settings › Providers
 *   (`senko://settings/providers`) in Senko's own window. An editor that must save or close first passes its own.
 * @param onCollapsedTop the phone sheet reports where its collapsed detent's top rests (window px), so an editor can keep
 *   what must stay in reach above it (Videos' landscape transport; iOS twin: EditorChatCollapsedTopKey).
 * @param onSheetTop the phone sheet reports where its top rests now, whatever its detent (window px; a drag doesn't move
 *   it): Photos fits the picture above it (iOS twin: EditorChatSheetTopKey).
 * @param placement overrides [EditorChatPanelPlacement.resolve]: Code passes [EditorChatPanelPlacement.Fill] for its Senko
 *   tab and pane. Null (every other editor) resolves it from the window as before.
 * @param emptyState shown in place of the transcript while the chat has nothing to show ([EditorChatEmptySlot]); null
 *   (every other editor) shows the transcript alone, as before.
 * @param onMinimize Minimize in the close button's place: the host hides the panel and the session stays attached, so
 *   Senko keeps working (the Browser, whose Ask button brings it back). null keeps close.
 * @param earlierInChat the Earlier pill says "in this chat", not "in this document".
 */
@Composable
fun EditorChatPanel(
    session: EditorChatSession,
    state: EditorPanelState,
    idPrefix: String,
    chatRepository: ChatRepository,
    providerRepository: ProviderRepository,
    memoryRepository: MemoryRepository? = null,
    skillRepository: SkillRepository? = null,
    mcpRepository: MCPRepository? = null,
    onClose: () -> Unit,
    modifier: Modifier = Modifier,
    verticalHinge: IntRange? = rememberVerticalHinge(),
    windowSize: DpSize? = null,
    initialDetent: EditorChatDetent = EditorChatDetent.HALF,
    onOpenSettings: (() -> Unit)? = null,
    onCollapsedTop: ((Float) -> Unit)? = null,
    onSheetTop: ((Float) -> Unit)? = null,
    placement: EditorChatPanelPlacement? = null,
    emptyState: (@Composable () -> Unit)? = null,
    onMinimize: (() -> Unit)? = null,
    earlierInChat: Boolean = false,
) {
    val context = LocalContext.current
    val appContext = context.applicationContext
    // The app going to the background closes the session (spec §4.2); the editor's own trips out of its activity (the
    // composer's camera and pickers, a link's browser) don't.
    DisposableEffect(session) {
        val unbind = session.closeOnAppBackground(ProcessLifecycleOwner.get().lifecycle)
        onDispose { unbind() }
    }
    LaunchedEffect(session) {
        session.open {
            val id = session.resolveSessionId(appContext)
            // The chat screen's store and key, so both show one ViewModel.
            ViewModelProvider(
                ChatViewModelStore.ownerFor(id),
                ChatViewModel.factory(id, chatRepository, providerRepository, appContext, memoryRepository, skillRepository, mcpRepository),
            )[ChatViewModel::class.java]
        }
    }
    // Closed by its close button or the app going to the background: the editor takes the panel away.
    val closeNow by rememberUpdatedState(onClose)
    val seenCloses = remember(session) { intArrayOf(session.closes.value) }
    LaunchedEffect(session) {
        session.closes.collect { n ->
            if (n > seenCloses[0]) {
                seenCloses[0] = n
                closeNow()
            }
        }
    }

    val configuration = LocalConfiguration.current
    val size = windowSize ?: DpSize(configuration.screenWidthDp.dp, configuration.screenHeightDp.dp)
    val windowWidthPx = LocalView.current.rootView.width
    val rtl = LocalLayoutDirection.current.startsOnRight
    val placed = placement ?: EditorChatPanelPlacement.resolve(size.width.value, size.height.value, verticalHinge, windowWidthPx, rtl)
    val vm by session.vm.collectAsState()
    Box(modifier.fillMaxSize()) {
        vm?.let { chat ->
            PanelBody(chat, session, state, idPrefix, placed, initialDetent, providerRepository, memoryRepository, skillRepository, mcpRepository,
                onOpenSettings ?: { EditorChatSettings.open(context) }, onCollapsedTop, onSheetTop, emptyState, onMinimize, earlierInChat)
        }
    }
}

/** The panel once its chat is known. */
@Composable
private fun PanelBody(
    vm: ChatViewModel,
    session: EditorChatSession,
    state: EditorPanelState,
    idPrefix: String,
    placement: EditorChatPanelPlacement,
    initialDetent: EditorChatDetent,
    providerRepository: ProviderRepository,
    memoryRepository: MemoryRepository?,
    skillRepository: SkillRepository?,
    mcpRepository: MCPRepository?,
    openSettings: () -> Unit,
    onCollapsedTop: ((Float) -> Unit)?,
    onSheetTop: ((Float) -> Unit)?,
    emptyState: (@Composable () -> Unit)?,
    onMinimize: (() -> Unit)?,
    earlierInChat: Boolean,
) {
    val sessionId = vm.sessionId
    // Its own link preview and scroll position: the chat screen can show this chat at the same time.
    val ui = rememberChatScreenUi(sessionId, previewKey = EditorChatPanelKeys.preview(sessionId))
    val listState = remember(vm) { LazyListState() }
    val aboutFormat = stringResource(R.string.editor_chat_about)
    val snackbar = remember { SnackbarHostState() }
    ChatSnackbarEffects(vm, snackbar)
    // Passing notes from the transcript and the composer (copied, no app for an attachment, pick limit, export).
    val notes = rememberSenkoPassingNoteState()
    val panel = remember(vm, idPrefix) { PanelModel(initialDetent) }
    // No model set up: the send's error is a passing snackbar, so the panel keeps a way to Settings beside it until a
    // reply runs (the old Slides card's "Open AI Settings"; Task 8 fix round 1).
    val noProvider = stringResource(R.string.chat_error_no_provider)
    LaunchedEffect(vm, panel) { vm.error.collect { if (EditorChatSettings.needsSetup(it, noProvider)) panel.needsSetup = true } }
    LaunchedEffect(vm, panel) { vm.isStreaming.collect { if (it) panel.needsSetup = false } }

    // An edited message goes back into the composer without its "About:" line; the next send adds the chip's once.
    val editing by vm.editingMessageId.collectAsState()
    LaunchedEffect(editing) {
        if (editing == null) return@LaunchedEffect
        val text = vm.inputText.value
        val stripped = EditorChatSend.strippingAboutLine(text, aboutFormat)
        if (stripped != text) vm.setInputText(stripped)
        if (panel.detent == EditorChatDetent.COLLAPSED) panel.move(EditorChatDetent.HALF)
    }

    // Once per message the sheet collapses when Senko starts editing, so the user watches the document change; a drag
    // back up is left alone until the next message.
    val messages by vm.uiMessages.collectAsState()
    val latestUser = messages.lastOrNull { it.role == "user" && !it.isQueued }?.id
    val keyboard = LocalSoftwareKeyboardController.current
    val focus = LocalFocusManager.current
    LaunchedEffect(latestUser) {
        panel.autoCollapsed = false
        // Short of room, Send puts the keyboard away, so the answer and Updated with Undo get the room it took (iOS twin).
        if (latestUser != null && panel.shortOfRoom) {
            focus.clearFocus()
            keyboard?.hide()
        }
    }
    val isSheet = placement == EditorChatPanelPlacement.Sheet
    // Only the phone sheet runs short of room; a side, beyond-hinge or filled panel never does.
    if (!isSheet) SideEffect { panel.shortOfRoom = false }
    val sheetNow by rememberUpdatedState(EditorChatPanelChrome.of(placement).collapsesForEdits)
    // The keyboard goes too, unless the user is typing a follow-up: the collapsed sheet over a live keyboard would hide
    // the very part of the document Senko is changing (iOS twin: EditorChatPanel's dismissesKeyboardOnEdit).
    LaunchedEffect(state, panel) {
        var was = state.senkoEditing.value
        state.senkoEditing.collect { now ->
            if (!was && now && !panel.autoCollapsed && sheetNow) {
                panel.autoCollapsed = true
                panel.move(EditorChatDetent.COLLAPSED)
                if (EditorChatKeyboard.dismissesOnEdit(vm.inputText.value, panel.shortOfRoom)) {
                    focus.clearFocus()
                    keyboard?.hide()
                }
            }
            was = now
        }
    }

    // A file tapped in the transcript, the composer or a link opens in the chat's own preview, over the editor.
    var preview by remember { mutableStateOf<FileItem?>(null) }
    preview?.let { item ->
        Dialog(onDismissRequest = { preview = null }, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
            FilePreviewScreen(item) { preview = null }
        }
    }
    val openPreview: (FileItem) -> Unit = { preview = it }

    CompositionLocalProvider(LocalSenkoPassingNotes provides notes) {
    ChatConversationHost(
        sessionId, vm, ui,
        onPreviewAttachment = openPreview,
        listState = listState,
        outgoingText = { text -> EditorChatSend.outgoingText(text, state.chip.value, aboutFormat) },
    ) {
        val parts = PanelParts(this, vm, ui, session, state, idPrefix, panel, providerRepository, openPreview, openSettings, onCollapsedTop,
            onSheetTop, emptyState, onMinimize, earlierInChat)
        CompositionLocalProvider(
            LocalComposerTags provides ComposerTags(
                field = EditorChatPanelId.FIELD.tag(idPrefix),
                send = EditorChatPanelId.SEND.tag(idPrefix),
                stop = EditorChatPanelId.STOP.tag(idPrefix),
                attach = EditorChatPanelId.ATTACH.tag(idPrefix),
                mic = EditorChatPanelId.MIC.tag(idPrefix),
                editExit = EditorChatPanelId.EDIT_EXIT.tag(idPrefix),
            ),
        ) {
            KeyboardAware { overlapPx, consumedBottomPx ->
                val density = LocalDensity.current
                val consumed = with(density) { PaddingValues(bottom = consumedBottomPx.toDp()) }
                val lift = with(density) { overlapPx.toDp() }
                Box(Modifier.fillMaxSize().consumeWindowInsets(consumed)) {
                    when (placement) {
                        EditorChatPanelPlacement.Sheet -> Sheet(parts, overlapPx)
                        is EditorChatPanelPlacement.Side -> Row(Modifier.fillMaxSize().padding(bottom = lift)) {
                            Spacer(Modifier.weight(1f))
                            SidePanel(parts, Modifier.width(placement.widthDp.dp).fillMaxHeight())
                        }
                        is EditorChatPanelPlacement.BeyondHinge -> BeyondHinge(parts, placement, lift)
                        EditorChatPanelPlacement.Fill -> FillPanel(parts, Modifier.fillMaxSize().padding(bottom = lift))
                    }
                    SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter).padding(bottom = lift + with(density) { panel.composerHeight.toDp() }))
                    SenkoPassingNoteHost(notes, Modifier.align(Alignment.BottomCenter)
                        .padding(bottom = lift + with(density) { panel.composerHeight.toDp() } + SenkoSpace.s8))
                }
            }
        }
        // A send near the context limit parks the message and asks, as in the chat (no New Session here, R8).
        ShowChatPrompt(compactBeforeSendPrompt(vm))
        // Previews a tapped link opens, the model picker, the browser and the chat's other sheets.
        // No Model Groups "Edit": an editor has no route to that screen, so the picker hides it.
        ChatScreenSheets(sessionId, vm, ui, providerRepository, memoryRepository, skillRepository, mcpRepository, onModelGroupsClick = null)
    }
    }
}

/** The sheet's detent and measured parts, per panel. */
private class PanelModel(initial: EditorChatDetent) {
    var detent by mutableStateOf(initial)
    /** A finger is on the sheet's grabber or header. */
    var dragging by mutableStateOf(false)
    var autoCollapsed = false
    var composerHeight by mutableIntStateOf(0)
    var replyLineHeight by mutableIntStateOf(0)
    var headerBlockHeight by mutableIntStateOf(0)
    var extrasHeight by mutableIntStateOf(0)
    /** A send found no model set up: the panel offers "Open AI Settings" until a reply runs. */
    var needsSetup by mutableStateOf(false)
    /** The half or full sheet is short of room (EditorChatShortRoom below FULL): large text with the keyboard up. */
    var shortOfRoom by mutableStateOf(false)
    /** Half already reaches full (small window, large text): there is no taller detent to go to. */
    var halfIsFull by mutableStateOf(false)

    fun move(to: EditorChatDetent) {
        // Full would look the same as half and offer a Collapse that does nothing.
        detent = if (to == EditorChatDetent.FULL && halfIsFull) EditorChatDetent.HALF else to
        dragging = false
    }
}

/** A finger that let go of the sheet, and how fast the sheet was growing then (px a second). */
private class SheetRelease(val velocity: Float) {
    /** The settle it asked for is under way: from here the sheet has a speed of its own. */
    var started = false
    /** That settle has come to rest. */
    var done = false
}

/** Everything the containers lay out. */
private class PanelParts(
    val conversation: ChatConversationScope,
    val vm: ChatViewModel,
    val ui: ChatScreenUi,
    val session: EditorChatSession,
    val state: EditorPanelState,
    val idPrefix: String,
    val panel: PanelModel,
    val providerRepository: ProviderRepository,
    val openPreview: (FileItem) -> Unit,
    val openSettings: () -> Unit,
    val onCollapsedTop: ((Float) -> Unit)? = null,
    val onSheetTop: ((Float) -> Unit)? = null,
    /** The caller's empty state, in place of the transcript while the chat has nothing to show. */
    val emptyState: (@Composable () -> Unit)? = null,
    /** Minimize in the close button's place: the host hides the panel and Senko keeps working (the Browser). */
    val onMinimize: (() -> Unit)? = null,
    /** The Earlier pill says "in this chat" (the Browser has no document). */
    val earlierInChat: Boolean = false,
) {
    fun tag(id: EditorChatPanelId) = id.tag(idPrefix)
}

/**
 * The keyboard's overlap with the panel's container, measured against the container's own bounds in the window (not the
 * window's bottom), and how much bottom inset the container's children must not pad again (the keyboard over it, or the
 * window area below a container that stops above the window's bottom).
 */
@Composable
private fun KeyboardAware(content: @Composable (overlapPx: Float, consumedBottomPx: Float) -> Unit) {
    val density = LocalDensity.current
    val root = LocalView.current.rootView
    val imeBottom = WindowInsets.ime.getBottom(density)
    var bounds by remember { mutableStateOf<Rect?>(null) }
    Box(Modifier.fillMaxSize().onGloballyPositioned { bounds = it.boundsInWindow() }) {
        val windowHeight = root.height.toFloat()
        val b = bounds
        val keyboardTop = if (imeBottom > 0 && windowHeight > 0f) windowHeight - imeBottom else null
        val overlap = if (b == null) 0f else EditorChatKeyboard.overlap(keyboardTop, b.top, b.bottom)
        val below = if (b == null || windowHeight <= 0f) 0f else max(0f, windowHeight - b.bottom)
        content(overlap, max(overlap, below))
    }
}

// ─── Containers ────────────────────────────────────────────────────────────────────────────────

/** The phone's sheet, hung from the bottom of the editor and riding up with the keyboard. */
@Composable
private fun BoxScope.Sheet(parts: PanelParts, keyboardPx: Float) {
    val panel = parts.panel
    val density = LocalDensity.current
    val reduceMotion = LocalReduceMotion.current
    val largeText = density.fontScale >= LARGE_TEXT_SCALE
    var containerTop by remember { mutableFloatStateOf(0f) }
    BoxWithConstraints(Modifier.fillMaxSize().onGloballyPositioned { containerTop = it.boundsInWindow().top }) {
        val container = constraints.maxHeight.toFloat()
        val top = max(0f, WindowInsets.safeDrawing.getTop(density) - containerTop)
        val grabber = with(density) { GRABBER_HEIGHT.toPx() }
        val replyLine = max(panel.replyLineHeight.toFloat(), with(density) { REPLY_LINE_MIN.toPx() })
        val collapsed = grabber + replyLine + panel.composerHeight
        // Where the collapsed sheet's top rests (window px, keyboard down), once the composer has been measured.
        val collapsedTop = containerTop + container - collapsed
        val reportCollapsed = parts.onCollapsedTop
        if (reportCollapsed != null && panel.composerHeight > 0) LaunchedEffect(collapsedTop) { reportCollapsed(collapsedTop) }
        val line = with(density) { TRANSCRIPT_LINE.toPx() }
        // A short window (a landscape phone): a one-row header holding Updated and Undo, and half a few transcript lines
        // below full (EditorChatSheetMetrics.isShort, shortHalf; iOS twin: EditorChatPanelBody).
        val short = EditorChatSheetMetrics.isShort(container, top, density.density)
        val full = container - top
        // Short of room (large text, keyboard up): the header, then Updated and the chip, give way to the composer.
        val resolveRoom = { height: Float ->
            EditorChatShortRoom.resolve(
                height, grabber, max(0f, panel.headerBlockHeight - grabber), replyLine, panel.extrasHeight.toFloat(), panel.composerHeight.toFloat(),
            )
        }
        // What a sheet resolved to `room` shows besides the transcript: grabber, header (or the one-line reply row, or
        // neither), Updated and the chip, and the composer.
        val shownFixed = { r: EditorChatShortRoom ->
            grabber +
                (if (r == EditorChatShortRoom.FULL) max(0f, panel.headerBlockHeight - grabber) else if (r.showsCompactRow) replyLine else 0f) +
                (if (r.showsExtras) panel.extrasHeight.toFloat() else 0f) + panel.composerHeight
        }
        // Half rises (up to full) until the fixed parts leave the conversation its least: a small phone, large text. A short
        // window counts what full actually shows (at large text the one-line row, not the header).
        val floor = when {
            panel.headerBlockHeight == 0 -> 0f
            short -> EditorChatSheetMetrics.shortHalf(full, shownFixed(resolveRoom(full)), line, density.density)
            else -> panel.headerBlockHeight + panel.extrasHeight + panel.composerHeight + with(density) { MIN_CONVERSATION.toPx() }
        }
        val room = max(0f, container - keyboardPx - top)
        val rest = EditorChatSheetMetrics.visibleHeight(panel.detent, container, top, collapsed, keyboardPx, floor, density.density)
        val sheetTop = containerTop + container - keyboardPx - rest
        val reportTop = parts.onSheetTop
        if (reportTop != null && panel.composerHeight > 0) LaunchedEffect(sheetTop) { reportTop(sheetTop) }
        // Half can reach full (large text, small screen): Expand would do nothing there, nor Collapse from full. Collapsed
        // keeps its Expand.
        val halfIsFull = EditorChatSheetMetrics.height(EditorChatDetent.HALF, container, top, collapsed, floor, density.density) >= full
        val expandable = !(panel.detent != EditorChatDetent.COLLAPSED && halfIsFull)
        SideEffect {
            panel.halfIsFull = halfIsFull
            if (halfIsFull && panel.detent == EditorChatDetent.FULL && !panel.dragging) panel.move(EditorChatDetent.HALF)
        }

        val height = remember { Animatable(rest) }
        var release by remember { mutableStateOf<SheetRelease?>(null) }
        val scope = rememberCoroutineScope()
        LaunchedEffect(rest, panel.dragging, release) {
            if (panel.dragging) return@LaunchedEffect
            val released = release?.takeUnless { it.done }
            if (released != null) {
                // The keyboard or the window can move `rest` on the way: the sheet goes on without a stop, no faster than the
                // helper allows. The settle runs outside this effect, which a new `rest` cancels and the speed with it.
                val velocity = if (released.started) height.velocity else released.velocity
                released.started = true
                scope.launch(start = CoroutineStart.UNDISPATCHED) {
                    height.senkoSettleTo(rest, velocity, reduceMotion)
                    released.done = true
                }
            } else if (reduceMotion) height.snapTo(rest) else height.animateTo(rest, SenkoMotion.tween(SenkoMotion.STANDARD))
        }
        // The finger moves the sheet freely between the collapsed height and the room above the keyboard; past them it resists.
        val least = min(collapsed, room)
        // Pulled taller than its room the sheet covers the top inset, never what is above its container.
        val most = max(0f, container - keyboardPx)
        // The height the finger has taken the sheet to, before resistance.
        var finger by remember { mutableFloatStateOf(rest) }
        val pull by rememberUpdatedState { delta: Float ->
            if (!panel.dragging) {
                // Taken over from where it is drawn: still settling, or moved by itself under the finger ([PanelModel.move]).
                finger = SenkoSettle.unresisted(height.value, least, room)
                panel.dragging = true
            }
            finger += delta
            val pulled = EditorChatSheetMetrics.draggedHeight(finger, collapsed, room, most)
            scope.launch(start = CoroutineStart.UNDISPATCHED) { height.snapTo(pulled) }
            Unit
        }
        // How fast the sheet was growing; 0 for a drag that was cancelled.
        val letGo by rememberUpdatedState { velocity: Float ->
            // Not when the sheet has since moved by itself: it is on its way already.
            if (panel.dragging) {
                val lifted = finger.coerceIn(least, room)
                // The fling threshold is in dp/s, as iOS's is in pt/s, and positive downward.
                val target = EditorChatSheetMetrics.snap(lifted, -velocity / density.density, container, top, collapsed, floor, density.density)
                release = SheetRelease(velocity)
                panel.move(target)
            }
        }
        // Kept to `most` here too: the settle's own slight pass, and a keyboard that comes up faster than the sheet shrinks.
        val drawn = height.value.coerceIn(0f, most)
        // Pulled shorter than collapsed, the sheet sinks past the bottom edge; its content is laid out as collapsed.
        val shown = max(drawn, min(least, rest))
        val collapsedNow = panel.detent == EditorChatDetent.COLLAPSED && !panel.dragging
        // Short of room (large text, keyboard up): the header, then Updated and the chip, give way to the composer.
        val shortRoom = if (collapsedNow || panel.headerBlockHeight == 0) EditorChatShortRoom.FULL else resolveRoom(shown)
        // Less than a line left: no transcript rather than a cut row of glyphs.
        val showsTranscript = shown - shownFixed(shortRoom) >= line
        SideEffect { panel.shortOfRoom = shortRoom != EditorChatShortRoom.FULL }
        Column(
            Modifier
                .align(Alignment.BottomCenter)
                .padding(bottom = with(density) { keyboardPx.toDp() })
                .fillMaxWidth()
                .height(with(density) { drawn.toDp() })
                .clip(RoundedCornerShape(topStart = SenkoRadius.lg, topEnd = SenkoRadius.lg))
                .background(ChatColors.background)
                .border(BorderStroke(SenkoBorder.hairline, ChatColors.secondaryText.copy(alpha = 0.18f)), RoundedCornerShape(topStart = SenkoRadius.lg, topEnd = SenkoRadius.lg))
                .blocksTouchesBelow()
                .panelSemantics(parts)
                .wrapContentHeight(Alignment.Top, unbounded = true)
                .height(with(density) { shown.toDp() }),
        ) {
            Column(
                Modifier
                    .pointerInput(Unit) {
                        // Up (negative) grows the sheet.
                        detectSettleDrags(Orientation.Vertical, onCancel = { letGo(0f) }, onRelease = { letGo(-it) }) { pull(-it) }
                    }
                    // Measured only while the header shows, so hiding it never feeds back into `shortRoom`. A header that
                    // changes while hidden (a rotation) is re-measured the next time room allows it: until then the old
                    // height decides, which can show the full header once too early or keep the compact row a bit long.
                    .onSizeChanged { if (!collapsedNow && shortRoom == EditorChatShortRoom.FULL) panel.headerBlockHeight = it.height },
            ) {
                Grabber(parts)
                when {
                    collapsedNow -> ReplyLine(parts)
                    shortRoom == EditorChatShortRoom.FULL -> Header(parts, sizeButton = expandable, largeText = largeText, short = short)
                    shortRoom.showsCompactRow -> ReplyLine(parts, sizeButton = expandable)
                }
            }
            if (!collapsedNow) {
                // Only this part gives way when room is short; the header, Updated row, chip and composer keep theirs. It is
                // clipped, so a transcript row never draws over the header.
                Column(Modifier.weight(1f).fillMaxWidth().clipToBounds()) {
                    SettingsRow(parts)
                    if (showsTranscript) {
                        // A short window's half has room for a few lines only: Expand there too.
                        if (panel.detent == EditorChatDetent.HALF && !panel.dragging && !largeText && !panel.halfIsFull && !short) Earlier(parts)
                        Transcript(parts)
                    }
                }
                if (shortRoom.showsExtras) Column(Modifier.onSizeChanged { panel.extrasHeight = it.height }) { Extras(parts, short = short) }
            }
            Composer(parts, inline = short)
        }
    }
}

/** Beside the document on the trailing edge (the left in right-to-left): the same content, no detents. */
@Composable
private fun SidePanel(parts: PanelParts, modifier: Modifier) {
    Column(
        modifier
            .background(ChatColors.background)
            .border(BorderStroke(SenkoBorder.hairline, ChatColors.secondaryText.copy(alpha = 0.18f)))
            .blocksTouchesBelow()
            .windowInsetsTopPadding()
            .panelSemantics(parts),
    ) {
        Header(parts, sizeButton = false, largeText = LocalDensity.current.fontScale >= LARGE_TEXT_SCALE)
        Column(Modifier.weight(1f).fillMaxWidth()) {
            SettingsRow(parts)
            Transcript(parts)
        }
        Extras(parts)
        Composer(parts)
    }
}

/**
 * Fills the container the caller gives it (Code's stage and Senko column): the side panel's content order, with no grabber,
 * detents, size button or close (only Minimize, where the caller offers it), and no border or top inset of its own (the caller's chrome is around it). The
 * transcript is clipped, so a narrow pane's list never draws over the header.
 */
@Composable
private fun FillPanel(parts: PanelParts, modifier: Modifier) {
    Column(modifier.background(ChatColors.background).blocksTouchesBelow().panelSemantics(parts)) {
        Header(parts, sizeButton = false, largeText = LocalDensity.current.fontScale >= LARGE_TEXT_SCALE, close = parts.onMinimize != null)
        // Code's fill only: a hairline, in line with the one under the stage bar beside it, so a transcript line scrolled
        // under the header's edge never reads as part of it. The sheet, side and hinge placements have none.
        HorizontalDivider(thickness = SenkoBorder.regular, color = MaterialTheme.colorScheme.outlineVariant)
        Column(Modifier.weight(1f).fillMaxWidth().clipToBounds()) {
            SettingsRow(parts)
            Transcript(parts)
        }
        Extras(parts)
        Composer(parts)
    }
}

/** On an open fold or Duo, the panel fills the window area beyond the hinge. */
@Composable
private fun BeyondHinge(parts: PanelParts, placement: EditorChatPanelPlacement.BeyondHinge, lift: androidx.compose.ui.unit.Dp) {
    val density = LocalDensity.current
    var containerLeft by remember { mutableFloatStateOf(0f) }
    // Anchored on the physical left: the offset is a window x, and a start-aligned box would put the panel on the right
    // in RTL before the offset, so it would cover the editor's pane.
    Box(
        Modifier.fillMaxSize().onGloballyPositioned { containerLeft = it.boundsInWindow().left },
        contentAlignment = androidx.compose.ui.AbsoluteAlignment.TopLeft,
    ) {
        val widthPx = max(0, placement.endPx - placement.startPx)
        SidePanel(
            parts,
            Modifier
                .absoluteOffset { IntOffset((placement.startPx - containerLeft).toInt(), 0) }
                .width(with(density) { widthPx.toDp() })
                .fillMaxHeight()
                .padding(bottom = lift),
        )
    }
}

@Composable
private fun Modifier.windowInsetsTopPadding(): Modifier {
    // The side panel runs the editor's height; its header stays under the status bar.
    val density = LocalDensity.current
    var top by remember { mutableFloatStateOf(0f) }
    val inset = WindowInsets.safeDrawing.getTop(density)
    return this
        .onGloballyPositioned { top = it.boundsInWindow().top }
        .padding(top = with(density) { max(0f, inset - top).toDp() })
}

/**
 * The panel's surface takes every touch on it, so a tap on its empty parts (header gaps, the Updated row, the chip row's
 * margins) never reaches the document drawn beneath it. Compose hit-tests only pointer-input nodes and gives a touch to
 * the topmost sibling that has one, so this reads the events without consuming them: the panel's own controls, its
 * drag and its list still get theirs.
 */
private fun Modifier.blocksTouchesBelow(): Modifier = pointerInput(Unit) {
    awaitPointerEventScope { while (true) awaitPointerEvent() }
}

@Composable
private fun Modifier.panelSemantics(parts: PanelParts): Modifier {
    val title = stringResource(R.string.editor_ask)
    return this.semantics { paneTitle = title }.testTag(parts.tag(EditorChatPanelId.PANEL))
}

// ─── Parts ─────────────────────────────────────────────────────────────────────────────────────

@Composable
private fun Grabber(parts: PanelParts) {
    val panel = parts.panel
    val label = stringResource(R.string.editor_chat_resize)
    val expand = stringResource(R.string.editor_chat_expand)
    val collapse = stringResource(R.string.editor_chat_collapse)
    val detentName = stringResource(
        when (panel.detent) {
            EditorChatDetent.COLLAPSED -> R.string.editor_chat_collapsed
            EditorChatDetent.HALF -> R.string.editor_chat_half
            EditorChatDetent.FULL -> R.string.editor_chat_full
        },
    )
    Box(
        Modifier
            .fillMaxWidth()
            .height(GRABBER_HEIGHT)
            .semantics {
                contentDescription = label
                stateDescription = detentName
                customActions = listOf(
                    CustomAccessibilityAction(expand) {
                        panel.move(if (panel.detent == EditorChatDetent.COLLAPSED) EditorChatDetent.HALF else EditorChatDetent.FULL); true
                    },
                    CustomAccessibilityAction(collapse) {
                        panel.move(if (panel.detent == EditorChatDetent.FULL) EditorChatDetent.HALF else EditorChatDetent.COLLAPSED); true
                    },
                )
            }
            .testTag(parts.tag(EditorChatPanelId.GRABBER)),
        contentAlignment = Alignment.Center,
    ) {
        Box(Modifier.size(width = 36.dp, height = 5.dp).clip(CircleShape).background(ChatColors.secondaryText.copy(alpha = 0.35f)))
    }
}

/**
 * The mark and titles, then model, expand / collapse and close. With large text the buttons take their own row. In a
 * [short] window it is one row instead, so the transcript keeps its room: after Senko's change the Updated row (Updated by
 * Senko, Undo; the reason in the label's place when Undo is off), before it the title with the context line inline.
 */
@Composable
private fun Header(parts: PanelParts, sizeButton: Boolean, largeText: Boolean, short: Boolean = false, close: Boolean = true) {
    val modifier = Modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp).testTag(parts.tag(EditorChatPanelId.HEADER))
    if (short) {
        val undo by parts.state.undo.collectAsState()
        Row(modifier.heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            when (val u = undo) {
                EditorPanelUndo.None -> Box(Modifier.weight(1f)) { ShortHeaderTitle(parts) }
                EditorPanelUndo.Available -> {
                    UpdatedLabel(parts, Modifier.weight(1f), oneLine = true)
                    SenkoActionButton(stringResource(R.string.editor_ask_undo), Icons.AutoMirrored.Outlined.Undo, { parts.state.onUndo() },
                        SenkoActionKind.Secondary, modifier = Modifier.undoControl(parts, enabled = true, reason = null))
                }
                is EditorPanelUndo.Unavailable -> {
                    // Why Undo is off, in the label's place (TalkBack reads it on Undo too).
                    Text(u.reason, color = ChatColors.secondaryText, style = SenkoType.caption, maxLines = 2, overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f).clearAndSetSemantics {})
                    SenkoActionButton(stringResource(R.string.editor_ask_undo), Icons.AutoMirrored.Outlined.Undo, { parts.state.onUndo() },
                        SenkoActionKind.Secondary, enabled = false, modifier = Modifier.undoControl(parts, enabled = false, reason = u.reason))
                }
            }
            HeaderButtons(parts, sizeButton, close)
        }
    } else if (largeText) {
        Column(modifier, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            HeaderTitle(parts)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) { HeaderButtons(parts, sizeButton, close) }
        }
    } else {
        Row(modifier.heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.weight(1f)) { HeaderTitle(parts) }
            HeaderButtons(parts, sizeButton, close)
        }
    }
}

@Composable
private fun HeaderTitle(parts: PanelParts) {
    val colors = MaterialTheme.colorScheme
    val contextLine by parts.state.contextLine.collectAsState()
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(painterResource(R.drawable.senko_mark), null, tint = colors.primary, modifier = Modifier.size(SenkoIconSize.control))
        Column {
            Text(
                stringResource(R.string.editor_ask), color = ChatColors.primaryText, style = SenkoType.emphasis(SenkoType.headline),
                modifier = Modifier.semantics { heading() },
            )
            if (contextLine.isNotEmpty()) {
                Text(contextLine, color = ChatColors.secondaryText, style = SenkoType.footnote, modifier = Modifier.testTag(parts.tag(EditorChatPanelId.CONTEXT)))
            }
        }
    }
}

/** The short window's title: mark, "Ask Senko" and the context line on one line, the context line cut first. */
@Composable
private fun ShortHeaderTitle(parts: PanelParts) {
    val contextLine by parts.state.contextLine.collectAsState()
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(painterResource(R.drawable.senko_mark), null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(SenkoIconSize.control))
        Text(
            stringResource(R.string.editor_ask), color = ChatColors.primaryText, style = SenkoType.emphasis(SenkoType.headline), maxLines = 1,
            modifier = Modifier.semantics { heading() },
        )
        if (contextLine.isNotEmpty()) {
            Text(contextLine, color = ChatColors.secondaryText, style = SenkoType.footnote, maxLines = 1, overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f, fill = false).testTag(parts.tag(EditorChatPanelId.CONTEXT)))
        }
    }
}

@Composable
private fun HeaderButtons(parts: PanelParts, sizeButton: Boolean, close: Boolean = true) {
    HeaderIcon(PanelHeaderAction(Icons.Outlined.Memory, stringResource(R.string.editor_chat_model), parts.tag(EditorChatPanelId.MODEL)) {
        parts.ui.modelPicker.value = true
    })
    if (sizeButton) HeaderIcon(sizeAction(parts))
    if (close) HeaderIcon(closeAction(parts))
}

/** A header control: its glyph, what TalkBack reads, its test tag and its tap. */
private class PanelHeaderAction(val icon: ImageVector, val label: String, val tag: String, val onClick: () -> Unit)

/** Draws [action] as a [SenkoIconButton]. */
@Composable
private fun HeaderIcon(action: PanelHeaderAction) {
    SenkoIconButton(action.icon, action.label, action.onClick, modifier = Modifier.testTag(action.tag))
}

/** Expand at collapsed and half, collapse at full (R2). */
@Composable
private fun sizeAction(parts: PanelParts): PanelHeaderAction {
    val panel = parts.panel
    if (panel.detent == EditorChatDetent.FULL) {
        return PanelHeaderAction(Icons.Outlined.ExpandMore, stringResource(R.string.editor_chat_collapse), parts.tag(EditorChatPanelId.COLLAPSE)) {
            panel.move(EditorChatDetent.HALF)
        }
    }
    val next = if (panel.detent == EditorChatDetent.COLLAPSED) EditorChatDetent.HALF else EditorChatDetent.FULL
    return PanelHeaderAction(Icons.Outlined.ExpandLess, stringResource(R.string.editor_chat_expand), parts.tag(EditorChatPanelId.EXPAND)) { panel.move(next) }
}

/** Minimise when the host offers it; otherwise close. "Close Ask Senko", not "Close": the editor's own Done can sit beside it (phase 3 ruling R5). */
@Composable
private fun closeAction(parts: PanelParts): PanelHeaderAction {
    val minimize = parts.onMinimize
    if (minimize != null) {
        return PanelHeaderAction(Icons.Outlined.CloseFullscreen, stringResource(R.string.editor_chat_minimize), parts.tag(EditorChatPanelId.MINIMIZE), minimize)
    }
    return PanelHeaderAction(Icons.Outlined.Close, stringResource(R.string.editor_chat_close), parts.tag(EditorChatPanelId.CLOSE)) { parts.session.close() }
}

/**
 * Collapsed: the Senko mark and the last reply's first line, with expand and close (R2: expand shows here too).
 * [sizeButton] false where half already reaches full (a short window at large text), so no Expand that does nothing.
 */
@Composable
private fun ReplyLine(parts: PanelParts, sizeButton: Boolean = true) {
    val messages by parts.vm.uiMessages.collectAsState()
    val fallback = stringResource(R.string.editor_ask)
    val line = EditorChatReplyLine.line(messages) ?: fallback
    Row(
        Modifier.fillMaxWidth().heightIn(min = REPLY_LINE_MIN).padding(start = 16.dp, end = 4.dp)
            .onSizeChanged { parts.panel.replyLineHeight = it.height }
            .testTag(parts.tag(EditorChatPanelId.HEADER)),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Icon(painterResource(R.drawable.senko_mark), null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(SenkoIconSize.control))
        // The reply's own direction (an English reply in an Arabic layout): with the layout's direction an ellipsized LTR
        // line was placed from the start edge at its whole width, so its first letters went out of the slot.
        Text(line, color = ChatColors.primaryText, maxLines = 1, overflow = TextOverflow.Ellipsis,
            style = SenkoType.body.copy(textDirection = TextDirection.Content), modifier = Modifier.weight(1f))
        if (sizeButton) HeaderIcon(sizeAction(parts))
        HeaderIcon(closeAction(parts))
    }
}

@Composable
private fun Earlier(parts: PanelParts) {
    val messages by parts.vm.uiMessages.collectAsState()
    val count = EditorChatEarlier.count(messages)
    if (count <= 0) return
    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        Surface(
            onClick = { parts.panel.move(EditorChatDetent.FULL) },
            shape = CircleShape,
            color = ChatColors.inputBg,
            border = BorderStroke(SenkoBorder.hairline, ChatColors.secondaryText.copy(alpha = 0.18f)),
            modifier = Modifier.heightIn(min = 48.dp).padding(vertical = 4.dp).testTag(parts.tag(EditorChatPanelId.EARLIER)),
        ) {
            Row(Modifier.padding(horizontal = 14.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Outlined.History, null, tint = ChatColors.secondaryText, modifier = Modifier.size(SenkoIconSize.inline))
                Spacer(Modifier.width(6.dp))
                Text(pluralStringResource(if (parts.earlierInChat) R.plurals.editor_chat_earlier_chat else R.plurals.editor_chat_earlier, count, count), color = ChatColors.secondaryText, style = SenkoType.emphasis(SenkoType.footnote))
            }
        }
    }
}

/** [EditorChatEmptySlot.shows] for [vm], following its messages, run and history load. */
@Composable
private fun emptySlotShows(vm: ChatViewModel): Boolean {
    val messages by vm.uiMessages.collectAsState()
    val streaming by vm.isStreaming.collectAsState()
    val loaded by vm.sessionLoaded.collectAsState()
    return EditorChatEmptySlot.shows(messages, streaming, loaded)
}

@Composable
private fun ColumnScope.Transcript(parts: PanelParts) {
    val c = parts.conversation
    val messages by parts.vm.uiMessages.collectAsState()
    val suggestions by parts.state.suggestions.collectAsState()
    val draft by parts.vm.inputText.collectAsState()
    val showsSuggestions = EditorChatSuggestions.shows(messages.isNotEmpty(), suggestions, draft)
    Box(Modifier.weight(1f).fillMaxWidth()) {
        // The caller's empty state covers the transcript while the chat has nothing to show; the list stays composed
        // under it (hidden from TalkBack), so a stored chat's history still loads and replaces it.
        val empty = parts.emptyState
        // Only a panel with an empty state watches the chat for it; the other editors' transcripts read nothing more.
        val showsEmpty = empty != null && emptySlotShows(parts.vm)
        Box(Modifier.fillMaxSize().testTag(parts.tag(EditorChatPanelId.TRANSCRIPT))
            .then(if (showsEmpty) Modifier.clearAndSetSemantics {} else Modifier)) {
            // The transcript stays under the suggestions, so a stored chat still loads and takes over once its messages arrive.
            ChatMessageList(
                sessionId = parts.vm.sessionId, viewModel = parts.vm, ui = parts.ui, scroll = c.scroll, chrome = c.chrome,
                toolBlocks = c.toolBlocks, dockedTools = false,
                // No terminal and no Delete From Here confirmation in an editor: both are hidden, not offered.
                actions = ChatListActions(onOpenTerminalWithCommand = null, onPreviewAttachment = parts.openPreview, canDeleteFromHere = false),
            )
            if (showsSuggestions && !showsEmpty) Suggestions(parts, suggestions, Modifier.matchParentSize())
        }
        if (showsEmpty) Box(Modifier.fillMaxSize().background(ChatColors.background)) { empty?.invoke() }
    }
}

/** The editor's suggestions while the chat is empty: icon + label rows (48 dp at least); a tap sends the row's prompt. */
@Composable
private fun Suggestions(parts: PanelParts, suggestions: List<EditorPanelSuggestion>, modifier: Modifier) {
    val keyboard = LocalSoftwareKeyboardController.current
    fun tap(suggestion: EditorPanelSuggestion) {
        val vm = parts.vm
        when (EditorChatSuggestions.tap(suggestion, vm.inputText.value, vm.isStreaming.value)) {
            EditorChatSuggestions.Tap.SEND -> parts.conversation.hooks.performSendOrEnqueue(suggestion.prompt)
            EditorChatSuggestions.Tap.PREFILL -> {
                // The user finishes it (Find's search term) and sends.
                vm.setInputText(suggestion.prompt)
                if (parts.panel.detent == EditorChatDetent.COLLAPSED) parts.panel.move(EditorChatDetent.HALF)
                parts.ui.focusComposer()
                keyboard?.show()
            }
            EditorChatSuggestions.Tap.NONE -> Unit
        }
    }
    Column(
        modifier.background(ChatColors.background).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        suggestions.forEach { suggestion ->
            Surface(
                onClick = { tap(suggestion) },
                shape = RoundedCornerShape(SenkoRadius.md),
                color = ChatColors.inputBg,
                border = BorderStroke(SenkoBorder.hairline, ChatColors.secondaryText.copy(alpha = 0.18f)),
                modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).testTag(EditorChatPanelId.suggestion(parts.idPrefix, suggestion.id)),
            ) {
                Row(Modifier.padding(horizontal = 14.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Icon(suggestion.icon, null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(SenkoIconSize.control))
                    Text(suggestion.label, color = ChatColors.primaryText, style = SenkoType.body, modifier = Modifier.weight(1f))
                }
            }
        }
    }
}

/**
 * "Open AI Settings" after a send found no model set up: icon and label, a 48 dp target. It sits at the top of the
 * conversation, clear of the error's snackbar over the bottom rows.
 */
@Composable
private fun SettingsRow(parts: PanelParts) {
    if (!parts.panel.needsSetup) return
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(R.string.chat_error_no_provider), color = ChatColors.secondaryText, style = SenkoType.footnote, modifier = Modifier.weight(1f))
        SenkoActionButton(stringResource(R.string.editor_ask_settings), Icons.Outlined.Settings, { parts.openSettings() }, SenkoActionKind.Secondary,
            modifier = Modifier.testTag(EditorChatPanelId.SETTINGS.tag(parts.idPrefix)))
    }
}

/** Under the transcript: the Updated row and the chip. [short]: a short window, whose header row holds Updated and Undo. */
@Composable
private fun Extras(parts: PanelParts, short: Boolean = false) {
    if (!short) UpdatedRow(parts)
    Chip(parts)
}

/** "Updated by Senko" with the ember mark. [oneLine]: the short window's header row, where it is cut short rather than wrapped. */
@Composable
private fun UpdatedLabel(parts: PanelParts, modifier: Modifier, oneLine: Boolean = false) {
    Row(modifier.testTag(parts.tag(EditorChatPanelId.UPDATED)), verticalAlignment = Alignment.CenterVertically) {
        Icon(painterResource(R.drawable.senko_mark), null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(SenkoIconSize.inline))
        Spacer(Modifier.width(6.dp))
        Text(stringResource(R.string.editor_ask_updated), color = ChatColors.secondaryText, style = SenkoType.emphasis(SenkoType.footnote),
            maxLines = if (oneLine) 1 else Int.MAX_VALUE, overflow = if (oneLine) TextOverflow.Ellipsis else TextOverflow.Clip)
    }
}

/** Undo's tag, on or off, and when off its [reason], read after the label ("Undo" stays its label). */
private fun Modifier.undoControl(parts: PanelParts, enabled: Boolean, reason: String?): Modifier =
    then(if (reason != null) Modifier.semantics { stateDescription = reason } else Modifier)
        .testTag(parts.tag(if (enabled) EditorChatPanelId.UNDO else EditorChatPanelId.UNDO_OFF))

@Composable
private fun UpdatedRow(parts: PanelParts) {
    val undo by parts.state.undo.collectAsState()
    val largeText = LocalDensity.current.fontScale >= LARGE_TEXT_SCALE
    val label = @Composable { modifier: Modifier -> UpdatedLabel(parts, modifier) }
    val button = @Composable { enabled: Boolean, reason: String? ->
        SenkoActionButton(stringResource(R.string.editor_ask_undo), Icons.AutoMirrored.Outlined.Undo, { parts.state.onUndo() },
            SenkoActionKind.Secondary, enabled = enabled, modifier = Modifier.undoControl(parts, enabled, reason))
    }
    val row = @Composable { enabled: Boolean, reason: String? ->
        if (largeText) {
            Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                label(Modifier)
                button(enabled, reason)
            }
        } else {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                label(Modifier.weight(1f))
                button(enabled, reason)
            }
        }
    }
    val note by parts.state.updatedNote.collectAsState()
    // The host's line under Updated, if any (null for every editor but Code).
    val noteLine = @Composable {
        note?.let { Text(it, color = ChatColors.secondaryText, style = SenkoType.caption, modifier = Modifier.testTag(parts.tag(EditorChatPanelId.UPDATED) + ".note")) }
    }
    when (val u = undo) {
        EditorPanelUndo.None -> Unit
        EditorPanelUndo.Available -> Column(Modifier.padding(horizontal = 16.dp, vertical = 4.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            row(true, null)
            noteLine()
        }
        is EditorPanelUndo.Unavailable -> Column(Modifier.padding(horizontal = 16.dp, vertical = 4.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            row(false, u.reason)
            // Undo Off already reads the reason.
            Text(u.reason, color = ChatColors.secondaryText, style = SenkoType.caption, modifier = Modifier.clearAndSetSemantics {})
            noteLine()
        }
    }
}

@Composable
// style: exception (Chat content: the context the next message carries, a removable chip of the composer it sits on)
private fun Chip(parts: PanelParts) {
    val chip by parts.state.chip.collectAsState()
    val c = chip ?: return
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp)) {
        Row(
            Modifier.clip(CircleShape).background(ChatColors.inputBg)
                .border(BorderStroke(SenkoBorder.hairline, ChatColors.secondaryText.copy(alpha = 0.18f)), CircleShape)
                .testTag(parts.tag(EditorChatPanelId.CHIP)),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(c.label, color = ChatColors.primaryText, style = SenkoType.emphasis(SenkoType.footnote), maxLines = 2,
                overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(start = 12.dp).weight(1f, fill = false))
            SenkoIconButton(Icons.Outlined.Close, stringResource(R.string.editor_chat_remove, c.label), onClick = { parts.state.onRemoveChip() }, selected = null, tone = SenkoIconTone.Muted, modifier = Modifier.testTag(parts.tag(EditorChatPanelId.CHIP_REMOVE)))
        }
    }
}

@Composable
private fun Composer(parts: PanelParts, inline: Boolean = false) {
    val c = parts.conversation
    // Measured at its own height even when the sheet has no room left for it: a sheet that starts collapsed sizes itself
    // from this height, so a squeezed measure (0) would keep the composer hidden for good.
    Box(
        Modifier.fillMaxWidth().wrapContentHeight(Alignment.Top, unbounded = true)
            .onSizeChanged { parts.panel.composerHeight = it.height }.testTag(parts.tag(EditorChatPanelId.COMPOSER)),
    ) {
        // A short window's sheet keeps its composer to one row (R10), so the collapsed detent leaves the editor its room.
        CompositionLocalProvider(LocalComposerInline provides inline) {
            ChatComposerArea(
                sessionId = parts.vm.sessionId, viewModel = parts.vm, providerRepository = parts.providerRepository, ui = parts.ui,
                scroll = c.scroll, hooks = c.hooks, onPreviewAttachment = parts.openPreview, coroutineScope = c.coroutineScope,
            )
        }
    }
}

private fun Context.findActivity(): Activity? = generateSequence(this) { (it as? ContextWrapper)?.baseContext }.firstOrNull { it is Activity } as? Activity
