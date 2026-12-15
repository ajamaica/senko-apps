@file:Suppress("FINAL_SUPERTYPE", "OVERRIDING_FINAL_MEMBER")

package com.usesenko.app.ui.chat.engine

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import android.content.res.Configuration
import android.content.res.Resources
import android.util.DisplayMetrics
import com.usesenko.app.R
import com.usesenko.app.data.AutoCompactPrefs
import com.usesenko.app.data.db.ChatDao
import com.usesenko.app.data.db.ChatSessionEntity
import com.usesenko.app.data.db.CompactMarkerEntity
import com.usesenko.app.data.db.MessageEntity
import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.LLMResponse
import com.usesenko.app.data.model.LLMStreamChunk
import com.usesenko.app.data.model.ProviderConfig
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.data.repository.ProviderConfigStorageFixture
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.data.storage.MediaStore
import com.usesenko.app.provider.LLMProvider
import com.usesenko.app.service.SessionActivityTracker
import com.usesenko.app.testing.MemoryPreferences
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatVmHarness
import com.usesenko.app.ui.chat.InputAttachment
import com.usesenko.app.ui.chat.MemoryToolRecord
import com.usesenko.app.ui.chat.QueuedPrompt
import com.usesenko.app.ui.chat.StreamingDelta
import com.usesenko.app.ui.chat.checkContextBeforeSend
import com.usesenko.app.ui.chat.applyRequestImageBudget
import com.usesenko.app.ui.chat.buildSystemPrompt
import com.usesenko.app.ui.chat.cancelCompact
import com.usesenko.app.ui.chat.cancelCompactBeforeSend
import com.usesenko.app.ui.chat.compactAll
import com.usesenko.app.ui.chat.compactAndSendPending
import com.usesenko.app.ui.chat.compactBefore
import com.usesenko.app.ui.chat.compactSummaryWrappedText
import com.usesenko.app.ui.chat.dynamicMaxTokens
import com.usesenko.app.ui.chat.editorPromptFragment
import com.usesenko.app.ui.chat.effectiveAgentHistory
import com.usesenko.app.ui.chat.estimateContextTokens
import com.usesenko.app.ui.chat.inLoopContextCheck
import com.usesenko.app.ui.chat.offloadContextIfNeeded
import com.usesenko.app.ui.chat.revertCompact
import com.usesenko.app.ui.chat.runCompactNow
import com.usesenko.app.ui.chat.sanitizeAgentHistory
import com.usesenko.app.ui.chat.sendPendingWithoutCompacting
import com.usesenko.app.ui.chat.turnComposerPort
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import com.usesenko.app.ui.chat.compactSummarySystemPrompt
import com.usesenko.app.ui.chat.core.PauseBadgeStamp
import com.usesenko.app.ui.chat.runAgentLoop
import com.usesenko.app.ui.chat.systemPromptFor
import com.usesenko.app.sandbox.ShellScopeRegistry
import com.usesenko.app.ui.chat.engine.context.SystemPromptText
import java.io.File
import java.lang.reflect.Proxy
import java.util.Collections
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * Contract for the context estimate, the compaction thresholds, compaction
 * itself, the request history it leaves, the output budget and the system
 * prompt. Rule ids match docs/cleanroom/android/chat-context-compaction.md.
 */
class ChatContextContractTest {

    // ── Fixture ──────────────────────────────────────────────────────────

    private val main = ChatVmTestMain()
    private lateinit var root: File
    private lateinit var ctx: TestContext
    private val db = FakeDb()
    private val expectedUncaught = mutableListOf<String>()

    @Before fun setUp() {
        main.start()
        root = kotlin.io.path.createTempDirectory("chat-context").toFile()
        ctx = TestContext(root)
        AutoCompactPrefs.setEnabled(ctx, false)
    }

    @After fun tearDown() {
        try {
            assertEquals(expectedUncaught, main.finish().map { it.message })
        } finally {
            SessionActivityTracker.setInactive(SID)
            AutoCompactPrefs.setEnabled(ctx, false)
            root.deleteRecursively()
        }
    }

    /** Strings come back as `name`, or `name(arg,arg)` with format arguments, so tests read which message was chosen. */
    private class FakeResources : Resources(null as android.content.res.AssetManager?, null as DisplayMetrics?, null as Configuration?) {
        private fun name(type: Class<*>, id: Int): String =
            type.fields.firstOrNull { it.getInt(null) == id }?.name ?: "#$id"
        override fun getString(id: Int): String = name(R.string::class.java, id)
        override fun getString(id: Int, vararg formatArgs: Any?): String =
            name(R.string::class.java, id) + formatArgs.joinToString(",", "(", ")")
        override fun getQuantityString(id: Int, quantity: Int, vararg formatArgs: Any?): String =
            name(R.plurals::class.java, id) + "[$quantity]" + formatArgs.joinToString(",", "(", ")")
        override fun getQuantityString(id: Int, quantity: Int): String = name(R.plurals::class.java, id) + "[$quantity]"
        override fun getConfiguration(): Configuration = FakeConfiguration()
    }

    private class TestContext(private val root: File) : ContextWrapper(null) {
        val prefs = linkedMapOf<String, MemoryPreferences>()
        private val fakeResources = FakeResources()
        fun prefs(name: String): MemoryPreferences = synchronized(prefs) { prefs.getOrPut(name) { MemoryPreferences() } }
        override fun getCacheDir(): File = File(root, "cache").apply { mkdirs() }
        override fun getFilesDir(): File = File(root, "files").apply { mkdirs() }
        override fun getDataDir(): File = File(root, "data").apply { mkdirs() }
        override fun getSharedPreferences(name: String?, mode: Int): SharedPreferences = prefs(name ?: "")
        override fun getApplicationContext(): Context = this
        override fun getResources(): Resources = fakeResources
        @Suppress("OVERRIDING_FINAL_MEMBER")
        override fun getString(resId: Int): String = fakeResources.getString(resId)
        @Suppress("OVERRIDING_FINAL_MEMBER")
        override fun getString(resId: Int, vararg formatArgs: Any?): String = fakeResources.getString(resId, *formatArgs)
    }

    @Suppress("FINAL_SUPERTYPE")
    private class FakeLocales : android.os.LocaleList() {
        override fun get(index: Int): java.util.Locale = java.util.Locale.forLanguageTag("es-MX")
    }

    private class FakeConfiguration : Configuration() {
        override fun getLocales(): android.os.LocaleList = FakeLocales()
    }

    /** In-memory sessions, messages and compact_markers tables. */
    private class FakeDb {
        val sessions = linkedMapOf<String, ChatSessionEntity>()
        val rows = mutableListOf<MessageEntity>()
        val markers = mutableListOf<CompactMarkerEntity>()
        val log: MutableList<String> = Collections.synchronizedList(mutableListOf())
        @Volatile var failing: Set<String> = emptySet()

        val dao: ChatDao = Proxy.newProxyInstance(ChatDao::class.java.classLoader, arrayOf(ChatDao::class.java)) { _, method, raw ->
            val a = raw ?: emptyArray()
            if (method.name in failing) throw IllegalStateException("db failed: ${method.name}")
            synchronized(this) {
                when (method.name) {
                    "getSession" -> sessions[a[0]]
                    "insertSession" -> { val s = a[0] as ChatSessionEntity; sessions[s.id] = s; Unit }
                    "nextSortOrder" -> (rows.filter { it.sessionId == a[0] }.maxOfOrNull { it.sortOrder } ?: -1) + 1
                    "insertMessage" -> { val m = a[0] as MessageEntity; log += "insertMessage(${m.role})"; rows += m; Unit }
                    "touchSession" -> Unit
                    "updateLastMessage" -> Unit
                    "updateMessageParts" -> Unit
                    "updateSessionTitleAndCategory" -> Unit
                    "messageCountForSession" -> rows.count { it.sessionId == a[0] }
                    "loadMessagesPage" -> rows.filter { it.sessionId == a[0] }.sortedBy { it.sortOrder }.drop(a[1] as Int).take(a[2] as Int)
                    "loadMessages" -> { log += "loadMessages(${a[0]})"; rows.filter { it.sessionId == a[0] }.sortedBy { it.sortOrder } }
                    "tokenUsages" -> emptyList<String>()
                    "latestCompactMarker" -> { log += "latestCompactMarker(${a[0]})"; markers.filter { it.sessionId == a[0] }.maxByOrNull { it.createdAt } }
                    "insertCompactMarker" -> {
                        val m = a[0] as CompactMarkerEntity
                        log += "insertCompactMarker(v${m.version},lcm=${m.lastCompactedMessageId},count=${m.compactedCount})"
                        markers += m; Unit
                    }
                    "updateCompactMarker" -> Unit
                    "deleteCompactMarker" -> { log += "deleteCompactMarker(${a[0]})"; val n = markers.count { it.id == a[0] }; markers.removeAll { it.id == a[0] }; n }
                    "toString" -> "FakeChatDao"
                    "hashCode" -> 0
                    "equals" -> false
                    else -> error("unexpected ChatDao.${method.name}")
                }
            }
        } as ChatDao

        fun snapshot() = synchronized(log) { log.toList() }
    }

    /** One request a fake provider received. */
    private data class Request(
        val streamed: Boolean, val messages: List<LLMMessage>, val systemPrompt: String?, val maxTokens: Int,
        val temperature: Double?, val images: Int, val tools: Int, val thinking: ThinkingLevel,
    )

    /**
     * Scripted provider: [summaries] answers each non-streaming request in turn
     * (a Throwable is thrown), [streams] each streamed request.
     */
    private class FakeProvider(
        modelId: String = "fake-model",
        window: Int? = 200_000,
        maxOutput: Int? = null,
        val summaries: MutableList<Any> = mutableListOf(),
        /** When set, answers every non-streaming request instead of [summaries]. */
        val onSend: (suspend () -> String)? = null,
        val streams: (Int, List<Request>) -> List<LLMStreamChunk> = { _, _ -> error("no stream expected") },
    ) : LLMProvider {
        override val name = "fake"
        override var model = LLMModel(modelId, "Fake", "fake", contextWindow = window, maxOutputTokens = maxOutput)
        val requests: MutableList<Request> = Collections.synchronizedList(mutableListOf())
        private val streamCount = AtomicInteger(0)

        override suspend fun sendMessageClamped(
            messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int, temperature: Double?,
            imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>, thinkingLevel: ThinkingLevel,
        ): LLMResponse {
            requests += Request(false, messages, systemPrompt, maxTokens, temperature, imageParts.size, tools.size, thinkingLevel)
            onSend?.let { return LLMResponse(it(), "stop", null) }
            val next = synchronized(summaries) { if (summaries.isEmpty()) error("no summary scripted") else summaries.removeAt(0) }
            if (next is Throwable) throw next
            return LLMResponse(next as String, "stop", null)
        }

        override fun streamMessageClamped(
            messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int, temperature: Double?,
            imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>, thinkingLevel: ThinkingLevel,
        ): Flow<LLMStreamChunk> {
            requests += Request(true, messages, systemPrompt, maxTokens, temperature, imageParts.size, tools.size, thinkingLevel)
            return flowOf(*streams(streamCount.getAndIncrement(), requests.toList()).toTypedArray())
        }
    }

    private fun providers(config: ProviderConfig = ProviderConfig()): ProviderRepository {
        val storage = ProviderConfigStorageFixture()
        storage.seed(config)
        return ProviderRepository(ctx, MemoryPreferences(), storage.dao, false) { MemoryPreferences() }.also { it.ensureConfigLoaded() }
    }

