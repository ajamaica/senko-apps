package com.usesenko.app.code

import android.view.KeyEvent
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.code.core.CodeCommand
import com.usesenko.app.code.core.CodeEditorCommand
import com.usesenko.app.code.core.CodeLanguageService
import com.usesenko.app.code.core.CodeLspBackend
import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeSession
import com.usesenko.app.code.core.CodeSessionLspBackend
import com.usesenko.app.code.core.codeJson
import com.usesenko.app.code.run.BuildMachine
import com.usesenko.app.code.senko.CodeProjectSettingsStore
import com.usesenko.app.code.senko.CodeSenkoFixture
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.code.ui.acceptCompletion
import com.usesenko.app.code.ui.engineEdited
import com.usesenko.app.code.ui.refreshDiagnostics
import com.usesenko.app.code.ui.showHover
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.waitFor
import java.io.File
import java.util.Collections
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A running server's side, scripted, over the real engine: SE_LSP_REQUEST answers through SE_LSP_WAIT's result events
 * with what [answer] gives for the request's kind (after [delayMs] of that kind; null: never), SE_LSP_DIAGNOSTICS answers
 * [diagnostics]; the catalogue, word completion and outline go to the real engine. Records every action, and the lifecycle
 * ones (plan, start, sync and restart, stop) so a test can say none ran.
 */
class IntelFake(private val real: CodeLspBackend) : CodeLspBackend {
    val calls: MutableList<Int> = Collections.synchronizedList(mutableListOf())
    val requests: MutableList<JsonObject> = Collections.synchronizedList(mutableListOf())
    private val queue = Collections.synchronizedList(mutableListOf<String>())
    private val timer = Executors.newSingleThreadScheduledExecutor()
    private var ticket = 1L
    @Volatile var answer: (kind: String, request: JsonObject) -> String? = { _, _ -> "null" }
    @Volatile var delayMs: (kind: String) -> Long = { 0 }
    @Volatile var refuse: (kind: String) -> CodeNative.BridgeException? = { null }
    @Volatile var diagnostics: String? = null
    /** How long SE_LSP_DIAGNOSTICS takes (a slow whole-project read). */
    @Volatile var diagnosticsDelayMs = 0L
    /** SE_LSP_PEEK, SE_LSP_PREVIEW_EDIT and SE_LSP_APPLY (Android-C): the input's JSON in, the answer out (throw to refuse). */
    @Volatile var peek: (JsonObject) -> String = { throw CodeNative.BridgeException(CodeNative.INVALID, "noServer", "x", 0) }
    @Volatile var previewEdit: (JsonObject) -> String = { throw CodeNative.BridgeException(CodeNative.INVALID, "badRequest", "x", 0) }
    @Volatile var applyEdit: (JsonObject) -> String = { throw CodeNative.BridgeException(CodeNative.INVALID, "badRequest", "x", 0) }
    val inputs: MutableList<Pair<Int, JsonObject>> = Collections.synchronizedList(mutableListOf())

