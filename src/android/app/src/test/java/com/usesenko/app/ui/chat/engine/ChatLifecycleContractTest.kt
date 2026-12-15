package com.usesenko.app.ui.chat.engine

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import android.content.res.Configuration
import android.content.res.Resources
import android.util.DisplayMetrics
import com.usesenko.app.R
import com.usesenko.app.crash.CrashFrequencyDetector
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
import com.usesenko.app.data.model.LLMUsage
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ModelGroup
import com.usesenko.app.data.model.ProviderConfig
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.data.model.RoutingStrategy
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.data.repository.MemoryRepository
import com.usesenko.app.data.repository.ProviderConfigStorageFixture
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.data.storage.MediaStore
import com.usesenko.app.data.AutoCompactPrefs
import com.usesenko.app.data.FastModePrefs
import com.usesenko.app.provider.LLMProvider
import com.usesenko.app.service.SessionActivityTracker
import com.usesenko.app.testing.MemoryPreferences
import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.chat.ChatVmHarness
import com.usesenko.app.ui.chat.InputAttachment
import com.usesenko.app.ui.chat.MemoryToolRecord
import com.usesenko.app.ui.chat.QueuedPrompt
import com.usesenko.app.ui.chat.StreamingDelta
import com.usesenko.app.ui.chat.ToolBlockStatus
import com.usesenko.app.ui.chat.applyNewChatDefaultModel
import com.usesenko.app.ui.chat.buildAssistantPartsJson
import com.usesenko.app.ui.chat.buildFallbackProviders
import com.usesenko.app.ui.chat.buildTurnParts
import com.usesenko.app.ui.chat.cleanupIfEmptyOnExit
import com.usesenko.app.ui.chat.clearChat
import com.usesenko.app.ui.chat.confirmAndEnableEnhancedCache
import com.usesenko.app.ui.chat.core.PauseBadgeStamp
import com.usesenko.app.ui.chat.effectiveContextWindowTokens
import com.usesenko.app.ui.chat.ensureSession
import com.usesenko.app.ui.chat.flushAllStreamingDeltas
import com.usesenko.app.ui.chat.isEnhancedCacheConfirmed
import com.usesenko.app.ui.chat.loadSession
import com.usesenko.app.ui.chat.loadSessionTokenStats
import com.usesenko.app.ui.chat.persistAssistantTurn
import com.usesenko.app.ui.chat.persistBinding
import com.usesenko.app.ui.chat.persistToolResultMessage
import com.usesenko.app.ui.chat.reloadSessionFromDb
import com.usesenko.app.ui.chat.replaceMemoryRecord
import com.usesenko.app.ui.chat.resolveProviderFromGroup
import com.usesenko.app.ui.chat.restoreFromBinding
import com.usesenko.app.ui.chat.revokeMemoryRecord
import com.usesenko.app.ui.chat.revokeMemoryWritesInDeletedMessages
import com.usesenko.app.ui.chat.selectEntry
import com.usesenko.app.ui.chat.selectGroup
import com.usesenko.app.ui.chat.selectGroupEntry
import com.usesenko.app.ui.chat.setAutoCompactEnabled
import com.usesenko.app.ui.chat.setEnhancedCacheEnabled
import com.usesenko.app.ui.chat.setFastModeEnabled
import com.usesenko.app.ui.chat.thinkingInfo
import com.usesenko.app.ui.chat.unavailableGroupMembers
import com.usesenko.app.ui.chat.updateAssistantMessage
import com.usesenko.app.ui.editor.host.DocumentRef
import java.io.File
import java.lang.reflect.Proxy
import java.text.SimpleDateFormat
import java.util.Collections
import java.util.Date
import java.util.Locale
import java.util.UUID
import kotlinx.coroutines.Job
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestCoroutineScheduler
import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * Contract for opening, creating and clearing a chat session, saving turns
 * while they stream, choosing the chat's model and the per-chat settings.
 * Rule ids match docs/cleanroom/android/chat-session-lifecycle.md.
 *
 * The VM is built by [ChatVmHarness] without its constructor; "a new view
 * model" is a fresh allocation whose load is started the way init starts it.
 * A fake ChatDao holds the session, message and marker tables in memory, a
 * real ProviderRepository reads a seeded provider config, and a test Context
 * supplies files, preferences and plural strings.
 */
