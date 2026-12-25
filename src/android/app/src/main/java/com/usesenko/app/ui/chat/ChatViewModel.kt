package com.usesenko.app.ui.chat
import android.content.Context
import android.net.Uri
import android.util.Log
import androidx.annotation.VisibleForTesting
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Compress
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Lightbulb
import androidx.compose.material.icons.filled.Psychology
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import androidx.lifecycle.viewModelScope
import com.usesenko.app.R
import com.usesenko.app.agent.ToolLoopDetector
import com.usesenko.app.browser.BrowserTabPool
import com.usesenko.app.data.AutoCompactPrefs
import com.usesenko.app.data.FastModePrefs
import com.usesenko.app.data.FileMentionIndex
import com.usesenko.app.data.MemoryGlobalPrefs
import com.usesenko.app.data.db.CompactMarkerEntity
import com.usesenko.app.data.db.MessageEntity
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ModelGroup
import com.usesenko.app.data.model.ProviderConfig
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.data.model.hasImageInput
import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.data.repository.MCPRepository
import com.usesenko.app.data.repository.MemoryRepository
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.data.repository.SkillRepository
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.provider.ImageBudget
import com.usesenko.app.provider.LLMProvider
import com.usesenko.app.provider.catalogMaxThinkingLevel
import com.usesenko.app.provider.effectiveMaxThinkingLevel
import com.usesenko.app.sandbox.ExecutionCoordinator
import com.usesenko.app.service.SessionBadgeStore
import com.usesenko.app.tools.AgentTools
import com.usesenko.app.tools.VisionGroupResolver
import com.usesenko.app.ui.chat.core.CancelMarkers
import com.usesenko.app.ui.chat.core.ChatDisplayText
import com.usesenko.app.ui.chat.core.CompactionBudget
import com.usesenko.app.ui.chat.core.ComposerText
import com.usesenko.app.ui.chat.core.DraftSessionKey
import com.usesenko.app.ui.chat.core.HistoryMessageDecoder
import com.usesenko.app.ui.chat.core.MessageWindow
import com.usesenko.app.ui.chat.core.PauseBadgeStamp
import com.usesenko.app.ui.chat.core.ProviderFeatureGates
import com.usesenko.app.ui.chat.core.StoredChatDecoder
import com.usesenko.app.ui.chat.core.StreamFlushPolicy
import com.usesenko.app.ui.chat.core.ThinkingLevelMenu
import com.usesenko.app.ui.chat.core.ToolCallPreflight
import com.usesenko.app.ui.chat.core.ToolInputJson
import com.usesenko.app.ui.chat.core.ToolTitles
import com.usesenko.app.webhooks.WebhookOrigin
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.getAndUpdate
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import org.json.JSONObject
import java.util.concurrent.atomic.AtomicInteger

/**
 * State holder of one chat session.
 *
 * This class is deliberately thin. It declares the session's observable state
 * (each `_x` MutableStateFlow has a read-only `x` twin), wires the
 * long-running collectors in [init], and delegates every decision to a pure
 * type in `ui/chat/core`. Behaviour (send, agent loop, compaction, tools,
 * titles…) lives in the `ChatViewModel*.kt` extension files, which is why
 * most members are `internal`.
 *
 * One instance per session lives in [ChatViewModelStore], so a reply keeps
 * streaming after the user leaves the screen.
 */