    private fun vm(provider: FakeProvider? = FakeProvider(), window: Int? = 200_000): ChatViewModel {
        val vm = ChatVmHarness.allocate(ChatViewModel::class.java)
        val store = ChatVmHarness.allocate(MediaStore::class.java)
        ChatVmHarness.set(store, "mediaBaseDir", File(ctx.filesDir, "media"))
        ChatVmHarness.set(vm, "sessionId", SID)
        ChatVmHarness.set(vm, "realSessionId", SID)
        ChatVmHarness.set(vm, "isDraft", false)
        ChatVmHarness.set(vm, "context", ctx)
        ChatVmHarness.set(vm, "chatRepository", ChatRepository(db.dao))
        ChatVmHarness.set(vm, "providerRepository", providers())
        ChatVmHarness.set(vm, "mediaStore", store)
        ChatVmHarness.set(vm, "memoryRepository", null)
        ChatVmHarness.set(vm, "skillRepository", null)
        ChatVmHarness.set(vm, "mcpRepository", null)
        ChatVmHarness.set(vm, "_messages", MutableStateFlow<List<ChatMessage>>(emptyList()))
        ChatVmHarness.set(vm, "_isStreaming", MutableStateFlow(false))
        ChatVmHarness.set(vm, "_canResume", MutableStateFlow(false))
        ChatVmHarness.set(vm, "pauseBadgeStamp", PauseBadgeStamp())
        ChatVmHarness.set(vm, "_error", MutableStateFlow<String?>(null))
        ChatVmHarness.set(vm, "_promptQueue", MutableStateFlow<List<QueuedPrompt>>(emptyList()))
        ChatVmHarness.set(vm, "_streamingById", MutableStateFlow<Map<String, StreamingDelta>>(emptyMap()))
        ChatVmHarness.set(vm, "streamFlushStates", HashMap<String, ChatViewModel.StreamFlushState>())
        ChatVmHarness.set(vm, "agentHistory", mutableListOf<LLMMessage>())
        ChatVmHarness.set(vm, "toolLoopDetector", com.usesenko.app.agent.ToolLoopDetector())
        ChatVmHarness.set(vm, "_attachments", MutableStateFlow<List<InputAttachment>>(emptyList()))
        ChatVmHarness.set(vm, "_inputText", MutableStateFlow(""))
        ChatVmHarness.set(vm, "_pendingCaret", MutableStateFlow<Int?>(null))
        ChatVmHarness.set(vm, "_sessionTitle", MutableStateFlow("Fixed title"))
        ChatVmHarness.set(vm, "_sessionCategory", MutableStateFlow<String?>(null))
        ChatVmHarness.set(vm, "_memoryEnabled", MutableStateFlow(true))
        ChatVmHarness.set(vm, "recentNotes", com.usesenko.app.ui.chat.WarmPromptPart())
        ChatVmHarness.set(vm, "_thinkingLevel", MutableStateFlow(ThinkingLevel.OFF))
        ChatVmHarness.set(vm, "documentRef", null)
        ChatVmHarness.set(vm, "editorHostRef", null)
        ChatVmHarness.set(vm, "_selectedGroupId", MutableStateFlow<String?>(null))
        ChatVmHarness.set(vm, "_activeEntryId", MutableStateFlow<String?>(null))
        ChatVmHarness.set(vm, "currentProvider", provider)
        ChatVmHarness.set(vm, "currentModel", provider?.model?.copy(contextWindow = window) ?: window?.let { LLMModel("fake-model", "Fake", "fake", contextWindow = it) })
        ChatVmHarness.set(vm, "providerOverride", null)
        ChatVmHarness.set(vm, "_compactSummary", MutableStateFlow<String?>(null))
        ChatVmHarness.set(vm, "_cachedLatestMarker", null)
        ChatVmHarness.set(vm, "contextReading", null)
        ChatVmHarness.set(vm, "compactJob", null)
        ChatVmHarness.set(vm, "_isCompacting", MutableStateFlow(false))
        ChatVmHarness.set(vm, "_compactProgress", MutableStateFlow<ChatViewModel.CompactProgress?>(null))
        ChatVmHarness.set(vm, "compactCallsIssued", AtomicInteger(0))
        ChatVmHarness.set(vm, "_lastTurnContextTokens", MutableStateFlow(0))
        ChatVmHarness.set(vm, "requestOverheadTokens", 0)
        ChatVmHarness.set(vm, "maxInLoopCompactions", 3)
        ChatVmHarness.set(vm, "_requestBudgetEvent", MutableSharedFlow<com.usesenko.app.provider.ImageBudget.RequestBudgetPlan>(extraBufferCapacity = 4))
        ChatVmHarness.set(vm, "_imageBudgetEvent", MutableSharedFlow<com.usesenko.app.provider.ImageBudget.BudgetResult>(extraBufferCapacity = 4))
        ChatVmHarness.set(vm, "_showCompactBeforeSendPrompt", MutableStateFlow(false))
        ChatVmHarness.set(vm, "pendingSendTurn", null)
        ChatVmHarness.set(vm, "pendingTurnSourceNote", null)
        ChatVmHarness.set(vm, "pendingCardActionNotes", mutableListOf<String>())
        ChatVmHarness.set(vm, "_editingMessageId", MutableStateFlow<String?>(null))
        ChatVmHarness.set(vm, "_pastedTexts", MutableStateFlow<List<com.usesenko.app.ui.chat.PastedText>>(emptyList()))
        ChatVmHarness.set(vm, "_memoryToolRecords", MutableStateFlow<List<MemoryToolRecord>>(emptyList()))
        ChatVmHarness.set(vm, "_autoCompactEnabled", MutableStateFlow(false))
        ChatVmHarness.set(vm, "_forceScrollToBottom", MutableSharedFlow<Unit>(extraBufferCapacity = 4))
        ChatVmHarness.set(vm, "_stopStaleReadAloud", MutableSharedFlow<Unit>(extraBufferCapacity = 4))
        ChatVmHarness.set(vm, "_fallbackTrigger", MutableStateFlow(0))
        ChatVmHarness.set(vm, "BASH_MISSING_SENTINEL", 119)
        ChatVmHarness.set(vm, "historicalMessageIds", emptySet<String>())
        ChatVmHarness.set(vm, "_visibleMessageCap", MutableStateFlow(ChatViewModel.INITIAL_VISIBLE_MESSAGE_CAP))
        ChatVmHarness.set(vm, "_selectedToolDetailId", MutableStateFlow<String?>(null))
        ChatVmHarness.set(vm, "_autoRetryAttempt", MutableStateFlow(0))
        ChatVmHarness.set(vm, "_autoRetryCountdown", MutableStateFlow(0))
        ChatVmHarness.set(vm, "_modelName", MutableStateFlow(""))
        ChatVmHarness.set(vm, "sessionLoaded", MutableStateFlow(true))
        ChatVmHarness.set(vm, "_sessionSource", MutableStateFlow<String?>(null))
        ChatVmHarness.set(vm, "pendingSource", null)
        ChatVmHarness.set(vm, "nextPasteId", 1)
        ChatVmHarness.set(vm, "_availableGroups", MutableStateFlow<List<com.usesenko.app.data.model.ModelGroup>>(emptyList()))
        ChatVmHarness.set(vm, "_selectedGroupName", MutableStateFlow(""))
        ChatVmHarness.set(vm, "_providerName", MutableStateFlow(""))
        ChatVmHarness.set(vm, "sendParkedForContext", false)
        ChatVmHarness.set(vm, "runTrackingSkipped", false)
        ChatVmHarness.set(vm, "streamJob", null)
        ChatVmHarness.set(vm, "activeRunJournal", null)
        ChatVmHarness.set(vm, "titleGenerationAttempts", 0)
        ChatVmHarness.set(vm, "titleGenerationInFlight", false)
        ChatVmHarness.set(vm, "TITLE_MAX_ATTEMPTS", 3)
        ChatVmHarness.set(vm, "GROUP_CONTEXT_MAX", 30)
        ChatVmHarness.set(vm, "GROUP_NAME_MAX", 40)
        ChatVmHarness.set(vm, "GROUP_DESC_MAX", 100)
        ChatVmHarness.set(vm, "_browserTabPoolRef", null)
        ChatVmHarness.set(vm, "_showBrowserSheet", MutableStateFlow(false))
        ChatVmHarness.set(vm, "_showMemorySheet", MutableStateFlow(false))
        ChatVmHarness.set(vm, "_clearChatConfirmRequested", MutableStateFlow(false))
        ChatVmHarness.set(vm, "_hasInjectedShareContent", MutableStateFlow(false))
        ChatVmHarness.set(vm, "_enhancedCacheEnabled", MutableStateFlow(false))
        ChatVmHarness.set(vm, "_fastModeEnabled", MutableStateFlow(false))
        ChatVmHarness.set(vm, "_showSlashMenu", MutableStateFlow(false))
        ChatVmHarness.set(vm, "_slashFilter", MutableStateFlow(""))
        ChatVmHarness.set(vm, "_slashMenuSelectedIndex", MutableStateFlow(-1))
        ChatVmHarness.set(vm, "savedInputBeforeSlash", null)
        ChatVmHarness.set(vm, "_showMentionMenu", MutableStateFlow(false))
        ChatVmHarness.set(vm, "_mentionFilter", MutableStateFlow(""))
        ChatVmHarness.set(vm, "_mentionAnchor", MutableStateFlow(-1))
        ChatVmHarness.set(vm, "_mentionSelectedIndex", MutableStateFlow(-1))
        main.installScope(vm)
        return vm
    }

    private fun awaitUntil(what: String, condition: () -> Boolean) {
        val deadline = System.currentTimeMillis() + 5_000
        while (!condition()) {
            if (System.currentTimeMillis() > deadline) error("timed out waiting for $what; db log=${db.snapshot()}")
            Thread.sleep(5)
        }
    }

    private fun user(text: String, id: String? = null) =
        LLMMessage(role = LLMMessage.Role.USER, content = text, contentParts = listOf(AgentContentPart.Text(text)), dbMessageId = id)

    private fun assistant(text: String, id: String? = null) =
        LLMMessage(role = LLMMessage.Role.ASSISTANT, content = text, contentParts = listOf(AgentContentPart.Text(text)), dbMessageId = id)

    private fun storedRow(id: String, role: String, sort: Int, text: String) {
        db.rows += MessageEntity(
            id = id, sessionId = SID, role = role, sortOrder = sort, createdAt = sort * 10L,
            partsJson = JSONArray().put(JSONObject().put("type", "text").put("value", text)).toString(),
        )
    }

    private fun toolRound(callId: String, text: String) = listOf(
        LLMStreamChunk.Started,
        LLMStreamChunk.Text(text),
        LLMStreamChunk.ToolUseStart(callId, "file_read"),
        LLMStreamChunk.ToolCallComplete(callId, "file_read", JSONObject()),
        LLMStreamChunk.Finished("tool_use"),
    )

    private fun finalAnswer(text: String) = listOf(
        LLMStreamChunk.Started,
        LLMStreamChunk.Text(text),
        LLMStreamChunk.Finished("stop"),
    )

    // ── Helpers for the rules below ─────────────────────────────────────

    private fun use(id: String, name: String = "shell_execute", input: JSONObject = JSONObject()) =
        AgentContentPart.ToolUse(id, name, input)

    private fun result(id: String, content: String = "ok", name: String = "shell_execute") =
        AgentContentPart.ToolResult(id = id, name = name, content = content)

    private fun calls(id: String?, vararg parts: AgentContentPart) =
        LLMMessage(role = LLMMessage.Role.ASSISTANT, content = "", contentParts = parts.toList(), dbMessageId = id)

    private fun results(id: String?, vararg parts: AgentContentPart) =
        LLMMessage(role = LLMMessage.Role.USER, content = "", contentParts = parts.toList(), dbMessageId = id)

    private fun placeholder(id: String, name: String = "shell_execute") = AgentContentPart.ToolResult(
        id = id, name = name, content = "Tool execution was interrupted by an unexpected error.", isError = true,
    )

    private fun v2(lcm: String, summary: String = "SUM", createdAt: Long = 100) = CompactMarkerEntity(
        id = "prev", sessionId = SID, summary = summary, firstKeptSortOrder = Int.MAX_VALUE, compactedCount = 1,
        createdAt = createdAt, lastCompactedMessageId = lcm, version = 2,
    )

    private fun v1(firstKept: String? = null, boundary: String? = null, lcm: String? = null, summary: String = "SUM") = CompactMarkerEntity(
        id = "prev", sessionId = SID, summary = summary, firstKeptSortOrder = 3, compactedCount = 1, createdAt = 100,
        boundaryMessageId = boundary, firstKeptMessageId = firstKept, lastCompactedMessageId = lcm, version = 1,
    )

    private fun ChatViewModel.useMarker(marker: CompactMarkerEntity?, summary: String? = marker?.summary) {
        _cachedLatestMarker = marker
        _compactSummary.value = summary
    }