    override fun call(action: Int, input: ByteArray): ByteArray {
        if (action != CodeNative.LSP_WAIT) calls += action
        return when (action) {
            CodeNative.LSP_SERVERS, CodeNative.WORD_COMPLETE, CodeNative.OUTLINE -> real.call(action, input)
            CodeNative.LSP_REQUEST -> {
                val request = codeJson.parseToJsonElement(String(input)).jsonObject
                requests += request
                val kind = kindOf(request)
                refuse(kind)?.let { throw it }
                val t = synchronized(this) { ticket++ }
                val revision = (request["revision"] as JsonPrimitive).content
                val body = answer(kind, request)
                if (body != null) {
                    val event = """{"type":"result","client":9,"ticket":$t,"revision":$revision,"stale":false,"result":$body}"""
                    val delay = delayMs(kind)
                    if (delay <= 0) queue += event else timer.schedule({ queue += event }, delay, TimeUnit.MILLISECONDS)
                }
                "{\"ticket\":$t}".toByteArray()
            }
            CodeNative.LSP_CANCEL -> ByteArray(0)
            CodeNative.LSP_DIAGNOSTICS -> {
                diagnosticsDelayMs.takeIf { it > 0 }?.let { Thread.sleep(it) }
                diagnostics?.toByteArray() ?: throw CodeNative.BridgeException(CodeNative.INVALID, "noServer", "x", 0)
            }
            CodeNative.LSP_WAIT -> {
                val events = synchronized(queue) { queue.toList().also { queue.clear() } }
                if (events.isEmpty()) Thread.sleep(20)
                "{\"events\":[${events.joinToString(",")}],\"more\":false}".toByteArray()
            }
            CodeNative.LSP_STOP -> ByteArray(0)
            CodeNative.LSP_PEEK, CodeNative.LSP_PREVIEW_EDIT, CodeNative.LSP_APPLY -> {
                val request = codeJson.parseToJsonElement(String(input)).jsonObject
                inputs += action to request
                when (action) {
                    CodeNative.LSP_PEEK -> peek(request)
                    CodeNative.LSP_PREVIEW_EDIT -> previewEdit(request)
                    else -> applyEdit(request)
                }.toByteArray()
            }
            else -> throw CodeNative.BridgeException(CodeNative.INVALID, "noServer", "x", 0)
        }
    }

    fun push(event: String) { queue += event }

    fun kinds(): List<String> = synchronized(requests) { requests.map(::kindOf) }

    /** Plan, start, sync and restart, peek, stop: the server's lifecycle. */
    val lifecycleCalls: List<Int>
        get() = synchronized(calls) { calls.filter { it in setOf(CodeNative.LSP_PLAN, CodeNative.LSP_START, CodeNative.LSP_SYNC_RESTART, CodeNative.LSP_PEEK, CodeNative.LSP_STOP) } }

    companion object {
        fun kindOf(request: JsonObject): String {
            val kind = request["kind"]
            return if (kind is JsonPrimitive) kind.content else (kind as JsonObject).keys.first()
        }
    }
}

/** A workspace on the real engine whose language server is [IntelFake], with a Pyright client running (as a tapped start leaves it). */
class IntelHarness(prefix: String) {
    val fx = CodeSenkoFixture(prefix)
    private val models = mutableListOf<CodeWorkspaceModel>()
    val machine = BuildMachine(UUID.fromString("6F1F3C1E-0000-4000-8000-000000000003"), "Test Mac", "127.0.0.1", 2222, "me")
    lateinit var fake: IntelFake

    /** The last workspace's project. */
    lateinit var recent: com.usesenko.app.code.core.CodeRecent

    fun workspace(files: Map<String, String>, open: String = "app.py", running: Boolean = true, timeoutMs: Long = 20_000): CodeWorkspaceModel {
        val recent = fx.project(files).also { this.recent = it }
        val settings = CodeProjectSettingsStore(File(fx.context.filesDir, "code"))
        val factory: (CodeSession) -> CodeLanguageService = { session ->
            fake = IntelFake(CodeSessionLspBackend(session))
            CodeLanguageService(recent.id, recent.title, fake, settings, { listOf(machine) }, deviceId = { "device-test" }, watchKeys = false,
                requestTimeoutMs = timeoutMs)
        }
        val model = onMain {
            CodeWorkspaceModel(recent.id, fx.coordinator, CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate), autosaveDelayMillis = 60_000,
                appContext = fx.context, languageForTests = factory)
        }
        models += model
        runBlocking(Dispatchers.Main) {
            model.load()
            model.open(open)
        }
        if (running) onMain { model.language!!.adoptRunningClientForTests(9, "pyright", machine) }
        return model
    }

    fun tearDown() {
        for (model in models) runCatching { runBlocking(Dispatchers.Main) { model.close(answered = true) } }
        fx.tearDown()
    }

    fun text(model: CodeWorkspaceModel): String = onMain {
        val tab = model.active!!
        model.session!!.wholeText(tab.buffer)
    }

    fun caret(model: CodeWorkspaceModel, line: Int, col: Int) = onMain { model.editor.select(listOf(CodeSel.caret(CodePos(line, col)))) }

    fun perform(model: CodeWorkspaceModel, vararg commands: CodeEditorCommand) = onMain { for (c in commands) model.perform(c) }

    fun type(model: CodeWorkspaceModel, vararg texts: String) = perform(model, *texts.map { CodeCommand.Insert(it) }.toTypedArray())

    /** A server list shows, made for the tab's revision and caret now (one an accept applies). */
    fun current(model: CodeWorkspaceModel): Boolean = onMain {
        val list = model.completion
        val tab = model.active
        list != null && tab != null && list.model.requestedAt == tab.revision && list.shown.isNotEmpty() &&
            model.editor.selections.singleOrNull()?.head == list.caret
    }

    fun waitCurrent(model: CodeWorkspaceModel) = assertNotNull("a current list shows", waitFor(5_000) { if (current(model)) true else null })

    companion object {
        const val PRINT_ITEMS = """{"incomplete":false,"items":[{"label":"print","kind":3,"detail":"print(*values)","insert":"print","snippet":false},{"label":"property","kind":10,"insert":"property","snippet":false}]}"""
    }
}