@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class ChatLifecycleContractTest {

    // ── Fixture ──────────────────────────────────────────────────────────

    private val main = ChatVmTestMain()
    private lateinit var root: File
    private lateinit var ctx: TestContext
    private val db = FakeDb()

    /** Messages of exceptions a test expects to reach the scope's handler. */
    private val expectedUncaught = mutableListOf<String>()

    @Before fun setUp() {
        main.start()
        root = kotlin.io.path.createTempDirectory("chat-lifecycle").toFile()
        ctx = TestContext(root)
    }

    @After fun tearDown() {
        try {
            assertEquals(expectedUncaught, main.finish().map { it.message })
        } finally {
            setSafeMode(false)
            SessionActivityTracker.setInactive(SID)
            FastModePrefs.setEnabled(ctx, false)
            AutoCompactPrefs.setEnabled(ctx, false)
            root.deleteRecursively()
        }
    }

    private class FakeResources : Resources(null as android.content.res.AssetManager?, null as DisplayMetrics?, null as Configuration?) {
        private fun label(id: Int, quantity: Int) =
            if (id == R.plurals.chat_compact_messages_compacted) "compacted:$quantity" else "plural#$id:$quantity"
        override fun getQuantityString(id: Int, quantity: Int, vararg formatArgs: Any?): String =
            label(id, quantity) + formatArgs.joinToString("") { ":$it" }
        override fun getQuantityString(id: Int, quantity: Int): String = label(id, quantity)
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
    }

    /** In-memory stand-in for the sessions, messages and compact_markers tables. */
    private class FakeDb {
        val sessions = linkedMapOf<String, ChatSessionEntity>()
        val rows = mutableListOf<MessageEntity>()
        val markers = mutableListOf<CompactMarkerEntity>()
        val log: MutableList<String> = Collections.synchronizedList(mutableListOf())
        @Volatile var failing: Set<String> = emptySet()

        private fun update(id: String, change: (ChatSessionEntity) -> ChatSessionEntity) {
            sessions[id]?.let { sessions[id] = change(it) }
        }

        val dao: ChatDao = Proxy.newProxyInstance(ChatDao::class.java.classLoader, arrayOf(ChatDao::class.java)) { _, method, raw ->
            val a = raw ?: emptyArray()
            if (method.name in failing) throw IllegalStateException("db failed: ${method.name}")
            synchronized(this) {
                when (method.name) {
                    "getSession" -> { log += "getSession(${a[0]})"; sessions[a[0]] }
                    "insertSession" -> {
                        val s = a[0] as ChatSessionEntity
                        log += "insertSession(${s.title},${s.modelId},${s.memoryEnabled},${s.documentRef})"
                        sessions[s.id] = s; Unit
                    }
                    "updateSource" -> { log += "updateSource(${a[0]},${a[1]})"; update(a[0] as String) { it.copy(source = a[1] as String?) }; Unit }
                    "setSessionFolder" -> { log += "setSessionFolder(${a[0]},${a[1]})"; Unit }
                    "updateSessionBinding" -> {
                        log += "updateSessionBinding(${a[0]},${a[1]},${a[2]})"
                        update(a[0] as String) { it.copy(modelBinding = a[1] as String, modelId = a[2] as String) }; Unit
                    }
                    "updateThinkingOverride" -> { log += "updateThinkingOverride(${a[0]},${a[1]})"; Unit }
                    "updateSessionTitleAndCategory" -> { log += "updateSessionTitleAndCategory(${a[0]},${a[1]},${a[2]})"; Unit }
                    "nextSortOrder" -> (rows.filter { it.sessionId == a[0] }.maxOfOrNull { it.sortOrder } ?: -1) + 1
                    "insertMessage" -> { val m = a[0] as MessageEntity; log += "insertMessage(${m.sessionId},${m.role})"; rows += m; Unit }
                    "touchSession" -> Unit
                    "updateLastMessage" -> { log += "updateLastMessage(${a[0]},${a[1]})"; Unit }
                    "messageCountForSession" -> { log += "messageCount(${a[0]})"; rows.count { it.sessionId == a[0] } }
                    "loadMessagesPage" -> rows.filter { it.sessionId == a[0] }.sortedBy { it.sortOrder }.drop(a[1] as Int).take(a[2] as Int)
                    "tokenUsages" -> rows.filter { it.sessionId == a[0] && it.tokenUsage != null }.sortedBy { it.sortOrder }.map { it.tokenUsage!! }
                    "latestCompactMarker" -> markers.filter { it.sessionId == a[0] }.maxByOrNull { it.createdAt }
                    "updateCompactMarker" -> {
                        val m = a[0] as CompactMarkerEntity
                        log += "updateCompactMarker(${m.id},v${m.version},lcm=${m.lastCompactedMessageId},first=${m.firstKeptMessageId},boundary=${m.boundaryMessageId},sort=${m.firstKeptSortOrder},ui=${m.uiBoundarySortOrder})"
                        markers.replaceAll { if (it.id == m.id) m else it }; Unit
                    }
                    "deleteMessages" -> { log += "deleteMessages(${a[0]})"; rows.removeAll { it.sessionId == a[0] }; Unit }
                    "deleteCompactMarkers" -> { log += "deleteCompactMarkers(${a[0]})"; markers.removeAll { it.sessionId == a[0] }; Unit }
                    "deleteSession" -> { log += "deleteSession(${a[0]})"; sessions.remove(a[0]); Unit }
                    "toString" -> "FakeChatDao"
                    "hashCode" -> 0
                    "equals" -> false
                    else -> error("unexpected ChatDao.${method.name}")
                }
            }
        } as ChatDao

        fun has(entry: String) = synchronized(log) { entry in log }
        fun snapshot() = synchronized(log) { log.toList() }
    }

    private class FakeProvider(modelId: String = "fake-model") : LLMProvider {
        override val name = "fake"
        override var model = LLMModel(modelId, "Fake", "fake")
        override suspend fun sendMessageClamped(
            messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int, temperature: Double?,
            imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>, thinkingLevel: ThinkingLevel,
        ): LLMResponse = error("no request expected")
        override fun streamMessageClamped(
            messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int, temperature: Double?,
            imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>, thinkingLevel: ThinkingLevel,
        ): Flow<LLMStreamChunk> = error("no request expected")
    }

    // Provider catalog: a and b have keys, n has none, d is switched off.
    private fun inst(id: String, label: String, enabled: Boolean = true, createdAt: Long = 0) =
        ProviderInstance(id, label, ProviderType.openAI, ProviderCredential.apiKey, isEnabled = enabled, createdAt = createdAt)

    private fun entry(instance: String, model: String, display: String, hidden: Boolean = false, context: Int? = null, outputs: List<String>? = null) =
        ModelEntry(instance, LLMModel(model, display, "Vendor-$instance", contextWindow = context, outputModalities = outputs), isHidden = hidden, uuid = "$instance/$model")

    private fun catalog(
        groups: List<ModelGroup> = listOf(
            ModelGroup(id = "g", name = "Main", memberEntryIds = mutableListOf("a/m1", "b/m3")),
            ModelGroup(id = "gn", name = "No Key First", memberEntryIds = mutableListOf("n/m4", "a/m2")),
        ),
        defaultGroup: String? = null,
        instances: List<ProviderInstance> = listOf(inst("a", "Alpha", createdAt = 1), inst("b", "", createdAt = 2), inst("n", "NoKey", createdAt = 3), inst("d", "Delta", enabled = false, createdAt = 4)),
        entries: List<ModelEntry> = listOf(
            entry("a", "m1", "M One", context = 200_000), entry("a", "m2", "M Two"), entry("b", "m3", "M Three"),
            entry("n", "m4", "M Four"), entry("d", "m5", "M Five"), entry("a", "hid", "Hidden", hidden = true),
        ),
    ) = ProviderConfig(
        instances = instances.toMutableList(), modelEntries = entries.toMutableList(),
        modelGroups = groups.toMutableList(), defaultPrimaryGroupId = defaultGroup,
    )

    /** A loaded provider repository with its own settings and key store; [keyed] instances hold an API key. */
    private fun providers(config: ProviderConfig = catalog(), keyed: Set<String> = setOf("a", "b", "d"), secrets: MemoryPreferences = MemoryPreferences()): ProviderRepository {
        val storage = ProviderConfigStorageFixture()
        storage.seed(config)
        for (id in keyed) secrets.edit().putString("apikey_$id", "key-$id").commit()
        return ProviderRepository(ctx, MemoryPreferences(), storage.dao, false) { secrets }.also { it.ensureConfigLoaded() }
    }

    private fun vm(
        sessionId: String = SID,
        draft: Boolean = false,
        draftGroup: String? = null,
        draftFolder: String? = null,
        providers: ProviderRepository = providers(),
        memory: MemoryRepository? = null,
    ): ChatViewModel {
        val vm = ChatVmHarness.allocate(ChatViewModel::class.java)
        val store = ChatVmHarness.allocate(MediaStore::class.java)
        ChatVmHarness.set(store, "mediaBaseDir", File(ctx.filesDir, "media"))
        ChatVmHarness.set(vm, "sessionId", sessionId)
        ChatVmHarness.set(vm, "realSessionId", if (draft) "" else sessionId)
        ChatVmHarness.set(vm, "isDraft", draft)
        ChatVmHarness.set(vm, "initialGroupId", draftGroup)
        ChatVmHarness.set(vm, "initialFolderId", draftFolder)
        ChatVmHarness.set(vm, "context", ctx)
        ChatVmHarness.set(vm, "chatRepository", ChatRepository(db.dao))
        ChatVmHarness.set(vm, "providerRepository", providers)
        ChatVmHarness.set(vm, "mediaStore", store)
        ChatVmHarness.set(vm, "memoryRepository", memory)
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
        ChatVmHarness.set(vm, "_sessionTitle", MutableStateFlow("New Chat"))
        ChatVmHarness.set(vm, "_sessionCategory", MutableStateFlow<String?>(null))
        ChatVmHarness.set(vm, "_sessionSource", MutableStateFlow<String?>(null))
        ChatVmHarness.set(vm, "pendingSource", null)
        ChatVmHarness.set(vm, "_memoryEnabled", MutableStateFlow(true))
        ChatVmHarness.set(vm, "recentNotes", com.usesenko.app.ui.chat.WarmPromptPart())
        ChatVmHarness.set(vm, "_thinkingLevel", MutableStateFlow(ThinkingLevel.OFF))
        ChatVmHarness.set(vm, "documentRef", null)
        ChatVmHarness.set(vm, "editorHostRef", null)
        ChatVmHarness.set(vm, "_availableGroups", MutableStateFlow<List<ModelGroup>>(emptyList()))
        ChatVmHarness.set(vm, "_selectedGroupId", MutableStateFlow<String?>(null))
        ChatVmHarness.set(vm, "_selectedGroupName", MutableStateFlow(""))
        ChatVmHarness.set(vm, "_modelName", MutableStateFlow(""))
        ChatVmHarness.set(vm, "_providerName", MutableStateFlow(""))
        ChatVmHarness.set(vm, "_activeEntryId", MutableStateFlow<String?>(null))
        ChatVmHarness.set(vm, "currentProvider", null)
        ChatVmHarness.set(vm, "currentModel", null)
        ChatVmHarness.set(vm, "providerOverride", null)
        ChatVmHarness.set(vm, "sessionLoaded", MutableStateFlow(false))
        ChatVmHarness.set(vm, "_visibleMessageCap", MutableStateFlow(ChatViewModel.INITIAL_VISIBLE_MESSAGE_CAP))
        ChatVmHarness.set(vm, "historicalMessageIds", emptySet<String>())
        ChatVmHarness.set(vm, "_compactSummary", MutableStateFlow<String?>(null))
        ChatVmHarness.set(vm, "_cachedLatestMarker", null)
        ChatVmHarness.set(vm, "contextReading", null)
        ChatVmHarness.set(vm, "compactJob", null)
        ChatVmHarness.set(vm, "_hasInjectedShareContent", MutableStateFlow(false))
        ChatVmHarness.set(vm, "_selectedToolDetailId", MutableStateFlow<String?>(null))
        ChatVmHarness.set(vm, "pendingCardActionNotes", mutableListOf<String>())
        ChatVmHarness.set(vm, "_browserTabPoolRef", null)
        ChatVmHarness.set(vm, "_memoryToolRecords", MutableStateFlow<List<MemoryToolRecord>>(emptyList()))
        ChatVmHarness.set(vm, "_enhancedCacheEnabled", MutableStateFlow(false))
        ChatVmHarness.set(vm, "_fastModeEnabled", MutableStateFlow(false))
        ChatVmHarness.set(vm, "_autoCompactEnabled", MutableStateFlow(false))
        ChatVmHarness.set(vm, "_forceScrollToBottom", MutableSharedFlow<Unit>(extraBufferCapacity = 4))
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

    /** Starts the load on Main, as init does, and waits for it to open the loaded gate. */
    private fun load(vm: ChatViewModel) {
        main.onMain { vm.loadSession() }
        awaitUntil("session load") { vm.sessionLoaded.value }
        main.flush()
    }

    private fun setSafeMode(on: Boolean) {
        val f = CrashFrequencyDetector::class.java.getDeclaredField("safeMode")
        f.isAccessible = true
        f.setBoolean(null, on)
    }

    private fun session(
        title: String? = null, modelId: String = "zz", category: String? = null, binding: String? = null,
        source: String? = null, memory: Int = 1, thinking: String? = null, documentRef: String? = null,
    ) = ChatSessionEntity(
        id = SID, title = title, modelId = modelId, createdAt = 0, updatedAt = 0, category = category,
        modelBinding = binding, source = source, memoryEnabled = memory, thinkingOverride = thinking, documentRef = documentRef,
    )

    private fun row(id: String, role: String, sort: Int, parts: String, createdAt: Long = sort * 10L) =
        MessageEntity(id = id, sessionId = SID, role = role, partsJson = parts, createdAt = createdAt, sortOrder = sort)

    private fun text(value: String) = JSONArray().put(JSONObject().put("type", "text").put("value", value)).toString()
    private fun toolUse(id: String) = """[{"type":"toolUse","value":{"toolUseId":"$id","name":"shell_execute","input":"{}"}}]"""
    private fun toolResult(id: String) = """[{"type":"toolResult","value":{"toolUseId":"$id","name":"shell_execute","output":"ok"}}]"""

    private fun seedFourRows() {
        db.rows += row("r0", "user", 0, text("a"))
        db.rows += row("r1", "assistant", 1, text("b"))
        db.rows += row("r2", "user", 2, text("c"))
        db.rows += row("r3", "assistant", 3, text("d"))
    }

    private fun marker(
        createdAt: Long = 100, lcm: String? = null, firstKept: String? = null, boundary: String? = null, version: Int = 1,
    ) = CompactMarkerEntity(
        id = "m1", sessionId = SID, summary = "SUMMARY", firstKeptSortOrder = 2, compactedCount = 2, createdAt = createdAt,
        uiBoundarySortOrder = 7, boundaryMessageId = boundary, firstKeptMessageId = firstKept, lastCompactedMessageId = lcm, version = version,
    )

    private fun shape(vm: ChatViewModel) = vm._messages.value.map { "${it.id}:${it.role}:${if (it.isCompactedHistory) "gray" else "live"}" }

    private fun divider(vm: ChatViewModel) = vm._messages.value.single { it.role == "system" }

    private fun user(id: String, content: String) = ChatMessage(id = id, role = "user", content = content)
    private fun assistant(id: String, content: String, blocks: List<AssistantBlock> = emptyList()) =
        ChatMessage(id = id, role = "assistant", content = content, toolBlocks = blocks)

    private fun delta(vm: ChatViewModel, id: String) = vm._streamingById.value[id]

    private fun redetected(vm: ChatViewModel): Boolean {
        val f = ChatViewModel::class.java.getDeclaredField("pauseBadgeStamp").apply { isAccessible = true }
        return (f.get(vm) as PauseBadgeStamp).consumeIsRedetection()
    }

    // ── RF: review focus ────────────────────────────────────────────────

    @Test fun `RF1 partialTurnSurvivesProcessDeath`() {
        db.sessions[SID] = session()
        val before = vm()
        load(before)
        val userRow = runBlocking { before.chatRepository.appendMessage(SID, "user", text("list files")) }.id
        before._messages.value = listOf(user(userRow, "list files"), assistant("live", "").copy(isStreaming = true))
        val blocks = listOf(
            AssistantBlock(id = "t0", kind = "text", content = "Let me check"),
            AssistantBlock(id = "tu1", kind = "tool_use", toolName = "shell_execute", toolStatus = ToolBlockStatus.PENDING),
        )
        main.onMain { before.updateAssistantMessage("live", "Let me check", true, blocks) }
        val saved = runBlocking {
            before.persistAssistantTurn(
                listOf(AgentContentPart.Text("Let me check"), AgentContentPart.ToolUse("tu1", "shell_execute", JSONObject().put("command", "ls"))),
                LLMUsage(10, 5),
            )
        }!!
        // The process dies here: nothing else runs on the old view model.

        val after = vm()
        load(after)
        val shown = after._messages.value
        assertEquals(listOf("user:list files", "assistant:Let me check"), shown.map { "${it.role}:${it.content}" })
        assertEquals(1, shown.count { it.role == "assistant" })
        assertEquals(listOf(userRow, saved), shown.map { it.id })
        assertEquals(listOf("text", "tool_use"), shown[1].toolBlocks.map { it.kind })
        assertEquals("tu1", shown[1].toolBlocks[1].id)
        assertEquals(listOf(userRow, saved), after.agentHistory.map { it.dbMessageId })
        assertTrue(after._canResume.value)
    }

    // ── L: opening a session ────────────────────────────────────────────

    @Test fun `L1 safe mode skips the whole load and leaves the loaded gate closed`() {
        db.sessions[SID] = session(title = "Kept")
        seedFourRows()
        setSafeMode(true)
        val vm = vm(providers = providers(catalog(defaultGroup = "g")))
        main.onMain { vm.loadSession() }
        Thread.sleep(50)
        main.flush()
        assertEquals(emptyList<String>(), db.snapshot())
        assertFalse(vm.sessionLoaded.value)
        assertEquals(emptyList<ChatMessage>(), vm._messages.value)
        assertEquals(emptyList<ModelGroup>(), vm._availableGroups.value)
        assertEquals("New Chat", vm._sessionTitle.value)
    }

    @Test fun `L2 a draft opens as New Chat with the config's groups, without reading the store`() {
        val vm = vm(sessionId = "__new__l2", draft = true)
        vm._sessionTitle.value = "Old"
        vm._sessionCategory.value = "code"
        load(vm)
        assertEquals("New Chat", vm._sessionTitle.value)
        assertNull(vm._sessionCategory.value)
        assertEquals(listOf("g", "gn"), vm._availableGroups.value.map { it.id })
        assertEquals(emptyList<String>(), db.snapshot())
        assertTrue(vm.sessionLoaded.value)
    }

    @Test fun `L3 a draft takes the group named in its id before the default group`() {
        val vm = vm(sessionId = "__new__l3", draft = true, draftGroup = "gn", providers = providers(catalog(defaultGroup = "g")))
        load(vm)
        assertEquals("gn", vm._selectedGroupId.value)
        assertEquals("No Key First", vm._selectedGroupName.value)
        assertEquals("a/m2", vm._activeEntryId.value)
        assertEquals("M Two", vm._modelName.value)
        assertEquals("Alpha", vm._providerName.value)
        assertEquals("m2", vm.currentModel?.id)
        assertEquals("m2", vm.currentProvider?.model?.id)
    }

    @Test fun `L4 a draft with no usable group takes the last-used model, else the newest provider's newest text model`() {
        val repo = providers(catalog(defaultGroup = "gn"), keyed = setOf("b"))
        repo.lastUsedEntryId = "b/m3"
        val lastUsed = vm(sessionId = "__new__l4a", draft = true, providers = repo)
        load(lastUsed)
        assertNull(lastUsed._selectedGroupId.value)
        assertEquals("b/m3", lastUsed._activeEntryId.value)
        assertEquals("Vendor-b", lastUsed._providerName.value)
        assertEquals("m3", lastUsed.currentProvider?.model?.id)

        val newest = vm(
            sessionId = "__new__l4b", draft = true,
            providers = providers(catalog(entries = listOf(
                entry("a", "m1", "M One"), entry("b", "m3", "M Three"), entry("b", "m6", "M Six"),
                entry("b", "img", "Image Only", outputs = listOf("image")),
            ))),
        )
        load(newest)
        assertEquals("b/m6", newest._activeEntryId.value)
        assertEquals("M Six", newest._modelName.value)
    }

    @Test fun `L5 the new-chat default names a model without a credential but builds no provider`() {
        val repo = providers(catalog(instances = listOf(inst("n", "NoKey")), entries = listOf(entry("n", "m4", "M Four"))), keyed = emptySet())
        val vm = vm(sessionId = "__new__l5", draft = true, providers = repo)
        load(vm)
        assertEquals("n/m4", vm._activeEntryId.value)
        assertEquals("M Four", vm._modelName.value)
        assertEquals("NoKey", vm._providerName.value)
        assertEquals("m4", vm.currentModel?.id)
        assertNull(vm.currentProvider)
        assertFalse(vm(providers = providers(catalog(entries = emptyList()))).applyNewChatDefaultModel())
    }

    @Test fun `L6 known bug - a draft whose group has a default thinking level saves a session row on open`() {
        val groups = listOf(ModelGroup(id = "g", name = "Main", memberEntryIds = mutableListOf("a/m1"), defaultThinkingLevel = ThinkingLevel.HIGH))
        val vm = vm(sessionId = "__new__l6", draft = true, providers = providers(catalog(groups = groups, defaultGroup = "g")))
        load(vm)
        awaitUntil("thinking override") { db.snapshot().any { it.startsWith("updateThinkingOverride") } }
        main.flush()
        assertEquals(ThinkingLevel.HIGH, vm._thinkingLevel.value)
        val sid = vm.realSessionId
        assertTrue(sid.isNotEmpty())
        assertEquals(
            listOf("insertSession(null,m1,1,null)", "updateSessionBinding($sid,{\"type\":\"group\",\"groupId\":\"g\",\"lastEntryId\":\"a/m1\"},m1)", "updateThinkingOverride($sid,HIGH)"),
            db.snapshot(),
        )
    }

    @Test fun `L7 an existing session without a row loads nothing but still opens the gate`() {
        val vm = vm(providers = providers(catalog(defaultGroup = "g")))
        load(vm)
        assertEquals(listOf("getSession(s1)"), db.snapshot())
        assertEquals(emptyList<ChatMessage>(), vm._messages.value)
        assertNull(vm.currentProvider)
        assertEquals(listOf("g", "gn"), vm._availableGroups.value.map { it.id })
    }

    @Test fun `L8 the row's title, category, source, memory flag and thinking override are applied`() {
        db.sessions[SID] = session(category = "code", source = "proactive", memory = 0, thinking = "HIGH")
        val first = vm()
        load(first)
        assertEquals("New Chat", first._sessionTitle.value)
        assertEquals("code", first._sessionCategory.value)
        assertEquals("proactive", first._sessionSource.value)
        assertFalse(first._memoryEnabled.value)
        assertEquals(ThinkingLevel.HIGH, first._thinkingLevel.value)

        db.sessions[SID] = session(title = "Trip", thinking = "BOGUS")
        val second = vm()
        second._memoryEnabled.value = false
        second._thinkingLevel.value = ThinkingLevel.MAX
        load(second)
        assertEquals("Trip", second._sessionTitle.value)
        assertTrue(second._memoryEnabled.value)
        assertEquals(ThinkingLevel.OFF, second._thinkingLevel.value)

        db.sessions[SID] = session(thinking = null)
        val third = vm()
        third._thinkingLevel.value = ThinkingLevel.MAX
        load(third)
        assertEquals(ThinkingLevel.OFF, third._thinkingLevel.value)
    }

    @Test fun `L9 a document chat takes its document from the row`() {
        db.sessions[SID] = session(documentRef = DocumentRef("doc", "d1", "Plan.md").toJson())
        val vm = vm()
        load(vm)
        val ref = vm.documentRef!!
        assertEquals(listOf("doc", "d1", "Plan.md"), listOf(ref.kind, ref.id, ref.name))
    }

    @Test fun `L10 a group binding restores its group and prefers the last entry used in it`() {
        db.sessions[SID] = session(binding = """{"type":"group","groupId":"g","lastEntryId":"b/m3"}""", modelId = "m1")
        val vm = vm(providers = providers(catalog(defaultGroup = "gn")))
        load(vm)
        assertEquals("g", vm._selectedGroupId.value)
        assertEquals("Main", vm._selectedGroupName.value)
        assertEquals("b/m3", vm._activeEntryId.value)
        assertEquals("m3", vm.currentProvider?.model?.id)
    }

    @Test fun `L11 an entry binding restores the pinned model and no group`() {
        db.sessions[SID] = session(binding = """{"type":"entry","entryId":"a/m2"}""")
        val vm = vm(providers = providers(catalog(defaultGroup = "g")))
        load(vm)
        assertNull(vm._selectedGroupId.value)
        assertEquals("", vm._selectedGroupName.value)
        assertEquals("a/m2", vm._activeEntryId.value)
        assertEquals("M Two", vm._modelName.value)
        assertEquals("Alpha", vm._providerName.value)
    }

    @Test fun `L12 an unusable binding falls back to the stored model id and adopts the default group it belongs to, without its name`() {
        db.sessions[SID] = session(binding = "not json", modelId = "m1")
        val vm = vm(providers = providers(catalog(defaultGroup = "g")))
        load(vm)
        assertEquals("a/m1", vm._activeEntryId.value)
        assertEquals("g", vm._selectedGroupId.value)
        assertEquals("", vm._selectedGroupName.value)
        assertEquals("m1", vm.currentProvider?.model?.id)

        db.sessions[SID] = session(modelId = "m1")
        val outside = vm(providers = providers(catalog(defaultGroup = "gn")))
        load(outside)
        assertEquals("a/m1", outside._activeEntryId.value)
        assertNull(outside._selectedGroupId.value)
    }

    @Test fun `L13 a stored model without a credential is shown, then the default group replaces it when there is one`() {
        db.sessions[SID] = session(modelId = "m4")
        val bare = vm()
        load(bare)
        assertEquals("n/m4", bare._activeEntryId.value)
        assertEquals("M Four", bare._modelName.value)
        assertEquals("", bare._providerName.value)
        assertNull(bare.currentProvider)

        val grouped = vm(providers = providers(catalog(defaultGroup = "g")))
        load(grouped)
        assertEquals("g", grouped._selectedGroupId.value)
        assertEquals("a/m1", grouped._activeEntryId.value)
        assertEquals("m1", grouped.currentProvider?.model?.id)
    }

    @Test fun `L14 with no binding and no stored match the default group is used`() {
        db.sessions[SID] = session(modelId = "unknown-model")
        val vm = vm(providers = providers(catalog(defaultGroup = "gn")))
        load(vm)
        assertEquals("gn", vm._selectedGroupId.value)
        assertEquals("a/m2", vm._activeEntryId.value)

        db.sessions[SID] = session(modelId = "unknown-model")
        val none = vm()
        load(none)
        assertNull(none.currentProvider)
        assertNull(none._activeEntryId.value)
    }

    @Test fun `L15 stored rows become bubbles and history entries, appended, and per-session view state resets`() {
        db.sessions[SID] = session()
        db.rows += row("r0", "user", 0, text("hello"))
        db.rows += row("r1", "assistant", 1, text("hi there"))
        val vm = vm()
        vm.agentHistory += LLMMessage(LLMMessage.Role.USER, "earlier", dbMessageId = "old")
        vm._visibleMessageCap.value = 999
        vm.historicalMessageIds = setOf("x")
        vm.contextReading = com.usesenko.app.ui.chat.core.ContextMeasure.Reading(1, 2)
        load(vm)
        assertEquals(listOf("r0:user:hello", "r1:assistant:hi there"), vm._messages.value.map { "${it.id}:${it.role}:${it.content}" })
        assertEquals(listOf("old", "r0", "r1"), vm.agentHistory.map { it.dbMessageId })
        assertEquals(ChatViewModel.INITIAL_VISIBLE_MESSAGE_CAP, vm._visibleMessageCap.value)
        assertEquals(setOf("r0", "r1"), vm.historicalMessageIds)
        assertNull(vm.contextReading)
        assertNull(vm._compactSummary.value)
        assertNull(vm._cachedLatestMarker)
    }

    @Test fun `L16 reload is a no-op without any id, and otherwise appends the stored history again`() {
        val idle = vm(sessionId = "", draft = true)
        main.onMain { idle.reloadSessionFromDb() }
        main.flush()
        assertFalse(idle.sessionLoaded.value)

        db.sessions[SID] = session()
        seedFourRows()
        val vm = vm()
        load(vm)
        vm.sessionLoaded.value = false
        main.onMain { vm.reloadSessionFromDb() }
        awaitUntil("reload") { vm.sessionLoaded.value }
        main.flush()
        assertEquals(listOf("r0", "r1", "r2", "r3"), vm._messages.value.map { it.id })
        assertEquals(listOf("r0", "r1", "r2", "r3", "r0", "r1", "r2", "r3"), vm.agentHistory.map { it.dbMessageId })
    }

    @Test fun `L17 known bug - a store failure while loading opens the gate and is left unhandled`() {
        db.failing = setOf("getSession")
        expectedUncaught += "db failed: getSession"
        val vm = vm(providers = providers(catalog(defaultGroup = "g")))
        load(vm)
        assertTrue(vm.sessionLoaded.value)
        assertEquals(listOf("g", "gn"), vm._availableGroups.value.map { it.id })
    }

    @Test fun `L18 known bug - reopening a draft promoted in this view model takes the draft path again`() {
        val vm = vm(sessionId = "__new__${UUID.randomUUID()}", draft = true)
        vm.currentModel = LLMModel("m1", "M One", "Vendor-a")
        val sid = runBlocking { vm.ensureSession() }
        db.rows += MessageEntity(id = "r0", sessionId = sid, role = "user", partsJson = text("stored"), createdAt = 0, sortOrder = 0)
        vm._sessionTitle.value = "Named"
        vm._messages.value = listOf(user("u1", "on screen"))
        db.log.clear()
        main.onMain { vm.reloadSessionFromDb() }
        awaitUntil("reload") { vm.sessionLoaded.value }
        main.flush()
        assertEquals("New Chat", vm._sessionTitle.value)
        assertEquals(listOf("u1"), vm._messages.value.map { it.id })
        assertFalse(db.snapshot().any { it.startsWith("getSession") })
        ChatViewModelStore.release(sid)
    }

    // ── G: compact marker restore ───────────────────────────────────────

    @Test fun `G1 a marker anchored on its last compacted message grays up to that bubble and puts the divider after it`() {
        db.sessions[SID] = session()
        seedFourRows()
        db.markers += marker(lcm = "r1", version = 2)
        val vm = vm()
        load(vm)
        assertEquals(listOf("r0:user:gray", "r1:assistant:gray", "compact-divider-msg-m1:system:live", "r2:user:live", "r3:assistant:live"), shape(vm))
        val d = divider(vm)
        assertEquals("", d.content)
        val block = d.toolBlocks.single()
        assertEquals(listOf("compact-divider-m1", "info", "compacted:2:2", "compact", "SUMMARY"), listOf(block.id, block.kind, block.content, block.toolName, block.toolArgs))
        assertEquals("SUMMARY", vm._compactSummary.value)
        assertEquals(marker(lcm = "r1", version = 2), vm._cachedLatestMarker)
        assertFalse(db.snapshot().any { it.startsWith("updateCompactMarker") })
    }

    @Test fun `G2 a marker anchored on its first kept message puts the divider before that bubble, an empty id counting as none`() {
        db.sessions[SID] = session()
        seedFourRows()
        db.markers += marker(firstKept = "r2", lcm = "r0")
        val first = vm()
        load(first)
        assertEquals(listOf("r0:user:gray", "r1:assistant:gray", "compact-divider-msg-m1:system:live", "r2:user:live", "r3:assistant:live"), shape(first))

        db.markers.clear()
        db.markers += marker(firstKept = "", boundary = "r3")
        val boundary = vm()
        load(boundary)
        assertEquals(listOf("r0:user:gray", "r1:assistant:gray", "r2:user:gray", "compact-divider-msg-m1:system:live", "r3:assistant:live"), shape(boundary))
        assertEquals("compacted:3:3", divider(boundary).toolBlocks.single().content)
    }

    @Test fun `G3 an orphaned anchor heals onto the last earlier row still in history, and the healed marker is saved`() {
        db.sessions[SID] = session()
        seedFourRows()
        db.markers += marker(createdAt = 25, lcm = "gone", version = 2)
        val vm = vm()
        load(vm)
        assertEquals(listOf("r0:user:gray", "r1:assistant:gray", "r2:user:gray", "compact-divider-msg-m1:system:live", "r3:assistant:live"), shape(vm))
        assertEquals(listOf("updateCompactMarker(m1,v2,lcm=r2,first=null,boundary=null,sort=2147483647,ui=null)"), db.snapshot().filter { it.startsWith("updateCompactMarker") })
        val healed = vm._cachedLatestMarker!!
        assertEquals(listOf<Any?>(2, "r2", null, null, Int.MAX_VALUE, null, "SUMMARY", 25L, 2), listOf(healed.version, healed.lastCompactedMessageId, healed.firstKeptMessageId, healed.boundaryMessageId, healed.firstKeptSortOrder, healed.uiBoundarySortOrder, healed.summary, healed.createdAt, healed.compactedCount))
        assertEquals("SUMMARY", vm._compactSummary.value)

        db.log.clear()
        db.markers.clear()
        db.markers += marker(createdAt = 15, firstKept = "gone")
        val v1 = vm()
        load(v1)
        assertEquals(listOf("r0:user:gray", "r1:assistant:gray", "compact-divider-msg-m1:system:live", "r2:user:live", "r3:assistant:live"), shape(v1))
        assertEquals(1, db.snapshot().count { it.startsWith("updateCompactMarker(m1,v2,lcm=r1,") })
    }

    @Test fun `G4 an anchor that cannot heal puts the divider first and grays nothing`() {
        db.sessions[SID] = session()
        seedFourRows()
        db.markers += marker(createdAt = 0, lcm = "gone")
        val vm = vm()
        load(vm)
        assertEquals(listOf("compact-divider-msg-m1:system:live", "r0:user:live", "r1:assistant:live", "r2:user:live", "r3:assistant:live"), shape(vm))
        assertEquals("compacted:0:0", divider(vm).toolBlocks.single().content)
        assertFalse(db.snapshot().any { it.startsWith("updateCompactMarker") })
        assertEquals(marker(createdAt = 0, lcm = "gone"), vm._cachedLatestMarker)
    }

    @Test fun `G5 failures reading or saving the marker are swallowed`() {
        db.sessions[SID] = session()
        seedFourRows()
        db.markers += marker(createdAt = 25, lcm = "gone")
        db.failing = setOf("latestCompactMarker")
        val unread = vm()
        load(unread)
        assertEquals(listOf("r0", "r1", "r2", "r3"), unread._messages.value.map { it.id })
        assertNull(unread._compactSummary.value)

        db.failing = setOf("updateCompactMarker")
        val unsaved = vm()
        load(unsaved)
        assertEquals(4, unsaved._messages.value.indexOfFirst { it.role == "system" } + 1)
        assertEquals("r2", unsaved._cachedLatestMarker?.lastCompactedMessageId)
    }

    // ── I: interrupted-turn detection on load ───────────────────────────

    private fun resumableAfterLoad(last: MessageEntity, configure: (ChatViewModel) -> Unit = {}): ChatViewModel {
        db.sessions[SID] = session()
        db.rows += row("r0", "user", 0, text("q"))
        db.rows += last
        val vm = vm()
        configure(vm)
        load(vm)
        return vm
    }

    @Test fun `I1 a tail of tool results only is resumable, marked as a re-detection`() {
        db.rows += row("r1", "assistant", 1, toolUse("tu1"))
        val vm = resumableAfterLoad(row("r2", "user", 2, toolResult("tu1")))
        assertTrue(vm._canResume.value)
        assertTrue(redetected(vm))
    }

    @Test fun `I2 an assistant tail with a tool call is resumable`() {
        val vm = resumableAfterLoad(row("r1", "assistant", 1, """[{"type":"text","value":"run"},{"type":"toolUse","value":{"toolUseId":"tu1","name":"shell_execute","input":"{}"}}]"""))
        assertTrue(vm._canResume.value)
        assertTrue(redetected(vm))
    }

    @Test fun `I3 a user tail of the stop reminder or of plain text is resumable`() {
        val reminder = resumableAfterLoad(row("r1", "user", 1, text("The user stopped the previous response. Continue.")))
        assertTrue(reminder._canResume.value)
        db.rows.clear()
        val plain = resumableAfterLoad(row("r1", "user", 1, text("and another thing")))
        assertTrue(plain._canResume.value)
    }

    @Test fun `I4 an answered tail or an empty history is not resumable, and a set flag is never cleared`() {
        val answered = resumableAfterLoad(row("r1", "assistant", 1, text("done")))
        assertFalse(answered._canResume.value)
        assertFalse(redetected(answered))
        db.rows.clear()
        db.sessions[SID] = session()
        val empty = vm()
        load(empty)
        assertFalse(empty._canResume.value)
        db.rows.clear()
        val kept = resumableAfterLoad(row("r1", "assistant", 1, text("done"))) { it._canResume.value = true }
        assertTrue(kept._canResume.value)
    }

    @Test fun `I5 no detection while this view model streams or while the session runs elsewhere`() {
        val streaming = resumableAfterLoad(row("r1", "user", 1, text("more"))) { it._isStreaming.value = true }
        assertFalse(streaming._canResume.value)
        db.rows.clear()
        SessionActivityTracker.setActive(SID)
        val elsewhere = resumableAfterLoad(row("r1", "user", 1, text("more")))
        assertFalse(elsewhere._canResume.value)
    }

    // ── E: creating the stored session ──────────────────────────────────

    private fun draftVm(id: String = "__new__${UUID.randomUUID()}", folder: String? = null) =
        vm(sessionId = id, draft = true, draftFolder = folder)

    @Test fun `E1 a persisted session returns its id and writes nothing`() {
        val vm = vm()
        assertEquals(SID, runBlocking { vm.ensureSession() })
        assertEquals(emptyList<String>(), db.snapshot())
    }

    @Test fun `E2 a draft gets a row with the current model, the memory toggle and no title`() {
        val vm = draftVm()
        vm.currentModel = LLMModel("m1", "M One", "Vendor-a")
        vm._memoryEnabled.value = false
        val sid = runBlocking { vm.ensureSession() }
        assertEquals(sid, vm.realSessionId)
        assertEquals(listOf("insertSession(null,m1,0,null)"), db.snapshot())
        assertEquals(sid, db.sessions.keys.single())
    }

    @Test fun `E3 without a current model the row takes the first visible entry's model, else unknown`() {
        val vm = vm(sessionId = "__new__${UUID.randomUUID()}", draft = true, providers = providers(catalog(entries = listOf(entry("a", "hid", "Hidden", hidden = true), entry("b", "m3", "M Three")))))
        runBlocking { vm.ensureSession() }
        assertEquals("insertSession(null,m3,1,null)", db.snapshot().first())
        db.log.clear()
        val bare = vm(sessionId = "__new__${UUID.randomUUID()}", draft = true, providers = providers(catalog(entries = emptyList())))
        runBlocking { bare.ensureSession() }
        assertEquals(listOf("insertSession(null,unknown,1,null)"), db.snapshot())
    }

    @Test fun `E4 a document chat's row carries the document and its name as the title`() {
        val vm = draftVm()
        vm.currentModel = LLMModel("m1", "M One", "Vendor-a")
        vm.documentRef = DocumentRef("doc", "d1", "Plan.md")
        runBlocking { vm.ensureSession() }
        assertEquals(listOf("insertSession(Plan.md,m1,1,{\"kind\":\"doc\",\"id\":\"d1\",\"name\":\"Plan.md\"})"), db.snapshot())
        assertEquals("Plan.md", vm._sessionTitle.value)
    }

    @Test fun `E5 a pending source is stamped on the new row once`() {
        val vm = draftVm()
        vm.currentModel = LLMModel("m1", "M One", "Vendor-a")
        vm.pendingSource = "share"
        val sid = runBlocking { vm.ensureSession() }
        assertEquals(listOf("insertSession(null,m1,1,null)", "updateSource($sid,share)"), db.snapshot())
        assertEquals("share", vm._sessionSource.value)
        assertNull(vm.pendingSource)
    }

    @Test fun `E6 a draft from a folder is filed into it`() {
        val vm = draftVm(folder = "f1")
        vm.currentModel = LLMModel("m1", "M One", "Vendor-a")
        val sid = runBlocking { vm.ensureSession() }
        assertEquals(listOf("insertSession(null,m1,1,null)", "setSessionFolder($sid,f1)"), db.snapshot())
    }

    @Test fun `E7 the model binding is saved in one of three shapes, or not at all`() {
        fun bindingFor(group: String?, entry: String?): List<String> {
            db.log.clear()
            val vm = draftVm()
            vm.currentModel = LLMModel("m1", "M One", "Vendor-a")
            vm._selectedGroupId.value = group
            vm._activeEntryId.value = entry
            val sid = runBlocking { vm.ensureSession() }
            return db.snapshot().filter { it.startsWith("updateSessionBinding") }.map { it.replace(sid, "SID") }
        }
        assertEquals(listOf("updateSessionBinding(SID,{\"type\":\"group\",\"groupId\":\"g\",\"lastEntryId\":\"a/m1\"},m1)"), bindingFor("g", "a/m1"))
        assertEquals(listOf("updateSessionBinding(SID,{\"type\":\"group\",\"groupId\":\"g\"},m1)"), bindingFor("g", null))
        assertEquals(listOf("updateSessionBinding(SID,{\"type\":\"entry\",\"entryId\":\"a/m1\"},m1)"), bindingFor(null, "a/m1"))
        assertEquals(emptyList<String>(), bindingFor(null, null))
    }

    @Test fun `E8 a draft's store entry follows it to the persisted id`() {
        val draftId = "__new__${UUID.randomUUID()}"
        val vm = draftVm(draftId)
        vm.currentModel = LLMModel("m1", "M One", "Vendor-a")
        val sid = runBlocking { vm.ensureSession() }
        assertEquals(sid, ChatViewModelStore.resolvePersistedId(draftId))
        ChatViewModelStore.release(sid)
    }

    @Test fun `E9 a draft's files move to the persisted folder, and a name already there is lost from the draft`() {
        val draftId = "__new__${UUID.randomUUID()}"
        val sessions = File(ctx.filesDir, "senko-sessions")
        fun put(path: String, body: String) = File(sessions, path).apply { parentFile!!.mkdirs(); writeText(body) }
        val vm = draftVm(draftId)
        vm.currentModel = LLMModel("m1", "M One", "Vendor-a")
        // The real folder cannot exist before the row, so the clash is staged just before the move.
        put("$draftId/attachments/a.txt", "draft a")
        put("$draftId/attachments/b.txt", "draft b")
        put("$draftId/offloads/o.txt", "o")
        put("$draftId/workspace/dir/w.txt", "w")
        put("$draftId/browser/c.json", "c")
        put("$draftId/other/x.txt", "x")
        File(ctx.filesDir, "browser_tabs").mkdirs()
        File(ctx.filesDir, "browser_tabs/$draftId.json").writeText("tabs")
        db.failing = emptySet()
        val realIdHolder = arrayOfNulls<String>(1)
        // Stage a clashing file as soon as the row exists, before the move runs.
        val stagingDao = db.dao
        ChatVmHarness.set(vm, "chatRepository", ChatRepository(Proxy.newProxyInstance(ChatDao::class.java.classLoader, arrayOf(ChatDao::class.java)) { _, method, args ->
            val result = method.invoke(stagingDao, *(args ?: emptyArray()))
            if (method.name == "insertSession") {
                val id = (args!![0] as ChatSessionEntity).id
                realIdHolder[0] = id
                put("$id/attachments/a.txt", "real a")
            }
            result
        } as ChatDao))
        val sid = runBlocking { vm.ensureSession() }
        assertEquals(sid, realIdHolder[0])
        assertEquals("real a", File(sessions, "$sid/attachments/a.txt").readText())
        assertEquals("draft b", File(sessions, "$sid/attachments/b.txt").readText())
        assertEquals("o", File(sessions, "$sid/offloads/o.txt").readText())
        assertEquals("w", File(sessions, "$sid/workspace/dir/w.txt").readText())
        assertEquals("c", File(sessions, "$sid/browser/c.json").readText())
        assertFalse(File(sessions, "$sid/other").exists())
        assertFalse(File(sessions, draftId).exists())
        assertEquals("tabs", File(ctx.filesDir, "browser_tabs/$sid.json").readText())
        assertFalse(File(ctx.filesDir, "browser_tabs/$draftId.json").exists())
        ChatViewModelStore.release(sid)
    }

    @Test fun `E10 an existing tab snapshot for the persisted id is kept and the draft's stays`() {
        val draftId = "__new__${UUID.randomUUID()}"
        val vm = draftVm(draftId)
        vm.currentModel = LLMModel("m1", "M One", "Vendor-a")
        // A draft session folder, so the move runs and reaches the snapshot (E11 covers its absence).
        File(ctx.filesDir, "senko-sessions/$draftId/attachments/a.txt").apply { parentFile!!.mkdirs(); writeText("a") }
        val tabs = File(ctx.filesDir, "browser_tabs").apply { mkdirs() }
        File(tabs, "$draftId.json").writeText("draft tabs")
        val stagingDao = db.dao
        ChatVmHarness.set(vm, "chatRepository", ChatRepository(Proxy.newProxyInstance(ChatDao::class.java.classLoader, arrayOf(ChatDao::class.java)) { _, method, args ->
            val result = method.invoke(stagingDao, *(args ?: emptyArray()))
            if (method.name == "insertSession") File(tabs, "${(args!![0] as ChatSessionEntity).id}.json").writeText("real tabs")
            result
        } as ChatDao))
        val sid = runBlocking { vm.ensureSession() }
        assertEquals("a", File(ctx.filesDir, "senko-sessions/$sid/attachments/a.txt").readText())
        assertEquals("real tabs", File(tabs, "$sid.json").readText())
        assertEquals("draft tabs", File(tabs, "$draftId.json").readText())
        ChatViewModelStore.release(sid)
    }

    @Test fun `E11 a draft without a session folder leaves its tab snapshot under the draft id`() {
        val draftId = "__new__${UUID.randomUUID()}"
        val vm = draftVm(draftId)
        vm.currentModel = LLMModel("m1", "M One", "Vendor-a")
        val tabs = File(ctx.filesDir, "browser_tabs").apply { mkdirs() }
        File(tabs, "$draftId.json").writeText("draft tabs")
        val sid = runBlocking { vm.ensureSession() }
        assertEquals("draft tabs", File(tabs, "$draftId.json").readText())
        assertFalse(File(tabs, "$sid.json").exists())
        ChatViewModelStore.release(sid)
    }

    // ── P: saving turns ─────────────────────────────────────────────────

    private val turnParts = listOf(
        AgentContentPart.Text("Hi \"there\"\n"),
        AgentContentPart.ToolUse("tu1", "shell_execute", JSONObject().put("command", "ls"), thoughtSignature = "sig"),
        AgentContentPart.ToolUse("tu2", "read_file", JSONObject()),
    )
    private val turnMeta = mapOf("tu1" to AssistantBlock(id = "tu1", kind = "tool_use", toolTitle = "List", browserURL = "https://x.test/a", imageFilePath = "/p.png"))
    private val turnJson =
        """[{"type":"text","value":"Hi \"there\"\n"},""" +
            """{"type":"toolUse","value":{"toolUseId":"tu1","name":"shell_execute","input":"{\"command\":\"ls\"}","description":"List","pageURL":"https://x.test/a","imageFilePath":"/p.png","thoughtSignature":"sig"}},""" +
            """{"type":"toolUse","value":{"toolUseId":"tu2","name":"read_file","input":"{}","description":"","pageURL":"","imageFilePath":"","thoughtSignature":null}}]"""

    @Test fun `P1 an empty turn is not saved`() {
        val vm = vm()
        assertNull(runBlocking { vm.persistAssistantTurn(emptyList(), null) })
        assertEquals(emptyList<String>(), db.snapshot())
    }

    @Test fun `P2 a turn is one assistant row of text and tool calls in order, the live preview using the same JSON`() {
        val vm = vm()
        val id = runBlocking { vm.persistAssistantTurn(turnParts, null, "thinking...", turnMeta) }!!
        val saved = db.rows.single()
        assertEquals(id, saved.id)
        assertEquals(listOf(SID, "assistant", turnJson, null, "thinking..."), listOf(saved.sessionId, saved.role, saved.partsJson, saved.tokenUsage, saved.reasoningContent))
        assertEquals(turnJson, vm.buildAssistantPartsJson(turnParts, turnMeta))
    }

    @Test fun `P3 known bug - a skipped part after the first leaves a dangling comma`() {
        val vm = vm()
        assertEquals(
            """[{"type":"text","value":"a"},]""",
            vm.buildAssistantPartsJson(listOf(AgentContentPart.Text("a"), AgentContentPart.ToolUse("t", " ", JSONObject())), emptyMap()),
        )
        assertEquals(
            """[{"type":"text","value":"a"},]""",
            vm.buildAssistantPartsJson(listOf(AgentContentPart.Text("a"), AgentContentPart.ToolResult("t", "x", "out")), emptyMap()),
        )
        assertEquals("[]", vm.buildAssistantPartsJson(listOf(AgentContentPart.ToolUse("t", "", JSONObject())), emptyMap()))
    }

    @Test fun `P4 usage, the draft id and the serving model are recorded on the row`() {
        val vm = vm(sessionId = "__new__p4", draft = true)
        vm.currentModel = LLMModel("m1", "M One", "Vendor-a")
        vm._activeEntryId.value = "a/m1"
        runBlocking { vm.persistAssistantTurn(listOf(AgentContentPart.Text("x")), LLMUsage(10, 5, null, 3, 42)) }
        val saved = db.rows.single()
        assertEquals("__new__p4", saved.sessionId)
        assertEquals("""{"inputTokens":10,"outputTokens":5,"cacheCreationTokens":0,"cacheReadTokens":3,"latestContextTokens":42}""", saved.tokenUsage)
        assertEquals(listOf("m1", "M One", "openAI", "a"), listOf(saved.modelId, saved.modelDisplayName, saved.providerType, saved.providerInstanceId))

        db.rows.clear()
        vm._activeEntryId.value = "missing"
        runBlocking { vm.persistAssistantTurn(listOf(AgentContentPart.Text("x")), null) }
        assertEquals(listOf<String?>("m1", "M One", "", null), db.rows.single().let { listOf(it.modelId, it.modelDisplayName, it.providerType, it.providerInstanceId) })

        db.rows.clear()
        vm.currentModel = null
        runBlocking { vm.persistAssistantTurn(listOf(AgentContentPart.Text("x")), null) }
        assertEquals(listOf<String?>(null, null, null, null), db.rows.single().let { listOf(it.modelId, it.modelDisplayName, it.providerType, it.providerInstanceId) })
    }

    @Test fun `P5 tool results are one user row with a 30-line snapshot of each output`() {
        val vm = vm()
        assertNull(runBlocking { vm.persistToolResultMessage(listOf(AgentContentPart.Text("x"))) })
        assertEquals(emptyList<MessageEntity>(), db.rows.toList())
        val output = (1..32).joinToString("\n") { "line$it" }
        val id = runBlocking {
            vm.persistToolResultMessage(listOf(
                AgentContentPart.ToolUse("tu1", "shell_execute", JSONObject()),
                AgentContentPart.ToolResult("tu1", "shell_execute", output, isError = true),
                AgentContentPart.ToolResult("tu2", "read_file", "ok"),
            ))
        }
        val saved = db.rows.single()
        assertEquals(id, saved.id)
        assertEquals("user", saved.role)
        val snapshot = (3..32).joinToString("\\n") { "line$it" }
        assertEquals(
            """[{"type":"toolResult","value":{"toolUseId":"tu1","name":"shell_execute","output":"${output.replace("\n", "\\n")}","success":false,"snapshot":{"type":"text","text":"$snapshot"}}},""" +
                """{"type":"toolResult","value":{"toolUseId":"tu2","name":"read_file","output":"ok","success":true,"snapshot":{"type":"text","text":"ok"}}}]""",
            saved.partsJson,
        )
        assertNull(saved.modelId)
    }

    @Test fun `P6 a turn's parts are its text and named tool blocks from the turn start, inputs parsed`() {
        val vm = vm()
        val blocks = listOf(
            AssistantBlock(id = "old", kind = "text", content = "previous turn"),
            AssistantBlock(id = "t1", kind = "text", content = "now"),
            AssistantBlock(id = "e", kind = "text", content = ""),
            AssistantBlock(id = "th", kind = "thinking", content = "hmm"),
            AssistantBlock(id = "in", kind = "info", content = "note"),
            AssistantBlock(id = "tu1", kind = "tool_use", toolName = "shell_execute", thoughtSignature = "sig"),
            AssistantBlock(id = "tu2", kind = "tool_use", toolName = "read_file"),
            AssistantBlock(id = "tu3", kind = "tool_use", toolName = "web", content = ""),
            AssistantBlock(id = "tu4", kind = "tool_use", toolName = " "),
        )
        val parts = vm.buildTurnParts(blocks, 1, mapOf("tu1" to """{"command":"ls"}""", "tu3" to "not json"))
        assertEquals(
            listOf("Text(now)", "ToolUse(tu1,shell_execute,{\"command\":\"ls\"},sig)", "ToolUse(tu2,read_file,{},null)", "ToolUse(tu3,web,{},null)"),
            parts.map {
                when (it) {
                    is AgentContentPart.Text -> "Text(${it.text})"
                    is AgentContentPart.ToolUse -> "ToolUse(${it.id},${it.name},${it.input},${it.thoughtSignature})"
                    else -> it.toString()
                }
            },
        )
        assertEquals(emptyList<AgentContentPart>(), vm.buildTurnParts(blocks, 9, emptyMap()))
    }

    @Test fun `P7 an interrupted turn's JSON keeps its text parts only`() {
        val vm = vm()
        assertEquals(
            """[{"type":"text","value":"a\"b"},{"type":"text","value":""}]""",
            vm.buildAssistantPartsJson(listOf(AgentContentPart.Text("a\"b"), AgentContentPart.ToolUse("t", "x", JSONObject()), AgentContentPart.Text(""))),
        )
        assertEquals("[]", vm.buildAssistantPartsJson(emptyList<AgentContentPart>()))
    }

    // ── S: streaming updates ────────────────────────────────────────────

    // Streaming tests run the view model's scope on a test dispatcher (trailing
    // publishes wait in virtual time) and, where the view model has the stream
    // clock seam, freeze its clock so the time path never fires on its own. On
    // code without the seam the throttle reads the wall clock; the texts then sit
    // in slow throttle tiers so only a long pause between two calls could matter.
    private val streamScheduler = TestCoroutineScheduler()
    private val streamNow = AtomicLong(1_000_000L)

    private fun streamingVm(vararg messages: ChatMessage): ChatViewModel = vm().also {
        it._messages.value = messages.toList()
        main.installScope(it, StandardTestDispatcher(streamScheduler))
        ChatVmHarness.setIfDeclared(it, "streamClockOverride", { streamNow.get() })
    }

    private fun ChatViewModel.stream(id: String, content: String, blocks: List<AssistantBlock> = emptyList(), awaiting: Boolean = false, streaming: Boolean = true) {
        updateAssistantMessage(id, content, streaming, blocks, awaiting)
        streamScheduler.runCurrent()
    }

    /** Lets [ms] of virtual time pass for trailing publishes (and the frozen clock, when present). */
    private fun advanceStream(ms: Long) {
        streamNow.addAndGet(ms)
        streamScheduler.advanceTimeBy(ms)
        streamScheduler.runCurrent()
    }

    @Test fun `S1 the first delta goes to the side channel at once and leaves the message list as it was`() {
        val vm = streamingVm(user("u1", "q"), assistant("a1", ""))
        val list = vm._messages.value
        vm.stream("a1", "Hel", awaiting = true)
        assertEquals(StreamingDelta("Hel", emptyList(), true), delta(vm, "a1"))
        assertSame(list, vm._messages.value)
    }

    @Test fun `S2 a text-only delta inside the interval waits, then the latest text is published`() {
        // 64,000–128,000 characters: a 1.5 s interval.
        val base = "H".repeat(70_000)
        val vm = streamingVm(assistant("a1", ""))
        vm.stream("a1", base)
        vm.stream("a1", base + "ello")
        vm.stream("a1", base + "ello w")
        assertEquals(base, delta(vm, "a1")?.content)
        advanceStream(1_000)
        assertEquals(base, delta(vm, "a1")?.content)
        advanceStream(600)
        assertEquals(base + "ello w", delta(vm, "a1")?.content)
    }

    @Test fun `S3 a change of block count, waiting flag or tool status is published at once`() {
        val vm = streamingVm(assistant("a1", ""))
        val running = AssistantBlock(id = "tu1", kind = "tool_use", toolStatus = ToolBlockStatus.RUNNING)
        vm.stream("a1", "x")
        vm.stream("a1", "x1", listOf(running))
        assertEquals("x1", delta(vm, "a1")?.content)
        vm.stream("a1", "x12", listOf(running), awaiting = true)
        assertEquals("x12", delta(vm, "a1")?.content)
        vm.stream("a1", "x123", listOf(running.copy(toolStatus = ToolBlockStatus.SUCCESS)), awaiting = true)
        assertEquals("x123", delta(vm, "a1")?.content)
        assertEquals(ToolBlockStatus.SUCCESS, delta(vm, "a1")?.toolBlocks?.single()?.toolStatus)
    }

    @Test fun `S4 a line break after at least 50 new characters is published at once in a short reply`() {
        val prefix = "x".repeat(2_000)
        val vm = streamingVm(assistant("a1", ""))
        vm.stream("a1", prefix)
        vm.stream("a1", prefix + "\n" + "y".repeat(48))
        assertEquals(2_000, delta(vm, "a1")?.content?.length)
        vm.stream("a1", prefix + "\n" + "y".repeat(49))
        assertEquals(2_050, delta(vm, "a1")?.content?.length)

        val long = streamingVm(assistant("a2", ""))
        val head = "z".repeat(70_000)
        long.stream("a2", head)
        long.stream("a2", head + "\n" + "y".repeat(60))
        assertEquals(70_000, delta(long, "a2")?.content?.length)

        // The cutoff is the new text's length: 4,999 characters still take the line break, 5,000 wait.
        val under = streamingVm(assistant("a3", ""))
        under.stream("a3", "x".repeat(4_900))
        under.stream("a3", "x".repeat(4_900) + "\n" + "y".repeat(98))
        assertEquals(4_999, delta(under, "a3")?.content?.length)
        val at = streamingVm(assistant("a4", ""))
        at.stream("a4", "x".repeat(4_901))
        at.stream("a4", "x".repeat(4_901) + "\n" + "y".repeat(98))
        assertEquals(4_901, delta(at, "a4")?.content?.length)
    }

    @Test fun `S5 a streaming update clears a stale error on the message`() {
        val vm = streamingVm(user("u1", "q"), assistant("a1", "").copy(error = "timeout"), assistant("a1", "").copy(error = "dup"))
        vm.stream("a1", "back")
        assertEquals(listOf(null, "timeout", null), vm._messages.value.map { it.error })
    }

    @Test fun `S6 the end of a stream writes the message, drops the delta and cancels a pending publish`() {
        val block = AssistantBlock(id = "t", kind = "text", content = "Hello")
        val vm = streamingVm(assistant("a1", "").copy(isStreaming = true))
        vm.stream("a1", "Hel")
        vm.stream("a1", "Hell")
        vm.stream("a1", "Hello", listOf(block), awaiting = true, streaming = false)
        val msg = vm._messages.value.single()
        assertEquals(listOf<Any>("Hello", false, listOf(block), true), listOf(msg.content, msg.isStreaming, msg.toolBlocks, msg.isAwaitingModelResponse))
        assertNull(delta(vm, "a1"))
        advanceStream(5_000)
        assertNull(delta(vm, "a1"))
    }

    @Test fun `S7 the end of a stream for a message that is gone only drops its delta`() {
        val vm = streamingVm(user("u1", "q"))
        vm._streamingById.value = mapOf("gone" to StreamingDelta("x", emptyList(), false), "a9" to StreamingDelta("y", emptyList(), false))
        val list = vm._messages.value
        vm.stream("gone", "final", streaming = false)
        assertEquals(setOf("a9"), vm._streamingById.value.keys)
        assertSame(list, vm._messages.value)
    }

    @Test fun `S8 flushing all deltas writes each into its message and empties the side channel`() {
        val vm = streamingVm(assistant("a1", "").copy(isStreaming = true), assistant("a2", "kept"))
        val blocks = listOf(AssistantBlock(id = "t", kind = "text", content = "one"))
        vm._streamingById.value = mapOf("a1" to StreamingDelta("one", blocks, true), "gone" to StreamingDelta("x", emptyList(), false))
        vm.flushAllStreamingDeltas()
        assertEquals(listOf("a1:one:false:true:1", "a2:kept:false:false:0"), vm._messages.value.map { "${it.id}:${it.content}:${it.isStreaming}:${it.isAwaitingModelResponse}:${it.toolBlocks.size}" })
        assertEquals(emptyMap<String, StreamingDelta>(), vm._streamingById.value)
        val untouched = vm._messages.value
        vm.flushAllStreamingDeltas()
        assertSame(untouched, vm._messages.value)
    }

    @Test fun `S9 the end of a stream keeps its own copy of the blocks the caller passed`() {
        val vm = streamingVm(assistant("a1", "").copy(isStreaming = true))
        val blocks = mutableListOf(AssistantBlock(id = "t", kind = "text", content = "one"))
        vm.updateAssistantMessage("a1", "one", false, blocks)
        // The agent loop keeps using (and clears) its block list after a bubble is sealed.
        blocks.clear()
        blocks += AssistantBlock(id = "x", kind = "text", content = "next bubble")
        assertEquals(listOf("t"), vm._messages.value.single().toolBlocks.map { it.id })
    }

    // ── M: choosing the model ───────────────────────────────────────────

    @Test fun `M1 resolving a group takes its first member that has a credential, without selecting the group`() {
        val vm = vm()
        assertTrue(vm.resolveProviderFromGroup("gn"))
        assertEquals(listOf("a/m2", "M Two", "Alpha", "No Key First"), listOf(vm._activeEntryId.value, vm._modelName.value, vm._providerName.value, vm._selectedGroupName.value))
        assertEquals("m2", vm.currentModel?.id)
        assertEquals("m2", vm.currentProvider?.model?.id)
        assertNull(vm._selectedGroupId.value)
    }

    @Test fun `M2 a preferred member is used while available, otherwise the strategy decides`() {
        val vm = vm()
        assertTrue(vm.resolveProviderFromGroup("g", "b/m3"))
        assertEquals("b/m3", vm._activeEntryId.value)
        assertTrue(vm.resolveProviderFromGroup("gn", "n/m4"))
        assertEquals("a/m2", vm._activeEntryId.value)
    }

    @Test fun `M3 a load-balanced group picks by the session id's hash`() {
        val groups = listOf(ModelGroup(id = "lb", name = "Spread", memberEntryIds = mutableListOf("a/m1", "a/m2", "b/m3"), strategy = RoutingStrategy.loadBalance))
        val vm = vm(providers = providers(catalog(groups = groups)))
        assertTrue(vm.resolveProviderFromGroup("lb"))
        assertEquals("b/m3", vm._activeEntryId.value)
        val other = vm(sessionId = "s2", providers = providers(catalog(groups = groups)))
        assertTrue(other.resolveProviderFromGroup("lb"))
        assertEquals("a/m1", other._activeEntryId.value)
    }

    @Test fun `M4 a missing group or one with no usable member resolves nothing and changes nothing`() {
        val groups = listOf(ModelGroup(id = "dead", name = "Dead", memberEntryIds = mutableListOf("n/m4", "d/m5", "a/hid", "zz")))
        val vm = vm(providers = providers(catalog(groups = groups)))
        assertFalse(vm.resolveProviderFromGroup("dead"))
        assertFalse(vm.resolveProviderFromGroup("nope"))
        assertEquals(listOf<Any?>(null, "", "", ""), listOf(vm._activeEntryId.value, vm._modelName.value, vm._providerName.value, vm._selectedGroupName.value))
        assertNull(vm.currentProvider)
    }

    @Test fun `M5 selecting a group shows it even when it resolves nothing, and saves its binding when it does`() {
        val vm = vm()
        vm.selectGroup("g")
        awaitUntil("binding") { db.snapshot().isNotEmpty() }
        assertEquals(listOf("g", "Main", "a/m1"), listOf(vm._selectedGroupId.value, vm._selectedGroupName.value, vm._activeEntryId.value))
        assertEquals(listOf("updateSessionBinding(s1,{\"type\":\"group\",\"groupId\":\"g\"},m1)"), db.snapshot())

        db.log.clear()
        vm.selectGroup("nope")
        main.flush()
        assertEquals(listOf("nope", "", "a/m1"), listOf(vm._selectedGroupId.value, vm._selectedGroupName.value, vm._activeEntryId.value))
        assertEquals(emptyList<String>(), db.snapshot())
    }

    @Test fun `M6 selecting a group member saves the binding with that entry and remembers the entry actually used`() {
        val vm = vm()
        vm.selectGroupEntry("gn", "n/m4")
        awaitUntil("binding") { db.snapshot().isNotEmpty() }
        assertEquals("a/m2", vm._activeEntryId.value)
        assertEquals(listOf("updateSessionBinding(s1,{\"type\":\"group\",\"groupId\":\"gn\",\"lastEntryId\":\"n/m4\"},m2)"), db.snapshot())
        assertEquals("a/m2", vm.providerRepository.lastUsedEntryId)
    }

    @Test fun `M7 selecting an entry pins it, clears the group, saves the binding and remembers it`() {
        val vm = vm()
        vm._selectedGroupId.value = "g"
        vm._selectedGroupName.value = "Main"
        vm.selectEntry("d/m5")
        awaitUntil("binding") { db.snapshot().isNotEmpty() }
        assertEquals(listOf<Any?>(null, "", "d/m5", "M Five", "Delta"), listOf(vm._selectedGroupId.value, vm._selectedGroupName.value, vm._activeEntryId.value, vm._modelName.value, vm._providerName.value))
        assertEquals("m5", vm.currentProvider?.model?.id)
        assertEquals(listOf("updateSessionBinding(s1,{\"type\":\"entry\",\"entryId\":\"d/m5\"},m5)"), db.snapshot())
        assertEquals("d/m5", vm.providerRepository.lastUsedEntryId)
    }

    @Test fun `M8 selecting an unknown entry or one without a credential changes nothing`() {
        val vm = vm()
        vm.selectEntry("zz")
        vm.selectEntry("n/m4")
        main.flush()
        assertEquals(listOf<Any?>(null, ""), listOf(vm._activeEntryId.value, vm._modelName.value))
        assertNull(vm.providerRepository.lastUsedEntryId)
        assertEquals(emptyList<String>(), db.snapshot())
    }

    @Test fun `M9 a binding is saved only for a persisted session with a model`() {
        val draft = vm(sessionId = "__new__m9", draft = true)
        draft.currentModel = LLMModel("m1", "M One", "Vendor-a")
        draft.persistBinding("{}")
        val modelless = vm()
        modelless.persistBinding("{}")
        main.flush()
        assertEquals(emptyList<String>(), db.snapshot())
    }

    @Test fun `M10 a group's default thinking level is applied and saved when it differs`() {
        val groups = listOf(
            ModelGroup(id = "hi", name = "Hi", memberEntryIds = mutableListOf("a/m1"), defaultThinkingLevel = ThinkingLevel.HIGH),
            ModelGroup(id = "plain", name = "Plain", memberEntryIds = mutableListOf("a/m1")),
        )
        val vm = vm(providers = providers(catalog(groups = groups)))
        vm.selectGroup("hi")
        awaitUntil("override") { db.snapshot().size == 2 }
        assertEquals(ThinkingLevel.HIGH, vm._thinkingLevel.value)
        assertEquals(listOf("updateSessionBinding(s1,{\"type\":\"group\",\"groupId\":\"hi\"},m1)", "updateThinkingOverride(s1,HIGH)"), db.snapshot())
        db.log.clear()
        vm.selectGroup("hi")
        vm.selectGroup("plain")
        awaitUntil("bindings") { db.snapshot().size == 2 }
        main.flush()
        assertEquals(ThinkingLevel.HIGH, vm._thinkingLevel.value)
        assertFalse(db.snapshot().any { it.startsWith("updateThinkingOverride") })
    }

    @Test fun `M11 a binding restores only a well-formed group or entry that is usable`() {
        val vm = vm()
        for (bad in listOf(null, "not json", """{"type":"other"}""", """{"type":"group"}""", """{"type":"group","groupId":"nope"}""",
            """{"type":"entry"}""", """{"type":"entry","entryId":"zz"}""", """{"type":"entry","entryId":"n/m4"}""")) {
            assertFalse(bad, vm.restoreFromBinding(bad))
        }
        assertNull(vm._activeEntryId.value)
        assertTrue(vm.restoreFromBinding("""{"type":"group","groupId":"g","lastEntryId":""}"""))
        assertEquals(listOf("g", "a/m1"), listOf(vm._selectedGroupId.value, vm._activeEntryId.value))
        assertTrue(vm.restoreFromBinding("""{"type":"entry","entryId":"b/m3"}"""))
        assertEquals(listOf<Any?>(null, "", "b/m3", "Vendor-b"), listOf(vm._selectedGroupId.value, vm._selectedGroupName.value, vm._activeEntryId.value, vm._providerName.value))
    }

    private fun candidates(vm: ChatViewModel, primary: String = "m-none") = vm.buildFallbackProviders(FakeProvider(primary)).map { it.entryId }

    private val fallbackGroups = listOf(
        ModelGroup(id = "f", name = "Fallback", memberEntryIds = mutableListOf("a/m1", "b/m3", "d/m5", "n/m4", "zz", "a/m2", "senko-managed/sm")),
        ModelGroup(id = "senko-managed-x", name = "Managed", memberEntryIds = mutableListOf("a/m1", "b/m3")),
    )

    private fun fallbackCatalog() = catalog(groups = fallbackGroups).apply { modelEntries += entry("senko-managed", "sm", "Managed M") }

    @Test fun `M12 fallback candidates follow the group order after the active entry, skipping unusable members`() {
        val vm = vm(providers = providers(fallbackCatalog()))
        assertEquals(emptyList<String>(), candidates(vm))
        vm._selectedGroupId.value = "f"
        vm._activeEntryId.value = "a/m1"
        assertEquals(listOf("b/m3", "a/m2"), candidates(vm))
        vm._activeEntryId.value = "a/m2"
        assertEquals(listOf("a/m1", "b/m3"), candidates(vm))
        vm._activeEntryId.value = null
        assertEquals(listOf("a/m2", "a/m1"), candidates(vm, primary = "m3"))
        vm._selectedGroupId.value = "senko-managed-x"
        assertEquals(emptyList<String>(), candidates(vm))
        vm._selectedGroupId.value = "f"
        vm._activeEntryId.value = "senko-managed/sm"
        assertEquals(emptyList<String>(), candidates(vm))
        vm._selectedGroupId.value = "missing"
        assertEquals(emptyList<String>(), candidates(vm))
    }

    @Test fun `M13 known bug - with the active member unknown the group's first member is never a fallback`() {
        val vm = vm(providers = providers(fallbackCatalog()))
        vm._selectedGroupId.value = "f"
        vm._activeEntryId.value = "elsewhere"
        assertEquals(listOf("b/m3", "a/m2"), candidates(vm))
    }

    @Test fun `M14 no group, a missing group or a group of usable and unknown members lists nothing unavailable`() {
        // Members with a reason need string resources, which the JVM cannot load (see "Not covered by tests").
        val groups = listOf(ModelGroup(id = "f", name = "F", memberEntryIds = mutableListOf("a/m1", "zz", "b/m3")))
        val vm = vm(providers = providers(catalog(groups = groups)))
        assertEquals(emptyList<String>(), vm.unavailableGroupMembers())
        vm._selectedGroupId.value = "missing"
        assertEquals(emptyList<String>(), vm.unavailableGroupMembers())
        vm._selectedGroupId.value = "f"
        assertEquals(emptyList<String>(), vm.unavailableGroupMembers())
    }

    @Test fun `M16 fallback reads providers from the config it started with`() {
        val groups = listOf(ModelGroup(id = "f", name = "F", memberEntryIds = mutableListOf("a/m1", "b/m3", "a/m2")))
        val secrets = MemoryPreferences()
        val repo = providers(catalog(groups = groups), secrets = secrets)
        val vm = vm(providers = repo)
        vm._selectedGroupId.value = "f"
        vm._activeEntryId.value = "a/m1"
        // While the list is built (at the first key read), provider a is switched off.
        var switched = false
        secrets.afterStringRead = {
            if (!switched) {
                switched = true
                repo.updateInstance(repo.instance("a")!!.copy(isEnabled = false))
            }
        }
        val found = candidates(vm)
        secrets.afterStringRead = null
        assertTrue(switched)
        assertFalse(repo.instance("a")!!.isEnabled)
        assertEquals(listOf("b/m3", "a/m2"), found)
    }

    @Test fun `M15 with duplicate entry ids the first record decides fallback`() {
        val groups = listOf(ModelGroup(id = "f", name = "F", memberEntryIds = mutableListOf("a/m1", "b/m3")))
        val entries = listOf(
            entry("a", "m1", "M One"), entry("b", "m3", "M Three"),
            ModelEntry("n", LLMModel("m3", "M Three Copy", "Vendor-n"), uuid = "b/m3"),
        )
        val vm = vm(providers = providers(catalog(groups = groups, entries = entries)))
        // Loading the config gives both copies (and the group member) one id, n/m3:
        // the first copy is on b (has a key), the second on n (has none).
        assertEquals(listOf("a/m1@a", "n/m3@b", "n/m3@n"), vm.providerRepository.config.value.modelEntries.map { "${it.id}@${it.providerInstanceId}" })
        vm._selectedGroupId.value = "f"
        vm._activeEntryId.value = "a/m1"
        assertEquals(listOf("n/m3"), candidates(vm))
    }

    // ── C: per-chat settings ────────────────────────────────────────────

    private fun today(): String = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date())
    private fun memoryRepo(): Pair<MemoryRepository, File> {
        val dir = File(root, "memory").apply { mkdirs() }
        return MemoryRepository(dir) to dir
    }
    private fun writeRecord(content: String) = MemoryToolRecord(title = "memory_write", isWrite = true, preview = content, output = "", writtenContent = content, id = UUID.randomUUID().toString())

    @Test fun `C1 revoking a recorded memory write removes it from disk and from the list`() {
        val (repo, dir) = memoryRepo()
        repo.writeMemory("note one")
        val vm = vm(memory = repo)
        val record = writeRecord("note one")
        val other = writeRecord("note two")
        vm._memoryToolRecords.value = listOf(record, other)
        assertEquals(MemoryRepository.EntryMutationResult.Success(today()), vm.revokeMemoryRecord(record))
        assertEquals(listOf(other), vm._memoryToolRecords.value)
        assertFalse(File(dir, "${today()}.md").readText().contains("note one"))
        assertEquals(MemoryRepository.EntryMutationResult.NotFound, vm.revokeMemoryRecord(other))
        assertEquals(MemoryRepository.EntryMutationResult.NotFound, vm.revokeMemoryRecord(other.copy(writtenContent = null)))
        assertEquals(listOf(other), vm._memoryToolRecords.value)
    }

    @Test fun `C2 replacing a recorded memory write updates its body and preview`() {
        val (repo, _) = memoryRepo()
        repo.writeMemory("old body")
        val vm = vm(memory = repo)
        val record = writeRecord("old body")
        val same = record.copy()
        vm._memoryToolRecords.value = listOf(record, same)
        val body = "\n  \n" + "L".repeat(120) + "\nsecond"
        assertEquals(MemoryRepository.EntryMutationResult.Success(today()), vm.replaceMemoryRecord(record, body))
        val updated = vm._memoryToolRecords.value
        assertEquals(listOf(body, "L".repeat(100)), listOf(updated[0].writtenContent, updated[0].preview))
        assertEquals(same, updated[1])
        assertEquals(MemoryRepository.EntryMutationResult.NotFound, vm.replaceMemoryRecord(record, "x"))
        assertEquals(MemoryRepository.EntryMutationResult.NotFound, vm.replaceMemoryRecord(record.copy(writtenContent = null), "x"))
    }

    @Test fun `C3 rewinding revokes the memory writes of the removed messages, newest record first`() {
        val (repo, _) = memoryRepo()
        repo.writeMemory("note one")
        val vm = vm(memory = repo)
        val older = writeRecord("note one")
        val newer = writeRecord("note one")
        val read = MemoryToolRecord(title = "memory_read", isWrite = false, preview = "", output = "", writtenContent = "note one")
        vm._memoryToolRecords.value = listOf(older, newer, read)
        fun block(name: String, args: String, kind: String = "tool_use") = AssistantBlock(id = UUID.randomUUID().toString(), kind = kind, toolName = name, toolArgs = args)
        vm.revokeMemoryWritesInDeletedMessages(listOf(
            assistant("a1", "", listOf(
                block("memory_write", """{"content":"note one"}"""),
                block("memory_write", """{"content":"  "}"""),
                block("memory_write", "not json"),
                block("shell_execute", """{"content":"note one"}"""),
                block("memory_write", """{"content":"note one"}""", kind = "text"),
            )),
        ))
        assertEquals(listOf(older, read), vm._memoryToolRecords.value)

        val none = vm()
        none._memoryToolRecords.value = listOf(older)
        none.revokeMemoryWritesInDeletedMessages(listOf(assistant("a1", "", listOf(block("memory_write", """{"content":"note one"}""")))))
        assertEquals(listOf(older), none._memoryToolRecords.value)
    }

    @Test fun `C4 enhanced cache is confirmed once in preferences, and toggled in memory only`() {
        val vm = vm()
        assertFalse(vm.isEnhancedCacheConfirmed())
        vm.confirmAndEnableEnhancedCache()
        assertTrue(vm._enhancedCacheEnabled.value)
        assertEquals(true, ctx.prefs("senko_enhanced_cache_prefs").all["enhancedCacheConfirmed"])
        assertTrue(vm.isEnhancedCacheConfirmed())
        vm.setEnhancedCacheEnabled(false)
        assertFalse(vm._enhancedCacheEnabled.value)
        assertEquals(listOf("senko_enhanced_cache_prefs"), ctx.prefs.keys.filter { it.contains("cache") })
    }

    @Test fun `C5 fast mode and auto-compact are saved app-wide and mirrored in the view model`() {
        val vm = vm()
        vm.setFastModeEnabled(true)
        vm.setAutoCompactEnabled(true)
        assertTrue(vm._fastModeEnabled.value)
        assertTrue(vm._autoCompactEnabled.value)
        assertTrue(FastModePrefs.isEnabled())
        assertTrue(AutoCompactPrefs.isEnabled())
        assertEquals(true, ctx.prefs("senko_fast_mode_prefs").all["codexFastModeEnabled"])
        assertEquals(true, ctx.prefs("senko_auto_compact_prefs").all["autoCompactOnThreshold"])
        vm.setFastModeEnabled(false)
        assertEquals(false, ctx.prefs("senko_fast_mode_prefs").all["codexFastModeEnabled"])
        assertFalse(vm._fastModeEnabled.value)
    }

    @Test fun `C6 the context window is read live from the active entry, else the current model, and capped by the group`() {
        val groups = listOf(
            ModelGroup(id = "cap", name = "Cap", memberEntryIds = mutableListOf("a/m1"), contextLimitTokens = 100_000),
            ModelGroup(id = "zero", name = "Zero", memberEntryIds = mutableListOf("a/m1"), contextLimitTokens = 0),
            ModelGroup(id = "wide", name = "Wide", memberEntryIds = mutableListOf("a/m1"), contextLimitTokens = 900_000),
        )
        val vm = vm(providers = providers(catalog(groups = groups)))
        assertNull(vm.effectiveContextWindowTokens())
        vm.currentModel = LLMModel("m1", "M One", "Vendor-a", contextWindow = 50_000)
        assertEquals(50_000, vm.effectiveContextWindowTokens())
        vm._activeEntryId.value = "a/m1"
        assertEquals(200_000, vm.effectiveContextWindowTokens())
        vm._selectedGroupId.value = "cap"
        assertEquals(100_000, vm.effectiveContextWindowTokens())
        vm._selectedGroupId.value = "zero"
        assertEquals(200_000, vm.effectiveContextWindowTokens())
        vm._selectedGroupId.value = "wide"
        assertEquals(200_000, vm.effectiveContextWindowTokens())
        vm._activeEntryId.value = "zz"
        vm._selectedGroupId.value = null
        assertEquals(50_000, vm.effectiveContextWindowTokens())
    }

    @Test fun `C7 thinking info describes the current model and level`() {
        val vm = vm()
        assertNull(vm.thinkingInfo())
        vm.currentModel = LLMModel("m1", "M One", "Vendor-a", supportsReasoning = true)
        vm._thinkingLevel.value = ThinkingLevel.HIGH
        assertEquals(ChatViewModel.ThinkingInfo(true, true, "High"), vm.thinkingInfo())
        vm._thinkingLevel.value = ThinkingLevel.OFF
        assertEquals(ChatViewModel.ThinkingInfo(true, false, "—"), vm.thinkingInfo())
        vm.currentModel = LLMModel("m1", "M One", "Vendor-a", supportsReasoning = null)
        vm._thinkingLevel.value = ThinkingLevel.HIGH
        assertEquals(ChatViewModel.ThinkingInfo(false, false, "—"), vm.thinkingInfo())
    }

    @Test fun `C8 token stats sum stored usage and count loops from the visible messages`() {
        db.rows += row("r0", "user", 0, text("q"))
        db.rows += row("r1", "assistant", 1, text("a")).copy(tokenUsage = """{"inputTokens":10,"outputTokens":4,"cacheReadTokens":2,"cacheCreationTokens":1,"latestContextTokens":500}""")
        db.rows += row("r2", "assistant", 2, text("b")).copy(tokenUsage = "not json")
        db.rows += row("r3", "assistant", 3, text("c")).copy(tokenUsage = """{"inputTokens":5,"outputTokens":6,"latestContextTokens":0}""")
        val vm = vm()
        vm._messages.value = listOf(
            user("u1", "q"),
            assistant("a1", "", listOf(AssistantBlock("t", "text"), AssistantBlock("i", "info"), AssistantBlock("tu1", "tool_use"), AssistantBlock("th", "thinking"), AssistantBlock("tu2", "tool_use"))),
            assistant("a2", "x"),
        )
        assertEquals(ChatViewModel.SessionTokenStats(15, 10, 2, 1, 500, 3), runBlocking { vm.loadSessionTokenStats() })
        vm._messages.value = listOf(assistant("a1", "x"), assistant("a2", "y"))
        assertEquals(2, runBlocking { vm.loadSessionTokenStats() }.loopCount)
        val nothing = vm(sessionId = "", draft = true)
        assertEquals(ChatViewModel.SessionTokenStats(0, 0, 0, 0, 0, 0), runBlocking { nothing.loadSessionTokenStats() })
    }

    // ── X: clearing and leaving ─────────────────────────────────────────

    @Test fun `X1 clearing wipes the conversation state and its stored messages and markers but keeps files`() {
        val vm = vm()
        val workspace = File(ctx.filesDir, "senko-sessions/s1/workspace/keep.txt").apply { parentFile!!.mkdirs(); writeText("k") }
        val tabs = File(ctx.filesDir, "browser_tabs/s1.json").apply { parentFile!!.mkdirs(); writeText("t") }
        val compaction = Job()
        vm._messages.value = listOf(user("u1", "q"))
        vm._streamingById.value = mapOf("a1" to StreamingDelta("x", emptyList(), false))
        vm.agentHistory += LLMMessage(LLMMessage.Role.USER, "q")
        vm._error.value = "boom"
        vm._cachedLatestMarker = marker()
        vm._compactSummary.value = "S"
        vm.compactJob = compaction
        vm.contextReading = com.usesenko.app.ui.chat.core.ContextMeasure.Reading(1, 2)
        vm._canResume.value = true
        vm._attachments.value = listOf(InputAttachment(fileName = "f", uri = android.net.TestUri("file:///f"), mimeType = "text/plain", kind = InputAttachment.Kind.DOCUMENT))
        vm._promptQueue.value = listOf(QueuedPrompt("q1", "later"))
        vm._hasInjectedShareContent.value = true
        vm._selectedToolDetailId.value = "tu1"
        vm.pendingCardActionNotes += "note"
        vm.historicalMessageIds = setOf("u1")
        vm._sessionTitle.value = "Kept Title"
        main.onMain { vm.clearChat() }
        awaitUntil("store wipe") { db.snapshot().size == 2 }
        assertEquals(listOf("deleteMessages(s1)", "deleteCompactMarkers(s1)"), db.snapshot())
        assertEquals(emptyList<ChatMessage>(), vm._messages.value)
        assertEquals(emptyMap<String, StreamingDelta>(), vm._streamingById.value)
        assertEquals(emptyList<LLMMessage>(), vm.agentHistory)
        assertNull(vm._error.value)
        assertNull(vm._cachedLatestMarker)
        assertNull(vm._compactSummary.value)
        assertTrue(compaction.isCancelled)
        assertNull(vm.contextReading)
        assertFalse(vm._canResume.value)
        assertEquals(emptyList<InputAttachment>(), vm._attachments.value)
        assertEquals(emptyList<QueuedPrompt>(), vm._promptQueue.value)
        assertFalse(vm._hasInjectedShareContent.value)
        assertNull(vm._selectedToolDetailId.value)
        assertEquals(emptyList<String>(), vm.pendingCardActionNotes)
        assertEquals(emptySet<String>(), vm.historicalMessageIds)
        assertEquals("Kept Title", vm._sessionTitle.value)
        assertFalse(tabs.exists())
        assertTrue(workspace.exists())
    }

    @Test fun `X2 leaving a chat keeps it when it has no stored id, is streaming, has attachments or has messages`() {
        val draft = vm(sessionId = "__new__x2", draft = true)
        draft.cleanupIfEmptyOnExit()
        val streaming = vm().also { it._isStreaming.value = true }
        streaming.cleanupIfEmptyOnExit()
        val attached = vm().also { it._attachments.value = listOf(InputAttachment(fileName = "f", uri = android.net.TestUri("file:///f"), mimeType = "text/plain", kind = InputAttachment.Kind.DOCUMENT)) }
        attached.cleanupIfEmptyOnExit()
        Thread.sleep(50)
        assertEquals(emptyList<String>(), db.snapshot())
        db.rows += row("r0", "user", 0, text("q"))
        vm().cleanupIfEmptyOnExit()
        awaitUntil("count") { db.snapshot().isNotEmpty() }
        Thread.sleep(50)
        assertEquals(listOf("messageCount(s1)"), db.snapshot())
    }

    @Test fun `X3 leaving an empty stored chat deletes it and releases its view model`() {
        val sid = "s-${UUID.randomUUID()}"
        val store = ChatViewModelStore.ownerFor(sid).viewModelStore
        db.sessions[sid] = session().copy(id = sid)
        vm(sessionId = sid).cleanupIfEmptyOnExit()
        awaitUntil("delete") { db.has("deleteSession($sid)") }
        Thread.sleep(50)
        main.flush()
        assertEquals(listOf("messageCount($sid)", "deleteMessages($sid)", "deleteSession($sid)"), db.snapshot())
        assertNotSame(store, ChatViewModelStore.ownerFor(sid).viewModelStore)
        ChatViewModelStore.release(sid)
    }

    @Test fun `X4 a failure while leaving is logged and swallowed`() {
        db.failing = setOf("deleteSession")
        vm().cleanupIfEmptyOnExit()
        awaitUntil("delete attempt") { db.has("deleteMessages(s1)") }
        Thread.sleep(50)
        main.flush()
        assertEquals(listOf("messageCount(s1)", "deleteMessages(s1)"), db.snapshot())
    }

    private companion object {
        const val SID = "s1"
    }
}