    /** Ten persisted entries q0 r0 … q4 r4 (ids u0 a0 … u4 a4), stored in the fake table too. */
    private fun ChatViewModel.seedTurns(turns: Int = 5, store: Boolean = true): List<LLMMessage> {
        for (t in 0 until turns) {
            agentHistory += user("q$t", "u$t")
            agentHistory += assistant("r$t", "a$t")
            if (store) {
                storedRow("u$t", "user", t * 2, "q$t")
                storedRow("a$t", "assistant", t * 2 + 1, "r$t")
            }
        }
        _messages.value = agentHistory.map { ChatMessage(id = it.dbMessageId!!, role = it.role.value, content = it.content) }
        return agentHistory.toList()
    }

    private fun wrapped(summary: String, continuing: Boolean) = compactSummaryWrappedText(summary, continuing)

    private fun summaryHead(summary: String) = LLMMessage(role = LLMMessage.Role.USER, content = wrapped(summary, false))

    /** Runs compactAll on Main the way the slash command does and waits until it settles. */
    private fun compact(vm: ChatViewModel, anchor: Int? = null, inLoop: Boolean = false): List<Boolean> {
        val finished = Collections.synchronizedList(mutableListOf<Boolean>())
        main.onMain { vm.compactAll(anchorIdxOverride = anchor, allowDuringProcessing = inLoop) { finished += it } }
        awaitUntil("compaction to settle") { finished.isNotEmpty() }
        main.flush()
        return finished.toList()
    }

    private fun infoRows(vm: ChatViewModel) = vm._messages.value.filter { it.role == "system" }.map { it.toolBlocks.single().content }

    private fun summaryRequests(p: FakeProvider) = p.requests.filter { !it.streamed }

    private fun specBlock(name: String): String {
        var dir: File? = File(System.getProperty("user.dir")).absoluteFile
        var spec: File? = null
        while (dir != null && spec == null) {
            File(dir, "docs/cleanroom/android/chat-context-compaction.md").takeIf { it.isFile }?.let { spec = it }
            dir = dir.parentFile
        }
        val lines = checkNotNull(spec) { "spec not found" }.readLines()
        val heading = lines.indexOf("#### $name")
        check(heading >= 0) { "no block $name in the spec" }
        val open = heading + 1
        check(lines[open].startsWith("~~~~")) { "block $name has no fence" }
        val close = (open + 1 until lines.size).first { lines[it] == "~~~~" }
        return lines.subList(open + 1, close).joinToString("\n")
    }

    // ── RF: review focus ────────────────────────────────────────────────

    @Test fun `RF1 runContinuesAfterMidRunCompaction`() {
        db.sessions[SID] = ChatSessionEntity(id = SID, title = "Fixed title", modelId = "fake-model", createdAt = 0, updatedAt = 0)
        storedRow("u1", "user", 0, "Edit the report")
        val provider = FakeProvider(
            window = 32_000,
            summaries = mutableListOf("Summary of the edits so far."),
        ) { index, seen ->
            // Tool rounds of about 4,000 tokens each until the compaction
            // request has been seen; then one more answer that ends the run.
            if (seen.none { !it.streamed }) toolRound("call_$index", "x".repeat(14_000)) else finalAnswer("All done.")
        }
        val vm = vm(provider, window = 32_000)
        vm.agentHistory += user("Edit the report", id = "u1")
        // The run's status line needs device locales; the run is tracked as an embedded one.
        ChatVmHarness.set(vm, "runTrackingSkipped", true)
        runBlocking(Dispatchers.IO) { vm.runAgentLoop(provider, "SYSTEM") }
        main.flush()

        val kinds = provider.requests.map { if (it.streamed) "stream" else "summary" }
        val firstSummary = kinds.indexOf("summary")
        assertTrue("a compaction request was sent: $kinds", firstSummary > 0)
        assertEquals("one summary request: $kinds", 1, kinds.count { it == "summary" })
        assertEquals("the run continued after the compaction: $kinds", "stream", kinds.getOrNull(firstSummary + 1))
        assertEquals("the run ended on the final answer: $kinds", "stream", kinds.last())
        assertEquals(compactSummarySystemPrompt(true), provider.requests[firstSummary].systemPrompt)
        assertEquals("All done.", vm._messages.value.last { it.role == "assistant" }.content)
        assertEquals(1, db.markers.size)
        // The request after the compaction carries the summary, framed as work in progress.
        val after = provider.requests[firstSummary + 1].messages
        assertTrue(after.any { it.role == LLMMessage.Role.USER && it.content == wrapped("Summary of the edits so far.", true) })
    }

    // ── W: thresholds before a send (checkContextBeforeSend) ────────────

    @Test fun `W1 compactThresholdPerWindow`() {
        val expected = linkedMapOf(32_000 to 24_803, 32_768 to 25_486, 64_000 to 53_248, 65_536 to 54_613, 200_000 to 170_496)
        for ((window, threshold) in expected) {
            val vm = vm(window = window)
            vm.requestOverheadTokens = threshold - 1
            assertEquals("window $window below", ChatViewModel.PreSendContextAction.PROCEED, vm.checkContextBeforeSend())
            vm.requestOverheadTokens = threshold
            assertEquals("window $window at", ChatViewModel.PreSendContextAction.ASK_USER, vm.checkContextBeforeSend())
        }
    }

    @Test fun `W2 autoCompactCompactsThenSends`() {
        val vm = vm(window = 200_000)
        vm.requestOverheadTokens = 170_496
        AutoCompactPrefs.setEnabled(ctx, true)
        assertEquals(ChatViewModel.PreSendContextAction.COMPACT_THEN_SEND, vm.checkContextBeforeSend())
        // The pre-send check never compacts by itself and never shows the dialog.
        assertEquals(emptyList<Request>(), (vm.currentProvider as FakeProvider).requests)
        assertEquals(false, vm.showCompactBeforeSendPrompt.value)
    }

    @Test fun `W3 unknownWindowProceeds`() {
        val vm = vm(provider = FakeProvider(), window = null)
        vm.currentModel = null
        vm.requestOverheadTokens = 5_000_000
        assertEquals(ChatViewModel.PreSendContextAction.PROCEED, vm.checkContextBeforeSend())
    }

    @Test fun `W4 cannotRelieveProceeds`() {
        val big = "a".repeat(100_000)
        val vm = vm(window = 200_000)
        for (t in 0 until 5) {
            vm.agentHistory += user(big, "u$t")
            vm.agentHistory += assistant(big, "a$t")
        }
        // The kept latest request (cut to 42,000 characters, about 12,000 tokens) and the
        // placeholder summary fit beside 150,000 tokens of prompt and tools, not beside 160,000.
        vm.requestOverheadTokens = 150_000
        assertEquals(ChatViewModel.PreSendContextAction.ASK_USER, vm.checkContextBeforeSend())
        vm.requestOverheadTokens = 160_000
        assertEquals(ChatViewModel.PreSendContextAction.PROCEED, vm.checkContextBeforeSend())
    }

    @Test fun `W5 providerReadingCorrectsEstimate`() {
        val vm = vm(window = 200_000)
        vm.requestOverheadTokens = 100_000
        vm.contextReading = com.usesenko.app.ui.chat.core.ContextMeasure.Reading(reported = 150_000, estimated = 80_000)
        assertEquals(ChatViewModel.PreSendContextAction.PROCEED, vm.checkContextBeforeSend())
        vm.contextReading = com.usesenko.app.ui.chat.core.ContextMeasure.Reading(reported = 151_000, estimated = 80_000)
        assertEquals(ChatViewModel.PreSendContextAction.ASK_USER, vm.checkContextBeforeSend())
    }

    @Test fun `W6 groupLimitCapsWindow`() {
        val vm = vm(window = 200_000)
        val group = com.usesenko.app.data.model.ModelGroup(id = "g", name = "Main", contextLimitTokens = 32_000)
        ChatVmHarness.set(vm, "providerRepository", providers(ProviderConfig(modelGroups = mutableListOf(group))))
        vm._selectedGroupId.value = "g"
        vm.requestOverheadTokens = 24_802
        assertEquals(ChatViewModel.PreSendContextAction.PROCEED, vm.checkContextBeforeSend())
        vm.requestOverheadTokens = 24_803
        assertEquals(ChatViewModel.PreSendContextAction.ASK_USER, vm.checkContextBeforeSend())
    }

    // ── E: the context estimate ─────────────────────────────────────────

    @Test fun `E1 historyEstimateCountsTextToolsImagesAndReasoning`() {
        val history = listOf(
            LLMMessage(role = LLMMessage.Role.USER, content = "c".repeat(35)),
            LLMMessage(
                role = LLMMessage.Role.ASSISTANT, content = "ignored when parts exist",
                contentParts = listOf(AgentContentPart.Text("t".repeat(7)), use("u1", input = JSONObject().put("k", "v"))),
                reasoningContent = "r".repeat(35),
            ),
            LLMMessage(
                role = LLMMessage.Role.USER, content = "", reasoningContent = "not counted on a user message",
                contentParts = listOf(
                    AgentContentPart.ToolResult(id = "u1", name = "x", content = "o".repeat(14), imageData = ByteArray(3)),
                    AgentContentPart.ImageData(data = ByteArray(2), mimeType = "image/png"),
                ),
            ),
        )
        // (35 + 7 + 9 + 14) chars / 3.5 = 18, two images at 100 each, reasoning 35 / 3.5 = 10.
        assertEquals(18 + 200 + 10, com.usesenko.app.ui.chat.estimateHistoryTokens(history) { 100 })
    }

    @Test fun `E2 contextEstimateIsCompactedViewPlusOverhead`() {
        val vm = vm(window = null)
        vm.currentModel = null
        vm.agentHistory += user("x".repeat(70), "u0")
        vm.agentHistory += assistant("y".repeat(35), "a0")
        vm.agentHistory += user("z".repeat(35), "u1")
        // An orphaned call: the request gets a placeholder result, the estimate does not count it.
        vm.agentHistory += calls(null, use("orphan"))
        vm.agentHistory += user("w".repeat(7), null)
        vm.requestOverheadTokens = 1_000
        // (70 + 35 + 35 + 2 + 7) characters / 3.5 = 42.
        assertEquals(1_042, vm.estimateContextTokens())
        // Under a v1 marker that keeps from u1: the summary head stands in for u0 and a0.
        vm.useMarker(v1(firstKept = "u1"))
        val head = wrapped("SUM", false).length
        assertEquals(((head + 35 + 2 + 7) / 3.5).toInt() + 1_000, vm.estimateContextTokens())
    }

    // ── H: the request history (effectiveAgentHistory) ──────────────────

    @Test fun `H1 noMarkerSendsACopyOfTheHistory`() {
        val vm = vm()
        val history = vm.seedTurns(2, store = false)
        val sent = vm.effectiveAgentHistory()
        assertEquals(history, sent)
        vm.agentHistory.clear()
        assertEquals("a copy, not the live list", 4, sent.size)
    }

    @Test fun `H2 blankSummarySendsFullHistory`() {
        val vm = vm()
        val history = vm.seedTurns(3, store = false)
        vm.useMarker(v2("a1"), summary = "  ")
        assertEquals(history, vm.effectiveAgentHistory())
        vm.useMarker(null, summary = "SUM")
        assertEquals(history, vm.effectiveAgentHistory())
    }

    @Test fun `H3 v2LeadSummaryAndTail`() {
        val vm = vm(window = null)
        vm.currentModel = null
        val h = vm.seedTurns(5, store = false)
        vm.agentHistory[9] = vm.agentHistory[9].copy(dbMessageId = null)
        vm.useMarker(v2("a3"))
        val w = wrapped("SUM", false)
        val u4 = h[8].copy(content = w + "\n\nq4", contentParts = listOf(AgentContentPart.Text(w), AgentContentPart.Text("q4")))
        // Three user turns up to the anchor (q1..r3), then the summary inside q4, then r4.
        assertEquals(listOf(h[2], h[3], h[4], h[5], h[6], h[7], u4, vm.agentHistory[9]), vm.effectiveAgentHistory())
    }