/**
 * Phase 5 Android-B on the real engine (emulator-5614): a running server's completion list, accept, resolve, the pending
 * accept's binding, Return / Tab / arrows / Esc, signature help, and typing while a slow server answers. The server side
 * is scripted ([IntelFake]); edits, undo and the editor's state are the engine's and the workspace's own. iOS twin:
 * SenkoTests/Code/CodeCompletionTests.swift.
 */
@RunWith(AndroidJUnit4::class)
class CodeCompletionTest {
    private val h = IntelHarness("Intel")

    @After fun tearDown() = h.tearDown()

    private val seed = mapOf("app.py" to "x = 1\n\n\n\n    \n")

    @Test fun serverListShowsAndAcceptGoesInAsOneEdit() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ -> if (kind == "completion") IntelHarness.PRINT_ITEMS else "null" }
        h.caret(model, 1, 0)
        h.type(model, "p", "r")
        h.waitCurrent(model)
        assertEquals(listOf("print", "property"), onMain { model.completion!!.shown.map { it.label } })
        assertNull("no word list beside a server's", onMain { model.words })
        h.perform(model, CodeCommand.Named.NEW_LINE)
        assertEquals("x = 1\nprint\n\n\n    \n", h.text(model))
        assertEquals(CodePos(1, 5), onMain { model.editor.selections.single().head })
        assertNull(onMain { model.completion })
        // One undo takes the accept back as one step.
        onMain { model.undo() }
        assertEquals("x = 1\npr\n\n\n    \n", h.text(model))
    }

    @Test fun staleCompletionNeverInsertsAtOldRange() {
        val model = h.workspace(seed)
        // The answer (for the revision after "pr", its range on line 4) comes late: Return has moved the caret on.
        h.fake.answer = { kind, _ ->
            if (kind == "completion") """{"incomplete":false,"items":[{"label":"print","insert":"print","snippet":false,"range":{"start":{"line":4,"character":4},"end":{"line":4,"character":6}}}]}""" else "null"
        }
        h.fake.delayMs = { 700 }
        h.caret(model, 4, 4)
        h.type(model, "p", "r")
        assertTrue(waitFor(3_000) { if (h.fake.kinds().contains("completion")) true else null } == true)
        h.perform(model, CodeCommand.Named.NEW_LINE)
        Thread.sleep(1_200)
        assertNull("the late list is dropped", onMain { model.completion })
        assertEquals("nothing is inserted at the old range", "    pr", h.text(model).lines()[4])
        assertFalse(h.text(model).contains("print"))
    }

    @Test fun acceptOnAMovedBufferIsDropped() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ -> if (kind == "completion") IntelHarness.PRINT_ITEMS else "null" }
        h.caret(model, 1, 0)
        h.type(model, "p", "r")
        h.waitCurrent(model)
        val asked = h.fake.kinds().count { it == "completion" }
        // Senko edits the file under the list: the list can't apply.
        onMain {
            val tab = model.active!!
            val result = model.session!!.edit(tab.buffer, tab.revision, listOf(com.usesenko.app.code.core.CodeTextEdit(CodePos(0, 0), CodePos(0, 0), "# a\n")),
                com.usesenko.app.code.core.CodeOrigin.SENKO)
            model.engineEdited(tab.buffer, result)
        }
        onMain { model.acceptCompletion(0) }
        assertEquals("# a\nx = 1\npr\n\n\n    \n", h.text(model))
        // An accept at a list's caret the editor no longer holds asks for the list again instead.
        h.caret(model, 2, 2)
        h.type(model, "i")
        h.waitCurrent(model)
        onMain {
            model.editor.selections = listOf(CodeSel.caret(CodePos(2, 1)))
            model.acceptCompletion(0)
        }
        assertEquals("# a\nx = 1\npri\n\n\n    \n", h.text(model))
        assertTrue("asked again", waitFor(3_000) { if (h.fake.kinds().count { it == "completion" } > asked + 1) true else null } == true)
    }

    @Test fun acceptWithAutoImportIsOneUndoStep() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ ->
            if (kind == "completion") """{"incomplete":false,"items":[{"label":"path","insert":"path","snippet":false,"additional":[{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":0}},"newText":"import os\n"}]}]}""" else "null"
        }
        h.caret(model, 1, 0)
        h.type(model, "p", "a")
        h.waitCurrent(model)
        onMain { model.acceptCompletion(0) }
        assertEquals("import os\nx = 1\npath\n\n\n    \n", h.text(model))
        assertEquals("the caret follows the insert", CodePos(2, 4), onMain { model.editor.selections.single().head })
        onMain { model.undo() }
        assertEquals("one undo takes both back", "x = 1\npa\n\n\n    \n", h.text(model))
    }

    @Test fun olderAnswerNeverReplacesNewerList() {
        val model = h.workspace(seed)
        var n = 0
        h.fake.answer = { kind, _ ->
            if (kind != "completion") "null" else {
                n += 1
                val label = if (n == 1) "pr_older" else "pri_newer"
                """{"incomplete":false,"items":[{"label":"$label","insert":"$label","snippet":false}]}"""
            }
        }
        h.fake.delayMs = { if (n <= 1) 900 else 0 }
        h.caret(model, 1, 0)
        h.type(model, "p", "r")
        assertTrue(waitFor(3_000) { if (h.fake.kinds().count { it == "completion" } == 1) true else null } == true)
        h.type(model, "i")
        h.waitCurrent(model)
        assertEquals(listOf("pri_newer"), onMain { model.completion!!.shown.map { it.label } })
        assertTrue("the older ticket was cancelled", waitFor(3_000) { if (h.fake.calls.contains(CodeNative.LSP_CANCEL)) true else null } == true)
        Thread.sleep(1_200)
        assertEquals(listOf("pri_newer"), onMain { model.completion!!.shown.map { it.label } })
    }

    @Test fun returnAndTabUnchangedWithoutPopup() {
        val model = h.workspace(mapOf("app.py" to "ab\n"))
        h.caret(model, 0, 2)
        assertFalse("no list: Tab is not the list's", onMain { model.editor.onPopupKey(KeyEvent.KEYCODE_TAB) })
        assertFalse(onMain { model.editor.onPopupKey(KeyEvent.KEYCODE_DPAD_DOWN) })
        h.perform(model, CodeCommand.Named.NEW_LINE)
        h.perform(model, CodeCommand.Named.INSERT_TAB)
        val text = h.text(model)
        assertTrue(text, text.startsWith("ab\n") && text.lines()[1].isNotEmpty() && text.lines()[1].isBlank())
        assertEquals("nothing asked", 0, h.fake.kinds().size)
    }

    @Test fun returnAndTabAcceptWhileTheListShows() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ -> if (kind == "completion") IntelHarness.PRINT_ITEMS else "null" }
        h.caret(model, 1, 0)
        h.type(model, "p", "r")
        h.waitCurrent(model)
        h.perform(model, CodeCommand.Named.INSERT_TAB)
        assertEquals("x = 1\nprint\n\n\n    \n", h.text(model))
        // The hardware Tab key, through the editor's key path.
        h.caret(model, 2, 0)
        h.type(model, "p", "r")
        h.waitCurrent(model)
        assertTrue(onMain { model.editor.onPopupKey(KeyEvent.KEYCODE_TAB) })
        assertEquals("x = 1\nprint\nprint\n\n    \n", h.text(model))
    }

    @Test fun hardwareKeysNavigatePopup() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ -> if (kind == "completion") IntelHarness.PRINT_ITEMS else "null" }
        h.caret(model, 1, 0)
        h.type(model, "p", "r")
        h.waitCurrent(model)
        assertTrue(onMain { model.editor.onPopupKey(KeyEvent.KEYCODE_DPAD_DOWN) })
        assertEquals(1, onMain { model.completion!!.selected })
        assertTrue(onMain { model.editor.onPopupKey(KeyEvent.KEYCODE_DPAD_UP) })
        assertTrue(onMain { model.editor.onPopupKey(KeyEvent.KEYCODE_DPAD_DOWN) })
        h.perform(model, CodeCommand.Named.NEW_LINE)
        assertEquals("x = 1\nproperty\n\n\n    \n", h.text(model))
        h.caret(model, 2, 0)
        h.type(model, "p", "r")
        h.waitCurrent(model)
        assertTrue("Esc closes the list", onMain { model.editor.onPopupKey(KeyEvent.KEYCODE_ESCAPE) })
        assertNull(onMain { model.completion })
        assertFalse("then Esc is the editor's again", onMain { model.editor.onPopupKey(KeyEvent.KEYCODE_ESCAPE) })
    }

    private fun resolving(model: CodeWorkspaceModel) {
        h.caret(model, 1, 0)
        h.type(model, "p", "r")
        h.waitCurrent(model)
    }

    private val resolvable = """{"incomplete":false,"items":[{"label":"print","insert":"print","snippet":false,"resolve":"h1"}]}"""

    @Test fun resolveEvictedHandleAsksForTheListAgain() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ -> if (kind == "completion") resolvable else "null" }
        h.fake.refuse = { kind -> if (kind == "completionResolve") CodeNative.BridgeException(CodeNative.INVALID, "badRequest", "x", 0) else null }
        resolving(model)
        val asked = h.fake.kinds().count { it == "completion" }
        onMain { model.acceptCompletion(0) }
        assertTrue("the list again", waitFor(3_000) { if (h.fake.kinds().count { it == "completion" } > asked) true else null } == true)
        assertEquals("nothing inserted", "x = 1\npr\n\n\n    \n", h.text(model))
    }

    @Test fun resolveTheServerDoesNotOfferAppliesTheItemAsListed() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ -> if (kind == "completion") resolvable else "null" }
        h.fake.refuse = { kind -> if (kind == "completionResolve") CodeNative.BridgeException(CodeNative.INVALID, "noServer", "x", 0) else null }
        resolving(model)
        onMain { model.acceptCompletion(0) }
        assertNotNull(waitFor(3_000) { if (h.text(model).contains("print")) true else null })
        assertEquals("x = 1\nprint\n\n\n    \n", h.text(model))
    }

    @Test fun resolvedItemIsApplied() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ ->
            when (kind) {
                "completion" -> resolvable
                "completionResolve" -> """{"label":"print","insert":"print()","snippet":true,"select":[6,6],"resolve":"h2"}"""
                else -> "null"
            }
        }
        resolving(model)
        onMain { model.acceptCompletion(0) }
        assertNotNull(waitFor(3_000) { if (h.text(model).contains("print()")) true else null })
        assertEquals(CodePos(1, 6), onMain { model.editor.selections.single().head })
        assertTrue("the item's command never runs: only its handle crosses", h.fake.requests.none { it.toString().contains("command") })
    }

    @Test fun pendingAcceptIsDroppedWhenTheCaretMoves() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ -> if (kind == "completion") resolvable else """{"label":"print","insert":"print","snippet":false}""" }
        h.fake.delayMs = { kind -> if (kind == "completionResolve") 800 else 0 }
        resolving(model)
        onMain { model.acceptCompletion(0) }
        h.caret(model, 0, 0)
        Thread.sleep(1_300)
        assertEquals("nothing inserted anywhere", "x = 1\npr\n\n\n    \n", h.text(model))
    }

    @Test fun pendingAcceptIsDroppedAfterTheTimeoutWhenTheCaretMoved() {
        val model = h.workspace(seed, timeoutMs = 400)
        // The resolve never answers: past the timeout the item would go in as listed, but only at the list's caret.
        h.fake.answer = { kind, _ -> if (kind == "completion") resolvable else null }
        resolving(model)
        onMain { model.acceptCompletion(0) }
        h.caret(model, 0, 1)
        Thread.sleep(1_000)
        assertEquals("nothing inserted at the moved caret", "x = 1\npr\n\n\n    \n", h.text(model))
    }

    @Test fun pendingAcceptIsDroppedByATabSwitch() {
        val model = h.workspace(seed + ("other.py" to "y = 2\n"))
        h.fake.answer = { kind, _ -> if (kind == "completion") resolvable else """{"label":"print","insert":"print","snippet":false}""" }
        h.fake.delayMs = { kind -> if (kind == "completionResolve") 800 else 0 }
        resolving(model)
        onMain { model.acceptCompletion(0) }
        runBlocking(Dispatchers.Main) { model.open("other.py") }
        val app = onMain { model.tabs.first { it.path == "app.py" }.id }
        onMain { model.activate(app) }
        Thread.sleep(1_300)
        assertEquals("x = 1\npr\n\n\n    \n", h.text(model))
    }

    @Test fun returnOnAnOutOfDateListIsTheEditorsReturn() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ -> if (kind == "completion") IntelHarness.PRINT_ITEMS else "null" }
        h.caret(model, 1, 0)
        h.type(model, "p", "r")
        h.waitCurrent(model)
        // The next answer is slow: the list follows "i" but was made for the revision before it.
        h.fake.delayMs = { 5_000 }
        h.type(model, "i")
        assertNotNull(onMain { model.completion })
        assertFalse(h.current(model))
        h.perform(model, CodeCommand.Named.NEW_LINE)
        assertEquals("Return is the editor's own: a new line", "x = 1\npri\n\n\n\n    \n", h.text(model))
        assertEquals(CodePos(2, 0), onMain { model.editor.selections.single().head })
        assertNull(onMain { model.completion })
    }

    @Test fun signatureBannerBoldsActiveParameter() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ ->
            if (kind == "signatureHelp") """{"signatures":[{"label":"f(value, sep)","parameters":[{"label":"value","start":2,"end":7},{"label":"sep","start":9,"end":12}]}],"activeParameter":1}""" else "null"
        }
        h.caret(model, 1, 0)
        h.type(model, "f", "(")
        val shown = waitFor(3_000) { onMain { model.signature } } ?: throw AssertionError("signature help shows")
        assertEquals("sep", shown.help.shown!!.second!!.label)
        // The caret leaving the call's line hides it; `)` hides it.
        h.caret(model, 0, 0)
        assertNull(onMain { model.signature })
        h.caret(model, 1, 2)
        h.type(model, "a", ",")
        assertNotNull(waitFor(3_000) { onMain { model.signature } })
        h.type(model, ")")
        assertNull(onMain { model.signature })
    }

    @Test fun noServerKeepsWordsAndHasNoSignatureHelp() {
        val model = h.workspace(mapOf("app.py" to "print_value = 1\n\n"), running = false)
        h.caret(model, 1, 0)
        h.type(model, "p", "r")
        assertNotNull("word completion as before", waitFor(5_000) { onMain { model.words } })
        h.type(model, "(")
        Thread.sleep(400)
        assertNull(onMain { model.signature })
        assertNull(onMain { model.completion })
        assertEquals("nothing asks a server", 0, h.fake.kinds().size)
        assertFalse(h.fake.calls.contains(CodeNative.LSP_DIAGNOSTICS))
    }

    @Test fun nothingPlansStartsOrStopsAServer() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ -> if (kind == "completion") resolvable else "null" }
        h.fake.diagnostics = """{"diagnostics":[],"truncated":false}"""
        resolving(model)
        onMain { model.acceptCompletion(0) }
        h.type(model, "(")
        onMain { model.showHover() }
        Thread.sleep(500)
        onMain { model.refreshDiagnostics() }
        Thread.sleep(300)
        assertEquals("no plan, start, restart, peek or stop", emptyList<Int>(), h.fake.lifecycleCalls)
    }

    /**
     * Typing while a request waits on a slow server and a 2,000-item list follows the typing: each keystroke comes 200 ms
     * after the last (past the 150 ms debounce), so a completion request is outstanding (its answer takes 5 s) when the
     * next key is typed. The first list comes at once with 2,000 items, then every answer is slow.
     */
    @Test fun typingDuringSlowCompletionStaysFast() {
        val model = h.workspace(mapOf("app.py" to "\n"))
        val word = "print_value_and_more_letters_x"
        val items = (0 until 2_000).joinToString(",") { """{"label":"$word$it","insert":"$word$it","snippet":false}""" }
        var asked = 0
        h.fake.answer = { kind, _ -> if (kind == "completion") { asked += 1; """{"incomplete":true,"items":[$items]}""" } else "null" }
        h.fake.delayMs = { kind -> if (kind == "completion" && asked > 1) 5_000 else 0 }
        h.caret(model, 0, 0)
        h.type(model, "p", "r")
        h.waitCurrent(model)
        // Where a keystroke's time goes: the refilter of 2,000 items alone, on the main thread.
        val filterTimes = onMain {
            val listModel = model.completion!!.model
            (2..word.length).map { n ->
                val started = System.nanoTime()
                listModel.filtered(word.take(n))
                System.nanoTime() - started
            }.sorted()
        }
        android.util.Log.i("CodeIntelPerf", "refilter 2000 items p95=%.2fms max=%.2fms".format(filterTimes[filterTimes.size * 95 / 100] / 1e6, filterTimes.last() / 1e6))
        val times = ArrayList<Long>()
        var inFlight = 0
        var listShowing = 0
        for (c in word.drop(2)) {
            Thread.sleep(200)
            times += onMain {
                if (model.language!!.pendingRequests > 0) inFlight += 1
                if (model.completion != null) listShowing += 1
                val started = System.nanoTime()
                model.perform(CodeCommand.Insert(c.toString()))
                System.nanoTime() - started
            }
        }
        times.sort()
        val p95 = times[(times.size * 95 / 100).coerceAtMost(times.size - 1)] / 1e6
        val max = times.last() / 1e6
        android.util.Log.i("CodeIntelPerf", "typingDuringSlowCompletion p95=%.2fms max=%.2fms n=%d inFlight=%d listShowing=%d"
            .format(p95, max, times.size, inFlight, listShowing))
        assertEquals("$word\n", h.text(model))
        assertTrue("a request was waiting on the slow server at the keystrokes ($inFlight of ${times.size})", inFlight >= times.size - 2)
        assertTrue("the list followed the typing ($listShowing of ${times.size})", listShowing >= times.size - 2)
        assertTrue("p95 $p95 ms per keystroke", p95 < 16.0)
    }

    /** The same keystrokes with no server (word completion, as before Phase 5's server path): the baseline figure. */
    @Test fun typingWithoutServerBaseline() {
        val model = h.workspace(mapOf("app.py" to "\n"), running = false)
        h.caret(model, 0, 0)
        val times = ArrayList<Long>()
        for (c in "print_value_and_more_letters_x") {
            Thread.sleep(200)
            times += onMain {
                val started = System.nanoTime()
                model.perform(CodeCommand.Insert(c.toString()))
                System.nanoTime() - started
            }
        }
        times.sort()
        val p95 = times[(times.size * 95 / 100).coerceAtMost(times.size - 1)] / 1e6
        android.util.Log.i("CodeIntelPerf", "typingWithoutServer p95=%.2fms max=%.2fms n=%d".format(p95, times.last() / 1e6, times.size))
    }

    /** A tab change that doesn't go through activate (a file opened for the first time, the active tab closed) closes the lists. */
    @Test fun openingAnotherFileClosesTheListAndItsKeys() {
        val model = h.workspace(seed + ("other.py" to "y = 2\n"))
        h.fake.answer = { kind, _ -> if (kind == "completion") IntelHarness.PRINT_ITEMS else "null" }
        h.caret(model, 1, 0)
        h.type(model, "p", "r")
        h.waitCurrent(model)
        runBlocking(Dispatchers.Main) { model.open("other.py") }
        assertNull("the list closed with its tab", onMain { model.completion })
        assertFalse("↓ is the editor's again", onMain { model.editor.onPopupKey(KeyEvent.KEYCODE_DPAD_DOWN) })
        assertFalse(onMain { model.editor.onPopupKey(KeyEvent.KEYCODE_TAB) })
        // A list on the new tab, then that tab closes: the list goes with it.
        h.caret(model, 1, 0)
        h.type(model, "p", "r")
        h.waitCurrent(model)
        val other = onMain { model.active!!.id }
        runBlocking(Dispatchers.Main) { model.closeTab(other) }
        assertEquals("app.py", onMain { model.active!!.path })
        assertNull(onMain { model.completion })
        assertFalse(onMain { model.editor.onPopupKey(KeyEvent.KEYCODE_DPAD_DOWN) })
    }

    @Test fun pendingAcceptIsDroppedByOpeningAndClosingAnotherFile() {
        val model = h.workspace(seed + ("other.py" to "y = 2\n"))
        h.fake.answer = { kind, _ -> if (kind == "completion") resolvable else """{"label":"print","insert":"print","snippet":false}""" }
        h.fake.delayMs = { kind -> if (kind == "completionResolve") 1_200 else 0 }
        resolving(model)
        onMain { model.acceptCompletion(0) }
        runBlocking(Dispatchers.Main) { model.open("other.py") }
        val other = onMain { model.active!!.id }
        runBlocking(Dispatchers.Main) { model.closeTab(other) }
        assertEquals("app.py", onMain { model.active!!.path })
        assertEquals("the original tab is back at the list's caret", CodePos(1, 2), onMain { model.editor.selections.single().head })
        Thread.sleep(1_800)
        assertEquals("the tab changed in between: nothing inserted", "x = 1\npr\n\n\n    \n", h.text(model))
    }

    /**
     * N2: a refilter of the old list held off the main thread while a newer list arrives at the same caret never writes the
     * old list's rows under the new one (it lands only on the list it filtered, and a replaced list cancels it).
     */
    @Test fun aLateRefilterNeverLandsOnANewerList() {
        val model = h.workspace(seed)
        val newer = """{"incomplete":false,"items":[{"label":"printer_newer","insert":"printer_newer","snippet":false}]}"""
        var asked = 0
        h.fake.answer = { kind, _ -> if (kind == "completion") (if (asked++ == 0) IntelHarness.PRINT_ITEMS else newer) else "null" }
        h.caret(model, 1, 0)
        h.type(model, "p", "r")
        h.waitCurrent(model)
        val held = java.util.concurrent.CountDownLatch(1)
        val pool = Executors.newSingleThreadExecutor()
        onMain { model.refilterDispatcher = java.util.concurrent.Executor { task -> pool.execute { held.await(); task.run() } }.asCoroutineDispatcher() }
        h.type(model, "i")
        assertNotNull("the newer list came at the same caret", waitFor(5_000) {
            onMain { model.completion?.shown?.firstOrNull()?.label == "printer_newer" }.takeIf { it }
        })
        held.countDown()
        Thread.sleep(400)
        assertEquals("the old list's refilter never wrote its rows under the newer list", listOf("printer_newer"),
            onMain { model.completion?.shown?.map { it.label } })
        pool.shutdown()
    }

    /** With no server and no diagnostic there, a resting pointer shows nothing (the Info key still says "Nothing to show here"). */
    @Test fun aRestingPointerWithNothingToShowShowsNoCard() {
        val model = h.workspace(seed, running = false)
        onMain { model.editor.onPointerRest(CodePos(0, 1), true) }
        assertNull(onMain { model.hover })
        onMain { model.showHover() }
        assertNotNull("the Info key's empty card", onMain { model.hover })
    }
}