class ChatViewModel(
    internal val sessionId: String,
    internal val chatRepository: ChatRepository,
    internal val providerRepository: ProviderRepository,
    internal val context: Context,
    val memoryRepository: MemoryRepository? = null,
    val skillRepository: SkillRepository? = null,
    val mcpRepository: MCPRepository? = null,
) : ViewModel() {

    companion object {
        internal const val TAG = "ChatViewModel"

        /** Streaming-state debug tag (`adb logcat -s ChatVMStream:D`). */
        internal const val TAG_STREAM = "ChatVMStream"

        // ── Compaction ceilings (see CompactionBudget) ─────────────────────
        internal const val MAX_COMPACT_LLM_CALLS = CompactionBudget.MAX_LLM_CALLS
        internal const val COMPACT_TIMEOUT_BASE_MS = CompactionBudget.TIMEOUT_BASE_MS
        internal const val COMPACT_TIMEOUT_PER_10K_CHARS_MS = CompactionBudget.TIMEOUT_PER_10K_CHARS_MS
        internal const val COMPACT_TIMEOUT_MAX_MS = CompactionBudget.TIMEOUT_MAX_MS

        internal fun compactTimeoutMsFor(transcriptChars: Int): Long = CompactionBudget.timeoutMsFor(transcriptChars)

        internal fun shouldSplitOnError(error: Throwable): Boolean = CompactionBudget.shouldSplitOnError(error)

        /** Recent user turns kept verbatim when compacting (iOS compactKeepRecentUserTurns). */
        internal const val COMPACT_KEEP_RECENT_USER_TURNS = 3

        // ── Text helpers (see ComposerText) ─────────────────────────────────
        internal fun joinDraftWithSnippet(draft: String, snippet: String): String? =
            ComposerText.appendSnippet(draft, snippet)

        internal fun promptSafe(raw: String, max: Int): String = ComposerText.promptSafe(raw, max)

        // ── Tool-call preflight (see ToolCallPreflight) ────────────────────
        internal fun preflightEmptyStringAllowed(tool: String, field: String): Boolean =
            ToolCallPreflight.emptyStringAllowed(tool, field)

        internal fun preflightValidateToolCallImpl(
            name: String,
            args: JSONObject,
            tools: List<AgentToolDefinition>,
        ): String? = ToolCallPreflight.validate(name, args, tools)

        // ── Streaming flush (see StreamFlushPolicy) ─────────────────────────
        internal const val NEWLINE_FLUSH_MIN_CHARS = StreamFlushPolicy.NEWLINE_MIN_CHARS
        internal const val NEWLINE_FLUSH_MAX_LEN = StreamFlushPolicy.NEWLINE_MAX_LEN

        // ── Long-session window (see MessageWindow) ─────────────────────────
        const val INITIAL_VISIBLE_MESSAGE_CAP: Int = MessageWindow.INITIAL_CAP
        const val VISIBLE_MESSAGE_CAP_STEP: Int = MessageWindow.STEP
        const val LONG_SESSION_THRESHOLD: Int = MessageWindow.LONG_SESSION

        // ── Agent loop limits ──────────────────────────────────────────────
        /**
         * Tool statuses without a committed tool_result. Retry drops these
         * blocks: an unmatched tool_use id is rejected by the API.
         */
        internal val IN_FLIGHT_TOOL_STATUSES = setOf(
            ToolBlockStatus.STREAMING,
            ToolBlockStatus.PENDING,
            ToolBlockStatus.RUNNING,
        )

        /** Iteration ceiling per user turn; past it the turn ends resumable (iOS maxAgentTurns). */
        internal const val MAX_AGENT_TURNS = 200

        internal const val MIN_MAX_TOKENS = 1024

        /**
         * Upper bound on max_tokens sent to any provider (iOS
         * globalMaxTokensCeiling, 8a401ab6). Still clamped by the model's own
         * output limit and the remaining context window.
         */
        internal const val GLOBAL_MAX_TOKENS_CEILING = 128_000

        /** Synthetic tool_result text for user-cancelled calls; identical on iOS. */
        const val CANCELLED_MARKER = CancelMarkers.CURRENT

        /** Recent partial tool-input snapshots kept per call for preflight diagnostics. */
        internal const val TOOL_INPUT_CHUNK_RING_MAX = 10

        /** Auto-retry backoff in seconds (iOS retryDelays). */
        internal val AUTO_RETRY_DELAYS_SEC = intArrayOf(1, 2, 4)

        /**
         * Factory for `viewModel(factory = …)`; the store-scoped ViewModel then
         * survives rotation and leaving/re-entering the chat.
         */
        fun factory(
            sessionId: String,
            chatRepository: ChatRepository,
            providerRepository: ProviderRepository,
            appContext: Context,
            memoryRepository: MemoryRepository?,
            skillRepository: SkillRepository?,
            mcpRepository: MCPRepository? = null,
        ): ViewModelProvider.Factory = viewModelFactory {
            initializer {
                ChatViewModel(
                    sessionId = sessionId,
                    chatRepository = chatRepository,
                    providerRepository = providerRepository,
                    context = appContext,
                    memoryRepository = memoryRepository,
                    skillRepository = skillRepository,
                    mcpRepository = mcpRepository,
                )
            }
        }
    }

    // ── Session identity ────────────────────────────────────────────────
    // Declared before anything that might read it: init's loadSession()
    // reads isDraft synchronously (Main.immediate), and an uninitialised
    // field would read as false.

    private val draftKey = DraftSessionKey.parse(sessionId)

    /** Not yet persisted (id starts with `__new__`). */
    internal val isDraft: Boolean = draftKey.isDraft

    /** Model group a long-press on New Chat chose, encoded in the draft id. */
    internal val initialGroupId: String? = draftKey.groupId

    /** Folder a folder card's "New Chat in Group" chose; filed when the draft is saved. */
    internal val initialFolderId: String? = draftKey.folderId

    /** Persisted id: the session id itself, or empty until a draft's first send. */
    internal var realSessionId: String = if (isDraft) "" else sessionId

    /**
     * Id for disk and shell resources: the persisted id once it exists, else
     * the draft id, so attachments, workspace and the shell share one folder.
     */
    internal val activeSessionId: String
        get() = realSessionId.ifEmpty { sessionId }

    /** Public twin of [activeSessionId], for resolving senko:// links. */
    val currentSessionId: String
        get() = activeSessionId

    // ── Messages ────────────────────────────────────────────────────────

    internal val mediaStore = com.usesenko.app.data.storage.MediaStore(context)

    /** Every message of the session (the tail window is derived below). */
    internal val _messages = MutableStateFlow<List<ChatMessage>>(emptyList())
    val messages: StateFlow<List<ChatMessage>> get() = _messages

    /** Message ids loaded from the DB on open; their cards need "Enable actions". */
    internal var historicalMessageIds: Set<String> = emptySet()

    /** Card-action notes prefixed to the next user message. */
    internal val pendingCardActionNotes = mutableListOf<String>()

    /** Hidden note for the next turn only (senko-wait), consumed by send. */
    internal var pendingTurnSourceNote: String? = null

    /** Rows the list shows for a long session; reset per session by loadSession. */
    internal val _visibleMessageCap = MutableStateFlow(INITIAL_VISIBLE_MESSAGE_CAP)
    val visibleMessageCap: StateFlow<Int> get() = _visibleMessageCap

    /**
     * What ChatScreen renders: [messages] without internal bridge rows,
     * tail-windowed for long sessions (see [MessageWindow]). Short sessions
     * get the very same list instance.
     */
    val uiMessages: StateFlow<List<ChatMessage>> =
        combine(_messages, _visibleMessageCap) { all, cap -> MessageWindow.visible(all, cap) }
            .stateIn(viewModelScope, SharingStarted.Eagerly, emptyList())

    /** Older messages exist above the window ("Load older" header). */
    val hasOlderMessages: StateFlow<Boolean> =
        combine(_messages, _visibleMessageCap) { all, cap -> MessageWindow.hasOlder(all.size, cap) }
            .stateIn(viewModelScope, SharingStarted.Eagerly, false)

    /** Show [VISIBLE_MESSAGE_CAP_STEP] more older messages (no-op when none are hidden). */
    fun loadOlderMessages() {
        _visibleMessageCap.update { cap -> MessageWindow.grown(_messages.value.size, cap) ?: cap }
    }

    // ── Streaming side channel ──────────────────────────────────────────

    /**
     * Live deltas by assistant message id (see [StreamingDelta]). Absent id ⇒
     * not streaming. Per-row renderers read this so token updates do not
     * recompose the whole screen.
     */
    internal val _streamingById = MutableStateFlow<Map<String, StreamingDelta>>(emptyMap())
    val streamingById: StateFlow<Map<String, StreamingDelta>> get() = _streamingById

    /**
     * Throttle bookkeeping for one streaming message (iOS lastTextDeltaFlush).
     * The pending fields always hold the freshest suppressed delta, so the
     * trailing flush publishes current content, not what was there when it
     * was scheduled.
     */
    internal class StreamFlushState {
        var lastFlushMs = 0L
        var lastFlushedLen = 0
        var trailingJob: Job? = null
        var pendingContent: String? = null
        var pendingBlocks: List<AssistantBlock> = emptyList()
        var pendingAwaiting = false
    }

    internal val streamFlushStates = HashMap<String, StreamFlushState>()

    /**
     * Cancel [id]'s trailing flush and forget its throttle state. Every way a
     * stream ends must call one of these: trailing jobs run on viewModelScope,
     * not streamJob, and would otherwise revive a stale overlay row.
     */
    internal fun clearStreamFlushState(id: String) {
        streamFlushStates.remove(id)?.trailingJob?.cancel()
    }

    internal fun clearAllStreamFlushStates() {
        streamFlushStates.values.forEach { it.trailingJob?.cancel() }
        streamFlushStates.clear()
    }

    /** Drop flush state for every message not in [keptIds] (retry / truncate). */
    internal fun retainStreamFlushStates(keptIds: Set<String>) {
        streamFlushStates.keys.filterNot { it in keptIds }.forEach(::clearStreamFlushState)
    }

    internal fun streamFlushThrottleMs(len: Int): Long = StreamFlushPolicy.intervalMs(len)

    /** Replacement for [streamClock]; null means the system clock. */
    private var streamClockOverride: (() -> Long)? = null

    /**
     * Milliseconds clock the stream flush throttle reads; tests may replace
     * it. Defaults to the system clock. Backed by a nullable field so a view
     * model allocated without its constructor still gets the default.
     */
    internal var streamClock: () -> Long
        get() = streamClockOverride ?: System::currentTimeMillis
        set(value) {
            streamClockOverride = value
        }

    // ── Composer ────────────────────────────────────────────────────────

    /** Composer draft, owned here so it survives navigating away and back. */
    internal val _inputText = MutableStateFlow("")
    val inputText: StateFlow<String> get() = _inputText

    /**
     * Caret the composer applies once on its next update (iOS pendingCaret);
     * null = end of text. Set by the slash flow. Read via [consumePendingCaret].
     */
    internal val _pendingCaret = MutableStateFlow<Int?>(null)
    val pendingCaret: StateFlow<Int?> get() = _pendingCaret

    /** Take the pending caret, so it applies exactly once. */
    fun consumePendingCaret(): Int? = _pendingCaret.getAndUpdate { null }

    /**
     * Chat list scroll state, kept here (the store keeps the VM alive) so the
     * list repaints its previous viewport on return instead of flashing from
     * the top.
     */
    val listState = LazyListState()

    fun setInputText(value: String) {
        _inputText.value = value
    }

    /** "Add to input": append [snippet] to the draft (see [ComposerText.appendSnippet]). */
    fun appendToInputText(snippet: String) {
        _inputText.update { draft -> joinDraftWithSnippet(draft, snippet) ?: draft }
    }

    // ── Turn state ──────────────────────────────────────────────────────

    internal val _isStreaming = MutableStateFlow(false)
    val isStreaming: StateFlow<Boolean> get() = _isStreaming

    /**
     * Tool whose detail sheet is open (tool block id), held here so the sheet
     * survives its pill scrolling out of the list. Null = closed.
     */
    internal val _selectedToolDetailId = MutableStateFlow<String?>(null)
    val selectedToolDetailId: StateFlow<String?> get() = _selectedToolDetailId

    /**
     * The turn was interrupted and can be resumed (iOS canResume). Also drives
     * the session list's PAUSED badge (see [init]).
     */
    internal val _canResume = MutableStateFlow(false)
    val canResume: StateFlow<Boolean> get() = _canResume

    private val pauseBadgeStamp = PauseBadgeStamp()

    /** Call before setting canResume for an interruption found on load. */
    internal fun markRedetectingInterruptedTail() = pauseBadgeStamp.markRedetection()

    /** Call before setting canResume for a live interruption. */
    internal fun markLiveInterruption() = pauseBadgeStamp.markLive()

    /** User message being edited; the next send truncates from it (iOS editingMessageIndex). */
    internal val _editingMessageId = MutableStateFlow<String?>(null)
    val editingMessageId: StateFlow<String?> get() = _editingMessageId

    internal val _error = MutableStateFlow<String?>(null)
    val error: StateFlow<String?> get() = _error

    /** Auto-retry in flight: attempt number (0 = none) and seconds left in its countdown. */
    internal val _autoRetryAttempt = MutableStateFlow(0)
    val autoRetryAttempt: StateFlow<Int> get() = _autoRetryAttempt

    internal val _autoRetryCountdown = MutableStateFlow(0)
    val autoRetryCountdown: StateFlow<Int> get() = _autoRetryCountdown

    fun clearError() {
        _error.value = null
    }

    // ── Session header ──────────────────────────────────────────────────

    internal val _modelName = MutableStateFlow("")
    val modelName: StateFlow<String> get() = _modelName

    /**
     * Becomes true once loadSession has applied the persisted model binding;
     * the config follower in [init] waits for it so it cannot flash the
     * default model first.
     */
    internal val sessionLoaded = MutableStateFlow(false)

    internal val _sessionTitle = MutableStateFlow("New Chat")
    val sessionTitle: StateFlow<String> get() = _sessionTitle

    /** Category behind the title pill's icon; null for drafts and untitled chats. */
    internal val _sessionCategory = MutableStateFlow<String?>(null)
    val sessionCategory: StateFlow<String?> get() = _sessionCategory

    /** `ChatSessionEntity.source` of the open chat; drives the Proactive tag. */
    internal val _sessionSource = MutableStateFlow<String?>(null)
    val sessionSource: StateFlow<String?> get() = _sessionSource

    /** Source to stamp on a draft's row when [ensureSession] creates it, then cleared. */
    var pendingSource: String? = null

    /** The webhook event the composer's draft was made from, recorded when that draft is sent. */
    internal var pendingWebhook: WebhookOrigin? = null

    // ── Attachments and pasted text ─────────────────────────────────────

    internal val _attachments = MutableStateFlow<List<InputAttachment>>(emptyList())
    val attachments: StateFlow<List<InputAttachment>> get() = _attachments

    /** Long pastes folded out of the composer behind `[Pasted#N]` markers; memory only. */
    internal val _pastedTexts = MutableStateFlow<List<PastedText>>(emptyList())
    val pastedTexts: StateFlow<List<PastedText>> get() = _pastedTexts

    /** Next paste number; never reused, so a stale marker cannot expand to the wrong text. */
    internal var nextPasteId: Int = 1

    // ── One-shot UI events ──────────────────────────────────────────────

    /** Composer images re-encoded or dropped by the per-message budget. */
    internal val _imageBudgetEvent = MutableSharedFlow<ImageBudget.BudgetResult>(extraBufferCapacity = 4)
    val imageBudgetEvent: SharedFlow<ImageBudget.BudgetResult> get() = _imageBudgetEvent

    /** Older history images elided to placeholders by the per-request budget. */
    internal val _requestBudgetEvent = MutableSharedFlow<ImageBudget.RequestBudgetPlan>(extraBufferCapacity = 4)
    val requestBudgetEvent: SharedFlow<ImageBudget.RequestBudgetPlan> get() = _requestBudgetEvent

    /** A new agent-loop turn started: scroll the list to the bottom. */
    internal val _forceScrollToBottom = MutableSharedFlow<Unit>(extraBufferCapacity = 4)
    val forceScrollToBottom: SharedFlow<Unit> get() = _forceScrollToBottom

    /** First text of a new reply arrived: stop any Read Aloud of the previous one. */
    internal val _stopStaleReadAloud = MutableSharedFlow<Unit>(extraBufferCapacity = 4)
    val stopStaleReadAloud: SharedFlow<Unit> get() = _stopStaleReadAloud

    // ── Model binding ───────────────────────────────────────────────────

    internal val _availableGroups = MutableStateFlow<List<ModelGroup>>(emptyList())
    val availableGroups: StateFlow<List<ModelGroup>> get() = _availableGroups

    internal val _selectedGroupId = MutableStateFlow<String?>(null)
    val selectedGroupId: StateFlow<String?> get() = _selectedGroupId

    internal val _selectedGroupName = MutableStateFlow("")
    val selectedGroupName: StateFlow<String> get() = _selectedGroupName

    internal val _providerName = MutableStateFlow("")
    val providerName: StateFlow<String> get() = _providerName

    /** Incremented on each model fallback; the model capsule flashes. */
    internal val _fallbackTrigger = MutableStateFlow(0)
    val fallbackTrigger: StateFlow<Int> get() = _fallbackTrigger

    internal val _activeEntryId = MutableStateFlow<String?>(null)
    val activeEntryId: StateFlow<String?> get() = _activeEntryId

    internal var currentProvider: LLMProvider? = null
    internal var currentModel: LLMModel? = null

    /**
     * Asked before every tool call of this chat, whatever the person saved for that tool (a group chat's Senko run:
     * the answer goes to other people, so each use of the person's things is theirs to allow). False: the call is
     * refused and the model is told so. Null (every other chat): no extra question. iOS twin: `toolApproval`.
     */
    var toolApproval: (suspend (name: String, argsJson: String) -> Boolean)? = null

    /**
     * Tests and the debug playground (iOS agentProviderOverride): when set, a send, retry or resume runs on the
     * provider this returns for the chat's resolved model entry (null when none is resolved) instead of
     * [currentProvider], so replies can be scripted. Nothing in the app sets it.
     */
    @VisibleForTesting
    var providerOverride: ((com.usesenko.app.data.model.ModelEntry?) -> LLMProvider)? = null

    /** The provider a turn starts on: [providerOverride]'s, else [currentProvider]. */
    internal fun turnProvider(): LLMProvider? {
        val override = providerOverride ?: return currentProvider
        val entry = _activeEntryId.value?.let { id -> providerRepository.config.value.modelEntries.find { it.id == id } }
        return override(entry)
    }

    /**
     * Whether the resolved model takes image input natively. One definition
     * (LLMModel.hasImageInput, which normalises "image"/"image_input") for the
     * three decisions that must agree: exposing read_image, the Vision Group
     * placeholder, and read_image's routing.
     */
    internal val currentModelHasNativeVision: Boolean
        get() = currentModel?.hasImageInput == true

    val currentModelSupportsReasoning: Boolean
        get() = currentModel?.supportsReasoning == true

    /** Thinking ceiling of the bound model: the pinned entry's, else the model's catalog value. */
    internal val currentModelMaxThinkingLevel: ThinkingLevel
        get() {
            val entryId = _activeEntryId.value
            val entry = entryId?.let { id -> providerRepository.config.value.modelEntries.firstOrNull { it.id == id } }
            return ThinkingLevelMenu.ceiling(entry?.effectiveMaxThinkingLevel, currentModel?.catalogMaxThinkingLevel)
        }

    /** Levels the composer's thinking picker offers (no OFF; see [ThinkingLevelMenu]). */
    val availableThinkingLevels: List<ThinkingLevel>
        get() = ThinkingLevelMenu.offered(currentModelMaxThinkingLevel)

    /** Context window for the Token Usage sheet (heuristics included). */
    val currentModelContextWindow: Int?
        get() = effectiveContextWindowTokens()

    val currentModelMaxOutputTokens: Int?
        get() = currentModel?.maxOutputTokens

    /** Token usage totals for the Token Usage sheet (iOS sessionTokenStats). */
    data class SessionTokenStats(
        val input: Long,
        val output: Long,
        val cacheRead: Long,
        val cacheWrite: Long,
        val context: Int,
        val loopCount: Int,
    )

    data class ThinkingInfo(
        val supported: Boolean,
        val enabled: Boolean,
        val level: String,
    )

    /**
     * A fallback provider and the ENTRY it came from. The entry id is the only
     * unambiguous identity: two instances can serve the same model id.
     */
    internal data class FallbackCandidate(
        val provider: LLMProvider,
        val entryId: String,
    )

    // ── Queue, context and compaction ───────────────────────────────────

    /** Prompts sent while the loop runs; injected or drained afterwards. */
    internal val _promptQueue = MutableStateFlow<List<QueuedPrompt>>(emptyList())
    val promptQueue: StateFlow<List<QueuedPrompt>> get() = _promptQueue

    /** Input tokens of the latest API call (0 = unknown, treated as low pressure). */
    internal val _lastTurnContextTokens = MutableStateFlow(0)
    val lastTurnContextTokens: StateFlow<Int> get() = _lastTurnContextTokens

    /**
     * System prompt and tool schemas of the latest agent run, in tokens
     * ([ContextPolicy.requestOverheadTokens]). Added to every context
     * estimate; 0 until a run has started.
     */
    internal var requestOverheadTokens = 0

    /**
     * The provider's count for the latest request and the estimate of that
     * same request ([com.usesenko.app.ui.chat.core.ContextMeasure]); null
     * until a reply reports usage.
     */
    @Volatile
    internal var contextReading: com.usesenko.app.ui.chat.core.ContextMeasure.Reading? = null

    /**
     * Latest compact summary. Prepended to the model's view at inference time
     * only; agentHistory itself keeps every turn (iOS Phase-B semantics).
     */
    internal val _compactSummary = MutableStateFlow<String?>(null)
    val compactSummary: StateFlow<String?> get() = _compactSummary

    /** A compaction call is running (sending is disabled). */
    internal val _isCompacting = MutableStateFlow(false)
    val isCompacting: StateFlow<Boolean> get() = _isCompacting

    /**
     * Visible progress of a running compaction, so a long one does not look
     * like a hang.
     *
     * @property depth 0 = the whole history, > 0 = a split half.
     * @property callsIssued leaf LLM calls so far, against [callBudget].
     */
    data class CompactProgress(
        val startedAtMs: Long,
        val depth: Int = 0,
        val callsIssued: Int = 0,
        val callBudget: Int = MAX_COMPACT_LLM_CALLS,
        val timeoutSeconds: Int = 0,
    )

    internal val _compactProgress = MutableStateFlow<CompactProgress?>(null)
    val compactProgress: StateFlow<CompactProgress?> get() = _compactProgress

    /** Leaf calls of the running compaction (split recursion interleaves, hence atomic). */
    internal val compactCallsIssued = AtomicInteger(0)

    /** The running compaction, for Cancel; its finally clears the lock. */
    internal var compactJob: Job? = null

    /** Latest compact marker, refreshed on compaction and reload (iOS cachedLatestMarker). */
    @Volatile
    internal var _cachedLatestMarker: CompactMarkerEntity? = null

    /** Pre-send context decision (iOS send()). */
    internal enum class PreSendContextAction {
        /** Under the threshold, or nothing to gain: send. */
        PROCEED,

        /** Auto-compact on: compact quietly, then send. */
        COMPACT_THEN_SEND,

        /** Auto-compact off: ask the user. */
        ASK_USER,
    }

    /** The whole turn, frozen while the context decision / compaction runs. */
    internal var pendingSendTurn: PendingChatTurn<InputAttachment>? = null

    internal val _showCompactBeforeSendPrompt = MutableStateFlow(false)
    val showCompactBeforeSendPrompt: StateFlow<Boolean> get() = _showCompactBeforeSendPrompt

    /** In-loop context guard decision. */
    internal enum class InLoopContextAction {
        /** Under the threshold: make the next call. */
        PROCEED,

        /** History compacted in place: rerun this iteration. */
        COMPACTED,

        /** Compacted, but the request is still near capacity: rerun, and compact no more this run. */
        COMPACTED_AT_FLOOR,

        /** No compaction could relieve the context: make the call as is, and compact no more this run. */
        CANNOT_RELIEVE,

        /** Unrecoverable: stop safely, resumable. */
        STOP,
    }

    /** In-loop compactions allowed per agent run (MAX_AGENT_TURNS is never reset by them). */
    internal val maxInLoopCompactions = 3

    /** True when the last send was parked for the compact / ask-before-send path. */
    internal var sendParkedForContext = false


    // ── Agent history and tools ─────────────────────────────────────────

    /** Model-facing history (content parts), the agent loop's working copy. */
    internal val agentHistory = mutableListOf<LLMMessage>()

    /**
     * Tool definitions, rebuilt on every read so toggling /memory or the
     * Vision Group applies to the very next call. Cheap: no I/O.
     */
    internal val agentTools: List<AgentToolDefinition> get() = agentTools(null)

    /** [agentTools] for agent run [run]: its editor tools include those a tools-only detach left that run. */
    internal fun agentTools(run: EditorRunState?): List<AgentToolDefinition> = withEditorTools(
        builtInToolsOverride ?: AgentTools.makeAgentTools(
            supportsImageInput = currentModelHasNativeVision,
            visionGroupConfigured = VisionGroupResolver.isConfigured(providerRepository, context),
            memoryEnabled = _memoryEnabled.value,
            followUps = offersFollowUps,
        ),
        run,
    )

    /**
     * When set, the built-in tools a request lists, in place of the app's catalogue. Null in the app; a JVM contract
     * test that pins request sizes sets its own fixture tools, so a change to a tool's text does not move its numbers.
     */
    @VisibleForTesting
    @Volatile internal var builtInToolsOverride: List<AgentToolDefinition>? = null

    // ── Editor host (see ChatViewModelEditorHost.kt) ────────────────────

    /** The document this chat belongs to, when it is a document chat. Kept after a detach. */
    @Volatile var documentRef: com.usesenko.app.ui.editor.host.DocumentRef? = null

    /** The attached editor, held weakly: the editor owns its own lifetime. */
    @Volatile internal var editorHostRef: java.lang.ref.WeakReference<com.usesenko.app.ui.editor.host.ChatEditorHost>? = null

    /**
     * How the editor was last attached (null: never, read as EMBEDDED). Kept after a detach, so a repeated detach of a
     * tools-only attach still never stops the reply; callers read [editorAttachMode], which is null once the host is gone.
     */
    @Volatile internal var lastEditorAttachMode: EditorAttachMode? = null

    /**
     * The agent runs that haven't ended yet (beginEditorRun/endEditorRun). Null reads as none: the JVM tests allocate the
     * view model without its constructor.
     */
    @Volatile internal var liveEditorRuns: List<EditorRunState>? = null

    /** True from a run that began embedded until its end: the run never entered SessionActivityTracker. */
    @Volatile internal var runTrackingSkipped = false

    /** Loop detector; reset whenever the conversation is rewound. */
    internal val toolLoopDetector = ToolLoopDetector()

    /** The streaming agent-loop job. @Volatile: a finishing old job compares against it. */
    @Volatile
    internal var streamJob: Job? = null

    @Volatile internal var activeRunJournal: com.usesenko.app.agent.AgentRunJournal? = null

    /** Exit code the bash wrapper uses when bash itself is missing (not a script's 127). */
    internal val BASH_MISSING_SENTINEL = 119

    /** A queued prompt was injected as a fresh turn; the loop continues with this assistant id. */
    internal data class InjectedTurn(val newAssistantId: String)

    /** A tool result that may be offloaded to disk; indices point into [agentHistory]. */
    internal data class OffloadCandidate(
        val msgIdx: Int,
        val partIdx: Int,
        val tokens: Int,
        val bytes: Int,
        val toolId: String,
        val toolName: String,
    )

    /**
     * Everything derived from a message's input attachments.
     *
     * @property imageParts resized image bytes for the model.
     * @property imageUris file:// URIs of the persisted image copies.
     * @property attachmentNames image names first, then file names.
     * @property mediaRefPartsJson mediaRef parts written to parts_json.
     * @property imageUploadPaths sandbox path of each inlined image, in
     *   [imageParts] order.
     * @property attachedFilesXml the `<user-attached-files>` block, or null.
     * @property nonImageUris file:// URIs of persisted non-image files.
     */
    internal data class PreparedAttachments(
        val imageParts: List<LLMMessage.ImagePart>,
        val imageUris: List<Uri>,
        val attachmentNames: List<String>,
        val mediaRefPartsJson: List<String>,
        val imageUploadPaths: List<String>,
        val attachedFilesXml: String?,
        val nonImageUris: List<Uri>,
    )

    /**
     * A message's `[Pasted#N]` markers after each was written to disk.
     *
     * @property partsJson parts in order, each marker now a text/plain mediaRef.
     * @property modelText the body with every marker expanded, for this turn.
     * @property uiNames / [uiUris] file cards for the sent bubble.
     * @property consumedIds buffer entries to clear once the send commits.
     */
    internal data class PastedParts(
        val partsJson: List<String>,
        val modelText: String,
        val uiNames: List<String>,
        val uiUris: List<Uri>,
        val consumedIds: Set<Int>,
    )

    // ── Titles ──────────────────────────────────────────────────────────

    internal var titleGenerationAttempts = 0
    internal var titleGenerationInFlight = false
    internal val TITLE_MAX_ATTEMPTS = 3

    /** Bounds on the group list folded into the title prompt (auto-grouping). */
    internal val GROUP_CONTEXT_MAX = 30
    internal val GROUP_NAME_MAX = 40
    internal val GROUP_DESC_MAX = 100

    /** Parsed title reply; [folder] only when auto-grouping named an existing group. */
    internal data class TitleGenResult(
        val title: String,
        val category: String?,
        val folder: String?,
    )

    // ── Browser ─────────────────────────────────────────────────────────

    /**
     * Set once [ownBrowserTabPool] exists, so a rename can re-point it and Clear chat release it. Only ever the own
     * pool: a borrowed pool belongs to the Home browser.
     */
    @Volatile
    internal var _browserTabPoolRef: BrowserTabPool? = null

    /** The chat's own (hidden) tabs, created on first use, keyed by this chat's session; downloads report into it. */
    val ownBrowserTabPool: BrowserTabPool by lazy {
        BrowserTabPool(context).also { pool ->
            pool.setSession(activeSessionId)
            // The pool calls back from its IO scope; appendSystemInfo edits
            // _messages, so hop to Main.
            pool.onDownloadEvent = { text ->
                viewModelScope.launch(Dispatchers.Main) { appendSystemInfo(text, "info") }
            }
            _browserTabPoolRef = pool
        }
    }

    /** A pool lent by the Home browser while its Ask Senko panel is attached. Never re-keyed or released by this chat. */
    @Volatile
    var borrowedBrowserTabPool: BrowserTabPool? = null
        private set

    /** The pool browser_use and the chat's browser views use: the borrowed one, else the chat's own. */
    val browserTabPool: BrowserTabPool get() = borrowedBrowserTabPool ?: ownBrowserTabPool

    /**
     * Tabs of the borrowed pool this chat's `browser_use` took (C2): given back at the run's end and on return, so the
     * Home browser doesn't stay "Senko is browsing" through the grace period. Nullable: harness-allocated VMs skip
     * initializers. Guarded by `this`.
     */
    @Volatile
    private var borrowedHeldTabIds: Set<Int>? = null

    /**
     * Uses [pool] (a Home browser's) for this chat's browser tools until [returnBrowserPool] of that pool. With more than
     * one window the newer borrow wins: the tabs the chat held on the older pool are given back first.
     */
    fun borrowBrowserPool(pool: BrowserTabPool) {
        if (borrowedBrowserTabPool === pool) return
        releaseBorrowedTabs()
        borrowedBrowserTabPool = pool
    }

    /**
     * Back to the chat's own pool. The borrowed one is left as it is, except the tabs this chat's runs held there, which
     * are given back (C2). Only [pool]'s return counts: another window's newer borrow stays.
     */
    fun returnBrowserPool(pool: BrowserTabPool) {
        if (borrowedBrowserTabPool !== pool) return
        releaseBorrowedTabs()
        borrowedBrowserTabPool = null
    }

    /** The borrowed pool and its tabs in use before a `browser_use` call. */
    class BorrowedTabsSnapshot(val pool: BrowserTabPool, val ids: Set<Int>)

    /** Before a `browser_use` call: the borrowed pool's tabs in use now, so [noteBorrowedTabs] can tell which it took. Null on the own pool. */
    fun borrowedTabsInUse(): BorrowedTabsSnapshot? {
        val pool = borrowedBrowserTabPool ?: return null
        return BorrowedTabsSnapshot(pool, pool.tabs.value.filter { it.inUse }.mapTo(HashSet()) { it.id })
    }

    /**
     * After a `browser_use` call: the tabs it took on the borrowed pool are this chat's to give back. Only on the pool the
     * snapshot was taken on: a borrow that changed during the call (another window) claims nothing.
     */
    fun noteBorrowedTabs(before: BorrowedTabsSnapshot?) {
        before ?: return
        val pool = borrowedBrowserTabPool ?: return
        if (pool !== before.pool) return
        val taken = pool.tabs.value.filter { it.inUse && it.id !in before.ids }.map { it.id }
        if (taken.isEmpty()) return
        synchronized(this) { borrowedHeldTabIds = borrowedHeldTabIds.orEmpty() + taken }
    }

    /** Gives back the borrowed pool's tabs this chat held: no longer in use, grace cancelled. */
    fun releaseBorrowedTabs() {
        val held = synchronized(this) { borrowedHeldTabIds.orEmpty().also { borrowedHeldTabIds = null } }
        val pool = borrowedBrowserTabPool ?: return
        if (held.isNotEmpty()) pool.releaseTabs(held)
    }

    internal val _showBrowserSheet = MutableStateFlow(false)
    val showBrowserSheet: StateFlow<Boolean> get() = _showBrowserSheet

    // ── Sheets and dialogs ──────────────────────────────────────────────

    internal val _showMemorySheet = MutableStateFlow(false)
    val showMemorySheet: StateFlow<Boolean> get() = _showMemorySheet

    /** "/clear" asks ChatScreen for its confirmation dialog; ChatScreen acks. */
    internal val _clearChatConfirmRequested = MutableStateFlow(false)
    val clearChatConfirmRequested: StateFlow<Boolean> get() = _clearChatConfirmRequested

    fun ackClearChatConfirmRequest() {
        _clearChatConfirmRequested.value = false
    }

    internal val _memoryToolRecords = MutableStateFlow<List<MemoryToolRecord>>(emptyList())
    val memoryToolRecords: StateFlow<List<MemoryToolRecord>> get() = _memoryToolRecords

    /**
     * The composer was seeded by a system share; gates the "Move to…" capsule
     * (iOS hasInjectedShareContent).
     */
    internal val _hasInjectedShareContent = MutableStateFlow(false)
    val hasInjectedShareContent: StateFlow<Boolean> get() = _hasInjectedShareContent

    fun markShareInjected() {
        _hasInjectedShareContent.value = true
    }

    fun clearShareInjectedFlag() {
        _hasInjectedShareContent.value = false
    }

    /** The draft was written by another app (a link); Send drops obscured taps until the person edits it. */
    internal val _draftFromOutside = MutableStateFlow(false)
    val draftFromOutside: StateFlow<Boolean> get() = _draftFromOutside
    fun markDraftFromOutside() { _draftFromOutside.value = true }
    fun draftEditedByPerson() { if (_draftFromOutside.value) _draftFromOutside.value = false }

    // ── Toggles ─────────────────────────────────────────────────────────

    /**
     * Memory writes. Drafts start from the global Settings default; loadSession
     * then applies the session's own stored value.
     */
    internal val _memoryEnabled = MutableStateFlow(MemoryGlobalPrefs.isGlobalEnabled(context))
    /** The recent notes in this chat's system prompt, held while the chat is busy. */
    internal val recentNotes = WarmPromptPart()
    val memoryEnabled: StateFlow<Boolean> get() = _memoryEnabled

    internal val _thinkingLevel = MutableStateFlow(ThinkingLevel.OFF)
    val thinkingLevel: StateFlow<ThinkingLevel> get() = _thinkingLevel

    /** Enhanced Cache (1-hour Anthropic TTL); per VM, not persisted (iOS enhancedCacheEnabled). */
    internal val _enhancedCacheEnabled = MutableStateFlow(false)
    val enhancedCacheEnabled: StateFlow<Boolean> get() = _enhancedCacheEnabled

    /** Whether the Enhanced Cache menu item applies (see [ProviderFeatureGates.enhancedCache]). */
    val showEnhancedCacheToggle: StateFlow<Boolean> =
        combine(_activeEntryId, providerRepository.config) { entryId, config: ProviderConfig ->
            ProviderFeatureGates.enhancedCache(entryId, config)
        }.stateIn(viewModelScope, SharingStarted.Eagerly, false)

    /** Fast Mode: app-wide and persisted (FastModePrefs); providers read the pref directly. */
    internal val _fastModeEnabled = MutableStateFlow(FastModePrefs.isEnabled())
    val fastModeEnabled: StateFlow<Boolean> get() = _fastModeEnabled

    /** Compact silently at the threshold (true) or ask first (false); app-wide. */
    internal val _autoCompactEnabled = MutableStateFlow(AutoCompactPrefs.isEnabled())
    val autoCompactEnabled: StateFlow<Boolean> get() = _autoCompactEnabled

    /** Whether the Fast Mode row / ⚡ badge applies (see [ProviderFeatureGates.fastMode]). */
    val showFastModeToggle: StateFlow<Boolean> =
        combine(_activeEntryId, providerRepository.config) { entryId, config: ProviderConfig ->
            ProviderFeatureGates.fastMode(entryId, config)
        }.stateIn(viewModelScope, SharingStarted.Eagerly, false)

    // ── Slash menu (state machine: SlashMenuMachine) ────────────────────

    internal val _showSlashMenu = MutableStateFlow(false)
    val showSlashMenu: StateFlow<Boolean> get() = _showSlashMenu

    internal val _slashFilter = MutableStateFlow("")
    val slashFilter: StateFlow<String> get() = _slashFilter

    internal val _slashMenuSelectedIndex = MutableStateFlow(-1)
    val slashMenuSelectedIndex: StateFlow<Int> get() = _slashMenuSelectedIndex

    /** Composer text saved when "/" was tapped over it; null when the slash was typed. */
    internal var savedInputBeforeSlash: String? = null

    /** Built-in commands in display order; subtitles are filled per call. */
    internal val availableSlashCommands: List<SlashCommand> = listOf(
        SlashCommand(id = "clear", icon = Icons.Default.Delete, title = "Clear", subtitle = ""),
        SlashCommand(id = "compact", icon = Icons.Default.Compress, title = "Compact", subtitle = ""),
        SlashCommand(id = "memory", icon = Icons.Default.Psychology, title = "Memory", subtitle = ""),
        SlashCommand(id = "thinking", icon = Icons.Default.Lightbulb, title = "Thinking", subtitle = ""),
    )

    // ── @ file picker (rules: MentionMenuMachine) ───────────────────────

    /**
     * Files the picker can offer, scanned on demand under senko-global plus
     * the SAF-mounted folders (read fresh on every rescan).
     */
    val fileMentionIndex: FileMentionIndex by lazy {
        FileMentionIndex(
            filesDir = java.io.File(context.applicationContext.filesDir, "senko-global"),
            mountsProvider = {
                com.usesenko.app.sandbox.SandboxKernel.mountEntriesForIndex(context.applicationContext)
            },
        )
    }

    internal val _showMentionMenu = MutableStateFlow(false)
    val showMentionMenu: StateFlow<Boolean> get() = _showMentionMenu

    internal val _mentionFilter = MutableStateFlow("")
    val mentionFilter: StateFlow<String> get() = _mentionFilter

    /** Index of the active `@` in the composer, or -1. */
    internal val _mentionAnchor = MutableStateFlow(-1)

    /** Up to 50 matches, refreshed as the user types and as the scan finds more. */
    val mentionEntries: StateFlow<List<FileMentionIndex.Entry>> =
        combine(fileMentionIndex.entries, _mentionFilter) { _, filter -> fileMentionIndex.matches(filter, limit = 50) }
            .stateIn(viewModelScope, SharingStarted.Eagerly, emptyList())

    val isMentionScanning: StateFlow<Boolean>
        get() = fileMentionIndex.isScanning

    /** Keyboard highlight in the picker; -1 when closed. */
    internal val _mentionSelectedIndex = MutableStateFlow(-1)
    val mentionSelectedIndex: StateFlow<Int> get() = _mentionSelectedIndex

    // ── Lifecycle ───────────────────────────────────────────────────────

    /** Removes this chat's safe-mode listener. Null in a view model the JVM tests allocate without its constructor. */
    private var removeSafeModeListener: (() -> Unit)? = null

    init {
        // Order matters: loadSession runs synchronously up to its first
        // suspension before the collectors below start.
        loadSession()
        viewModelScope.launch { mirrorPausedBadge() }
        // Removed in onCleared, so the detector does not keep a released chat.
        removeSafeModeListener = com.usesenko.app.crash.CrashFrequencyDetector.registerSafeModeClearedListener {
            // Finish the restore skipped while safe mode was up; loadSession is
            // idempotent.
            viewModelScope.launch(Dispatchers.Main) {
                runCatching { loadSession() }
                    .onFailure { Log.w(TAG, "safe-mode-cleared retry loadSession failed: ${it.message}") }
            }
        }
        viewModelScope.launch { followProviderConfig() }
    }

    /**
     * The session list's PAUSED badge follows [canResume], the one place every
     * interruption path goes through: on while resumable, off otherwise. A
     * reload that only re-detects an old interruption keeps the badge's
     * original time (see [PauseBadgeStamp]).
     */
    private suspend fun mirrorPausedBadge() {
        canResume.collect { interrupted ->
            if (interrupted) {
                SessionBadgeStore.push(
                    sessionId,
                    SessionBadgeStore.SessionBadgeState.PAUSED,
                    restamp = !pauseBadgeStamp.consumeIsRedetection(),
                )
            } else {
                SessionBadgeStore.remove(sessionId, SessionBadgeStore.SessionBadgeState.PAUSED)
            }
        }
    }

    /**
     * Keep the model picker and the resolved provider in step with the
     * provider config. Starts only after loadSession has applied the session's
     * own binding, so a late config load cannot flash the default model first.
     */
    private suspend fun followProviderConfig() {
        sessionLoaded.first { it }
        providerRepository.config.collect { config -> onProviderConfig(config) }
    }

    private suspend fun onProviderConfig(config: ProviderConfig) {
        // The picker always shows the latest groups, whatever is selected.
        _availableGroups.value = config.modelGroups
        rebindIfActiveMemberDisabled(config)
        if (currentProvider != null || config.modelEntries.isEmpty()) return
        // No provider yet (cold start raced the config load, or the binding
        // failed): retry the session's own binding first.
        val persistedId = realSessionId.takeIf { it.isNotEmpty() }
        if (persistedId != null) {
            val binding = runCatching { chatRepository.getSession(persistedId) }.getOrNull()?.modelBinding
            if (binding != null && restoreFromBinding(binding)) return
        }
        val group = initialGroupId ?: providerRepository.defaultPrimaryGroupId
        val resolved = group != null && resolveProviderFromGroup(group)
        if (resolved) {
            _selectedGroupId.value = group
        } else {
            // Same new-chat chain as a draft: last used, then newest provider.
            applyNewChatDefaultModel()
        }
    }

    /**
     * A group-bound session whose active member's provider was disabled
     * mid-session would keep billing that provider through the cached
     * [currentProvider]; move to the next enabled member instead, or drop the
     * provider so the standard fallback runs (iOS resolveCurrentEntry,
     * a306ce08). A directly picked entry is left alone: it has no alternative.
     */
    private fun rebindIfActiveMemberDisabled(config: ProviderConfig) {
        val group = _selectedGroupId.value ?: return
        val member = _activeEntryId.value ?: return
        if (currentProvider == null || config.modelEntries.isEmpty()) return
        if (providerRepository.isEntryProviderEnabled(member)) return
        if (resolveProviderFromGroup(group)) {
            AppLogger.info(
                TAG,
                "🔀RESOLVE group=$group active entry=$member provider disabled — re-resolved to entry=${_activeEntryId.value} model=${currentModel?.id}",
            )
            // Persist the new member so a reload does not snap back.
            _activeEntryId.value?.let { persistBinding("""{"type":"group","groupId":"$group","lastEntryId":"$it"}""") }
        } else {
            AppLogger.warning(
                TAG,
                "🔀RESOLVE group=$group active entry=$member provider disabled and group has no enabled member — falling back",
            )
            currentProvider = null
        }
    }

    override fun onCleared() {
        // A released chat is no longer on screen: an editor's hold (embedded or tools-only) ends with it. Before
        // super.onCleared(), which cancels viewModelScope: detach() still has the scope it may launch on (C6).
        if (editorHostRef != null) detach()
        removeSafeModeListener?.invoke()
        removeSafeModeListener = null
        super.onCleared()
        // A tool may have started a shell under the draft id before the first
        // send renamed the session, so both ids are terminated.
        ExecutionCoordinator.sessionDidTerminate(activeSessionId)
        if (activeSessionId != sessionId) ExecutionCoordinator.sessionDidTerminate(sessionId)
    }

    // ── Stored rows → UI / model (StoredChatDecoder, HistoryMessageDecoder) ──

    /** Rows as chat bubbles: tool results folded in, assistant turns merged. */
    internal fun List<MessageEntity>.toChatMessages(): List<ChatMessage> =
        StoredChatDecoder(
            mediaRoot = mediaStore.mediaBaseDir,
            fileUri = Uri::fromFile,
            parseFailedText = { errorClass, length ->
                context.getString(R.string.chat_message_parse_failed, errorClass, length)
            },
            warn = { Log.w(TAG, it) },
        ).decode(this)

    /** One row as model history, with pasted text and images restored. */
    internal fun MessageEntity.toLLMMessage(): LLMMessage =
        HistoryMessageDecoder(
            mediaRoot = mediaStore.mediaBaseDir,
            visionPlaceholder = { path -> visionPlaceholderFor(path) },
            warn = { AppLogger.warning(TAG, it) },
        ).decode(this)

    /** Persisted text without its `<user-attached-files>` inventory (display only). */
    internal fun stripAttachedFilesXml(text: String): String = ChatDisplayText.withoutAttachedFiles(text)

    // ── Tool-call text helpers (ToolInputJson, ToolTitles) ──────────────

    internal fun escapeJson(text: String): String = ToolInputJson.quote(text)

    /** String field [key] of tool input that may still be streaming. */
    internal fun extractPartialStringValue(key: String, json: String): String? = ToolInputJson.partialString(key, json)

    /** Pill title before the model's own tool_title arrives. */
    internal fun friendlyToolTitle(toolName: String): String = ToolTitles.title(toolName) { context.getString(it) }

    /** Tool arguments for the loop detector; malformed JSON gives an empty map. */
    internal fun parseToolParams(argsJson: String): Map<String, Any?> = ToolInputJson.params(argsJson)
}