    @Test fun `H4 v2NoUserAfterAnchorEndsOnSummary`() {
        val vm = vm(window = null)
        vm.currentModel = null
        val h = vm.seedTurns(2, store = false)
        vm.useMarker(v2("a1"))
        val ending = LLMMessage(role = LLMMessage.Role.USER, content = wrapped("SUM", true))
        assertEquals(h + ending, vm.effectiveAgentHistory())
    }

    @Test fun `H5 v2UnknownAnchorSendsFullHistory`() {
        val vm = vm(window = null)
        val h = vm.seedTurns(2, store = false)
        vm.useMarker(v2("gone"))
        assertEquals(h, vm.effectiveAgentHistory())
    }

    @Test fun `H6 v2AnchorIsLastOccurrence`() {
        val vm = vm(window = null)
        vm.currentModel = null
        vm.agentHistory += user("q0", "u0")
        vm.agentHistory += assistant("r0", "dup")
        vm.agentHistory += user("q1", "u1")
        vm.agentHistory += assistant("r1", "dup")
        vm.useMarker(v2("dup"))
        val h = vm.agentHistory.toList()
        assertEquals(h + LLMMessage(role = LLMMessage.Role.USER, content = wrapped("SUM", true)), vm.effectiveAgentHistory())
    }

    @Test fun `H7 v2LeadDropsLargeResultsWithTheirCalls`() {
        val vm = vm(window = null)
        vm.currentModel = null
        val bigCall = use("big")
        val smallCall = use("small")
        vm.agentHistory += user("q0", "u0")
        vm.agentHistory += calls("a0", bigCall)
        vm.agentHistory += results("t0", result("big", "b".repeat(1_001)))
        vm.agentHistory += calls("a1", AgentContentPart.Text("note"), smallCall)
        vm.agentHistory += results("t1", result("small", "s".repeat(1_000)))
        vm.agentHistory += assistant("done", "a2")
        vm.useMarker(v2("a2"))
        val h = vm.agentHistory.toList()
        // The 1,001-character result and its call go; both messages they emptied go too.
        assertEquals(
            listOf(h[0], h[3], h[4], h[5], LLMMessage(role = LLMMessage.Role.USER, content = wrapped("SUM", true))),
            vm.effectiveAgentHistory(),
        )
    }

    @Test fun `H8 v2LeadWithinWindowBudget`() {
        val vm = vm(window = 32_000)
        vm.agentHistory += user("q0", "u0")
        vm.agentHistory += assistant("x".repeat(14_000), "a0")
        vm.agentHistory += user("q1", "u1")
        vm.agentHistory += assistant("y".repeat(7_000), "a1")
        vm.useMarker(v2("a1"))
        val h = vm.agentHistory.toList()
        // 32K: the lead may take 4,000 tokens; the latest turn (2,000) fits, the one before (4,000) does not.
        assertEquals(listOf(h[2], h[3], LLMMessage(role = LLMMessage.Role.USER, content = wrapped("SUM", true))), vm.effectiveAgentHistory())
    }

    @Test fun `H9 v2OversizedLatestRequestIsCut`() {
        val vm = vm(window = 32_000)
        vm.agentHistory += user("z".repeat(30_000), "u0")
        vm.agentHistory += assistant("ok", "a0")
        vm.useMarker(v2("a0"))
        val h = vm.agentHistory.toList()
        val cut = com.usesenko.app.ui.chat.core.CompactLead.cuttingText(h[0], 7_000)
        assertEquals(listOf(cut, h[1], LLMMessage(role = LLMMessage.Role.USER, content = wrapped("SUM", true))), vm.effectiveAgentHistory())
    }

    @Test fun `H10 v1FirstKeptOrBoundary`() {
        val vm = vm()
        val h = vm.seedTurns(3, store = false)
        vm.useMarker(v1(firstKept = "u1"))
        assertEquals(listOf(summaryHead("SUM")) + h.drop(2), vm.effectiveAgentHistory())
        vm.useMarker(v1(firstKept = "", boundary = "u2"))
        assertEquals(listOf(summaryHead("SUM")) + h.drop(4), vm.effectiveAgentHistory())
        // An id that is no longer there: the whole history.
        vm.useMarker(v1(firstKept = "gone", lcm = "a0"))
        assertEquals(h, vm.effectiveAgentHistory())
    }

    @Test fun `H11 v1LastCompactedOnly`() {
        val vm = vm()
        val h = vm.seedTurns(3, store = false)
        vm.useMarker(v1(lcm = "a0"))
        assertEquals(listOf(summaryHead("SUM")) + h.drop(2), vm.effectiveAgentHistory())
        vm.useMarker(v1(lcm = "gone"))
        assertEquals(listOf(summaryHead("SUM")) + h, vm.effectiveAgentHistory())
        vm.useMarker(v1())
        assertEquals(listOf(summaryHead("SUM")) + h, vm.effectiveAgentHistory())
    }

    @Test fun `H12 orphanRepairOnTheRequest`() {
        val vm = vm()
        val keepCall = use("pair")
        vm.agentHistory += user("q0", "u0")
        vm.agentHistory += results("t0", result("lost"))                 // result without its call
        vm.agentHistory += calls("a0", AgentContentPart.Text("thinking"), use("unanswered"), keepCall)
        vm.agentHistory += results("t1", result("pair"))
        vm.agentHistory += user("q1", "u1")
        vm.agentHistory += calls("a1", use("in-flight"))                 // trailing calls are not orphans
        val h = vm.agentHistory.toList()
        assertEquals(
            listOf(h[0], h[2], results(null, placeholder("unanswered")).copy(dbMessageId = null), h[3], h[4], h[5]),
            vm.effectiveAgentHistory(),
        )
        // Nothing to repair: the same content.
        vm.agentHistory.clear()
        vm.agentHistory += listOf(h[0], h[4])
        assertEquals(listOf(h[0], h[4]), vm.effectiveAgentHistory())
    }

    // ── S: sanitizeAgentHistory (in place, before every model call) ─────

    @Test fun `S1 missingResultsJoinTheNextResultMessage`() {
        val vm = vm()
        vm.agentHistory += user("q", "u0")
        vm.agentHistory += calls("a0", use("one"), use("two", name = "file_read"))
        vm.agentHistory += results("t0", result("one"))
        vm.sanitizeAgentHistory()
        assertEquals(results("t0", result("one"), placeholder("two", "file_read")), vm.agentHistory[2])
        assertEquals(3, vm.agentHistory.size)
    }

    @Test fun `S2 missingResultsGetTheirOwnMessage`() {
        val vm = vm()
        vm.agentHistory += user("q", "u0")
        vm.agentHistory += calls("a0", use("one"))
        vm.agentHistory += user("next", "u1")
        vm.sanitizeAgentHistory()
        assertEquals(listOf("u0", "a0", null, "u1"), vm.agentHistory.map { it.dbMessageId })
        assertEquals(results(null, placeholder("one")), vm.agentHistory[2])
    }

    @Test fun `S3 orphanResultsAndEmptyUserMessagesRemoved`() {
        val vm = vm()
        vm.agentHistory += user("q", "u0")
        vm.agentHistory += results("t0", result("lost"))
        vm.agentHistory += results("t1", result("lost2"), AgentContentPart.Text("kept"))
        vm.agentHistory += LLMMessage(role = LLMMessage.Role.USER, content = "  ", dbMessageId = "blank")
        vm.agentHistory += LLMMessage(role = LLMMessage.Role.ASSISTANT, content = "", contentParts = listOf(result("lost3")), dbMessageId = "a1")
        vm.sanitizeAgentHistory()
        assertEquals(
            listOf(vm.agentHistory[0].dbMessageId, "t1", "a1"),
            vm.agentHistory.map { it.dbMessageId },
        )
        assertEquals(listOf(AgentContentPart.Text("kept")), vm.agentHistory[1].contentParts)
        assertEquals("results in an assistant message stay", 1, vm.agentHistory[2].contentParts.size)
    }

    // ── I: request image budget (applyRequestImageBudget) ───────────────

    @Test fun `I1 withinBudgetIsUntouched`() {
        val vm = vm()
        val messages = listOf(
            user("q"),
            LLMMessage(role = LLMMessage.Role.USER, content = "", contentParts = listOf(AgentContentPart.ImageData(ByteArray(10), "image/png"))),
        )
        assertTrue(vm.applyRequestImageBudget(messages) === messages)
        val noImages = listOf(user("q"))
        assertTrue(vm.applyRequestImageBudget(noImages) === noImages)
    }

    @Test fun `I2 oldestImagesElidedOverBudget`() {
        val vm = vm()
        val mb5 = 5 * 1024 * 1024
        val images = (0 until 6).map { i -> AgentContentPart.ImageData(ByteArray(mb5) { i.toByte() }, "image/png", "/var/senko/attachments/i$i.png") }
        val oldResult = AgentContentPart.ToolResult(id = "r", name = "read_image", content = "seen", imageData = ByteArray(mb5), imageLinuxPath = "/var/senko/attachments/r.jpg")
        val messages = listOf(
            LLMMessage(role = LLMMessage.Role.USER, content = "", contentParts = listOf(oldResult)),
        ) + images.map { LLMMessage(role = LLMMessage.Role.USER, content = "", contentParts = listOf(it)) }
        val (out, event) = runBlocking {
            val next = async(Dispatchers.Unconfined) { vm._requestBudgetEvent.first() }
            val sent = vm.applyRequestImageBudget(messages)
            sent to next.await()
        }
        // Newest first: five 5 MB images fit the 25 MB budget; the two oldest parts go.
        assertEquals(
            AgentContentPart.ToolResult(
                id = "r", name = "read_image", imageLinuxPath = "/var/senko/attachments/r.jpg",
                content = "seen\n[image elided to fit 25MB request budget. Original at /var/senko/attachments/r.jpg — re-fetch with `read_image /var/senko/attachments/r.jpg` if you need to see it.]",
            ),
            out[0].contentParts.single(),
        )
        assertEquals(
            AgentContentPart.Text("[image elided to fit 25MB request budget. Original at /var/senko/attachments/i0.png — re-fetch with `read_image /var/senko/attachments/i0.png` if you need to see it.]"),
            out[1].contentParts.single(),
        )
        assertTrue((2..6).all { out[it].contentParts.single() === messages[it].contentParts.single() })
        assertEquals(2 to 7, event.droppedCount to event.totalCount)
        assertTrue("the input list is not changed", messages[0].contentParts.single() === oldResult)
    }

    @Test fun `I3 unaddressableImageSpilledToDisk`() {
        val vm = vm()
        val mb5 = 5 * 1024 * 1024
        val bytes = ByteArray(mb5) { 7 }
        val old = AgentContentPart.ToolResult(id = "r", name = "read_image", content = "", imageData = bytes)
        val newer = (0 until 5).map { LLMMessage(role = LLMMessage.Role.USER, content = "", contentParts = listOf(AgentContentPart.ImageData(ByteArray(mb5), "image/png", "/p$it.png"))) }
        val out = vm.applyRequestImageBudget(listOf(LLMMessage(role = LLMMessage.Role.USER, content = "", contentParts = listOf(old))) + newer)
        val sha = java.security.MessageDigest.getInstance("SHA-1").digest(bytes).joinToString("") { "%02x".format(it) }
        val path = "/var/senko/attachments/spillover/$sha.jpg"
        assertEquals(
            "[image elided to fit 25MB request budget. Original at $path — re-fetch with `read_image $path` if you need to see it.]",
            (out[0].contentParts.single() as AgentContentPart.ToolResult).content,
        )
        assertTrue(File(ctx.filesDir, "senko-sessions/$SID/attachments/spillover/$sha.jpg").isFile)
    }

    // ── M: output budget (dynamicMaxTokens) ─────────────────────────────

    @Test fun `M1 noModelUsesProviderDefault`() {
        val provider = FakeProvider()
        val vm = vm(provider)
        vm.currentModel = null
        assertEquals(16_384, vm.dynamicMaxTokens(provider))
    }

