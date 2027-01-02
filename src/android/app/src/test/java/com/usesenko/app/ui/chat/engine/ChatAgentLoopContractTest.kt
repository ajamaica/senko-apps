@file:Suppress("FINAL_SUPERTYPE", "OVERRIDING_FINAL_MEMBER")

package com.usesenko.app.ui.chat.engine

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import android.content.res.Configuration
import android.content.res.Resources
import android.util.DisplayMetrics
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Delete
import com.usesenko.app.R
import com.usesenko.app.agent.ToolLoopDetector
import com.usesenko.app.data.AutoCompactPrefs
import com.usesenko.app.data.db.ChatDao
import com.usesenko.app.data.db.ChatSessionEntity
import com.usesenko.app.data.db.MessageEntity
import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.AgentToolParam
import com.usesenko.app.data.model.FallbackStrategy
import com.usesenko.app.data.model.LLMError
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.LLMResponse
import com.usesenko.app.data.model.LLMStreamChunk
import com.usesenko.app.data.model.LLMUsage
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ModelGroup
import com.usesenko.app.data.model.ProviderConfig
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.data.repository.MemoryRepository
import com.usesenko.app.data.repository.ProviderConfigStorageFixture
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.data.storage.MediaStore
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.provider.LLMProvider
import com.usesenko.app.service.SessionActivityTracker
import com.usesenko.app.service.SessionConcurrencyManager
import com.usesenko.app.testing.MemoryPreferences
import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatVmHarness
import com.usesenko.app.ui.chat.InputAttachment
import com.usesenko.app.ui.chat.MemoryToolRecord
import com.usesenko.app.ui.chat.QueuedPrompt
import com.usesenko.app.ui.chat.SlashCommand
import com.usesenko.app.ui.chat.StreamingDelta
import com.usesenko.app.ui.chat.ToolBlockStatus
import com.usesenko.app.ui.chat.core.PauseBadgeStamp
import com.usesenko.app.ui.chat.editorToolNames
import com.usesenko.app.ui.chat.enqueuePrompt
import com.usesenko.app.ui.chat.executeTool
import com.usesenko.app.ui.chat.runAgentLoop
import com.usesenko.app.ui.chat.sendMessage
import com.usesenko.app.ui.chat.setInlineError
import com.usesenko.app.ui.chat.visionPlaceholderFor
import com.usesenko.app.ui.editor.host.ChatEditorHost
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import java.io.File
import java.lang.reflect.Proxy
import java.security.MessageDigest
import java.util.Collections
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.FlowCollector
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withTimeout
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

private const val SID = "s1"