    @Test fun `M2 budgetPerWindow`() {
        val p32 = FakeProvider(window = 32_768)
        val vm32 = vm(p32, window = 32_768)
        // The reported prompt of the last call when it is larger than the estimate.
        assertEquals(13_388, vm32.dynamicMaxTokens(p32, 17_227))
        // The estimate when it is larger than the report.
        vm32.requestOverheadTokens = 20_000
        assertEquals(10_268, vm32.dynamicMaxTokens(p32, 17_227))
        // Never under 1,024.
        vm32.requestOverheadTokens = 31_000
        assertEquals(1_024, vm32.dynamicMaxTokens(p32))

        val p64 = FakeProvider(window = 65_536)
        val vm64 = vm(p64, window = 65_536)
        vm64.requestOverheadTokens = 50_000
        assertEquals(9_286, vm64.dynamicMaxTokens(p64))

        val p200 = FakeProvider(window = 200_000, maxOutput = 64_000)
        val vm200 = vm(p200, window = 200_000)
        vm200.requestOverheadTokens = 100_000
        assertEquals(64_000, vm200.dynamicMaxTokens(p200))
        vm200.requestOverheadTokens = 150_000
        assertEquals(31_250, vm200.dynamicMaxTokens(p200))
    }

    @Test fun `M3 capAndWindowComeFromTheModel`() {
        val provider = FakeProvider(window = 200_000)
        val vm = vm(provider, window = 200_000)
        vm.currentModel = LLMModel("fake-model", "Fake", "fake", contextWindow = 200_000, maxOutputTokens = 500_000)
        assertEquals("never over 128,000", 128_000, vm.dynamicMaxTokens(provider))
        // The group's context limit is not applied here (known bug 3).
        val group = com.usesenko.app.data.model.ModelGroup(id = "g", name = "Main", contextLimitTokens = 32_000)
        ChatVmHarness.set(vm, "providerRepository", providers(ProviderConfig(modelGroups = mutableListOf(group))))
        vm._selectedGroupId.value = "g"
        vm.requestOverheadTokens = 30_000
        assertEquals(128_000, vm.dynamicMaxTokens(provider))
    }

    // ── O: context offload (offloadContextIfNeeded) ─────────────────────

    private val stubPattern = Regex("""\[CONTEXT OFFLOADED] Content \(~\d+ tokens, (\d+) bytes\) saved to: (\S*)\nUse file_read tool to retrieve if needed\.""")

    private fun ChatViewModel.offloadFixture(): List<LLMMessage> {
        agentHistory += user("q", "u0")
        agentHistory += calls("a0", use("c1", "shell_execute"))
        agentHistory += results("t0", result("c1", "abc ".repeat(20_000)))
        agentHistory += calls("a1", use("c2", "shell_execute"))
        agentHistory += results("t1", result("c2", "abc ".repeat(200)))
        agentHistory += results("t2", result("c3", "short"))
        // The last four are never offloaded.
        agentHistory += calls("a2", use("c4", "shell_execute"))
        agentHistory += results("t3", result("c4", "abc ".repeat(20_000)))
        agentHistory += assistant("r", "a3")
        agentHistory += user("q2", "u1")
        return agentHistory.toList()
    }

    @Test fun `O1 belowThresholdOrUnknownWindowDoesNothing`() {
        val vm = vm(window = 32_000)
        val before = vm.offloadFixture()
        vm.offloadContextIfNeeded(contextWindow = 32_000, lastContextTokens = 19_802)
        assertEquals(before, vm.agentHistory)
        vm.offloadContextIfNeeded(contextWindow = 0, lastContextTokens = 900_000)
        assertEquals(before, vm.agentHistory)
    }

    @Test fun `O2 largestOlderResultsOffloadedUntilTarget`() {
        val vm = vm(window = 32_000)
        val before = vm.offloadFixture()
        // 32K: offload from 19,803, down to 14,803.
        vm.offloadContextIfNeeded(contextWindow = 32_000, lastContextTokens = 19_803)
        val stub = (vm.agentHistory[2].contentParts.single() as AgentContentPart.ToolResult).content
        val m = checkNotNull(stubPattern.matchEntire(stub)) { stub }
        assertEquals("80000", m.groupValues[1])
        assertEquals("/var/senko/offloads/tools/shell_execute_c1.txt", m.groupValues[2])
        assertEquals("abc ".repeat(20_000), File(ctx.filesDir, "senko-sessions/$SID/offloads/tools/shell_execute_c1.txt").readText())
        assertEquals("one is enough to reach the target", before.filterIndexed { i, _ -> i != 2 }, vm.agentHistory.filterIndexed { i, _ -> i != 2 })
    }

    @Test fun `O3 forceOffloadsEveryCandidate`() {
        val vm = vm(window = 32_000)
        val before = vm.offloadFixture()
        vm.agentHistory[5] = results("t2", result("c3", "${com.usesenko.app.data.ContextOffload.OFFLOADED_PREFIX} earlier"))
        vm.offloadContextIfNeeded(contextWindow = 0, lastContextTokens = 0, force = true)
        val r1 = (vm.agentHistory[2].contentParts.single() as AgentContentPart.ToolResult).content
        val r2 = (vm.agentHistory[4].contentParts.single() as AgentContentPart.ToolResult).content
        assertTrue(r1, stubPattern.matches(r1))
        assertTrue(r2, stubPattern.matches(r2))
        assertEquals("already offloaded", "${com.usesenko.app.data.ContextOffload.OFFLOADED_PREFIX} earlier", (vm.agentHistory[5].contentParts.single() as AgentContentPart.ToolResult).content)
        assertEquals("protected tail", before.subList(6, 10), vm.agentHistory.subList(6, 10))
    }

    @Test fun `O4 fileWriteInputsAndBareImages`() {
        val vm = vm(window = 32_000)
        val write = use("w1", "file_write", JSONObject().put("path", "/var/senko/workspace/a.txt").put("content", "d".repeat(501)))
        val edit = use("w2", "file_edit", JSONObject().put("content", "e".repeat(500)))
        vm.agentHistory += user("q", "u0")
        vm.agentHistory += calls("a0", write, edit)
        vm.agentHistory += results("t0", result("w1"), result("w2"))
        vm.agentHistory += LLMMessage(role = LLMMessage.Role.USER, content = "", contentParts = listOf(AgentContentPart.Text("see"), AgentContentPart.ImageData(ByteArray(1_025), "image/png")))
        repeat(4) { vm.agentHistory += assistant("pad$it", "p$it") }
        vm.offloadContextIfNeeded(contextWindow = 32_000, lastContextTokens = 0, force = true)
        val newWrite = vm.agentHistory[1].contentParts[0] as AgentContentPart.ToolUse
        assertEquals("/var/senko/workspace/a.txt", newWrite.input.getString("path"))
        val ws = checkNotNull(stubPattern.matchEntire(newWrite.input.getString("content")))
        assertEquals("501", ws.groupValues[1])
        assertEquals("/var/senko/offloads/tools/file_write_w1.txt", ws.groupValues[2])
        assertTrue("the original input object is not changed", write.input.getString("content").length == 501)
        assertEquals("500 characters stay", "e".repeat(500), (vm.agentHistory[1].contentParts[1] as AgentContentPart.ToolUse).input.getString("content"))
        val image = vm.agentHistory[3].contentParts[1] as AgentContentPart.Text
        val im = checkNotNull(stubPattern.matchEntire(image.text)) { image.text }
        assertEquals("1025", im.groupValues[1])
        assertEquals("/var/senko/offloads/tools/image_img3_1.png", im.groupValues[2])
    }

    @Test fun `O5 underMarkerOnlyCarriedEntries`() {
        val vm = vm(window = 32_000)
        vm.offloadFixture()
        // A v1 marker keeping from t1: entries before it are not sent, so they are not candidates.
        vm.useMarker(v1(firstKept = "t1"))
        vm.offloadContextIfNeeded(contextWindow = 32_000, lastContextTokens = 0, force = true)
        assertEquals("abc ".repeat(20_000), (vm.agentHistory[2].contentParts.single() as AgentContentPart.ToolResult).content)
        assertTrue(stubPattern.matches((vm.agentHistory[4].contentParts.single() as AgentContentPart.ToolResult).content))
    }

    // ── C: compaction (compactAll and its entry points) ─────────────────

    @Test fun `C1 refusals`() {
        fun refused(setup: (ChatViewModel) -> Unit): Pair<List<Boolean>, List<String>> {
            val vm = vm()
            vm.seedTurns(2)
            vm._messages.value = emptyList()
            setup(vm)
            val finished = mutableListOf<Boolean>()
            main.onMain { vm.compactAll { finished += it } }
            assertEquals(emptyList<Request>(), (vm.currentProvider as? FakeProvider)?.requests ?: emptyList<Request>())
            return finished to vm._messages.value.map { "${it.role}:${it.toolBlocks.single().toolName}:${it.toolBlocks.single().content}" }
        }
        assertEquals(listOf(false) to listOf("system:compact:chat_compact_blocked_streaming"), refused { it._isStreaming.value = true; it._isCompacting.value = true })
        assertEquals(listOf(false) to listOf("system:compact:chat_compact_already_running"), refused { it._isCompacting.value = true; it.currentProvider = null })
        assertEquals(listOf(false) to listOf("system:compact:chat_compact_no_provider"), refused { it.currentProvider = null; it.agentHistory.clear() })
        assertEquals(listOf(false) to listOf("system:compact:chat_compact_session_empty"), refused { it.agentHistory.clear() })
        assertEquals(listOf(false) to listOf("system:compact:chat_compact_no_persisted_messages"), refused { vm -> vm.agentHistory.replaceAll { it.copy(dbMessageId = "") } })
        assertEquals(listOf(false) to listOf("system:compact:chat_compact_already_compacted"), refused { it.useMarker(v2("a1")) })
    }

    @Test fun `C2 rangeIsUpToLastPersistedEntry`() {
        val provider = FakeProvider(summaries = mutableListOf("S"))
        val vm = vm(provider)
        val h = vm.seedTurns(3)
        vm.agentHistory += user("live", null)
        assertEquals(listOf(true), compact(vm))
        val req = summaryRequests(provider).single()
        assertEquals(com.usesenko.app.ui.chat.compactSummaryUserMessage(com.usesenko.app.ui.chat.formatTranscriptForSummary(h), false), req.messages.single().content)
        assertEquals(listOf("insertCompactMarker(v2,lcm=a2,count=6)"), db.snapshot().filter { it.startsWith("insert") })
    }

    @Test fun `C3 rangeStartsAfterPreviousMarker`() {
        fun request(marker: CompactMarkerEntity): String {
            db.markers.clear(); db.rows.clear(); db.log.clear()
            val provider = FakeProvider(summaries = mutableListOf("S"))
            val vm = vm(provider)
            vm.seedTurns(3)
            vm.useMarker(marker, summary = "OLD")
            compact(vm)
            return summaryRequests(provider).single().messages.single().content
        }
        fun expected(vm: List<LLMMessage>, from: Int) = com.usesenko.app.ui.chat.compactSummaryUserMessage(
            "Previous context summary:\nOLD\n\nNew conversation to merge:\n" + com.usesenko.app.ui.chat.formatTranscriptForSummary(vm.drop(from)), false,
        )
        val h = listOf(user("q0", "u0"), assistant("r0", "a0"), user("q1", "u1"), assistant("r1", "a1"), user("q2", "u2"), assistant("r2", "a2"))
        assertEquals("v2: after its anchor", expected(h, 2), request(v2("a0")))
        assertEquals("v1: from its first kept entry", expected(h, 2), request(v1(firstKept = "u1")))
        assertEquals("v1: boundary when no first kept", expected(h, 4), request(v1(boundary = "u2")))
        assertEquals("unknown id: from the start", expected(h, 0), request(v2("gone")))
    }

    @Test fun `C4 summaryRequestShape`() {
        val provider = FakeProvider(window = 32_000, summaries = mutableListOf("S"))
        val vm = vm(provider, window = 32_000)
        val h = vm.seedTurns(1)
        compact(vm)
        val req = summaryRequests(provider).single()
        assertEquals(
            Request(
                streamed = false,
                messages = listOf(LLMMessage(role = LLMMessage.Role.USER, content = com.usesenko.app.ui.chat.compactSummaryUserMessage(com.usesenko.app.ui.chat.formatTranscriptForSummary(h), false))),
                systemPrompt = compactSummarySystemPrompt(false), maxTokens = 4_000, temperature = null, images = 0, tools = 0, thinking = ThinkingLevel.OFF,
            ),
            req,
        )
        assertEquals("the stream path is not used", 1, provider.requests.size)
    }

    @Test fun `C5 markerAndStateAfterSuccess`() {
        val seen = mutableListOf<String>()
        lateinit var chat: ChatViewModel
        val provider = FakeProvider(onSend = {
            val p = chat.compactProgress.value!!
            seen += "compacting=${chat.isCompacting.value} depth=${p.depth} calls=${p.callsIssued}/${p.callBudget} timeout=${p.timeoutSeconds}"
            "  The summary.  "
        })
        chat = vm(null)
        val vm = chat
        vm.currentProvider = provider
        vm.seedTurns(2)
        vm._lastTurnContextTokens.value = 9_000
        assertEquals(listOf(true), compact(vm))
        assertEquals(listOf("compacting=true depth=0 calls=1/6 timeout=90"), seen)
        val m = db.markers.single()
        assertEquals(
            listOf(SID, "The summary.", Int.MAX_VALUE, 4, null, null, null, "a1", 2),
            listOf(m.sessionId, m.summary, m.firstKeptSortOrder, m.compactedCount, m.uiBoundarySortOrder, m.boundaryMessageId, m.firstKeptMessageId, m.lastCompactedMessageId, m.version),
        )
        assertTrue(vm._cachedLatestMarker === m)
        assertEquals("The summary.", vm.compactSummary.value)
        assertEquals(0, vm.lastTurnContextTokens.value)
        assertEquals(false, vm.isCompacting.value)
        assertEquals(null, vm.compactProgress.value)
    }

    @Test fun `C6 anchorVerifiedAgainstStore`() {
        val provider = FakeProvider(summaries = mutableListOf("S", "S"))
        val vm = vm(provider)
        vm.seedTurns(2)
        db.rows.removeAll { it.id == "a1" }
        compact(vm)
        assertEquals("walked back to the last stored entry", "u1", db.markers.single().lastCompactedMessageId)
        assertEquals("the range was not changed", 4, db.markers.single().compactedCount)

        // A store that cannot be read: the in-memory anchor is trusted.
        db.markers.clear()
        val vm2 = vm(FakeProvider(summaries = mutableListOf("S")))
        vm2.seedTurns(2, store = false)
        db.failing = setOf("loadMessages")
        compact(vm2)
        assertEquals("a1", db.markers.single().lastCompactedMessageId)

        // Nothing in memory is stored: no marker.
        db.failing = emptySet()
        db.markers.clear(); db.rows.clear()
        storedRow("other", "user", 0, "x")
        val vm3 = vm(FakeProvider(summaries = mutableListOf("S")))
        vm3.seedTurns(1, store = false)
        assertEquals(listOf(false), compact(vm3))
        assertEquals(emptyList<CompactMarkerEntity>(), db.markers)
        assertEquals(listOf("chat_compact_failed_no_anchor"), infoRows(vm3))
    }

    @Test fun `C7 listGrayedAndDividerAdded`() {
        val provider = FakeProvider(summaries = mutableListOf("S"))
        val vm = vm(provider)
        vm.seedTurns(2)
        vm.agentHistory += user("live", null)
        val oldDivider = ChatMessage(id = "d0", role = "system", content = "", toolBlocks = listOf(com.usesenko.app.ui.chat.AssistantBlock(id = "d0", kind = "info", toolName = "compact", content = "old")))
        val notice = ChatMessage(id = "n0", role = "system", content = "", toolBlocks = listOf(com.usesenko.app.ui.chat.AssistantBlock(id = "n0", kind = "info", toolName = "info", content = "notice")))
        vm._messages.value = listOf(oldDivider) + vm._messages.value.take(2) + notice + vm._messages.value.drop(2) + ChatMessage(id = "live", role = "user", content = "live")
        compact(vm)
        assertEquals(
            listOf("u0:gray", "a0:gray", "n0:live", "u1:gray", "a1:gray", "live:live"),
            vm._messages.value.dropLast(1).map { "${it.id}:${if (it.isCompactedHistory) "gray" else "live"}" },
        )
        val divider = vm._messages.value.last()
        assertEquals(listOf("system", "compact", "chat_compact_messages_compacted[4](4)", "S"), listOf(divider.role, divider.toolBlocks.single().toolName, divider.toolBlocks.single().content, divider.toolBlocks.single().toolArgs))

        // The anchor row not on screen: every row is grayed and counted.
        val vm2 = vm(FakeProvider(summaries = mutableListOf("S")))
        vm2.seedTurns(2)
        vm2._messages.value = listOf(ChatMessage(id = "x", role = "user", content = "x"), ChatMessage(id = "y", role = "assistant", content = "y"))
        compact(vm2)
        assertEquals(listOf(true, true), vm2._messages.value.dropLast(1).map { it.isCompactedHistory })
        assertEquals("chat_compact_messages_compacted[2](2)", vm2._messages.value.last().toolBlocks.single().content)
    }

    @Test fun `C8 emptySummaryWritesNothing`() {
        val provider = FakeProvider(summaries = mutableListOf("   "))
        val vm = vm(provider)
        vm.seedTurns(1)
        vm._messages.value = emptyList()
        assertEquals(listOf(false), compact(vm))
        assertEquals(emptyList<CompactMarkerEntity>(), db.markers)
        assertEquals(listOf("chat_compact_no_output"), infoRows(vm))
        assertEquals(null, vm.compactSummary.value)
    }

    @Test fun `C9 failureShownNotSplitWhenSizeIsNotTheCause`() {
        val provider = FakeProvider(summaries = mutableListOf(com.usesenko.app.data.model.LLMError.RateLimited()))
        val vm = vm(provider)
        vm.seedTurns(2)
        vm._messages.value = emptyList()
        assertEquals(listOf(false), compact(vm))
        assertEquals(1, summaryRequests(provider).size)
        assertEquals(listOf("chat_compact_failed(Rate limited — please try again later)"), infoRows(vm))
        assertEquals(false, vm.isCompacting.value)
    }

    @Test fun `C10 splitIntoHalvesOnOtherErrors`() {
        val provider = FakeProvider(summaries = mutableListOf(IllegalStateException("too long"), "A", "B"))
        val vm = vm(provider)
        val h = vm.seedTurns(2)
        vm.useMarker(null, summary = "OLD")
        compact(vm)
        val sent = summaryRequests(provider).map { it.messages.single().content }
        assertEquals(
            listOf(
                com.usesenko.app.ui.chat.compactSummaryUserMessage("Previous context summary:\nOLD\n\nNew conversation to merge:\n" + com.usesenko.app.ui.chat.formatTranscriptForSummary(h), false),
                com.usesenko.app.ui.chat.compactSummaryUserMessage("Previous context summary:\nOLD\n\nNew conversation to merge:\n" + com.usesenko.app.ui.chat.formatTranscriptForSummary(h.take(2)), false),
                com.usesenko.app.ui.chat.compactSummaryUserMessage(com.usesenko.app.ui.chat.formatTranscriptForSummary(h.drop(2)), false),
            ),
            sent,
        )
        assertEquals("A\n\nB", db.markers.single().summary)
        // Each level of splitting halves the output budget (8,192 → 4,096).
        assertEquals(listOf(8_192, 4_096, 4_096), summaryRequests(provider).map { it.maxTokens })
    }

    @Test fun `C11 callBudgetOfSix`() {
        val fail = { IllegalStateException("too long") }
        val provider = FakeProvider(summaries = mutableListOf(fail(), fail(), fail(), "1", "2", "3", "never"))
        val vm = vm(provider)
        vm.seedTurns(4)
        vm._messages.value = emptyList()
        assertEquals(listOf(false), compact(vm))
        assertEquals(6, summaryRequests(provider).size)
        assertEquals(listOf("chat_compact_failed(compaction exceeded its budget of 6 model calls)"), infoRows(vm))

        // A split that could not be finished within the budget is not started.
        db.markers.clear()
        val p2 = FakeProvider(summaries = mutableListOf(fail(), fail(), "1", "2", IllegalStateException("second half")))
        val vm2 = vm(p2)
        vm2.seedTurns(4)
        vm2._messages.value = emptyList()
        compact(vm2)
        assertEquals(5, summaryRequests(p2).size)
        assertEquals(listOf("chat_compact_failed(second half)"), infoRows(vm2))
    }

    @Test fun `C12 depthCapOfThree`() {
        val provider = FakeProvider(summaries = MutableList(10) { IllegalStateException("too long") })
        val vm = vm(provider)
        vm.seedTurns(8)
        vm._messages.value = emptyList()
        compact(vm)
        // 16 entries: depth 0 (16), 1 (8), 2 (4), 3 (2) — no split below depth 3.
        assertEquals(4, summaryRequests(provider).size)
    }

    @Test fun `C13 timeoutMessageReportsTheBudget`() {
        val timeout = runBlocking {
            try { kotlinx.coroutines.withTimeout(1) { kotlinx.coroutines.delay(1_000) }; null } catch (e: kotlinx.coroutines.TimeoutCancellationException) { e }
        }
        val provider = FakeProvider(summaries = mutableListOf(timeout!!))
        val vm = vm(provider)
        vm.seedTurns(1)
        vm._messages.value = emptyList()
        assertEquals(listOf(false), compact(vm))
        assertEquals(listOf("chat_compact_timed_out[1](90,1)"), infoRows(vm))
        assertEquals(false, vm.isCompacting.value)
    }

    @Test fun `C14 cancelByUser`() {
        val entered = java.util.concurrent.CountDownLatch(1)
        val provider = FakeProvider(onSend = { entered.countDown(); kotlinx.coroutines.awaitCancellation() })
        val vm = vm(provider)
        vm.seedTurns(1)
        vm._messages.value = emptyList()
        main.onMain { vm.cancelCompact() }       // nothing running: no-op
        assertEquals(emptyList<String>(), infoRows(vm))
        val finished = Collections.synchronizedList(mutableListOf<Boolean>())
        main.onMain { vm.compactAll { finished += it } }
        entered.await(5, java.util.concurrent.TimeUnit.SECONDS)
        main.onMain { vm.cancelCompact() }
        awaitUntil("cancelled compaction") { finished.isNotEmpty() && !vm.isCompacting.value }
        main.flush()
        assertEquals(listOf(false), finished.toList())
        assertEquals(listOf("chat_compact_cancelled"), infoRows(vm))
        assertEquals(null, vm.compactProgress.value)
    }

    @Test fun `C15 cancellationThrownByCalleeIsSilent`() {
        val provider = FakeProvider(summaries = mutableListOf(java.util.concurrent.CancellationException("dropped")))
        val vm = vm(provider)
        vm.seedTurns(1)
        vm._messages.value = emptyList()
        assertEquals(listOf(false), compact(vm))
        assertEquals(emptyList<String>(), infoRows(vm))
        assertEquals(false, vm.isCompacting.value)
    }

    @Test fun `C16 markerWriteFailureStillCompacts`() {
        val provider = FakeProvider(summaries = mutableListOf("S"))
        val vm = vm(provider)
        vm.seedTurns(1)
        db.failing = setOf("insertCompactMarker")
        assertEquals(listOf(true), compact(vm))
        assertEquals("S", vm.compactSummary.value)
        assertEquals("a0", vm._cachedLatestMarker?.lastCompactedMessageId)
        assertEquals("chat_compact_messages_compacted[2](2)", infoRows(vm).last())
    }

    @Test fun `C17 compactBeforeAnchorsAtTheMessage`() {
        val provider = FakeProvider(summaries = mutableListOf("S", "S"))
        val vm = vm(provider)
        val h = vm.seedTurns(3)
        main.onMain { vm.compactBefore("u1", includesBoundary = true) }
        awaitUntil("compaction") { db.markers.size == 1 && !vm.isCompacting.value }
        main.flush()
        assertEquals("u1", db.markers.single().lastCompactedMessageId)
        assertEquals(com.usesenko.app.ui.chat.compactSummaryUserMessage(com.usesenko.app.ui.chat.formatTranscriptForSummary(h.take(3)), false), summaryRequests(provider)[0].messages.single().content)

        // An id that is not in the history compacts everything.
        db.markers.clear()
        val p2 = FakeProvider(summaries = mutableListOf("S"))
        val vm2 = vm(p2)
        vm2.seedTurns(3)
        main.onMain { vm2.compactBefore("nope") }
        awaitUntil("compaction") { db.markers.size == 1 && !vm2.isCompacting.value }
        main.flush()
        assertEquals("a2", db.markers.single().lastCompactedMessageId)

        // runCompactNow is the whole-history compaction.
        db.markers.clear()
        val vm3 = vm(FakeProvider(summaries = mutableListOf("S")))
        vm3.seedTurns(2)
        main.onMain { vm3.runCompactNow() }
        awaitUntil("compaction") { db.markers.size == 1 && !vm3.isCompacting.value }
        main.flush()
        assertEquals("a1", db.markers.single().lastCompactedMessageId)
    }