/**
 * Contract for the agent loop and tool execution. Rule ids match
 * docs/cleanroom/android/chat-agent-loop.md.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class ChatAgentLoopContractTest {

    // ── Fixture ──────────────────────────────────────────────────────────

    private val main = ChatVmTestMain()
    private lateinit var root: File
    private lateinit var ctx: TestContext
    private val db = FakeDb()
    private val expectedUncaught = mutableListOf<String>()
    private val created = mutableListOf<ChatViewModel>()

    @Before fun setUp() {
        main.start()
        root = kotlin.io.path.createTempDirectory("chat-loop").toFile()
        ctx = TestContext(root)
        AutoCompactPrefs.setEnabled(ctx, false)
        db.sessions[SID] = ChatSessionEntity(id = SID, title = "Fixed title", modelId = "fake-model", createdAt = 0, updatedAt = 0)
    }

    @After fun tearDown() {
        try {
            for (vm in created) vm.streamJob?.let { job -> runBlocking { withTimeout(5_000) { job.cancelAndJoin() } } }
            assertEquals(expectedUncaught, main.finish().map { it.message })
        } finally {
            SessionConcurrencyManager.releaseSlot(SID)
            SessionActivityTracker.setInactive(SID)
            root.deleteRecursively()
        }
    }

    /** Strings come back as `name`, or `name(arg,arg)` with format arguments. */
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
        override fun getString(resId: Int): String = fakeResources.getString(resId)
        override fun getString(resId: Int, vararg formatArgs: Any?): String = fakeResources.getString(resId, *formatArgs)
    }

    private class FakeLocales : android.os.LocaleList() {
        override fun get(index: Int): java.util.Locale = java.util.Locale.forLanguageTag("en-US")
    }

    private class FakeConfiguration : Configuration() {
        override fun getLocales(): android.os.LocaleList = FakeLocales()
    }

    /** In-memory sessions and messages tables; [log] records the writes the rules name. */
    private class FakeDb {
        val sessions = linkedMapOf<String, ChatSessionEntity>()
        val rows = mutableListOf<MessageEntity>()
        val log: MutableList<String> = Collections.synchronizedList(mutableListOf())
        @Volatile var failing: Set<String> = emptySet()
        /** Inserting a message of this role throws. */
        @Volatile var failRole: String? = null
        /** The n-th user row insert (1-based) and every later one throws. */
        @Volatile var failUserFrom: Int = Int.MAX_VALUE
        var userInserts = 0
        val markers = mutableListOf<com.usesenko.app.data.db.CompactMarkerEntity>()
        /** "<role>@<thread>" for every message insert. */
        val threads: MutableList<String> = Collections.synchronizedList(mutableListOf())

        val dao: ChatDao = Proxy.newProxyInstance(ChatDao::class.java.classLoader, arrayOf(ChatDao::class.java)) { _, method, raw ->
            val a = raw ?: emptyArray()
            if (method.name in failing) throw IllegalStateException("db failed: ${method.name}")
            synchronized(this) {
                when (method.name) {
                    "getSession" -> sessions[a[0]]
                    "insertSession" -> { val s = a[0] as ChatSessionEntity; log += "insertSession"; sessions[s.id] = s; Unit }
                    "nextSortOrder" -> (rows.filter { it.sessionId == a[0] }.maxOfOrNull { it.sortOrder } ?: -1) + 1
                    "insertMessage" -> {
                        val m = a[0] as MessageEntity
                        threads += m.role + "@" + Thread.currentThread().name.substringBefore(" @")
                        if (m.role == failRole) throw IllegalStateException("db failed: insert ${m.role}")
                        if (m.role == "user" && ++userInserts >= failUserFrom) throw IllegalStateException("db failed: user row $userInserts")
                        log += "insertMessage(${m.sessionId},${m.role})"; rows += m; Unit
                    }
                    "touchSession" -> Unit
                    "updateLastMessage" -> { log += "updateLastMessage(${a[0]},${a[1]})"; Unit }
                    "updateMessageParts" -> Unit
                    "updateSessionTitleAndCategory" -> Unit
                    "updateSessionBinding" -> { log += "updateSessionBinding(${a[0]},${a[1]},${a[2]})"; Unit }
                    "messageCountForSession" -> rows.count { it.sessionId == a[0] }
                    "loadMessagesPage" -> rows.filter { it.sessionId == a[0] }.sortedBy { it.sortOrder }.drop(a[1] as Int).take(a[2] as Int)
                    "loadMessages" -> rows.filter { it.sessionId == a[0] }.sortedBy { it.sortOrder }
                    "tokenUsages" -> emptyList<String>()
                    "latestCompactMarker" -> markers.filter { it.sessionId == a[0] }.maxByOrNull { it.createdAt }
                    "insertCompactMarker" -> { log += "insertCompactMarker"; markers += a[0] as com.usesenko.app.data.db.CompactMarkerEntity; Unit }
                    "updateCompactMarker" -> Unit
                    "updateLastAssistantError" -> { log += "updateLastAssistantError(${a[0]},${a[1]})"; Unit }
                    "updateMessageErrorInfo" -> { log += "updateMessageErrorInfo(${a[0]},${a[1]})"; Unit }
                    "toString" -> "FakeChatDao"
                    "hashCode" -> 0
                    "equals" -> false
                    else -> error("unexpected ChatDao.${method.name}")
                }
            }
        } as ChatDao

        fun snapshot() = synchronized(log) { log.toList() }
        fun rowsOf(role: String? = null) = synchronized(this) { rows.filter { role == null || it.role == role }.sortedBy { it.sortOrder } }
    }

    /** One streamed request a fake provider received. */
    private data class Request(
        val messages: List<LLMMessage>,
        val systemPrompt: String?,
        val maxTokens: Int,
        val temperature: Double?,
        val imageParts: Int,
        val tools: List<String>,
        val thinkingLevel: ThinkingLevel,
        val thread: String,
    ) {
        val last: LLMMessage get() = messages.last()
    }

    /**
     * Scripted provider. [script] runs inside each streamed request's flow,
     * with the request's index on this provider.
     */
    private class FakeProvider(
        modelId: String = "fake-model",
        displayName: String = "Fake",
        reasoning: Boolean? = null,
        override val streamTextIsMonolithic: Boolean = false,
        val script: suspend FlowCollector<LLMStreamChunk>.(Int) -> Unit = { answer("Done.") },
    ) : LLMProvider {
        override val name = "fake"
        override var model = LLMModel(modelId, displayName, "fake", contextWindow = 200_000, supportsReasoning = reasoning)
        val requests: MutableList<Request> = Collections.synchronizedList(mutableListOf())
        private val count = AtomicInteger(0)

        override suspend fun sendMessageClamped(
            messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int, temperature: Double?,
            imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>, thinkingLevel: ThinkingLevel,
        ): LLMResponse = LLMResponse("Title", "stop", null)

        override fun streamMessageClamped(
            messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int, temperature: Double?,
            imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>, thinkingLevel: ThinkingLevel,
        ): Flow<LLMStreamChunk> {
            requests += Request(messages.toList(), systemPrompt, maxTokens, temperature, imageParts.size, tools.map { it.name }, thinkingLevel,
                Thread.currentThread().name.substringBefore(" @"))
            val index = count.getAndIncrement()
            return flow { script(index) }
        }
    }

    private fun providers(config: ProviderConfig = ProviderConfig()): ProviderRepository {
        val storage = ProviderConfigStorageFixture()
        storage.seed(config)
        return ProviderRepository(ctx, MemoryPreferences(), storage.dao, false) { MemoryPreferences() }.also { it.ensureConfigLoaded() }
    }

    private fun vm(provider: FakeProvider? = FakeProvider(), config: ProviderConfig = ProviderConfig()): ChatViewModel {
        val vm = ChatVmHarness.allocate(ChatViewModel::class.java)
        val store = ChatVmHarness.allocate(MediaStore::class.java)
        ChatVmHarness.set(store, "mediaBaseDir", File(ctx.filesDir, "media"))
        ChatVmHarness.set(vm, "sessionId", SID)
        ChatVmHarness.set(vm, "realSessionId", SID)
        ChatVmHarness.set(vm, "isDraft", false)
        ChatVmHarness.set(vm, "context", ctx)
        ChatVmHarness.set(vm, "chatRepository", ChatRepository(db.dao))
        ChatVmHarness.set(vm, "providerRepository", providers(config))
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
        ChatVmHarness.set(vm, "toolLoopDetector", ToolLoopDetector())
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
        ChatVmHarness.set(vm, "currentModel", provider?.model)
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
        ChatVmHarness.set(vm, "_stopStaleReadAloud", MutableSharedFlow<Unit>(replay = 8))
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
        ChatVmHarness.set(vm, "_availableGroups", MutableStateFlow<List<ModelGroup>>(emptyList()))
        ChatVmHarness.set(vm, "_selectedGroupName", MutableStateFlow(""))
        ChatVmHarness.set(vm, "_providerName", MutableStateFlow(""))
        ChatVmHarness.set(vm, "sendParkedForContext", false)
        // The tool status line needs device locales; runs are tracked as embedded ones unless a test says otherwise.
        ChatVmHarness.set(vm, "runTrackingSkipped", true)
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
        ChatVmHarness.set(vm, "availableSlashCommands", listOf(
            SlashCommand(id = "compact", icon = Icons.Default.Delete, title = "Compact", subtitle = ""),
        ))
        main.installScope(vm)
        created += vm
        return vm
    }

    // ── Stream scripts ───────────────────────────────────────────────────

    companion object {
        suspend fun FlowCollector<LLMStreamChunk>.answer(text: String, finish: String? = "stop") {
            emit(LLMStreamChunk.Started); emit(LLMStreamChunk.Text(text)); emit(LLMStreamChunk.Finished(finish))
        }

        suspend fun FlowCollector<LLMStreamChunk>.empty(finish: String? = "stop") {
            emit(LLMStreamChunk.Started); emit(LLMStreamChunk.Finished(finish))
        }

        suspend fun FlowCollector<LLMStreamChunk>.callTool(callId: String, name: String, args: JSONObject = JSONObject(), text: String? = null) {
            emit(LLMStreamChunk.Started)
            if (text != null) emit(LLMStreamChunk.Text(text))
            emit(LLMStreamChunk.ToolUseStart(callId, name))
            emit(LLMStreamChunk.ToolCallComplete(callId, name, args))
            emit(LLMStreamChunk.Finished("tool_use"))
        }

        fun args(vararg pairs: Pair<String, Any>): JSONObject = JSONObject().apply { pairs.forEach { (k, v) -> put(k, v) } }
    }

    /** An editor whose tools answer with what [answers] returns; records begin and end. */
    private class Host(
        override val tools: List<AgentToolDefinition> = listOf(
            AgentToolDefinition("senko_probe", "probe", mapOf("x" to AgentToolParam("integer", "x"))),
            AgentToolDefinition("senko_wait_here", "waits", mapOf("x" to AgentToolParam("integer", "x"))),
        ),
        val answers: suspend (String, String) -> EditorHostToolResult = { name, json -> EditorHostToolResult("ok:$name:$json", true) },
    ) : ChatEditorHost {
        override val documentRef = DocumentRef("slides", "deck-1", "Deck")
        override val promptSection = "EDITOR"
        val calls: MutableList<String> = Collections.synchronizedList(mutableListOf())
        val ends: MutableList<EditorMessageOutcome> = Collections.synchronizedList(mutableListOf())
        val entered = CompletableDeferred<Unit>()
        val release = CompletableDeferred<String>()
        override suspend fun contextNote(): String = ""
        override suspend fun handle(name: String, argumentsJson: String): EditorHostToolResult {
            calls += "$name $argumentsJson@${Thread.currentThread().name.substringBefore(" @")}"
            if (name == "senko_wait_here") {
                entered.complete(Unit)
                return EditorHostToolResult(release.await(), true)
            }
            return answers(name, argumentsJson)
        }
        override fun beginMessage() { calls += "begin" }
        override fun endMessage(outcome: EditorMessageOutcome) { ends += outcome }
    }

    // ── Helpers ──────────────────────────────────────────────────────────

    /** The view model holds its editor weakly, as the app does; the test keeps it alive. */
    private val hosts = mutableListOf<ChatEditorHost>()

    private fun attach(vm: ChatViewModel, host: ChatEditorHost) {
        hosts += host
        ChatVmHarness.set(vm, "editorHostRef", java.lang.ref.WeakReference(host))
    }

    private fun user(text: String, id: String? = "u1") =
        LLMMessage(role = LLMMessage.Role.USER, content = text, contentParts = listOf(AgentContentPart.Text(text)), dbMessageId = id)

    /** Runs the loop on IO the way the run job does and returns what it threw. */
    private fun run(
        vm: ChatViewModel,
        provider: FakeProvider,
        fallbacks: List<ChatViewModel.FallbackCandidate> = emptyList(),
        strategy: FallbackStrategy = FallbackStrategy.default,
        resume: Boolean = false,
        prompt: String? = "SYSTEM",
    ): Throwable? {
        if (vm.agentHistory.isEmpty()) vm.agentHistory += user("Hello")
        val thrown = runBlocking(Dispatchers.IO) {
            try {
                vm.runAgentLoop(provider, prompt, fallbacks, strategy, resumeRun = resume); null
            } catch (t: Throwable) { t }
        }
        main.flush()
        return thrown
    }

    /** Runs the loop in virtual time (retry delays) and returns what it threw and the virtual time it took. */
    private fun runVirtual(
        vm: ChatViewModel,
        provider: FakeProvider,
        fallbacks: List<ChatViewModel.FallbackCandidate> = emptyList(),
        strategy: FallbackStrategy = FallbackStrategy.default,
    ): Pair<Throwable?, Long> {
        if (vm.agentHistory.isEmpty()) vm.agentHistory += user("Hello")
        var thrown: Throwable? = null
        var elapsed = 0L
        runTest {
            val start = currentTime
            try { vm.runAgentLoop(provider, "SYSTEM", fallbacks, strategy) } catch (t: Throwable) { thrown = t }
            elapsed = currentTime - start
        }
        main.flush()
        return thrown to elapsed
    }

    private fun assistants(vm: ChatViewModel) = vm._messages.value.filter { it.role == "assistant" }
    private fun lastAssistant(vm: ChatViewModel) = vm._messages.value.last { it.role == "assistant" }
    private fun infoRows(vm: ChatViewModel) = vm._messages.value.filter { it.role == "system" }.map { it.toolBlocks.single().let { b -> b.toolName + ":" + b.content } }
    private fun rowJson(row: MessageEntity) = JSONArray(row.partsJson)

    private fun awaitUntil(what: String, condition: () -> Boolean) {
        runBlocking {
            withTimeout(5_000) { while (!condition()) kotlinx.coroutines.delay(5) }
        }
    }

    private fun <T> await(d: CompletableDeferred<T>): T = runBlocking { withTimeout(5_000) { d.await() } }

    private fun candidate(provider: FakeProvider, entryId: String) = ChatViewModel.FallbackCandidate(provider, entryId)

    private fun journalDir() = File(ctx.filesDir, "senko-sessions/$SID/agent-runs")

    private fun sha256(text: String) = MessageDigest.getInstance("SHA-256").digest(text.toByteArray()).joinToString("") { "%02x".format(it) }

    private val emptyToolReminder = "\n\n<system-reminder>The previous response was empty. A tool result was just provided and you MUST continue: respond with the next tool call(s) if more work is needed, or a final text answer for the user. Do not return an empty response.</system-reminder>"

    // ── RF: review focus ────────────────────────────────────────────────

    @Test fun `RF1 failedResponseFallsBackThenShowsError`() {
        val primary = FakeProvider("model-a", "Model A") { throw LLMError.RateLimited() }
        val backup = FakeProvider("model-b", "Model B") { throw LLMError.ProviderError("HTTP 503 overloaded") }
        val vm = vm(primary)
        val (thrown, elapsed) = runVirtual(vm, primary, listOf(candidate(backup, "entry-b")))
        // The rate limit falls back at once; the 5xx is retried three times on the backup, then nothing is left.
        assertEquals(1, primary.requests.size)
        assertEquals(4, backup.requests.size)
        assertEquals(7_000L, elapsed)
        assertTrue(thrown is LLMError.ProviderError)
        assertEquals("Provider error: ⚠️ Model A: chat_fallback_reason_rate_limited\nProvider error: HTTP 503 overloaded", thrown!!.message)
        assertEquals(backup, vm.currentProvider)
        assertEquals("Model B", vm._modelName.value)
        assertEquals(1, vm._fallbackTrigger.value)
        // The run job shows what the loop threw on the reply bubble.
        main.onMain { vm.setInlineError(thrown.message!!) }
        assertEquals(thrown.message, lastAssistant(vm).error)
        // Known bug 6: the backup's retries rolled the "switched model" note back with the failed attempt's blocks.
        assertEquals(emptyList<AssistantBlock>(), lastAssistant(vm).toolBlocks)
    }

    @Test fun `RF2 emptyResponseDoesNotSwitchProvider`() {
        // A fresh question answered with nothing: a hint, the same provider, one request.
        val primary = FakeProvider("model-a", "Model A") { empty() }
        val backup = FakeProvider("model-b", "Model B") { answer("never") }
        val vm = vm(primary)
        assertNull(run(vm, primary, listOf(candidate(backup, "entry-b")), FallbackStrategy.always))
        assertEquals(1, primary.requests.size)
        assertEquals(0, backup.requests.size)
        assertEquals(primary, vm.currentProvider)
        assertEquals(0, vm._fallbackTrigger.value)
        assertEquals("error_empty_response_generic", lastAssistant(vm).error)

        // A run that starts right after a tool result: the reminder, one more request on the same provider, then the hint.
        val primary2 = FakeProvider("model-a", "Model A") { empty() }
        val vm2 = vm(primary2)
        vm2.agentHistory += user("Hello")
        vm2.agentHistory += LLMMessage(LLMMessage.Role.ASSISTANT, "", contentParts = listOf(AgentContentPart.ToolUse("c1", "file_read", JSONObject())))
        vm2.agentHistory += LLMMessage(LLMMessage.Role.USER, "", contentParts = listOf(AgentContentPart.ToolResult("c1", "file_read", "result")))
        assertNull(run(vm2, primary2, listOf(candidate(backup, "entry-b")), FallbackStrategy.always))
        assertEquals(2, primary2.requests.size)
        assertEquals(0, backup.requests.size)
        assertEquals("result$emptyToolReminder", (primary2.requests[1].last.contentParts.single() as AgentContentPart.ToolResult).content)
        assertEquals("error_empty_response_after_tool", lastAssistant(vm2).error)
    }

    @Test fun `RF3 thinkingStaysOffWhenDisabled`() {
        // User level off, model can reason: off.
        val p1 = FakeProvider(reasoning = true)
        val vm1 = vm(p1)
        assertNull(run(vm1, p1))
        assertEquals(ThinkingLevel.OFF, p1.requests.single().thinkingLevel)
        // User level high, model cannot reason: off.
        val p2 = FakeProvider(reasoning = null)
        val vm2 = vm(p2)
        vm2._thinkingLevel.value = ThinkingLevel.HIGH
        assertNull(run(vm2, p2))
        assertEquals(ThinkingLevel.OFF, p2.requests.single().thinkingLevel)
        // The bubble remembers the level the run started with.
        assertEquals(ThinkingLevel.HIGH, lastAssistant(vm2).thinkingLevel)
    }

    @Test fun `RF4 onDeviceModelNeedsNoConsentPrompt`() {
        val provider = FakeProvider("gemma-3n", "Gemma on device")
        provider.model = provider.model.copy(provider = "onDevice")
        val vm = vm(provider)
        assertNull(run(vm, provider))
        assertEquals(1, provider.requests.size)
        assertNull(OffloadPermissionManager.pendingRequest.value)
        assertNull(OffloadPermissionManager.pendingConfirmation.value)
        assertNull(vm._error.value)
        assertEquals("Done.", lastAssistant(vm).content)
        assertNull(lastAssistant(vm).error)
    }

    @Test fun `RF5 providerLookupGoesThroughStore`() {
        val instA = ProviderInstance("inst-a", "Label A", ProviderType.openAI, ProviderCredential.apiKey)
        val instB = ProviderInstance("inst-b", "Label B", ProviderType.openAI, ProviderCredential.apiKey)
        // Two entries serve the same model id; the candidate names the second.
        val entryA = ModelEntry("inst-a", LLMModel("shared-model", "Shared", "openai"), uuid = "entry-a")
        val entryB = ModelEntry("inst-b", LLMModel("shared-model", "Shared", "openai"), uuid = "entry-b")
        val config = ProviderConfig(instances = mutableListOf(instA, instB), modelEntries = mutableListOf(entryA, entryB))
        val primary = FakeProvider("shared-model", "Shared") { throw LLMError.RateLimited() }
        val backup = FakeProvider("shared-model", "Shared") { answer("From B.") }
        val vm = vm(primary, config)
        // The store keys entries as "<instance>/<model>".
        vm._activeEntryId.value = "inst-a/shared-model"
        assertNull(run(vm, primary, listOf(candidate(backup, "inst-b/shared-model"))))
        main.flush()
        assertEquals("inst-b/shared-model", vm._activeEntryId.value)
        assertEquals("Label B", vm._providerName.value)
        // Same model id: an endpoint change, the capsule does not flash.
        assertEquals(0, vm._fallbackTrigger.value)
        awaitUntil("binding saved") { db.snapshot().any { it.startsWith("updateSessionBinding") } }
        assertEquals(listOf("updateSessionBinding(s1,{\"type\":\"entry\",\"entryId\":\"inst-b/shared-model\"},shared-model)"),
            db.snapshot().filter { it.startsWith("updateSessionBinding") })
    }

    // ── A: run setup and wrap-up ────────────────────────────────────────

    /** The chat's run record as it stands: its first line and the steps a run in progress has added since. */
    private fun sessionRecord(): JSONObject {
        val record = com.usesenko.app.agent.AgentRunJournal.read(File(journalDir(), "session-${sha256(SID)}.json"))!!
        return JSONObject(kotlinx.serialization.json.Json.encodeToString(com.usesenko.app.agent.AgentRunJournal.Record.serializer(), record))
    }

    private fun receiptCount(): Int = sessionRecord().optJSONObject("receipts")?.length() ?: 0

    /** A clock for the side channel's throttle that a test moves by hand. */
    private fun manualClock(vm: ChatViewModel): java.util.concurrent.atomic.AtomicLong {
        val now = java.util.concurrent.atomic.AtomicLong(1_000_000L)
        ChatVmHarness.setIfDeclared(vm, "streamClockOverride", { now.get() })
        return now
    }

    @Test fun `A1 each run writes the chat's record and finishes it completed with the reply text`() {
        val vm = vm()
        assertNull(run(vm, vm.currentProvider as FakeProvider))
        val record = sessionRecord()
        assertEquals("completed", record.getString("state"))
        assertEquals("Done.", record.getString("partialResponse"))
        assertEquals(SID, record.getString("sessionId"))
        // The chat's one record is all the run leaves in the folder.
        assertEquals(listOf("session-${sha256(SID)}.json"), journalDir().list().orEmpty().toList())
        assertNull(vm.activeRunJournal)
    }

    @Test fun `A2 a run that leaves an error or a resume offer is interrupted, a thrown one too, a cancelled one cancelled`() {
        // An inline error on the bubble does not count: only the chat error and the resume offer do.
        val vm0 = vm(FakeProvider { empty() })
        assertNull(run(vm0, vm0.currentProvider as FakeProvider))
        assertEquals("completed", sessionRecord().getString("state"))
        val vm1 = vm(FakeProvider { emit(LLMStreamChunk.Text("cut")) })
        assertNull(run(vm1, vm1.currentProvider as FakeProvider))
        assertEquals("interrupted", sessionRecord().getString("state"))

        val vm2 = vm(FakeProvider { throw LLMError.InvalidApiKey("bad") })
        assertTrue(run(vm2, vm2.currentProvider as FakeProvider) is LLMError.InvalidApiKey)
        assertEquals("interrupted", sessionRecord().getString("state"))

        val reached = CompletableDeferred<Unit>()
        val p3 = FakeProvider { emit(LLMStreamChunk.Text("Part")); reached.complete(Unit); awaitCancellation() }
        val vm3 = vm(p3)
        vm3.agentHistory += user("Hello")
        val job = kotlinx.coroutines.CoroutineScope(Dispatchers.IO).launch { vm3.runAgentLoop(p3, "SYSTEM") }
        await(reached)
        runBlocking { job.cancelAndJoin() }
        main.flush()
        assertEquals("cancelled", sessionRecord().getString("state"))
        // The partial response is the bubble's text as it stood: the published text, not the stream's.
        assertEquals("", sessionRecord().optString("partialResponse"))
        assertNull(vm3.activeRunJournal)
    }

    @Test fun `A3 the run record is current during the run and a newer run's record is left in place`() {
        lateinit var chat: ChatViewModel
        var during: Any? = null
        val other = com.usesenko.app.agent.AgentRunJournal(File(root, "other"), "other", false)
        val provider = FakeProvider { during = chat.activeRunJournal; chat.activeRunJournal = other; answer("Done.") }
        val vm = vm(provider)
        chat = vm
        assertNull(run(vm, provider))
        assertTrue(during != null && during !== other)
        assertTrue(vm.activeRunJournal === other)
    }

    @Test fun `A4 the editor's message is begun by its first tool and ended once with how the run ended`() {
        val host = Host()
        val provider = FakeProvider { i ->
            when (i) {
                0 -> callTool("c1", "senko_probe", args("x" to 1))
                1 -> callTool("c2", "senko_probe", args("x" to 2))
                else -> answer("Done.")
            }
        }
        val vm = vm(provider)
        attach(vm, host)
        assertNull(run(vm, provider))
        assertEquals(1, host.calls.count { it == "begin" })
        assertEquals(listOf(EditorMessageOutcome.COMPLETED), host.ends)

        val host2 = Host()
        val p2 = FakeProvider { i -> if (i == 0) callTool("c1", "senko_probe", args("x" to 1)) else empty() }
        val vm2 = vm(p2)
        attach(vm2, host2)
        assertNull(run(vm2, p2))
        // The empty-reply hint is an inline error set during the run.
        assertEquals(listOf(EditorMessageOutcome.COMPLETED), host2.ends)

        val host3 = Host()
        val p3 = FakeProvider { i -> if (i == 0) callTool("c1", "senko_probe", args("x" to 1)) else throw LLMError.InvalidApiKey("bad") }
        val vm3 = vm(p3)
        attach(vm3, host3)
        assertTrue(run(vm3, p3) is LLMError.InvalidApiKey)
        assertEquals(listOf(EditorMessageOutcome.FAILED), host3.ends)

        // No editor tool in the run: no begin, no end.
        val host4 = Host()
        val p4 = FakeProvider()
        val vm4 = vm(p4)
        attach(vm4, host4)
        assertNull(run(vm4, p4))
        assertEquals(emptyList<String>(), host4.calls)
        assertEquals(emptyList<EditorMessageOutcome>(), host4.ends)
    }

    @Test fun `A5 the request overhead is measured from the run's prompt and tools before the first request`() {
        lateinit var chat: ChatViewModel
        var seen = -1
        val provider = FakeProvider { seen = chat.requestOverheadTokens; answer("Done.") }
        val vm = vm(provider)
        chat = vm
        assertNull(run(vm, provider, prompt = "A system prompt"))
        assertEquals(com.usesenko.app.data.ContextPolicy.requestOverheadTokens("A system prompt", vm.agentTools), seen)
        assertTrue(seen > 0)
    }

    @Test fun `A6 one reply bubble is added before the first request, empty, streaming and waiting`() {
        lateinit var chat: ChatViewModel
        var before: List<ChatMessage> = emptyList()
        val provider = FakeProvider { before = chat._messages.value; answer("Done.") }
        val vm = vm(provider)
        chat = vm
        vm._thinkingLevel.value = ThinkingLevel.LOW
        assertNull(run(vm, provider))
        val bubble = before.single()
        assertTrue(bubble.id.startsWith("assistant_"))
        assertEquals(listOf("assistant", "", "true", "true", "LOW"),
            listOf(bubble.role, bubble.content, bubble.isStreaming.toString(), bubble.isAwaitingModelResponse.toString(), bubble.thinkingLevel.toString()))
        assertEquals(bubble.id, vm._messages.value.single().id)
    }

    @Test fun `A7 run progress is published at the start and after each tool, even for an untracked run`() {
        lateinit var chat: ChatViewModel
        val seen = mutableListOf<Int?>()
        val host = Host()
        val provider = FakeProvider { i ->
            seen += SessionActivityTracker.runProgress.value[SID]?.completedSteps
            if (i == 0) callTool("c1", "senko_probe", args("x" to 1)) else answer("Done.")
        }
        val vm = vm(provider)
        chat = vm
        attach(vm, host)
        assertNull(run(vm, provider))
        assertEquals(listOf<Int?>(0, 1), seen)
        assertEquals(sessionRecord().getString("id"), SessionActivityTracker.runProgress.value[SID]?.runId)
    }

    @Test fun `A8 Stop before the first chunk stores nothing and finishes the record cancelled`() {
        val waiting = CompletableDeferred<Unit>()
        val provider = FakeProvider { waiting.complete(Unit); awaitCancellation() }
        val vm = vm(provider)
        vm.agentHistory += user("Hello")
        val job = kotlinx.coroutines.CoroutineScope(Dispatchers.IO).launch { vm.runAgentLoop(provider, "SYSTEM") }
        await(waiting)
        runBlocking { job.cancelAndJoin() }
        main.flush()
        assertEquals("cancelled", sessionRecord().getString("state"))
        assertEquals(0, db.rowsOf().size)
        assertEquals(listOf("USER"), vm.agentHistory.map { it.role.toString() })
        // The bubble is left as it was for Stop's own clean-up.
        assertEquals(true, lastAssistant(vm).isAwaitingModelResponse)
    }

    // ── B: each request ─────────────────────────────────────────────────

    @Test fun `B1 a request carries the history, the run's prompt, the tools and the token budget, from IO`() {
        val provider = FakeProvider()
        val vm = vm(provider)
        assertNull(run(vm, provider, prompt = "SYSTEM"))
        val r = provider.requests.single()
        assertEquals(listOf("Hello"), r.messages.map { it.content })
        assertEquals("SYSTEM", r.systemPrompt)
        assertEquals(vm.agentTools.map { it.name }, r.tools)
        assertEquals(16384, r.maxTokens)
        assertNull(r.temperature)
        assertEquals(0, r.imageParts)
        assertTrue(r.thread, r.thread.startsWith("DefaultDispatcher-worker"))
    }

    @Test fun `B2 the thinking level is sent when the model can reason, read again for every request`() {
        lateinit var chat: ChatViewModel
        val provider = FakeProvider(reasoning = true) { i ->
            if (i == 0) { chat._thinkingLevel.value = ThinkingLevel.HIGH; callTool("c1", "senko_probe", args("x" to 1)) } else answer("Done.")
        }
        val vm = vm(provider)
        chat = vm
        attach(vm, Host())
        vm._thinkingLevel.value = ThinkingLevel.MEDIUM
        assertNull(run(vm, provider))
        assertEquals(listOf(ThinkingLevel.MEDIUM, ThinkingLevel.HIGH), provider.requests.map { it.thinkingLevel })
    }

    @Test fun `B3 the history is repaired before each request`() {
        val provider = FakeProvider()
        val vm = vm(provider)
        vm.agentHistory += user("Hello")
        vm.agentHistory += LLMMessage(LLMMessage.Role.ASSISTANT, "", contentParts = listOf(AgentContentPart.ToolUse("c0", "file_read", JSONObject())))
        vm.agentHistory += user("Next", id = "u2")
        assertNull(run(vm, provider))
        // The unanswered call got a placeholder result in the history itself.
        val repaired = vm.agentHistory[2].contentParts.single() as AgentContentPart.ToolResult
        assertEquals("c0", repaired.id)
        assertEquals(4, provider.requests.single().messages.size)
    }

    @Test fun `B4 the tool list is read again for every request`() {
        lateinit var chat: ChatViewModel
        val provider = FakeProvider { i ->
            if (i == 0) { chat._memoryEnabled.value = false; callTool("c1", "senko_probe", args("x" to 1)) } else answer("Done.")
        }
        val vm = vm(provider)
        chat = vm
        attach(vm, Host())
        assertNull(run(vm, provider))
        assertTrue("memory_write" in provider.requests[0].tools)
        assertTrue("memory_write" !in provider.requests[1].tools)
    }

    // ── P: streaming and publishing ─────────────────────────────────────

    private fun delta(vm: ChatViewModel) = vm._streamingById.value[assistants(vm).last().id]

    @Volatile private var clockTicks: () -> Unit = {}

    @Test fun `P1 thinking streams into one block per iteration, done when text or a tool starts`() {
        lateinit var chat: ChatViewModel
        var during: AssistantBlock? = null
        val provider = FakeProvider(reasoning = true) { i ->
            if (i == 0) {
                emit(LLMStreamChunk.ThinkingDelta("Let me "))
                clockTicks()
                emit(LLMStreamChunk.ThinkingDelta("think."))
                during = delta(chat)?.toolBlocks?.single()
                emit(LLMStreamChunk.Text("Answer."))
                emit(LLMStreamChunk.Finished("stop"))
            }
        }
        val vm = vm(provider)
        chat = vm
        val clock = manualClock(vm)
        clockTicks = { clock.addAndGet(10_000) }
        assertNull(run(vm, provider))
        assertEquals(listOf("thinking_0", "thinking", "Let me think.", "Thinking", "null"),
            listOf(during!!.id, during!!.kind, during!!.content, during!!.toolTitle, during!!.toolStatus.toString()))
        val blocks = lastAssistant(vm).toolBlocks
        assertEquals(listOf("thinking_0:thinking:SUCCESS", "text_0_1:text:null"), blocks.map { "${it.id}:${it.kind}:${it.toolStatus}" })
        // Without an opaque blob the thinking text is the turn's reasoning.
        assertEquals("Let me think.", vm.agentHistory.last().reasoningContent)
        assertEquals("Let me think.", db.rowsOf("assistant").single().reasoningContent)
    }

    @Test fun `P2 an opaque reasoning blob wins over thinking text, an empty one included, the last one counts`() {
        val provider = FakeProvider(reasoning = true) { i ->
            if (i == 0) {
                emit(LLMStreamChunk.ThinkingDelta("visible"))
                emit(LLMStreamChunk.ReasoningContent("first"))
                emit(LLMStreamChunk.ReasoningContent(""))
                emit(LLMStreamChunk.Text("Answer."))
                emit(LLMStreamChunk.Finished("stop"))
            }
        }
        val vm = vm(provider)
        assertNull(run(vm, provider))
        assertEquals("", vm.agentHistory.last().reasoningContent)
        // No thinking and no blob: no reasoning.
        val p2 = FakeProvider()
        val vm2 = vm(p2)
        assertNull(run(vm2, p2))
        assertNull(vm2.agentHistory.last().reasoningContent)
    }

    @Test fun `P3 ordered text runs split around tool blocks, and the history holds the whole iteration text`() {
        val provider = FakeProvider { i ->
            if (i == 0) {
                emit(LLMStreamChunk.Text("Before "))
                emit(LLMStreamChunk.Text("tool."))
                emit(LLMStreamChunk.ToolUseStart("c1", "senko_probe"))
                emit(LLMStreamChunk.Text("After tool."))
                emit(LLMStreamChunk.ToolCallComplete("c1", "senko_probe", args("x" to 1)))
                emit(LLMStreamChunk.Finished("tool_use"))
            } else answer("Final.")
        }
        val vm = vm(provider)
        attach(vm, Host())
        assertNull(run(vm, provider))
        val blocks = lastAssistant(vm).toolBlocks
        assertEquals(listOf("text_0_0:Before tool.", "c1:", "text_0_2:After tool.", "text_1_3:Final."),
            blocks.map { "${it.id}:${if (it.kind == "text") it.content else ""}" })
        assertEquals("Before tool.After tool.Final.", lastAssistant(vm).content)
        assertEquals("Before tool.After tool.", vm.agentHistory[1].content)
        assertEquals(listOf("Text:Before tool.After tool.", "ToolUse:c1"),
            vm.agentHistory[1].contentParts.map { if (it is AgentContentPart.Text) "Text:${it.text}" else "ToolUse:${(it as AgentContentPart.ToolUse).id}" })
    }

    @Test fun `P4 monolithic text stays one block per response and goes before the response's tool blocks`() {
        val provider = FakeProvider(streamTextIsMonolithic = true) { i ->
            if (i == 0) {
                emit(LLMStreamChunk.ToolUseStart("c1", "senko_probe"))
                emit(LLMStreamChunk.Text("Pre "))
                emit(LLMStreamChunk.ToolCallComplete("c1", "senko_probe", args("x" to 1)))
                emit(LLMStreamChunk.Text("text."))
                emit(LLMStreamChunk.Finished("tool_use"))
            } else answer("Final.")
        }
        val vm = vm(provider)
        attach(vm, Host())
        assertNull(run(vm, provider))
        assertEquals(listOf("text_0_1:Pre text.", "c1:", "text_1_2:Final."),
            lastAssistant(vm).toolBlocks.map { "${it.id}:${if (it.kind == "text") it.content else ""}" })
        // The stored row keeps the canonical order: text, then the call.
        val stored = rowJson(db.rowsOf("assistant").first())
        assertEquals(listOf("text", "toolUse"), (0 until stored.length()).map { stored.getJSONObject(it).getString("type") })
    }

    @Test fun `P5 the first text of a reply stops the previous reply's read-aloud, once per run`() {
        val provider = FakeProvider { i ->
            if (i == 0) callTool("c1", "senko_probe", args("x" to 1), text = "One.") else answer("Two.")
        }
        val vm = vm(provider)
        attach(vm, Host())
        assertNull(run(vm, provider))
        assertEquals(1, vm._stopStaleReadAloud.replayCache.size)
        // Thinking alone does not stop it.
        val p2 = FakeProvider(reasoning = true) { emit(LLMStreamChunk.ThinkingDelta("hm")); emit(LLMStreamChunk.Finished("stop")) }
        val vm2 = vm(p2)
        assertNull(run(vm2, p2))
        assertEquals(0, vm2._stopStaleReadAloud.replayCache.size)
    }

    @Test fun `P6 the first text of a run reaches the side channel at once, the earlier iterations' text before it`() {
        lateinit var chat: ChatViewModel
        val seen = mutableListOf<String?>()
        val provider = FakeProvider { i ->
            if (i == 0) callTool("c1", "senko_probe", args("x" to 1), text = "One. ")
            else { emit(LLMStreamChunk.Text("Two.")); seen += delta(chat)?.content; emit(LLMStreamChunk.Finished("stop")) }
        }
        val vm = vm(provider)
        chat = vm
        attach(vm, Host())
        assertNull(run(vm, provider))
        assertEquals(listOf<String?>("One. Two."), seen)
        // At the end the bubble is written once, not streaming, and the side channel is empty.
        assertEquals("One. Two.", lastAssistant(vm).content)
        assertEquals(false, lastAssistant(vm).isStreaming)
        assertEquals(emptyMap<String, StreamingDelta>(), vm._streamingById.value)
    }

    @Test fun `P7 a tool block appears when its call starts, streaming, with the tool's friendly title`() {
        lateinit var chat: ChatViewModel
        var seen: AssistantBlock? = null
        val provider = FakeProvider { i ->
            if (i == 0) {
                emit(LLMStreamChunk.ToolUseStart("c1", "file_read"))
                seen = delta(chat)?.toolBlocks?.single()
                // A second start with the same id after the first was renamed adds another block.
                emit(LLMStreamChunk.ToolCallComplete("c1", "file_read", args("tool_title" to "Read notes", "path" to "/var/senko/workspace/n.txt")))
                emit(LLMStreamChunk.Finished("tool_use"))
            } else answer("Done.")
        }
        val vm = vm(provider)
        chat = vm
        assertNull(run(vm, provider))
        assertEquals(listOf("c1", "tool_use", "file_read", "STREAMING", vm.friendlyToolTitle("file_read")),
            listOf(seen!!.id, seen!!.kind, seen!!.toolName, seen!!.toolStatus.toString(), seen!!.toolTitle))
        assertTrue(seen!!.startTimeMs > 0)
    }

    @Test fun `P8 input deltas show the raw arguments and a live title, the first one after a start at once`() {
        lateinit var chat: ChatViewModel
        val seen = mutableListOf<String>()
        val provider = FakeProvider { i ->
            if (i == 0) {
                emit(LLMStreamChunk.ToolUseStart("c1", "senko_probe"))
                clockTicks()
                emit(LLMStreamChunk.ToolInputDelta("c1", "{\"tool_title\":\"Probe it"))
                delta(chat)!!.toolBlocks.single().let { seen += "${it.toolArgs}|${it.toolTitle}|${it.content}" }
                emit(LLMStreamChunk.ToolCallComplete("c1", "senko_probe", args("x" to 1)))
                emit(LLMStreamChunk.Finished("tool_use"))
            } else answer("Done.")
        }
        val vm = vm(provider)
        chat = vm
        val clock = manualClock(vm)
        clockTicks = { clock.addAndGet(10_000) }
        attach(vm, Host())
        assertNull(run(vm, provider))
        assertEquals(listOf("{\"tool_title\":\"Probe it|Probe it|"), seen)
    }

    @Test fun `P9 a complete call is pending with its arguments, titled by tool_title or the tool's name`() {
        lateinit var chat: ChatViewModel
        val seen = mutableListOf<String>()
        val provider = FakeProvider { i ->
            if (i == 0) {
                emit(LLMStreamChunk.ToolUseStart("c1", "senko_probe"))
                emit(LLMStreamChunk.ToolInputDelta("c1", "{\"x\":"))
                emit(LLMStreamChunk.ToolCallComplete("c1", "senko_probe", args("tool_title" to "Probing", "x" to 1)))
                emit(LLMStreamChunk.ToolUseStart("c2", "senko_probe"))
                emit(LLMStreamChunk.ToolCallComplete("c2", "senko_probe", args("tool_title" to "", "x" to 2)))
                delta(chat)!!.toolBlocks.forEach { seen += "${it.id}|${it.toolStatus}|${it.toolTitle}|${it.toolArgs}|${it.content}" }
                emit(LLMStreamChunk.Finished("tool_use"))
            } else answer("Done.")
        }
        val vm = vm(provider)
        chat = vm
        attach(vm, Host())
        assertNull(run(vm, provider))
        val friendly = vm.friendlyToolTitle("senko_probe")
        assertEquals(listOf(
            "c1|PENDING|Probing|{\"tool_title\":\"Probing\",\"x\":1}|",
            "c2|PENDING|$friendly|{\"tool_title\":\"\",\"x\":2}|",
        ), seen)
    }

    @Test fun `P10 usage sets the context reading for the next budget and the guard`() {
        val provider = FakeProvider { i ->
            if (i == 0) {
                emit(LLMStreamChunk.Usage(LLMUsage(inputTokens = 100, outputTokens = 5, cacheReadInputTokens = 900, cacheCreationInputTokens = 50)))
                callTool("c1", "senko_probe", args("x" to 1))
            } else {
                emit(LLMStreamChunk.Usage(LLMUsage(inputTokens = 10, outputTokens = 5, latestContextTokens = 4321)))
                answer("Done.")
            }
        }
        val vm = vm(provider)
        attach(vm, Host())
        assertNull(run(vm, provider))
        // Without a latest-context count the input, cache reads and cache writes add up.
        assertEquals(4321, vm._lastTurnContextTokens.value)
        assertEquals(4321, vm.contextReading!!.reported)
        assertTrue(vm.contextReading!!.estimated > 0)
        // The stored usage of each iteration's row is that iteration's last usage.
        assertEquals(2, db.rowsOf("assistant").count { it.tokenUsage != null })
    }

    @Test fun `P11 a stream's finish reason and started and media chunks change nothing visible`() {
        val provider = FakeProvider {
            emit(LLMStreamChunk.Started)
            emit(LLMStreamChunk.Text("Hi."))
            emit(LLMStreamChunk.MediaAttachment(com.usesenko.app.data.model.LLMMediaAttachment(com.usesenko.app.data.model.LLMMediaAttachment.MediaType.IMAGE, "image/png", ByteArray(1))))
            emit(LLMStreamChunk.Finished("end_turn"))
        }
        val vm = vm(provider)
        assertNull(run(vm, provider))
        assertEquals("Hi.", lastAssistant(vm).content)
        assertEquals(listOf("text"), lastAssistant(vm).toolBlocks.map { it.kind })
        assertNull(lastAssistant(vm).error)
    }

    // ── D: tool-call collection ─────────────────────────────────────────

    @Test fun `D1 duplicate call ids are renamed in order, the first keeps its id`() {
        val host = Host()
        val provider = FakeProvider { i ->
            if (i == 0) {
                emit(LLMStreamChunk.ToolUseStart("dup", "senko_probe"))
                emit(LLMStreamChunk.ToolUseStart("dup", "senko_probe"))
                emit(LLMStreamChunk.ToolInputDelta("dup", "{\"x\":2"))
                emit(LLMStreamChunk.ToolCallComplete("dup", "senko_probe", args("x" to 1)))
                emit(LLMStreamChunk.ToolCallComplete("dup", "senko_probe", args("x" to 2)))
                emit(LLMStreamChunk.Finished("tool_use"))
            } else answer("Done.")
        }
        val vm = vm(provider)
        attach(vm, host)
        assertNull(run(vm, provider))
        assertEquals(listOf("dup:{\"x\":1}", "dup-2:{\"x\":2}"), lastAssistant(vm).toolBlocks.filter { it.kind == "tool_use" }.map { "${it.id}:${it.toolArgs}" })
        val results = vm.agentHistory[2].contentParts.map { (it as AgentContentPart.ToolResult).id }
        assertEquals(listOf("dup", "dup-2"), results)
        assertEquals(listOf("senko_probe {\"x\":1}@test-main", "senko_probe {\"x\":2}@test-main"), host.calls.filter { it != "begin" })
    }

    @Test fun `D2 known bug - a call completed without a start still runs, but has no block and is not in the stored turn`() {
        val host = Host()
        val provider = FakeProvider { i ->
            if (i == 0) {
                emit(LLMStreamChunk.ToolCallComplete("c1", "senko_probe", args("x" to 1)))
                emit(LLMStreamChunk.Finished("tool_use"))
            } else answer("Done.")
        }
        val vm = vm(provider)
        attach(vm, host)
        assertNull(run(vm, provider))
        assertEquals(1, host.calls.count { it.startsWith("senko_probe") })
        assertEquals(listOf("text"), lastAssistant(vm).toolBlocks.map { it.kind })
        assertEquals("ToolUse", vm.agentHistory[1].contentParts.single().javaClass.simpleName)
        // No parts for the iteration: no assistant row; the result row is stored.
        assertEquals(listOf("user", "assistant"), db.rowsOf().map { it.role })
        assertEquals("c1", rowJson(db.rowsOf("user").single()).getJSONObject(0).getJSONObject("value").getString("toolUseId"))
    }

    @Test fun `D3 known bug - a call started but never completed is not run and is stored as a call without a result`() {
        val provider = FakeProvider {
            emit(LLMStreamChunk.Text("Let me check."))
            emit(LLMStreamChunk.ToolUseStart("c1", "senko_probe"))
            emit(LLMStreamChunk.Finished("stop"))
        }
        val vm = vm(provider)
        attach(vm, Host())
        assertNull(run(vm, provider))
        assertEquals(1, provider.requests.size)
        assertEquals(ToolBlockStatus.STREAMING, lastAssistant(vm).toolBlocks.single { it.kind == "tool_use" }.toolStatus)
        val stored = rowJson(db.rowsOf("assistant").single())
        assertEquals(listOf("text", "toolUse"), (0 until stored.length()).map { stored.getJSONObject(it).getString("type") })
        assertEquals("Text", vm.agentHistory.last().contentParts.single().javaClass.simpleName)
        assertNull(lastAssistant(vm).error)
    }

    @Test fun `D4 the iteration's history entry is its text then its calls in completion order with their signatures`() {
        val provider = FakeProvider { i ->
            if (i == 0) {
                emit(LLMStreamChunk.Text("Two calls."))
                emit(LLMStreamChunk.ToolUseStart("b", "senko_probe"))
                emit(LLMStreamChunk.ToolUseStart("a", "senko_probe"))
                emit(LLMStreamChunk.ToolCallComplete("a", "senko_probe", args("x" to 1), thoughtSignature = "sig-a"))
                emit(LLMStreamChunk.ToolCallComplete("b", "senko_probe", args("x" to 2)))
                emit(LLMStreamChunk.Finished("tool_use"))
            } else answer("Done.")
        }
        val host = Host()
        val vm = vm(provider)
        attach(vm, host)
        assertNull(run(vm, provider))
        val entry = vm.agentHistory[1]
        assertEquals(LLMMessage.Role.ASSISTANT, entry.role)
        assertEquals("Two calls.", entry.content)
        assertEquals(listOf("Text:Two calls.", "a:sig-a", "b:null"), entry.contentParts.map {
            when (it) { is AgentContentPart.Text -> "Text:${it.text}"; is AgentContentPart.ToolUse -> "${it.id}:${it.thoughtSignature}"; else -> "?" }
        })
        // Calls run in completion order.
        assertEquals(listOf("senko_probe {\"x\":1}@test-main", "senko_probe {\"x\":2}@test-main"), host.calls.filter { it != "begin" })
        assertEquals("sig-a", lastAssistant(vm).toolBlocks.single { it.id == "a" }.thoughtSignature)
    }

    @Test fun `D5 repairs change the call's arguments in place, so the history shows the repaired call`() {
        val provider = FakeProvider { i ->
            if (i == 0) callTool("c1", "file_read", args("tool_title" to "Read", "path" to 5)) else answer("Done.")
        }
        val vm = vm(provider)
        assertNull(run(vm, provider))
        val call = vm.agentHistory[1].contentParts.single() as AgentContentPart.ToolUse
        assertEquals("5", call.input.get("path"))
    }

    // ── T: the tool round ───────────────────────────────────────────────

    @Test fun `T1 calls run one after another, each finishing before the next starts`() {
        val order = Collections.synchronizedList(mutableListOf<String>())
        val host = Host(answers = { name, json -> order += "start $json"; kotlinx.coroutines.delay(20); order += "end $json"; EditorHostToolResult("ok", true) })
        val provider = FakeProvider { i ->
            if (i == 0) {
                emit(LLMStreamChunk.ToolUseStart("c1", "senko_probe")); emit(LLMStreamChunk.ToolCallComplete("c1", "senko_probe", args("x" to 1)))
                emit(LLMStreamChunk.ToolUseStart("c2", "senko_probe")); emit(LLMStreamChunk.ToolCallComplete("c2", "senko_probe", args("x" to 2)))
                emit(LLMStreamChunk.Finished("tool_use"))
            } else answer("Done.")
        }
        val vm = vm(provider)
        attach(vm, host)
        assertNull(run(vm, provider))
        assertEquals(listOf("start {\"x\":1}", "end {\"x\":1}", "start {\"x\":2}", "end {\"x\":2}"), order)
        assertEquals(2, provider.requests.size)
    }

    @Test fun `T2 a call is shown running while it executes`() {
        lateinit var chat: ChatViewModel
        val seen = mutableListOf<String>()
        val host = Host(answers = { _, _ -> seen += delta(chat)!!.toolBlocks.single().toolStatus.toString(); EditorHostToolResult("ok", true) })
        val provider = FakeProvider { i -> if (i == 0) callTool("c1", "senko_probe", args("x" to 1)) else answer("Done.") }
        val vm = vm(provider)
        chat = vm
        attach(vm, host)
        assertNull(run(vm, provider))
        assertEquals(listOf("RUNNING"), seen)
    }

    @Test fun `T3 a call missing required arguments is refused before it runs`() {
        val provider = FakeProvider { i -> if (i == 0) callTool("c1", "file_read", JSONObject()) else answer("Done.") }
        val vm = vm(provider)
        assertNull(run(vm, provider))
        val result = vm.agentHistory[2].contentParts.single() as AgentContentPart.ToolResult
        assertEquals("Error: Tool call rejected before execution. Tool 'file_read' was called with empty arguments {} but requires: path. " +
            "The arguments your client sent were empty or missing required fields — re-issue the call with all required parameters filled in. " +
            "Do not retry with the same empty arguments.", result.content)
        assertEquals(true, result.isError)
        val block = lastAssistant(vm).toolBlocks.single { it.kind == "tool_use" }
        assertEquals(ToolBlockStatus.FAILED, block.toolStatus)
        assertEquals("chat_tool_blocked_invalid_call", block.content)
        // The run record never saw the call.
        assertEquals(0, receiptCount())
    }

    @Test fun `T4 a write whose arguments arrived cut short is refused and nothing is written`() {
        val provider = FakeProvider { i ->
            if (i == 0) {
                emit(LLMStreamChunk.ToolUseStart("w1", "file_write"))
                emit(LLMStreamChunk.ToolInputDelta("w1", "{\"tool_title\":\"Save\",\"path\":\"/var/senko/workspace/a.txt\",\"content\":\"abc"))
                emit(LLMStreamChunk.ToolCallComplete("w1", "file_write", JSONObject()))
                emit(LLMStreamChunk.Finished("tool_use"))
            } else answer("Done.")
        }
        val vm = vm(provider)
        assertNull(run(vm, provider))
        val result = vm.agentHistory[2].contentParts.single() as AgentContentPart.ToolResult
        assertEquals("Error: This call was NOT executed. Its argument stream was truncated in transit (repair strategy: truncation+\"}), " +
            "so the `content` your client sent was cut short and would have written an incomplete file to /var/senko/workspace/a.txt. " +
            "Nothing was written to disk — the target file is unchanged.\n\n" +
            "The most likely cause is the response hitting its output-token limit mid-argument. Re-issue this write in smaller pieces: " +
            "write the first part, then append the rest with follow-up calls, rather than repeating the same oversized call.", result.content)
        assertEquals(true, result.isError)
        val block = lastAssistant(vm).toolBlocks.single { it.kind == "tool_use" }
        assertEquals(ToolBlockStatus.FAILED, block.toolStatus)
        assertEquals("chat_tool_blocked_truncated_args", block.content)
        assertTrue(File(ctx.filesDir, "senko-sessions/$SID").walkTopDown().none { it.name == "a.txt" })
        assertEquals(0, receiptCount())
    }

    @Test fun `T5 a read built from cut-short arguments runs, but is shown failed and the model is told`() {
        val provider = FakeProvider { i ->
            if (i == 0) {
                emit(LLMStreamChunk.ToolUseStart("r1", "senko_probe"))
                emit(LLMStreamChunk.ToolInputDelta("r1", "{\"x\":\"1"))
                emit(LLMStreamChunk.ToolCallComplete("r1", "senko_probe", JSONObject()))
                emit(LLMStreamChunk.Finished("tool_use"))
            } else answer("Done.")
        }
        val host = Host()
        val vm = vm(provider)
        attach(vm, host)
        assertNull(run(vm, provider))
        assertEquals(listOf("senko_probe {\"x\":\"1\"}@test-main"), host.calls.filter { it != "begin" })
        val result = vm.agentHistory[2].contentParts.single() as AgentContentPart.ToolResult
        assertEquals("ok:senko_probe:{\"x\":\"1\"}\n\n<system-reminder>The argument stream for this call was truncated in transit and auto-closed by the client " +
            "(repair strategy: truncation+\"}) before execution. The arguments actually used may be incomplete — verify the result and re-issue the call " +
            "with complete arguments if anything is missing.</system-reminder>", result.content)
        assertEquals(false, result.isError)
        assertEquals(ToolBlockStatus.FAILED, lastAssistant(vm).toolBlocks.single { it.kind == "tool_use" }.toolStatus)
    }

    @Test fun `T6 a call the loop detector blocks does not run and its block says why`() {
        val host = Host()
        val provider = FakeProvider { i -> if (i == 0) callTool("c1", "nope_tool", args("x" to 1)) else answer("Done.") }
        val vm = vm(provider)
        attach(vm, host)
        repeat(10) { vm.toolLoopDetector.record("nope_tool", mapOf("x" to it), null, "Unknown tool: nope_tool") }
        assertNull(run(vm, provider))
        val expected = "[LOOP BLOCKED] CRITICAL: attempted unavailable tool 'nope_tool' 10 times. Stop retrying that missing tool and answer without it."
        val result = vm.agentHistory[2].contentParts.single() as AgentContentPart.ToolResult
        assertEquals(expected, result.content)
        assertEquals(true, result.isError)
        val block = lastAssistant(vm).toolBlocks.single { it.kind == "tool_use" }
        assertEquals(ToolBlockStatus.FAILED, block.toolStatus)
        assertEquals(expected, block.content)
        assertEquals(0, receiptCount())
    }

    @Test fun `T7 a repeat warning from the loop detector is appended to the result the model sees`() {
        val provider = FakeProvider { i -> if (i == 0) callTool("c1", "senko_probe", args("x" to 7)) else answer("Done.") }
        val vm = vm(provider)
        attach(vm, Host())
        val params = vm.parseToolParams("{\"x\":7}")
        repeat(9) { vm.toolLoopDetector.record("senko_probe", params, "ok:senko_probe:{\"x\":7}", null) }
        assertNull(run(vm, provider))
        val result = vm.agentHistory[2].contentParts.single() as AgentContentPart.ToolResult
        assertEquals("ok:senko_probe:{\"x\":7}\n\n[LOOP WARNING] You have called senko_probe 10 times with identical arguments. " +
            "If this is not making progress, stop retrying and report the task as failed.", result.content)
        // The block shows the tool's own output.
        assertEquals("ok:senko_probe:{\"x\":7}", lastAssistant(vm).toolBlocks.single { it.kind == "tool_use" }.content)
    }

    @Test fun `T8 a finished call's block takes the result's status, output, title and duration`() {
        val host = Host(answers = { _, json -> if (json.contains("1")) EditorHostToolResult("fine", true) else EditorHostToolResult("broke", false) })
        val provider = FakeProvider { i ->
            if (i == 0) {
                emit(LLMStreamChunk.ToolUseStart("c1", "senko_probe")); emit(LLMStreamChunk.ToolCallComplete("c1", "senko_probe", args("tool_title" to "First", "x" to 1)))
                emit(LLMStreamChunk.ToolUseStart("c2", "senko_probe")); emit(LLMStreamChunk.ToolCallComplete("c2", "senko_probe", args("x" to 2)))
                emit(LLMStreamChunk.Finished("tool_use"))
            } else answer("Done.")
        }
        val vm = vm(provider)
        attach(vm, host)
        assertNull(run(vm, provider))
        val blocks = lastAssistant(vm).toolBlocks.filter { it.kind == "tool_use" }
        assertEquals(listOf("SUCCESS|fine|First", "FAILED|broke|${vm.friendlyToolTitle("senko_probe")}"), blocks.map { "${it.toolStatus}|${it.content}|${it.toolTitle}" })
        assertTrue(blocks.all { it.durationMs != null && it.durationMs!! >= 0 })
        val results = vm.agentHistory[2].contentParts.map { it as AgentContentPart.ToolResult }
        assertEquals(listOf("c1|senko_probe|fine|false", "c2|senko_probe|broke|true"), results.map { "${it.id}|${it.name}|${it.content}|${it.isError}" })
    }

    @Test fun `T9 an image a tool returns rides on its result`() {
        val png = byteArrayOf(1, 2, 3)
        val host = Host(answers = { _, _ -> EditorHostToolResult("shot", true, imagePng = png) })
        val provider = FakeProvider { i -> if (i == 0) callTool("c1", "senko_probe", args("x" to 1)) else answer("Done.") }
        val vm = vm(provider)
        vm.currentModel = LLMModel("v", "V", "fake", inputModalities = listOf("text", "image"))
        attach(vm, host)
        assertNull(run(vm, provider))
        val result = vm.agentHistory[2].contentParts.single() as AgentContentPart.ToolResult
        assertEquals(listOf(1, 2, 3), result.imageData!!.map { it.toInt() })
        assertEquals("image/png", result.imageMimeType)
    }

    @Test fun `T9b a model that takes no pictures is told so and gets none`() {
        val host = Host(answers = { _, _ -> EditorHostToolResult("shot", true, imagePng = byteArrayOf(1, 2, 3)) })
        val provider = FakeProvider { i -> if (i == 0) callTool("c1", "senko_probe", args("x" to 1)) else answer("Done.") }
        val vm = vm(provider)
        attach(vm, host)
        assertNull(run(vm, provider))
        val result = vm.agentHistory[2].contentParts.single() as AgentContentPart.ToolResult
        assertNull(result.imageData)
        assertEquals("shot\n" + com.usesenko.app.ui.editor.host.EDITOR_UNSEEN_NOTE, result.content)
    }

    @Test fun `T10 each executed call is written to the run record before it runs and completed after`() {
        lateinit var chat: ChatViewModel
        var receiptDuring: JSONObject? = null
        val host = Host(answers = { _, _ -> receiptDuring = sessionRecord().getJSONObject("receipts").getJSONObject("c1"); EditorHostToolResult("fine", true) })
        val provider = FakeProvider { i -> if (i == 0) callTool("c1", "senko_probe", args("x" to 1)) else answer("Done.") }
        val vm = vm(provider)
        chat = vm
        attach(vm, host)
        assertNull(run(vm, provider))
        assertTrue(!receiptDuring!!.has("output"))
        val receipt = sessionRecord().getJSONObject("receipts").getJSONObject("c1")
        assertEquals(listOf("c1", "senko_probe", "fine", "true"),
            listOf(receipt.getString("toolId"), receipt.getString("name"), receipt.getString("output"), receipt.getBoolean("succeeded").toString()))
    }

    private fun writeInterruptedRecord(receipt: JSONObject) {
        journalDir().mkdirs()
        val record = JSONObject().put("id", "old-run").put("sessionId", SID).put("state", "cancelled").put("partialResponse", "")
            .put("receipts", JSONObject().put(receipt.getString("toolId"), receipt))
        File(journalDir(), "session-${sha256(SID)}.json").writeText(record.toString())
    }

    @Test fun `T11 a resumed run takes a shell command's recorded result instead of running it again`() {
        writeInterruptedRecord(JSONObject().put("toolId", "old").put("name", "shell_execute")
            .put("fingerprint", sha256("shell_execute" + "{\"command\":\"ls\",\"tool_title\":\"List\"}")).put("output", "a.txt").put("succeeded", true))
        val provider = FakeProvider { i -> if (i == 0) callTool("c9", "shell_execute", args("tool_title" to "List", "command" to "ls")) else answer("Done.") }
        val vm = vm(provider)
        assertNull(run(vm, provider, resume = true))
        val result = vm.agentHistory[2].contentParts.single() as AgentContentPart.ToolResult
        assertEquals("a.txt|false", "${result.content}|${result.isError}")
        assertEquals(ToolBlockStatus.SUCCESS, lastAssistant(vm).toolBlocks.single { it.kind == "tool_use" }.toolStatus)
        assertEquals("old-run", sessionRecord().getString("id"))
        assertEquals("completed", sessionRecord().getString("state"))
    }

    @Test fun `T12 a resumed run refuses a shell command whose earlier result is unknown`() {
        writeInterruptedRecord(JSONObject().put("toolId", "old").put("name", "shell_execute").put("fingerprint", "other"))
        val provider = FakeProvider { i -> if (i == 0) callTool("c9", "shell_execute", args("tool_title" to "List", "command" to "ls")) else answer("Done.") }
        val vm = vm(provider)
        val thrown = run(vm, provider, resume = true)
        assertTrue(thrown is IllegalStateException)
        assertEquals("This task was interrupted. Review the saved results before requesting another device action; Senko will not repeat an uncertain shell command.", thrown!!.message)
        assertEquals(1, provider.requests.size)
        assertEquals("interrupted", sessionRecord().getString("state"))
        // Nothing of the iteration was stored: the tool round never finished.
        assertEquals(0, db.rowsOf().size)
    }

    @Test fun `T13 Stop during a tool cancels it, records no result and makes no further request`() {
        val host = Host()
        val provider = FakeProvider { i -> if (i == 0) callTool("c1", "senko_wait_here", args("x" to 1)) else answer("never") }
        val vm = vm(provider)
        attach(vm, host)
        vm.agentHistory += user("Hello")
        val job = kotlinx.coroutines.CoroutineScope(Dispatchers.IO).launch { vm.runAgentLoop(provider, "SYSTEM") }
        await(host.entered)
        runBlocking { job.cancelAndJoin() }
        main.flush()
        assertEquals(1, provider.requests.size)
        assertEquals("cancelled", sessionRecord().getString("state"))
        assertTrue(!sessionRecord().getJSONObject("receipts").getJSONObject("c1").has("output"))
        // The loop stored nothing for the iteration; Stop's own clean-up does that.
        assertEquals(0, db.rowsOf().size)
        assertEquals(listOf(EditorMessageOutcome.STOPPED), host.ends)
    }

    @Test fun `T14 an untracked run leaves the tool status line alone`() {
        val before = SessionActivityTracker.currentToolName.value
        val provider = FakeProvider { i -> if (i == 0) callTool("c1", "senko_probe", args("x" to 1)) else answer("Done.") }
        val vm = vm(provider)
        attach(vm, Host())
        assertNull(run(vm, provider))
        assertEquals(before, SessionActivityTracker.currentToolName.value)
    }

    @Test fun `T15 a tool that throws ends the run with that error`() {
        val host = Host(answers = { _, _ -> throw IllegalStateException("host broke") })
        val provider = FakeProvider { i -> if (i == 0) callTool("c1", "senko_probe", args("x" to 1)) else answer("never") }
        val vm = vm(provider)
        attach(vm, host)
        val thrown = run(vm, provider)
        assertEquals("host broke", thrown!!.message)
        assertEquals(1, provider.requests.size)
        assertEquals(listOf(EditorMessageOutcome.FAILED), host.ends)
        assertEquals("interrupted", sessionRecord().getString("state"))
    }

    @Test fun `T16 a tool that throws a cancellation ends the run as stopped though nobody stopped it`() {
        val host = Host(answers = { _, _ -> throw CancellationException("tool gave up") })
        val provider = FakeProvider { i -> if (i == 0) callTool("c1", "senko_probe", args("x" to 1)) else answer("never") }
        val vm = vm(provider)
        attach(vm, host)
        val thrown = run(vm, provider)
        assertTrue(thrown is CancellationException)
        assertEquals(1, provider.requests.size)
        assertEquals(listOf(EditorMessageOutcome.STOPPED), host.ends)
        assertEquals("cancelled", sessionRecord().getString("state"))
        assertEquals(0, db.rowsOf().size)
    }

    // ── X: the tools themselves ─────────────────────────────────────────

    private fun exec(vm: ChatViewModel, name: String, json: String, blocks: MutableList<AssistantBlock> = mutableListOf()) =
        runBlocking(Dispatchers.IO) { vm.executeTool(name, json, "t1", blocks, "a1", "") }

    @Test fun `X1 an unknown tool answers that it is unknown`() {
        val vm = vm()
        val r = exec(vm, "nope_tool", "{}")
        assertEquals("Unknown tool: nope_tool|false", "${r.output}|${r.success}")
    }

    @Test fun `X3 a shell call without a command is refused with the call's title`() {
        val vm = vm()
        val r = exec(vm, "shell_execute", "{\"command\":\"  \",\"tool_title\":\"Run it\"}")
        assertEquals("Error: 'command' is required|false|Run it", "${r.output}|${r.success}|${r.toolTitle}")
        val r2 = exec(vm, "shell_execute", "{}")
        assertEquals("Error: 'command' is required|false|shell_execute", "${r2.output}|${r2.success}|${r2.toolTitle}")
        val r3 = exec(vm, "shell_execute", "not json")
        assertEquals(false, r3.success)
        assertTrue(r3.output, r3.output.startsWith("Error: "))
    }

    @Test fun `X4 a browser call that cannot be read is refused`() {
        val vm = vm()
        val r = exec(vm, "browser_use", "{}")
        assertEquals("Error: Invalid browser_use input|false", "${r.output}|${r.success}")
    }

    @Test fun `X5 memory tools without a memory store say memory is not available`() {
        val vm = vm()
        assertEquals("Error: Memory not available|false", exec(vm, "memory_write", "{\"content\":\"x\"}").let { "${it.output}|${it.success}" })
        assertEquals("Error: Memory not available|false", exec(vm, "memory_get", "{}").let { "${it.output}|${it.success}" })
        assertEquals(emptyList<MemoryToolRecord>(), vm._memoryToolRecords.value)
    }

    @Test fun `X6 a memory write with memory off is refused and not recorded`() {
        val vm = vm()
        ChatVmHarness.set(vm, "memoryRepository", MemoryRepository(File(root, "memory")))
        vm._memoryEnabled.value = false
        val r = exec(vm, "memory_write", "{\"content\":\"remember\"}")
        assertEquals("Memory writes are disabled for this session (user toggled /memory off). Reads remain available.|false|chat_tool_memory_disabled_title",
            "${r.output}|${r.success}|${r.toolTitle}")
        assertEquals(emptyList<MemoryToolRecord>(), vm._memoryToolRecords.value)
    }

    @Test fun `X7 memory writes and reads are recorded for the memory sheet`() {
        val vm = vm()
        ChatVmHarness.set(vm, "memoryRepository", MemoryRepository(File(root, "memory")))
        val w = exec(vm, "memory_write", "{\"tool_title\":\"Remember\",\"content\":\"\\n  \\nLikes tea\\nand cake\"}")
        assertEquals(true, w.success)
        val g = exec(vm, "memory_get", "{\"tool_title\":\"Recall\",\"keywords\":\"tea\"}")
        assertEquals(true, g.success)
        val g2 = exec(vm, "memory_get", "{\"tool_title\":\"Recall all\"}")
        val records = vm._memoryToolRecords.value
        assertEquals(listOf("Remember|true|Likes tea", "Recall|false|memory_tool_search_preview(tea)", "Recall all|false|${g2.output.take(100)}"),
            records.map { "${it.title}|${it.isWrite}|${it.preview}" })
        assertEquals("\n  \nLikes tea\nand cake", records[0].writtenContent)
        assertEquals(w.output, records[0].output)
        assertEquals("tea", records[1].keywords)
        assertEquals("Remember", w.toolTitle)
    }

    @Test fun `X8 the vision placeholder is null for a model that sees images or when no vision group is set`() {
        val vm = vm()
        assertNull(vm.visionPlaceholderFor("/var/senko/attachments/a.png"))
        vm.currentModel = LLMModel("v", "V", "fake", inputModalities = listOf("text", "image"))
        assertNull(vm.visionPlaceholderFor("/var/senko/attachments/a.png"))
    }

    @Test fun `X9 an image that cannot be read is reported as the read tool reports it`() {
        val vm = vm()
        val r = exec(vm, "read_image", "{\"tool_title\":\"Look\",\"path\":\"/var/senko/workspace/missing.png\"}")
        assertEquals(false, r.success)
        assertNull(r.imageData)
    }

    // ── H: after a tool round ───────────────────────────────────────────

    @Test fun `H1 after the round the bubble shows every block and waits for the model again`() {
        lateinit var chat: ChatViewModel
        var seen: StreamingDelta? = null
        val provider = FakeProvider { i ->
            if (i == 0) callTool("c1", "senko_probe", args("x" to 1), text = "Checking.") else { seen = delta(chat); answer("Done.") }
        }
        val vm = vm(provider)
        chat = vm
        attach(vm, Host())
        assertNull(run(vm, provider))
        assertEquals(true, seen!!.isAwaitingModelResponse)
        assertEquals("Checking.", seen!!.content)
        assertEquals(listOf("text:null", "tool_use:SUCCESS"), seen!!.toolBlocks.map { "${it.kind}:${it.toolStatus}" })
    }

    @Test fun `H2 the iteration is stored as an assistant row, then the results as a user row, in that order`() {
        val vm = vm(FakeProvider { i -> if (i == 0) callTool("c1", "senko_probe", args("x" to 1), text = "Checking.") else answer("Done.") })
        attach(vm, Host())
        assertNull(run(vm, vm.currentProvider as FakeProvider))
        assertEquals(listOf("assistant", "user", "assistant"), db.rowsOf().map { it.role })
        val turn = rowJson(db.rowsOf()[0])
        assertEquals("text|Checking.", turn.getJSONObject(0).let { "${it.getString("type")}|${it.getString("value")}" })
        val call = turn.getJSONObject(1)
        assertEquals("toolUse", call.getString("type"))
        assertEquals("c1", call.getJSONObject("value").getString("toolUseId"))
        assertEquals("{\"x\":1}", call.getJSONObject("value").getString("input"))
        assertEquals(vm.friendlyToolTitle("senko_probe"), call.getJSONObject("value").getString("description"))
        assertEquals("fake-model", db.rowsOf()[0].modelId)
        val results = rowJson(db.rowsOf()[1]).getJSONObject(0)
        assertEquals("toolResult", results.getString("type"))
        assertEquals("ok:senko_probe:{\"x\":1}", results.getJSONObject("value").getString("output"))
        assertEquals(true, results.getJSONObject("value").getBoolean("success"))
        assertTrue(db.threads.none { it.endsWith("@test-main") })
    }

    @Test fun `H3 the history holds the row ids of the iteration and of its results`() {
        val vm = vm(FakeProvider { i -> if (i == 0) callTool("c1", "senko_probe", args("x" to 1)) else answer("Done.") })
        attach(vm, Host())
        assertNull(run(vm, vm.currentProvider as FakeProvider))
        val rows = db.rowsOf()
        // No text: the iteration's row holds only the call.
        assertEquals(rows[0].id, vm.agentHistory[1].dbMessageId)
        assertEquals(rows[1].id, vm.agentHistory[2].dbMessageId)
        assertEquals(LLMMessage.Role.USER, vm.agentHistory[2].role)
        assertEquals("", vm.agentHistory[2].content)
        // The final reply's entry gets no row id.
        assertEquals(rows[2].role, "assistant")
        assertNull(vm.agentHistory[3].dbMessageId)
    }

    @Test fun `H4 the session list shows what the model said before its tools run`() {
        val atToolStart = mutableListOf<List<String>>()
        val host = Host(answers = { _, _ -> atToolStart += db.snapshot(); EditorHostToolResult("ok", true) })
        val vm = vm(FakeProvider { i -> if (i == 0) callTool("c1", "senko_probe", args("x" to 1), text = "Looking it up.") else answer("Done.") })
        attach(vm, host)
        db.log.clear()
        assertNull(run(vm, vm.currentProvider as FakeProvider))
        // When the tool runs, the preview is already saved and the iteration's row is not.
        val seen = atToolStart.single()
        assertTrue(seen.toString(), "updateLastMessage(s1,Looking it up.)" in seen)
        assertTrue(seen.toString(), "insertMessage(s1,assistant)" !in seen)
    }

    @Test fun `H5 a title is asked for after the first iteration only`() {
        val vm = vm(FakeProvider { i -> if (i < 2) callTool("c$i", "senko_probe", args("x" to i)) else answer("Done.") })
        attach(vm, Host())
        vm._sessionTitle.value = ""
        ChatVmHarness.set(vm, "TITLE_MAX_ATTEMPTS", 5)
        assertNull(run(vm, vm.currentProvider as FakeProvider))
        assertEquals(1, vm.titleGenerationAttempts)
    }

    @Test fun `H6 a prompt queued during a tool starts a new bubble after the round and the resume offer is dropped`() {
        lateinit var chat: ChatViewModel
        val host = Host(answers = { _, _ ->
            chat._isStreaming.value = true
            withContextMain { chat.enqueuePrompt("And this?") }
            chat._canResume.value = true
            EditorHostToolResult("ok", true)
        })
        val provider = FakeProvider { i -> if (i == 0) callTool("c1", "senko_probe", args("x" to 1), text = "First.") else answer("Second.") }
        val vm = vm(provider)
        chat = vm
        attach(vm, host)
        assertNull(run(vm, provider))
        val bubbles = vm._messages.value.map { "${it.role}:${it.content}" }
        assertEquals(listOf("assistant:First.", "user:And this?", "assistant:Second."), bubbles)
        assertEquals(false, vm._canResume.value)
        assertEquals("And this?", provider.requests[1].last.content)
    }

    @Test fun `H7 known bug - a queued prompt whose row cannot be stored is lost and the run goes on as if none were queued`() {
        lateinit var chat: ChatViewModel
        val host = Host(answers = { _, _ ->
            chat._isStreaming.value = true
            withContextMain { chat.enqueuePrompt("Lost?") }
            EditorHostToolResult("ok", true)
        })
        val provider = FakeProvider { i -> if (i == 0) callTool("c1", "senko_probe", args("x" to 1)) else answer("Second.") }
        val vm = vm(provider)
        chat = vm
        attach(vm, host)
        // The first user row is the tool results; the second, the queued prompt's, fails.
        db.failUserFrom = 2
        assertNull(run(vm, provider))
        assertEquals(2, provider.requests.size)
        // The bridge entry went into history before the failing write and stays there (chat-send-queue-stop known bug 11).
        val bridge = "(Interrupted mid-task by a new user message. Decide based on the new message and overall context whether the prior task should continue — do not forget or abandon it unless the user explicitly says to stop, or the new message makes clear it is no longer needed.)"
        assertEquals(listOf("USER", "ASSISTANT", "USER", "ASSISTANT:$bridge"),
            provider.requests[1].messages.map { if (it.content == bridge) "${it.role}:${it.content}" else it.role.toString() })
        assertEquals(emptyList<QueuedPrompt>(), vm._promptQueue.value)
        assertEquals(true, vm._messages.value.single { it.content == "Lost?" }.isQueued)
        assertEquals("Second.", lastAssistant(vm).content)
    }

    @Test fun `H8 a store failure while saving the round ends the run with the store's error`() {
        val provider = FakeProvider { i -> if (i == 0) callTool("c1", "senko_probe", args("x" to 1)) else answer("never") }
        val vm = vm(provider)
        attach(vm, Host())
        db.failRole = "user"
        val thrown = run(vm, provider)
        assertEquals("db failed: insert user", thrown!!.message)
        assertEquals(1, provider.requests.size)
        // The iteration's own row was stored before the failing results row.
        assertEquals(listOf("assistant"), db.rowsOf().map { it.role })
    }

    private suspend fun withContextMain(block: () -> Unit) = kotlinx.coroutines.withContext(Dispatchers.Main) { block() }

    // ── N: an iteration without tool calls ends the run ─────────────────

    @Test fun `N1 the final iteration commits the bubble, stores the reply and adds it to history`() {
        val vm = vm()
        assertNull(run(vm, vm.currentProvider as FakeProvider))
        val bubble = lastAssistant(vm)
        assertEquals(listOf("Done.", "false", "false"), listOf(bubble.content, bubble.isStreaming.toString(), bubble.isAwaitingModelResponse.toString()))
        assertEquals("Done.", rowJson(db.rowsOf("assistant").single()).getJSONObject(0).getString("value"))
        assertEquals(listOf("USER:Hello", "ASSISTANT:Done."), vm.agentHistory.map { "${it.role}:${it.content}" })
        assertNull(vm.agentHistory.last().dbMessageId)
        assertEquals(false, vm._canResume.value)
    }

    @Test fun `N2 a reply cut off without a finish reason is shown as interrupted and resumable`() {
        val vm = vm(FakeProvider { emit(LLMStreamChunk.Text("Half a sent")) })
        vm._sessionTitle.value = ""
        assertNull(run(vm, vm.currentProvider as FakeProvider))
        main.flush()
        assertEquals("chat_error_stream_dropped_partial", lastAssistant(vm).error)
        assertEquals("Half a sent", lastAssistant(vm).content)
        assertEquals(true, vm._canResume.value)
        assertEquals(1, db.rowsOf("assistant").size)
        // No title is asked for on this path.
        assertEquals(0, vm.titleGenerationAttempts)
        assertEquals("interrupted", sessionRecord().getString("state"))
    }

    @Test fun `N3 an empty reply with a clean finish gets a hint, a near-full context a different one`() {
        for (finish in listOf("stop", "end_turn", null)) {
            val vm = vm(FakeProvider { empty(finish) })
            assertNull(run(vm, vm.currentProvider as FakeProvider))
            assertEquals("finish $finish", "error_empty_response_generic", lastAssistant(vm).error)
        }
        val vm = vm(FakeProvider {
            emit(LLMStreamChunk.Usage(LLMUsage(inputTokens = 1, outputTokens = 0, latestContextTokens = 140_001)))
            empty()
        })
        assertNull(run(vm, vm.currentProvider as FakeProvider))
        assertEquals("error_empty_response_context_large", lastAssistant(vm).error)
        val vm2 = vm(FakeProvider {
            emit(LLMStreamChunk.Usage(LLMUsage(inputTokens = 1, outputTokens = 0, latestContextTokens = 140_000)))
            empty()
        })
        assertNull(run(vm2, vm2.currentProvider as FakeProvider))
        assertEquals("error_empty_response_generic", lastAssistant(vm2).error)
    }

    @Test fun `N4 known bug - an empty reply with another finish reason ends the run with a blank bubble`() {
        val vm = vm(FakeProvider { empty("length") })
        assertNull(run(vm, vm.currentProvider as FakeProvider))
        assertNull(lastAssistant(vm).error)
        assertEquals("", lastAssistant(vm).content)
        assertEquals("completed", sessionRecord().getString("state"))
    }

    @Test fun `N5 known bug - an empty reply after a tool round of the same run gets no hint and no retry`() {
        val vm = vm(FakeProvider { i -> if (i == 0) callTool("c1", "senko_probe", args("x" to 1)) else empty() })
        attach(vm, Host())
        assertNull(run(vm, vm.currentProvider as FakeProvider))
        assertEquals(2, (vm.currentProvider as FakeProvider).requests.size)
        assertNull(lastAssistant(vm).error)
    }

    @Test fun `N6 the empty-reply hint keeps the empty entry in history and is stored on the last stored assistant row`() {
        val vm = vm(FakeProvider { empty() })
        db.log.clear()
        assertNull(run(vm, vm.currentProvider as FakeProvider))
        main.flush()
        awaitUntil("error stored") { db.snapshot().any { it.startsWith("updateLastAssistantError") } }
        assertEquals(listOf("USER:Hello:1", "ASSISTANT::0"), vm.agentHistory.map { "${it.role}:${it.content}:${it.contentParts.size}" })
        assertEquals(0, db.rowsOf("assistant").size)
        assertEquals(listOf("updateLastAssistantError(s1,error_empty_response_generic)"), db.snapshot().filter { it.startsWith("updateLastAssistantError") })
    }

    @Test fun `N7 thinking alone is not visible content`() {
        val vm = vm(FakeProvider(reasoning = true) { emit(LLMStreamChunk.ThinkingDelta("hmm")); emit(LLMStreamChunk.Finished("stop")) })
        assertNull(run(vm, vm.currentProvider as FakeProvider))
        assertEquals("error_empty_response_generic", lastAssistant(vm).error)
    }

    @Test fun `N8 the empty-reply retry takes an iteration of its own`() {
        val vm = vm(FakeProvider { i -> if (i == 0) empty() else answer("Recovered.") })
        vm._sessionTitle.value = ""
        vm.agentHistory += user("Hello")
        vm.agentHistory += LLMMessage(LLMMessage.Role.ASSISTANT, "", contentParts = listOf(AgentContentPart.ToolUse("c1", "file_read", JSONObject())))
        vm.agentHistory += LLMMessage(LLMMessage.Role.USER, "", contentParts = listOf(AgentContentPart.ToolResult("c1", "file_read", "result")))
        assertNull(run(vm, vm.currentProvider as FakeProvider))
        assertEquals("Recovered.", lastAssistant(vm).content)
        assertNull(lastAssistant(vm).error)
        // The answer came on the second iteration, so no title was asked for; the reminder stays in history.
        assertEquals(0, vm.titleGenerationAttempts)
        assertEquals("result$emptyToolReminder", (vm.agentHistory[2].contentParts.single() as AgentContentPart.ToolResult).content)
    }

    // ── L: the iteration limit ──────────────────────────────────────────

    @Test fun `L1 a run that keeps calling tools stops after 200 iterations, resumable, with the limit error`() {
        val host = Host()
        val provider = FakeProvider { i -> callTool("c$i", "senko_probe", args("x" to i)) }
        val vm = vm(provider)
        attach(vm, host)
        assertNull(run(vm, provider))
        main.flush()
        assertEquals(200, provider.requests.size)
        assertEquals("chat_error_max_agent_turns[200](200)", lastAssistant(vm).error)
        assertEquals(false, lastAssistant(vm).isStreaming)
        assertEquals(false, lastAssistant(vm).isAwaitingModelResponse)
        assertEquals(true, vm._canResume.value)
        assertEquals(listOf(EditorMessageOutcome.LIMIT), host.ends)
        assertEquals("interrupted", sessionRecord().getString("state"))
    }

    // ── C: mid-run compaction hand-off ──────────────────────────────────

    private val tooLarge = "context_too_large"

    @Test fun `C1 a compaction mid-run seals the bubble and the run continues in a new one below the divider`() {
        val provider = FakeProvider { i ->
            when (i) {
                0 -> callTool("c1", "senko_probe", args("x" to 1), text = "Step one.")
                1 -> throw LLMError.ProviderError(tooLarge)
                else -> answer("Final.")
            }
        }
        val vm = vm(provider)
        attach(vm, Host())
        db.rows += MessageEntity(id = "u1", sessionId = SID, role = "user", sortOrder = 0, createdAt = 0,
            partsJson = "[{\"type\":\"text\",\"value\":\"Hello\"}]")
        assertNull(run(vm, provider))
        val list = vm._messages.value
        assertEquals(listOf("assistant", "system", "assistant"), list.map { it.role })
        assertEquals(1, infoRows(vm).size)
        val first = list.first { it.role == "assistant" }
        val last = list.last { it.role == "assistant" }
        assertTrue(first.id != last.id)
        assertEquals(listOf("Step one.", "false"), listOf(first.content, first.isStreaming.toString()))
        assertEquals("Final.", last.content)
        assertEquals(listOf("text"), last.toolBlocks.map { it.kind })
        assertEquals(3, provider.requests.size)
        assertTrue(list.indexOf(first) < list.indexOfLast { it.role == "system" })
        assertTrue(list.indexOfLast { it.role == "system" } < list.indexOf(last))
    }

    @Test fun `C2 a provider that rejects the context again after the rescue compaction stops the run, resumable`() {
        val provider = FakeProvider { throw LLMError.ProviderError(tooLarge) }
        val vm = vm(provider)
        db.rows += MessageEntity(id = "u1", sessionId = SID, role = "user", sortOrder = 0, createdAt = 0,
            partsJson = "[{\"type\":\"text\",\"value\":\"Hello\"}]")
        assertNull(run(vm, provider))
        main.flush()
        assertTrue(infoRows(vm).toString(), infoRows(vm).last() == "compact:chat_context_full_cannot_reduce")
        assertEquals(true, vm._canResume.value)
        val bubble = lastAssistant(vm)
        assertEquals(listOf("false", "false"), listOf(bubble.isStreaming.toString(), bubble.isAwaitingModelResponse.toString()))
        assertNull(bubble.error)
        // No retry delay and no fallback for a context rejection.
        assertEquals(2, provider.requests.size)
        assertEquals("interrupted", sessionRecord().getString("state"))
    }

    @Test fun `C3 a compaction before the bubble produced anything drops the empty bubble`() {
        val provider = FakeProvider { i -> if (i == 0) throw LLMError.ProviderError(tooLarge) else answer("After.") }
        val vm = vm(provider)
        db.rows += MessageEntity(id = "u1", sessionId = SID, role = "user", sortOrder = 0, createdAt = 0,
            partsJson = "[{\"type\":\"text\",\"value\":\"Hello\"}]")
        assertNull(run(vm, provider))
        assertEquals(listOf("After."), assistants(vm).map { it.content })
    }

    @Test fun `C4 known bug - a rejected attempt's partial blocks stay and seal into the bubble before the divider`() {
        val provider = FakeProvider { i ->
            if (i == 0) { emit(LLMStreamChunk.Text("Partial")); throw LLMError.ProviderError(tooLarge) } else answer("After.")
        }
        val vm = vm(provider)
        db.rows += MessageEntity(id = "u1", sessionId = SID, role = "user", sortOrder = 0, createdAt = 0,
            partsJson = "[{\"type\":\"text\",\"value\":\"Hello\"}]")
        assertNull(run(vm, provider))
        val sealed = assistants(vm).first()
        assertEquals("", sealed.content)
        assertEquals(listOf("text:Partial"), sealed.toolBlocks.map { "${it.kind}:${it.content}" })
        assertEquals("After.", assistants(vm).last().content)
        assertEquals(2, assistants(vm).size)
    }

    // ── F: errors, retries and fallback ─────────────────────────────────

    @Test fun `F1 a network error is retried on the same provider after 1 and 2 seconds, with a countdown note`() {
        lateinit var chat: ChatViewModel
        val notes = mutableListOf<String?>()
        val provider = FakeProvider { i ->
            notes += "${chat._autoRetryAttempt.value}:${assistants(chat).last().error}"
            if (i < 2) throw LLMError.NetworkError(java.io.IOException("offline")) else answer("Back.")
        }
        val vm = vm(provider)
        chat = vm
        val (thrown, elapsed) = runVirtual(vm, provider)
        assertNull(thrown)
        assertEquals(3, provider.requests.size)
        assertEquals(3_000L, elapsed)
        // The note is cleared before each new attempt; the attempt count stays up until a stream succeeds.
        assertEquals(listOf<String?>("0:null", "1:null", "2:null"), notes)
        assertEquals(0, vm._autoRetryAttempt.value)
        assertEquals(0, vm._autoRetryCountdown.value)
        assertEquals("Back.", lastAssistant(vm).content)
    }

    /** A loop on a test dispatcher whose virtual clock only moves when the test says. */
    private inner class Stepped(vm: ChatViewModel, provider: FakeProvider) {
        val scheduler = kotlinx.coroutines.test.TestCoroutineScheduler()
        val job: Job = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.test.StandardTestDispatcher(scheduler)).launch {
            try { vm.runAgentLoop(provider, "SYSTEM") } catch (_: CancellationException) {}
        }

        /** Runs what is due now, including work coming back from Main, until [condition] holds. */
        fun until(what: String, condition: () -> Boolean) {
            val deadline = System.currentTimeMillis() + 5_000
            while (true) {
                scheduler.runCurrent()
                main.flush()
                scheduler.runCurrent()
                if (condition()) return
                check(System.currentTimeMillis() < deadline) { "timed out waiting for $what" }
                Thread.sleep(1)
            }
        }
    }

    @Test fun `F2 the retry note names the error and the attempt and shows during the countdown`() {
        val provider = FakeProvider { i -> if (i == 0) throw LLMError.TransientError("blip") else answer("Back.") }
        val vm = vm(provider)
        vm.agentHistory += user("Hello")
        val run = Stepped(vm, provider)
        run.until("countdown") { vm._autoRetryCountdown.value == 1 }
        assertEquals("chat_error_retrying(Transient error: blip,1,3)", lastAssistant(vm).error)
        assertEquals(1, vm._autoRetryAttempt.value)
        assertEquals(true, lastAssistant(vm).isStreaming)
        assertEquals(1, provider.requests.size)
        run.scheduler.advanceTimeBy(999)
        run.until("still counting") { true }
        assertEquals(1, provider.requests.size)
        run.scheduler.advanceTimeBy(1)
        run.until("run ends") { run.job.isCompleted }
        assertEquals(2, provider.requests.size)
        assertNull(lastAssistant(vm).error)
        assertEquals("Back.", lastAssistant(vm).content)
    }

    @Test fun `F3 only 5xx-looking provider errors are retried, and any three digits from 500 to 599 count`() {
        for ((detail, attempts) in listOf("HTTP 502 bad gateway" to 4, "connect to port 5432 refused" to 4, "HTTP 400 bad request" to 1)) {
            val provider = FakeProvider { throw LLMError.ProviderError(detail) }
            val vm = vm(provider)
            val (thrown, _) = runVirtual(vm, provider)
            assertEquals(detail, attempts, provider.requests.size)
            assertEquals("Provider error: $detail", thrown!!.message)
        }
    }

    @Test fun `F4 a rate limit is not retried and, with nothing to fall back to, is thrown as it is`() {
        val provider = FakeProvider { throw LLMError.RateLimited() }
        val vm = vm(provider)
        val (thrown, elapsed) = runVirtual(vm, provider)
        assertEquals(1, provider.requests.size)
        assertEquals(0L, elapsed)
        assertTrue(thrown is LLMError.RateLimited)
        assertEquals("Rate limited — please try again later", thrown!!.message)
    }

    @Test fun `F5 other errors fall back only with the always strategy`() {
        val p1 = FakeProvider("model-a", "Model A") { throw LLMError.InvalidApiKey("bad") }
        val b1 = FakeProvider("model-b", "Model B") { answer("From B.") }
        val vm1 = vm(p1)
        assertTrue(run(vm1, p1, listOf(candidate(b1, "entry-b"))) is LLMError.InvalidApiKey)
        assertEquals(0, b1.requests.size)

        val p2 = FakeProvider("model-a", "Model A") { throw LLMError.InvalidApiKey("bad") }
        val b2 = FakeProvider("model-b", "Model B") { answer("From B.") }
        val vm2 = vm(p2)
        assertNull(run(vm2, p2, listOf(candidate(b2, "entry-b")), FallbackStrategy.always))
        assertEquals("From B.", lastAssistant(vm2).content)
        assertEquals("⚠️ Model A: Invalid API key: bad\n🔄 chat_fallback_switched_to(Model B)",
            lastAssistant(vm2).toolBlocks.single { it.kind == "info" }.content)
    }

    @Test fun `F6 a successful fallback notes the switch at the top of the bubble and flashes the model on a real change`() {
        val primary = FakeProvider("model-a", "Model A") { throw LLMError.ProviderError("HTTP 500 boom") }
        val backup = FakeProvider("model-b", "Model B") { answer("From B.") }
        val vm = vm(primary)
        val (thrown, _) = runVirtual(vm, primary, listOf(candidate(backup, "entry-b")))
        assertNull(thrown)
        val info = lastAssistant(vm).toolBlocks.first()
        assertEquals(listOf("fallback_info_0", "info", "Switched model", "SUCCESS", "⚠️ Model A: HTTP 500 boom\n🔄 chat_fallback_switched_to(Model B)"),
            listOf(info.id, info.kind, info.toolTitle, info.toolStatus.toString(), info.content))
        assertEquals("From B.", lastAssistant(vm).content)
        assertEquals("Model B", vm._modelName.value)
        assertEquals(1, vm._fallbackTrigger.value)
        assertTrue(vm.currentProvider === backup)
        // The entry is not in the store: the entry, model and binding stay as they were.
        assertNull(vm._activeEntryId.value)
        assertEquals(primary.model, vm.currentModel)
        assertTrue(db.snapshot().none { it.startsWith("updateSessionBinding") })
    }

    @Test fun `F7 within a model group the fallback binding names the group and the entry`() {
        val inst = ProviderInstance("inst-b", "", ProviderType.openAI, ProviderCredential.apiKey)
        val entry = ModelEntry("inst-b", LLMModel("model-b", "Model B", "vendor-b"), uuid = "x")
        val vm = vm(FakeProvider("model-a", "Model A") { throw LLMError.RateLimited() },
            ProviderConfig(instances = mutableListOf(inst), modelEntries = mutableListOf(entry)))
        vm._selectedGroupId.value = "g1"
        val backup = FakeProvider("model-b", "Model B") { answer("From B.") }
        assertNull(run(vm, vm.currentProvider as FakeProvider, listOf(candidate(backup, "inst-b/model-b"))))
        awaitUntil("binding saved") { db.snapshot().any { it.startsWith("updateSessionBinding") } }
        assertEquals(listOf("updateSessionBinding(s1,{\"type\":\"group\",\"groupId\":\"g1\",\"lastEntryId\":\"inst-b/model-b\"},model-b)"),
            db.snapshot().filter { it.startsWith("updateSessionBinding") })
        // An instance without a label shows the model's vendor.
        assertEquals("vendor-b", vm._providerName.value)
        assertEquals("model-b", vm.currentModel!!.id)
    }

    @Test fun `F8 known bug - the retry count is per iteration, so a fallback after retries gets none`() {
        val primary = FakeProvider("model-a", "Model A") { throw LLMError.ProviderError("HTTP 503") }
        val backup = FakeProvider("model-b", "Model B") { throw LLMError.ProviderError("HTTP 503") }
        val vm = vm(primary)
        val (thrown, elapsed) = runVirtual(vm, primary, listOf(candidate(backup, "entry-b")))
        assertEquals(4, primary.requests.size)
        assertEquals(1, backup.requests.size)
        assertEquals(7_000L, elapsed)
        assertEquals("Provider error: ⚠️ Model A: HTTP 503\nProvider error: HTTP 503", thrown!!.message)
    }

    @Test fun `F9 known bug - a retried stream renames its call ids and the call loses its block`() {
        val provider = FakeProvider { i ->
            when (i) {
                0 -> { emit(LLMStreamChunk.ToolUseStart("c1", "senko_probe")); throw LLMError.NetworkError(java.io.IOException("drop")) }
                1 -> callTool("c1", "senko_probe", args("x" to 1))
                else -> answer("Done.")
            }
        }
        val vm = vm(provider)
        attach(vm, Host())
        val (thrown, _) = runVirtual(vm, provider)
        assertNull(thrown)
        val blocks = lastAssistant(vm).toolBlocks.filter { it.kind == "tool_use" }
        assertEquals(listOf("c1-2:STREAMING"), blocks.map { "${it.id}:${it.toolStatus}" })
        assertEquals("c1", (vm.agentHistory[1].contentParts.single() as AgentContentPart.ToolUse).id)
    }

    @Test fun `F10 known bug - a fallback keeps the failed attempt's blocks`() {
        val primary = FakeProvider("model-a", "Model A") { emit(LLMStreamChunk.Text("Half")); throw LLMError.RateLimited() }
        val backup = FakeProvider("model-b", "Model B") { answer("Full.") }
        val vm = vm(primary)
        assertNull(run(vm, primary, listOf(candidate(backup, "entry-b"))))
        assertEquals(listOf("info:", "text:Half", "text:Full."), lastAssistant(vm).toolBlocks.map { "${it.kind}:${if (it.kind == "text") it.content else ""}" })
        assertEquals("Full.", lastAssistant(vm).content)
        assertEquals("Full.", vm.agentHistory.last().content)
    }

    @Test fun `F11 a flow failure wrapped in a cancellation is unwrapped to its provider error, and a bare cancellation is rethrown`() {
        val primary = FakeProvider("model-a", "Model A") { throw CancellationException("wrapped").apply { initCause(LLMError.RateLimited()) } }
        val backup = FakeProvider("model-b", "Model B") { answer("From B.") }
        val vm = vm(primary)
        assertNull(run(vm, primary, listOf(candidate(backup, "entry-b"))))
        assertEquals("From B.", lastAssistant(vm).content)

        val p2 = FakeProvider { throw CancellationException("stop") }
        val vm2 = vm(p2)
        val thrown = run(vm2, p2)
        assertTrue(thrown is CancellationException)
        assertEquals("cancelled", sessionRecord().getString("state"))
    }

    @Test fun `F12 known bug - a cancellation wrapping another failure ends the run as a silent stop`() {
        val provider = FakeProvider { throw CancellationException("wrapped").apply { initCause(java.io.IOException("socket")) } }
        val vm = vm(provider)
        val thrown = run(vm, provider)
        assertTrue(thrown is CancellationException)
        assertEquals("wrapped", thrown!!.message)
        assertEquals(1, provider.requests.size)
    }

    @Test fun `F13 an exhausted group lists the members it could not use`() {
        val instA = ProviderInstance("inst-a", "Lab A", ProviderType.openAI, ProviderCredential.apiKey)
        val instC = ProviderInstance("inst-c", "Lab C", ProviderType.openAI, ProviderCredential.apiKey, isEnabled = false)
        val entryA = ModelEntry("inst-a", LLMModel("model-a", "Model A", "openai"), uuid = "a")
        val entryC = ModelEntry("inst-c", LLMModel("model-c", "Model C", "openai"), uuid = "c")
        val group = ModelGroup(id = "g1", name = "Group", memberEntryIds = mutableListOf("inst-a/model-a", "inst-c/model-c"))
        val vm = vm(FakeProvider("model-a", "Model A") { throw LLMError.RateLimited() },
            ProviderConfig(instances = mutableListOf(instA, instC), modelEntries = mutableListOf(entryA, entryC), modelGroups = mutableListOf(group)))
        vm._selectedGroupId.value = "g1"
        val thrown = run(vm, vm.currentProvider as FakeProvider)
        assertEquals("Provider error: ⚠️ Model A (Lab A): chat_fallback_reason_not_logged_in\n⚠️ Model C (Lab C): provider_list_disabled\nRate limited — please try again later", thrown!!.message)
    }

    @Test fun `F14 a non-fallback error after a fallback is thrown bare, without the trail`() {
        val primary = FakeProvider("model-a", "Model A") { throw LLMError.RateLimited() }
        val backup = FakeProvider("model-b", "Model B") { throw LLMError.InvalidApiKey("nope") }
        val vm = vm(primary)
        val thrown = run(vm, primary, listOf(candidate(backup, "entry-b")))
        assertTrue(thrown is LLMError.InvalidApiKey)
        assertEquals("Invalid API key: nope", thrown!!.message)
    }

    @Test fun `F15 a thrown error leaves the bubble streaming for the caller to end`() {
        val provider = FakeProvider { throw LLMError.InvalidApiKey("bad") }
        val vm = vm(provider)
        assertTrue(run(vm, provider) is LLMError.InvalidApiKey)
        assertEquals(true, lastAssistant(vm).isStreaming)
        assertEquals(true, lastAssistant(vm).isAwaitingModelResponse)
        assertEquals(0, db.rowsOf().size)
    }

    @Test fun `F16 Stop during a retry countdown ends the countdown but leaves the attempt count`() {
        val provider = FakeProvider { throw LLMError.NetworkError(java.io.IOException("offline")) }
        val vm = vm(provider)
        vm.agentHistory += user("Hello")
        val run = Stepped(vm, provider)
        run.until("countdown") { vm._autoRetryCountdown.value == 1 }
        run.job.cancel()
        run.until("run ends") { run.job.isCompleted }
        main.flush()
        assertEquals(0, vm._autoRetryCountdown.value)
        assertEquals(1, vm._autoRetryAttempt.value)
        assertEquals("chat_error_retrying(Network error: offline,1,3)", lastAssistant(vm).error)
        assertEquals("cancelled", sessionRecord().getString("state"))
    }

    // ── Found in the behaviour review ───────────────────────────────────

    @Test fun `P13 a usage report without counts keeps the context reported before it`() {
        val provider = FakeProvider { i ->
            when (i) {
                0 -> { emit(LLMStreamChunk.Usage(LLMUsage(inputTokens = 1, outputTokens = 1, latestContextTokens = 20_000))); callTool("c1", "senko_probe", args("x" to 1)) }
                1 -> { emit(LLMStreamChunk.Usage(LLMUsage(inputTokens = 0, outputTokens = 3))); callTool("c2", "senko_probe", args("x" to 2)) }
                else -> answer("Done.")
            }
        }
        provider.model = provider.model.copy(contextWindow = 32_000)
        val vm = vm(provider)
        // Its own tools, so that a change to the text of an app tool does not move these budgets.
        vm.builtInToolsOverride = listOf(AgentToolDefinition("fixture_tool", "A fixed tool of this test.", mapOf("x" to AgentToolParam("integer", "x"))))
        attach(vm, Host())
        assertNull(run(vm, provider))
        val budgets = provider.requests.map { it.maxTokens }
        // The third request is still budgeted from the 20,000 reported for the first, not from 0 (that would be 16384).
        assertEquals(listOf(16384, 9500, 9500), budgets)
        assertEquals(20_000, vm._lastTurnContextTokens.value)
    }

    @Test fun `P14 the first partial-response checkpoint waits two seconds into the iteration`() {
        // The elapsed-realtime clock reads 0 on the JVM, so two seconds never pass here.
        var seen: String? = null
        val provider = FakeProvider { emit(LLMStreamChunk.Text("Part")); seen = sessionRecord().optString("partialResponse"); emit(LLMStreamChunk.Finished("stop")) }
        val vm = vm(provider)
        assertNull(run(vm, provider))
        assertEquals("", seen)
    }

    @Test fun `T17 a refused cut-short write with a blank path names its file_path`() {
        val provider = FakeProvider { i ->
            if (i == 0) {
                emit(LLMStreamChunk.ToolUseStart("w1", "file_write"))
                emit(LLMStreamChunk.ToolInputDelta("w1", "{\"tool_title\":\"Save\",\"path\":\"  \",\"file_path\":\"/var/senko/workspace/b.txt\",\"content\":\"abc"))
                emit(LLMStreamChunk.ToolCallComplete("w1", "file_write", JSONObject()))
                emit(LLMStreamChunk.Finished("tool_use"))
            } else answer("Done.")
        }
        val vm = vm(provider)
        assertNull(run(vm, provider))
        val result = vm.agentHistory[2].contentParts.single() as AgentContentPart.ToolResult
        assertTrue(result.content, result.content.contains("would have written an incomplete file to /var/senko/workspace/b.txt. Nothing was written"))
    }

    @Test fun `T18 a shell result's block has its line breaks normalised to line feeds`() {
        writeInterruptedRecord(JSONObject().put("toolId", "old").put("name", "shell_execute")
            .put("fingerprint", sha256("shell_execute" + "{\"command\":\"ls\",\"tool_title\":\"List\"}")).put("output", "a\r\nb\rc").put("succeeded", true))
        val provider = FakeProvider { i -> if (i == 0) callTool("c9", "shell_execute", args("tool_title" to "List", "command" to "ls")) else answer("Done.") }
        val vm = vm(provider)
        assertNull(run(vm, provider, resume = true))
        assertEquals("a\nb\nc", lastAssistant(vm).toolBlocks.single { it.kind == "tool_use" }.content)
        // The model gets the output as it was.
        assertEquals("a\r\nb\rc", (vm.agentHistory[2].contentParts.single() as AgentContentPart.ToolResult).content)
    }

    @Test fun `T19 a call the preflight refuses forgets its streamed input`() {
        val provider = FakeProvider { i ->
            when (i) {
                0 -> {
                    emit(LLMStreamChunk.ToolUseStart("call_0", "file_read"))
                    emit(LLMStreamChunk.ToolInputDelta("call_0", "{\"tool_title\":\"Read\"}"))
                    emit(LLMStreamChunk.ToolCallComplete("call_0", "file_read", JSONObject()))
                    emit(LLMStreamChunk.Finished("tool_use"))
                }
                1 -> { emit(LLMStreamChunk.ToolCallComplete("call_0", "file_read", JSONObject())); emit(LLMStreamChunk.Finished("tool_use")) }
                else -> answer("Done.")
            }
        }
        val vm = vm(provider)
        assertNull(run(vm, provider))
        val first = vm.agentHistory[2].contentParts.single() as AgentContentPart.ToolResult
        assertTrue(first.content, first.content.contains("Tool 'file_read' is missing required parameter(s): path."))
        // The second call with the same id has no input of its own; nothing is rebuilt from the first one's.
        val second = vm.agentHistory[4].contentParts.single() as AgentContentPart.ToolResult
        assertTrue(second.content, second.content.contains("Tool 'file_read' was called with empty arguments {} but requires: path."))
    }

    @Test fun `D6 a call id reused in a later iteration updates the earlier iteration's block`() {
        val provider = FakeProvider { i ->
            if (i < 2) callTool("call_0", "senko_probe", args("x" to i)) else answer("Done.")
        }
        val vm = vm(provider)
        attach(vm, Host())
        assertNull(run(vm, provider))
        val blocks = lastAssistant(vm).toolBlocks.filter { it.kind == "tool_use" }
        assertEquals(listOf("call_0|{\"x\":1}|ok:senko_probe:{\"x\":1}"), blocks.map { "${it.id}|${it.toolArgs}|${it.content}" })
        // The second iteration's own blocks hold no call, so its stored row has none: only the first iteration's row exists.
        assertEquals(listOf("assistant", "user", "user", "assistant"), db.rowsOf().map { it.role })
    }

    @Test fun `X11 a memory read without keywords records empty keywords`() {
        val vm = vm()
        ChatVmHarness.set(vm, "memoryRepository", MemoryRepository(File(root, "memory")))
        exec(vm, "memory_get", "{\"tool_title\":\"Recall all\"}")
        assertEquals("", vm._memoryToolRecords.value.single().keywords)
    }

    @Test fun `F17 known bug - a fallback in a later iteration shifts that iteration's blocks, so its stored row repeats the earlier call`() {
        val primary = FakeProvider("model-a", "Model A") { i -> if (i == 0) callTool("c1", "senko_probe", args("x" to 1)) else throw LLMError.RateLimited() }
        val backup = FakeProvider("model-b", "Model B") { i -> if (i == 0) callTool("c2", "senko_probe", args("x" to 2)) else answer("Done.") }
        val vm = vm(primary)
        attach(vm, Host())
        assertNull(run(vm, primary, listOf(candidate(backup, "entry-b"))))
        // The note goes first in the bubble; the earlier call stays where it was.
        assertEquals(listOf("info:fallback_info_1", "tool_use:c1", "tool_use:c2", "text:text_2_3"),
            lastAssistant(vm).toolBlocks.map { "${it.kind}:${it.id}" })
        val rows = db.rowsOf()
        assertEquals(listOf("assistant", "user", "assistant", "user", "assistant"), rows.map { it.role })
        fun calls(row: MessageEntity) = rowJson(row).let { a -> (0 until a.length()).map { a.getJSONObject(it) }.filter { it.getString("type") == "toolUse" }.map { it.getJSONObject("value").getString("toolUseId") } }
        assertEquals(listOf("c1"), calls(rows[0]))
        // The second iteration's row holds c1 again, though c1 has its result in the first round.
        assertEquals(listOf("c1", "c2"), calls(rows[2]))
    }

    @Test fun `A9 a run record that cannot be finished is still let go`() {
        lateinit var chat: ChatViewModel
        val provider = FakeProvider { emit(LLMStreamChunk.Text("Hi.")); journalDir().deleteRecursively(); emit(LLMStreamChunk.Finished("stop")) }
        val vm = vm(provider)
        chat = vm
        val thrown = run(vm, provider)
        assertTrue(thrown is java.io.IOException)
        assertNull(chat.activeRunJournal)
    }

    /** Points the app logger at a folder of this test, without its stdout and logcat capture. */
    private fun captureAppLog(): File {
        val dir = File(root, "logs").apply { mkdirs() }
        val type = com.usesenko.app.logging.AppLogger::class.java
        type.getDeclaredField("directory").apply { isAccessible = true }.set(null, dir)
        type.getDeclaredField("enabled").apply { isAccessible = true }.set(null, true)
        return dir
    }

    private fun releaseAppLog() {
        val type = com.usesenko.app.logging.AppLogger::class.java
        type.getDeclaredField("enabled").apply { isAccessible = true }.set(null, false)
        type.getDeclaredMethod("closeWriter").apply { isAccessible = true }.invoke(com.usesenko.app.logging.AppLogger)
        type.getDeclaredField("directory").apply { isAccessible = true }.set(null, null)
    }

    @Test fun `T20 a refused call's streamed input reaches the app log only as names, types and sizes`() {
        val input = "{\"tool_title\":\"Read\",\"note\":\"" + "a".repeat(2_000) + "\"}"
        val provider = FakeProvider { i ->
            if (i == 0) {
                emit(LLMStreamChunk.ToolUseStart("r1", "file_read"))
                emit(LLMStreamChunk.ToolInputDelta("r1", input))
                emit(LLMStreamChunk.ToolCallComplete("r1", "file_read", JSONObject()))
                emit(LLMStreamChunk.Finished("tool_use"))
            } else answer("Done.")
        }
        val vm = vm(provider)
        val dir = captureAppLog()
        try {
            assertNull(run(vm, provider))
        } finally {
            releaseAppLog()
        }
        val lines = dir.listFiles().orEmpty().flatMap { it.readLines() }
        // No line of the log carries a piece of the input: neither a value nor the start of a snapshot.
        assertEquals(emptyList<String>(), lines.filter { it.contains("aaaa") || it.contains("\"Read\"") || it.contains("{\"tool_title") })
        // The refusal's one line: the reason, each argument by name, type and length, and the snapshot by its size in UTF-8 bytes.
        val reason = "Tool 'file_read' is missing required parameter(s): path."
        val bytes = input.toByteArray(Charsets.UTF_8).size
        val callLine = lines.single { it.contains(reason) }
        assertTrue(callLine, callLine.endsWith("$reason args=[note:string(2000),tool_title:string(4)] snapshots=1 sizes=[$bytes B] last=parses"))
        assertEquals("no line per snapshot any more", emptyList<String>(), lines.filter { it.contains("snapshot 1/") })
        // The model is still told why.
        assertTrue((vm.agentHistory[2].contentParts.single() as AgentContentPart.ToolResult).content.contains("missing required parameter(s): path."))
    }

    @Test fun `P15 file writers and other tools have their own input publish gates`() {
        lateinit var chat: ChatViewModel
        var shellShown = false
        val provider = FakeProvider { i ->
            if (i == 0) {
                emit(LLMStreamChunk.ToolUseStart("w1", "file_write"))
                emit(LLMStreamChunk.ToolUseStart("p1", "senko_probe"))
                emit(LLMStreamChunk.ToolInputDelta("w1", "{\"path\":\"/var/senko/workspace/a.txt"))
                emit(LLMStreamChunk.ToolInputDelta("p1", "{\"x\":1"))
                // The side channel publishes the latest update after its own short wait.
                val deadline = System.currentTimeMillis() + 2_000
                while (!shellShown && System.currentTimeMillis() < deadline) {
                    shellShown = delta(chat)?.toolBlocks?.firstOrNull { it.id == "p1" }?.toolArgs == "{\"x\":1"
                    if (!shellShown) Thread.sleep(5)
                }
                emit(LLMStreamChunk.ToolCallComplete("p1", "senko_probe", args("x" to 1)))
                emit(LLMStreamChunk.Finished("tool_use"))
            } else answer("Done.")
        }
        val vm = vm(provider)
        chat = vm
        // The stream clock stands still: only a gate that has not been used since the calls started can open.
        manualClock(vm)
        attach(vm, Host())
        assertNull(run(vm, provider))
        assertTrue("the probe's input was shown while the write's gate was closed", shellShown)
    }

    // ── Z: through a send ───────────────────────────────────────────────

    @Test fun `Z1 a send runs the loop with a tool round end to end`() {
        val host = Host()
        val provider = FakeProvider { i -> if (i == 0) callTool("c1", "senko_probe", args("x" to 1), text = "On it.") else answer("Finished.") }
        val vm = vm(provider)
        attach(vm, host)
        main.onMain { vm.sendMessage("Do it") }
        awaitUntil("run started") { vm.streamJob != null }
        runBlocking { withTimeout(5_000) { vm.streamJob!!.join() } }
        main.flush()
        assertEquals(listOf("user:Do it", "assistant:On it.Finished."), vm._messages.value.map { "${it.role}:${it.content}" })
        assertEquals(listOf("user", "assistant", "user", "assistant"), db.rowsOf().map { it.role })
        assertEquals(false, vm._isStreaming.value)
    }
}