    @Test fun `C18 revertCompact`() {
        fun refused(setup: (ChatViewModel) -> Unit): List<String> {
            val vm = vm()
            setup(vm)
            main.onMain { vm.revertCompact() }
            main.flush()
            return infoRows(vm)
        }
        assertEquals(listOf("chat_compact_revert_blocked_streaming"), refused { it._isStreaming.value = true; it._isCompacting.value = true })
        assertEquals(listOf("chat_compact_revert_blocked_compacting"), refused { it._isCompacting.value = true })
        assertEquals(listOf("chat_compact_revert_nothing"), refused { })
        // A marker the store does not have.
        val vm0 = vm()
        vm0.useMarker(v2("a0"))
        main.onMain { vm0.revertCompact() }
        awaitUntil("revert") { infoRows(vm0).isNotEmpty() }
        assertEquals(listOf("chat_compact_revert_failed_marker"), infoRows(vm0))
        assertTrue(vm0._cachedLatestMarker != null)

        db.log.clear()
        db.sessions[SID] = ChatSessionEntity(id = SID, title = "Fixed title", modelId = "fake-model", createdAt = 0, updatedAt = 0)
        val older = v2("a0", summary = "OLDER", createdAt = 50).copy(id = "older")
        val latest = v2("a1", summary = "LATEST", createdAt = 100).copy(id = "latest")
        db.markers += listOf(older, latest)
        val vm = vm()
        vm.seedTurns(2)
        vm.useMarker(latest)
        vm._lastTurnContextTokens.value = 5_000
        vm._messages.value = vm._messages.value + ChatMessage(id = "d", role = "system", content = "", toolBlocks = listOf(com.usesenko.app.ui.chat.AssistantBlock(id = "d", kind = "info", toolName = "compact", content = "old")))
        main.onMain { vm.revertCompact() }
        awaitUntil("revert") { vm._cachedLatestMarker?.id == "older" }
        main.flush()
        assertEquals(listOf("deleteCompactMarker(latest)", "latestCompactMarker($SID)"), db.snapshot().filter { it.startsWith("delete") || it.startsWith("latest") }.take(2))
        assertEquals("OLDER", vm.compactSummary.value)
        assertEquals(0, vm.lastTurnContextTokens.value)
    }

    // ── P: the compact-before-send dialog ───────────────────────────────

    private fun ChatViewModel.park(text: String, sourceNote: String? = null) {
        _inputText.value = text
        pendingTurnSourceNote = sourceNote
        pendingSendTurn = com.usesenko.app.ui.chat.parkChatTurn(text, turnComposerPort())
        _showCompactBeforeSendPrompt.value = true
    }

    @Test fun `P1 compactAndSendPending`() {
        val provider = FakeProvider(summaries = mutableListOf("S"))
        val vm = vm(provider)
        vm.seedTurns(1)
        // A blank parked turn: the send that follows the compaction returns at once.
        vm.park("")
        main.onMain { vm.compactAndSendPending(alsoEnableAutoCompact = true) }
        assertEquals(false, vm.showCompactBeforeSendPrompt.value)
        assertEquals(null, vm.pendingSendTurn)
        assertEquals(true, AutoCompactPrefs.isEnabled())
        assertEquals(true, vm._autoCompactEnabled.value)
        awaitUntil("compaction") { db.markers.size == 1 && !vm.isCompacting.value }
        main.flush()
        // Known bug 5: the pre-send compaction asks for a mid-run summary.
        assertEquals(compactSummarySystemPrompt(true), summaryRequests(provider).single().systemPrompt)

        // Nothing parked: only the dialog closes.
        val vm2 = vm()
        vm2._showCompactBeforeSendPrompt.value = true
        main.onMain { vm2.compactAndSendPending() }
        main.flush()
        assertEquals(false, vm2.showCompactBeforeSendPrompt.value)
        assertEquals(emptyList<Request>(), (vm2.currentProvider as FakeProvider).requests)
    }

    @Test fun `P2 sendPendingWithoutCompacting`() {
        val provider = FakeProvider()
        val vm = vm(provider)
        vm.park("")
        main.onMain { vm.sendPendingWithoutCompacting() }
        main.flush()
        assertEquals(false, vm.showCompactBeforeSendPrompt.value)
        assertEquals(null, vm.pendingSendTurn)
        assertEquals(emptyList<Request>(), provider.requests)
    }

    @Test fun `P3 cancelCompactBeforeSendRestoresComposer`() {
        val vm = vm()
        vm.park("hello there")
        assertEquals("", vm._inputText.value)
        main.onMain { vm.cancelCompactBeforeSend() }
        assertEquals("hello there", vm._inputText.value)
        assertEquals(false, vm.showCompactBeforeSendPrompt.value)
        assertEquals(null, vm.pendingSendTurn)

        // A turn a wait restored (it carries a source note) leaves the composer alone.
        val vm2 = vm()
        vm2.park("resumed", sourceNote = "wait finished")
        vm2._inputText.value = "typed since"
        main.onMain { vm2.cancelCompactBeforeSend() }
        assertEquals("typed since", vm2._inputText.value)
        assertEquals(null, vm2.pendingSendTurn)
    }

    // ── L: the guard between agent iterations (inLoopContextCheck) ──────

    private fun inLoop(vm: ChatViewModel, soFar: Int = 0, force: Boolean = false, rejectedAgain: Boolean = false, cannotRelieve: Boolean = false) =
        runBlocking(Dispatchers.IO) { vm.inLoopContextCheck(soFar, force, rejectedAgain, cannotRelieve) }.also { main.flush() }

    /** u0 "hello" and a 100,000-character reply: 28,572 tokens, over the 32K line. */
    private fun ChatViewModel.overLine() {
        agentHistory += user("hello", "u0")
        agentHistory += assistant("x".repeat(100_000), "a0")
        storedRow("u0", "user", 0, "hello")
        storedRow("a0", "assistant", 1, "x")
    }

    @Test fun `L1 underThresholdProceeds`() {
        val provider = FakeProvider(window = 32_000)
        val vm = vm(provider, window = 32_000)
        vm.agentHistory += user("hello", "u0")
        assertEquals(ChatViewModel.InLoopContextAction.PROCEED, inLoop(vm))
        assertEquals(emptyList<Request>(), provider.requests)
        assertEquals(emptyList<String>(), infoRows(vm))
    }

    @Test fun `L2 overThresholdCompactsMidRun`() {
        lateinit var chat: ChatViewModel
        val shown = mutableListOf<List<String>>()
        val provider = FakeProvider(window = 32_000, onSend = { shown += infoRows(chat); "Short summary." })
        val vm = vm(provider, window = 32_000)
        chat = vm
        vm.overLine()
        vm._lastTurnContextTokens.value = 30_000
        assertEquals(ChatViewModel.InLoopContextAction.COMPACTED, inLoop(vm))
        // The notice is up while the summary is written; the compaction's divider then replaces it.
        assertEquals(listOf(listOf("chat_context_filling_up(28572,32000)")), shown)
        assertEquals(listOf("chat_compact_messages_compacted[0](0)"), infoRows(vm))
        val req = summaryRequests(provider).single()
        assertEquals(compactSummarySystemPrompt(true), req.systemPrompt)
        assertEquals(
            com.usesenko.app.ui.chat.compactSummaryUserMessage(com.usesenko.app.ui.chat.formatTranscriptForSummary(vm.agentHistory, 3), true),
            req.messages.single().content,
        )
        assertEquals(0, vm.lastTurnContextTokens.value)
    }

    @Test fun `L3 stillOverAfterCompactionIsTheFloor`() {
        val provider = FakeProvider(window = 32_000, summaries = mutableListOf("s".repeat(100_000)))
        val vm = vm(provider, window = 32_000)
        vm.overLine()
        assertEquals(ChatViewModel.InLoopContextAction.COMPACTED_AT_FLOOR, inLoop(vm))
    }

    @Test fun `L4 providerRejectionGetsOneCompaction`() {
        lateinit var chat: ChatViewModel
        val shown = mutableListOf<List<String>>()
        val provider = FakeProvider(window = 32_000, onSend = { shown += infoRows(chat); "s".repeat(100_000) })
        val vm = vm(provider, window = 32_000)
        chat = vm
        vm.agentHistory += user("hello", "u0")
        storedRow("u0", "user", 0, "hello")
        // Forced: not measured, and no check of what is left afterwards.
        assertEquals(ChatViewModel.InLoopContextAction.COMPACTED, inLoop(vm, force = true))
        assertEquals(listOf(listOf("chat_compact_auto_continue")), shown)
        // Forced with nothing left to fold: stop.
        assertEquals(ChatViewModel.InLoopContextAction.STOP, inLoop(vm, force = true))
        // Rejected again after the rescue: stop without compacting.
        val before = provider.requests.size
        assertEquals(ChatViewModel.InLoopContextAction.STOP, inLoop(vm, force = true, rejectedAgain = true))
        assertEquals(before, provider.requests.size)
    }

    @Test fun `L5 sendAsIsWithoutCompacting`() {
        val provider = FakeProvider(window = 32_000)
        val vm = vm(provider, window = 32_000)
        vm.overLine()
        assertEquals("an earlier compaction could not relieve it", ChatViewModel.InLoopContextAction.PROCEED, inLoop(vm, cannotRelieve = true))
        assertEquals("three compactions since the last tool round", ChatViewModel.InLoopContextAction.PROCEED, inLoop(vm, soFar = 3))
        vm.requestOverheadTokens = 24_803
        assertEquals("prompt and tools alone reach the line", ChatViewModel.InLoopContextAction.CANNOT_RELIEVE, inLoop(vm))
        assertEquals(emptyList<Request>(), provider.requests)
        assertEquals(emptyList<String>(), infoRows(vm))
    }

    @Test fun `L6 nothingFoldedCannotRelieve`() {
        val provider = FakeProvider(window = 32_000, summaries = mutableListOf(""))
        val vm = vm(provider, window = 32_000)
        vm.overLine()
        assertEquals(ChatViewModel.InLoopContextAction.CANNOT_RELIEVE, inLoop(vm))
        assertEquals(listOf("chat_context_filling_up(28572,32000)", "chat_compact_no_output"), infoRows(vm))
    }

    @Test fun `L7 cancellingTheRunCancelsTheCompaction`() {
        val entered = java.util.concurrent.CountDownLatch(1)
        val provider = FakeProvider(window = 32_000, onSend = { entered.countDown(); kotlinx.coroutines.awaitCancellation() })
        val vm = vm(provider, window = 32_000)
        vm.overLine()
        val run = kotlinx.coroutines.CoroutineScope(Dispatchers.IO).launch { vm.inLoopContextCheck(0) }
        entered.await(5, java.util.concurrent.TimeUnit.SECONDS)
        run.cancel()
        awaitUntil("compaction cancelled") { !vm.isCompacting.value }
        main.flush()
        assertEquals(listOf("chat_context_filling_up(28572,32000)", "chat_compact_cancelled"), infoRows(vm))
        assertEquals(emptyList<CompactMarkerEntity>(), db.markers)
    }

    // ── Found in the behaviour review ──────────────────────────────────

    @Test fun `O7 writeCallSizedByItsWholeInput`() {
        val vm = vm(window = 32_000)
        val write = use("w1", "file_write", JSONObject().put("path", "/var/senko/workspace/a.txt").put("content", "d".repeat(600)))
        vm.agentHistory += user("q", "u0")
        vm.agentHistory += calls("a0", write)
        vm.agentHistory += results("t0", result("w1"))
        repeat(4) { vm.agentHistory += assistant("pad$it", "p$it") }
        vm.offloadContextIfNeeded(contextWindow = 32_000, lastContextTokens = 0, force = true)
        val stub = (vm.agentHistory[1].contentParts.single() as AgentContentPart.ToolUse).input.getString("content")
        // A call's size is its name plus its whole input (path included), each counted on its own, plus 4.
        val tokens = com.usesenko.app.data.BPETokenizer.countTokens("file_write") +
            com.usesenko.app.data.BPETokenizer.countTokens(write.input.toString()) + 4
        assertTrue(stub, stub.startsWith("${com.usesenko.app.data.ContextOffload.OFFLOADED_PREFIX} Content (~$tokens tokens, 600 bytes)"))
    }

    @Test fun `C22 progressShownBeforeCompactAllReturns`() {
        val release = java.util.concurrent.CountDownLatch(1)
        val provider = FakeProvider(onSend = { kotlinx.coroutines.withContext(Dispatchers.IO) { release.await(5, java.util.concurrent.TimeUnit.SECONDS) }; "S" })
        val vm = vm(provider)
        vm.seedTurns(1)
        vm.compactCallsIssued.set(4)
        val seen = main.onMain {
            vm.compactAll()
            listOf(vm.compactProgress.value?.callBudget, vm.compactProgress.value?.timeoutSeconds, vm.compactCallsIssued.get() in setOf(0, 1))
        }
        release.countDown()
        awaitUntil("compaction") { !vm.isCompacting.value && db.markers.isNotEmpty() }
        main.flush()
        // The progress and the reset call count are in place when compactAll returns, before the job runs.
        assertEquals(listOf<Any?>(6, 90, true), seen)
    }

    @Test fun `C23 storeCheckedAfterTheSummary`() {
        storedRow("other", "user", 0, "x")
        val provider = FakeProvider(summaries = mutableListOf("S"))
        val vm = vm(provider)
        vm.seedTurns(1, store = false)
        vm._messages.value = emptyList()
        assertEquals(listOf(false), compact(vm))
        // The summary is asked for first; the stored ids are checked afterwards.
        assertEquals(1, summaryRequests(provider).size)
        assertEquals(listOf("chat_compact_failed_no_anchor"), infoRows(vm))

        // A blank summary is reported before the store is looked at.
        val p2 = FakeProvider(summaries = mutableListOf(" "))
        val vm2 = vm(p2)
        vm2.seedTurns(1, store = false)
        vm2._messages.value = emptyList()
        compact(vm2)
        assertEquals(listOf("chat_compact_no_output"), infoRows(vm2))
    }

    /**
     * Pins the deliberate deviation D12 (spec C14): a compaction job cancelled
     * before it starts still runs its cleanup. The old code left the chat stuck
     * on "compacting" here, so this test passes on the rewrite only.
     */
    @Test fun `C24 cleanupRunsWhenCancelledBeforeStart deliberateDeviation`() {
        val provider = FakeProvider(summaries = mutableListOf("S"))
        val vm = vm(provider)
        vm.seedTurns(1)
        // Every IO worker is held, so the compaction job is queued and cannot start.
        val gate = java.util.concurrent.CountDownLatch(1)
        val holders = (0 until 256).map {
            kotlinx.coroutines.CoroutineScope(Dispatchers.IO).launch { gate.await(10, java.util.concurrent.TimeUnit.SECONDS) }
        }
        val finished = Collections.synchronizedList(mutableListOf<Boolean>())
        try {
            main.onMain {
                vm.compactAll { finished += it }
                vm.compactJob!!.cancel()
            }
        } finally {
            gate.countDown()
        }
        awaitUntil("cleanup after an immediate cancel") { finished.isNotEmpty() && !vm.isCompacting.value && vm.compactProgress.value == null }
        runBlocking { holders.forEach { it.join() } }
        main.flush()
        Thread.sleep(50)
        assertEquals(listOf(false), finished.toList())
        assertEquals(false, vm.isCompacting.value)
        assertEquals(null, vm.compactProgress.value)
    }

    // ── Y: the system prompt ────────────────────────────────────────────

    @Test fun `Y1 composeOrderAndRuntimeContext`() {
        assertEquals(
            "BASE\n\nS\n\nM\n\nE\n\nRuntime context:\n- Current date: 2026-11-24 (America/Mexico_City)\n- Device language: es-MX\n- senko-model-use models available: 4",
            com.usesenko.app.ui.chat.composeSystemPrompt("BASE", listOf("S", null, "M", null, "E"), "2026-11-24", "America/Mexico_City", "es-MX", 4),
        )
    }

    /** The spec's prompt; with [code], `senko-code`'s and `senko-machines`'s lines after the Images lines (Code's flag on, not a Code conversation). */
    private fun expectedPrompt(memoryOn: Boolean, fragments: List<String>, code: Boolean = com.usesenko.app.code.core.CodeFeature.isEnabled): String {
        val images = "contents save back automatically in the batch.\n"
        val base = specBlock("FS-PROMPT-BASE")
            .replace("⟦MEMORY_TOOL_BULLETS⟧", if (memoryOn) specBlock("FS-PROMPT-MEMORY-TOOLS-ON") else "")
            .replace("⟦MEMORY_SECTION⟧", specBlock(if (memoryOn) "FS-PROMPT-MEMORY-ON" else "FS-PROMPT-MEMORY-OFF"))
            .let { if (code) it.replace(images, images + SystemPromptText.codePromptLine(true) + SystemPromptText.machinesPromptLine(true)) else it }
        return com.usesenko.app.ui.chat.composeSystemPrompt(
            com.usesenko.app.agent.SystemPromptBuilder.identitySection(ctx) + base, fragments,
            java.time.LocalDate.now().toString(), java.util.TimeZone.getDefault().id, "es-MX", 0,
        )
    }

    @Test fun `Y2 promptWithMemoryOn`() {
        val dir = File(root, "memory").apply { mkdirs() }
        File(dir, "GLOBAL.md").writeText("Prefers metric units.")
        File(dir, java.time.LocalDate.now().toString() + ".md").writeText("Worked on the report.")
        val memory = com.usesenko.app.data.repository.MemoryRepository(dir)
        val vm = vm()
        ChatVmHarness.set(vm, "memoryRepository", memory)
        vm.documentRef = com.usesenko.app.ui.editor.host.DocumentRef(kind = "document", id = "doc-1", name = "Plan")
        val fragments = listOf(memory.loadGlobalMemoryFragment()!!, memory.loadRecentDailyMemoryFragment()!!, vm.editorPromptFragment()!!)
        assertEquals(expectedPrompt(true, fragments), vm.buildSystemPrompt())
    }

    @Test fun `Y3 promptWithMemoryOff`() {
        val dir = File(root, "memory").apply { mkdirs() }
        File(dir, "GLOBAL.md").writeText("Prefers metric units.")
        val vm = vm()
        ChatVmHarness.set(vm, "memoryRepository", com.usesenko.app.data.repository.MemoryRepository(dir))
        vm._memoryEnabled.value = false
        assertEquals(expectedPrompt(false, emptyList()), vm.buildSystemPrompt())
    }

    /** A Code conversation (stored kind `code`) is never offered senko-code, which its shell refuses; other chats are, while Code is on. */
    @Test fun `Y4 codeConversationPromptHasNoSenkoCode`() {
        val ordinary = vm()
        assertEquals(com.usesenko.app.code.core.CodeFeature.isEnabled, ordinary.buildSystemPrompt()!!.contains("senko-code"))
        val code = vm()
        code.documentRef = com.usesenko.app.ui.editor.host.DocumentRef(kind = "code", id = "3f6c2a8e-0b1d-4c55-9a7e-2d4f8b6c1e90", name = "senko")
        val prompt = code.buildSystemPrompt()!!
        assertFalse(prompt, prompt.contains("senko-code"))
        assertFalse("nor of the main chat's machines tool", prompt.contains("senko-machines"))
        // The spec's prompt with no memory text at all (final S1), closed by the Code memory line.
        val base = specBlock("FS-PROMPT-BASE").replace("⟦MEMORY_TOOL_BULLETS⟧", "").replace("⟦MEMORY_SECTION⟧", "")
        val expected = com.usesenko.app.ui.chat.composeSystemPrompt(
            com.usesenko.app.agent.SystemPromptBuilder.identitySection(ctx) + base, listOf(code.editorPromptFragment()!!),
            java.time.LocalDate.now().toString(), java.util.TimeZone.getDefault().id, "es-MX", 0,
        ) + SystemPromptText.CODE_MEMORY_STATUS
        assertEquals(expected, prompt)
    }

    /**
     * Phase 3 final S1: a Code conversation's prompt (stored kind `code`, or a store that can't answer) carries no memory,
     * skills or MCP notes and ends with the one Code memory line; an ordinary chat's prompt is today's, memory on or off.
     * iOS twin: CodeFinalFixTests.testCodeConversationPromptCarriesNoMemory.
     */
    @Test fun `Y5 codeConversationPromptCarriesNoMemory`() = runBlocking {
        val dir = File(root, "memory").apply { mkdirs() }
        File(dir, "GLOBAL.md").writeText("Prefers metric units. Y5-GLOBAL")
        File(dir, java.time.LocalDate.now().toString() + ".md").writeText("Worked on the report. Y5-DAILY")
        val memory = com.usesenko.app.data.repository.MemoryRepository(dir)
        val codeLine = "\n\nMemory is not available in this conversation."
        fun vmFor(id: String) = vm().also {
            ChatVmHarness.set(it, "sessionId", id)
            ChatVmHarness.set(it, "realSessionId", id)
            ChatVmHarness.set(it, "memoryRepository", memory)
        }
        val saved = com.usesenko.app.sandbox.ExecutionCoordinator.storedConversationOwnsShell
        try {
            // An ordinary chat: the store says it isn't Code; its prompt is the one buildSystemPrompt makes today.
            com.usesenko.app.sandbox.ExecutionCoordinator.storedConversationOwnsShell = { null }
            val ordinaryVm = vmFor("y5-ordinary-${java.util.UUID.randomUUID()}")
            val ordinary = ordinaryVm.systemPromptFor(FakeProvider())!!
            assertTrue(ordinary.contains("Y5-GLOBAL") && ordinary.contains("Y5-DAILY"))
            assertTrue(ordinary.contains("Memory system (currently ENABLED)"))
            assertFalse(ordinary.contains(codeLine))
            ordinaryVm._memoryEnabled.value = false
            val off = ordinaryVm.systemPromptFor(FakeProvider())!!
            assertTrue(off.contains("Memory system (currently DISABLED)") && off.contains("/memory slash command"))
            assertFalse(off.contains(codeLine))

            for ((label, lookup) in listOf<Pair<String, suspend (String) -> Boolean?>>(
                "code" to { _ -> true },
                "store error" to { _ -> error("database is locked") },
            )) {
                ShellScopeRegistry.resetForTests()
                com.usesenko.app.sandbox.ExecutionCoordinator.storedConversationOwnsShell = lookup
                val code = vmFor("y5-$label-${java.util.UUID.randomUUID()}").systemPromptFor(FakeProvider())!!
                assertTrue("$label: the one Code memory line closes it", code.endsWith(codeLine))
                assertFalse(label, code.contains("Y5-GLOBAL") || code.contains("Y5-DAILY") || code.contains("<memory source"))
                assertFalse(label, code.contains("Memory system (currently"))
                assertFalse(label, code.contains("/memory slash command"))
                assertFalse(label, code.contains("- memory_write:") || code.contains("- memory_get:"))
                assertFalse(label, code.contains("<mcp_server id") || code.contains("Available skills"))
                assertFalse(label, code.contains("senko-code — "))
            }
            // A Code conversation known by its document (no lookup needed) gets the same prompt from buildSystemPrompt.
            ShellScopeRegistry.resetForTests()
            val known = vmFor("y5-known-${java.util.UUID.randomUUID()}")
            known.documentRef = com.usesenko.app.ui.editor.host.DocumentRef(kind = "code", id = "3f6c2a8e-0b1d-4c55-9a7e-2d4f8b6c1e90", name = "senko")
            assertTrue(known.buildSystemPrompt()!!.endsWith(codeLine))
        } finally {
            ShellScopeRegistry.resetForTests()
            com.usesenko.app.sandbox.ExecutionCoordinator.storedConversationOwnsShell = saved
        }
    }

    private companion object {
        const val SID = "session-ctx"
    }
}
