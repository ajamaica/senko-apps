package com.usesenko.app.code

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.code.core.CodeCommand
import com.usesenko.app.code.core.CodeLanguageService
import com.usesenko.app.code.core.CodeLspBackend
import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.code.core.CodeOutlineSymbol
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeServerStatus
import com.usesenko.app.code.core.CodeSession
import com.usesenko.app.code.core.CodeSessionLspBackend
import com.usesenko.app.code.run.BuildMachine
import com.usesenko.app.code.senko.CodeAgentTools
import com.usesenko.app.code.senko.CodeEditorHost
import com.usesenko.app.code.senko.CodeProject
import com.usesenko.app.code.senko.CodeProjectSettingsStore
import com.usesenko.app.code.senko.CodeSenkoFixture
import com.usesenko.app.code.senko.args
import com.usesenko.app.code.ui.CodeServerStartCard
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.code.ui.acceptWord
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.waitFor
import java.io.File
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Phase 5 Android-A on the real engine (emulator-5614): opening files and typing contact no machine; the project's close
 * stops its server; with no server, suggested words come from the open buffers and the outline from the file's grammar;
 * the plan and the log never reach what Senko reads; a folder that became a link shows a note in the Files tree. Machine
 * actions go to a scripted fake ([MachineFake]); word completion and the outline go to the real engine
 * ([Routed]). iOS twin: the real-engine cases of SenkoTests/Code/CodeLanguageServiceTests.swift.
 */
@RunWith(AndroidJUnit4::class)
class CodeLanguageServiceDeviceTest {
    private val fx = CodeSenkoFixture("Lsp")
    private val machine = BuildMachine(UUID.fromString("6F1F3C1E-0000-4000-8000-000000000001"), "Test Mac", "127.0.0.1", 2222, "me")
    private val models = mutableListOf<CodeWorkspaceModel>()
    private val outside = mutableListOf<File>()

    @After fun tearDown() {
        for (model in models) runCatching { runBlocking(Dispatchers.Main) { model.close(answered = true) } }
        outside.forEach { it.deleteRecursively() }
        fx.tearDown()
    }

    /** The machine side, scripted (plan, start, stop, wait, log); everything else refused. Records every action. */
    class MachineFake : CodeLspBackend {
        val calls = java.util.Collections.synchronizedList(mutableListOf<Int>())
        val stopped = java.util.Collections.synchronizedList(mutableListOf<String>())

        override fun call(action: Int, input: ByteArray): ByteArray {
            calls += action
            return when (action) {
                CodeNative.LSP_PLAN -> PLAN_ANSWER.toByteArray()
                CodeNative.LSP_START -> """{"client":7}""".toByteArray()
                CodeNative.LSP_STOP -> { stopped += String(input); ByteArray(0) }
                CodeNative.LSP_WAIT -> { Thread.sleep(50); """{"events":[],"more":false}""".toByteArray() }
                CodeNative.LSP_LOG -> """{"text":"server log MARK-LOG"}""".toByteArray()
                else -> throw CodeNative.BridgeException(CodeNative.INVALID, "noServer", "x", 0)
            }
        }

        val machineCalls get() = calls.filter { it in setOf(CodeNative.LSP_PLAN, CodeNative.LSP_START, CodeNative.LSP_SYNC_RESTART, CodeNative.LSP_PEEK) }
    }

    /** The fake for the machine's actions, the real engine for the catalogue and the device's own (word completion, outline). */
    class Routed(private val fake: MachineFake, private val real: CodeLspBackend) : CodeLspBackend {
        override fun call(action: Int, input: ByteArray): ByteArray = when (action) {
            CodeNative.LSP_SERVERS, CodeNative.WORD_COMPLETE, CodeNative.OUTLINE -> { fake.calls += action; real.call(action, input) }
            else -> fake.call(action, input)
        }
    }

    /** Background holds the service asked for (a stand-in for the keep-awake job). */
    private val holds = java.util.concurrent.atomic.AtomicInteger(0)
    private val countingHolder = com.usesenko.app.code.core.CodeBackgroundHolder {
        holds.incrementAndGet()
        com.usesenko.app.code.core.CodeBackgroundHold(denied = false, remaining = { null }, end = {})
    }

    private fun workspace(files: Map<String, String>, fake: MachineFake? = null,
                          process: androidx.lifecycle.Lifecycle? = null): CodeWorkspaceModel {
        val recent = fx.project(files)
        val settings = CodeProjectSettingsStore(File(fx.context.filesDir, "code"))
        val factory: ((CodeSession) -> CodeLanguageService)? = fake?.let { scripted ->
            { session ->
                CodeLanguageService(recent.id, recent.title, Routed(scripted, CodeSessionLspBackend(session)), settings, { listOf(machine) },
                    deviceId = { "device-test" }, holder = countingHolder, watchKeys = false)
            }
        }
        val model = onMain {
            CodeWorkspaceModel(recent.id, fx.coordinator, CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate),
                appContext = fx.context, languageForTests = factory, processLifecycle = process)
        }
        models += model
        runBlocking(Dispatchers.Main) { model.load() }
        return model
    }

    private fun type(model: CodeWorkspaceModel, at: CodePos, vararg texts: String) = onMain {
        model.editor.select(listOf(CodeSel.caret(at)))
        for (text in texts) model.perform(CodeCommand.Insert(text))
    }

    @Test fun openingAFileContactsNoMachineAndProjectCloseStopsTheServer() {
        val fake = MachineFake()
        val model = workspace(mapOf("app.py" to "print_value = 1\n", "lib/util.py" to "def helper():\n    pass\n"), fake)
        runBlocking(Dispatchers.Main) {
            model.open("app.py")
            model.open("lib/util.py")
        }
        type(model, CodePos(1, 8), "x")
        val language = onMain { model.language }!!
        assertEquals("opening files and typing ask no machine anything", emptyList<Int>(), fake.machineCalls)
        assertFalse(onMain { language.waiting })
        // A tapped start, then the project closes: its server stops.
        onMain { language.choose(machine.id, "python") }
        val card = onMain { language.startCard("python") }!!
        runBlocking(Dispatchers.Main) { card.open() }
        onMain {
            card.laidOut(card.version)
            card.commandVisibility(top = true, end = true, version = card.version)
        }
        Thread.sleep(1_100)
        runBlocking(Dispatchers.Main) { card.start(card.version) }
        assertEquals(CodeServerStartCard.Phase.Started(7), onMain { card.phase })
        runBlocking(Dispatchers.Main) { model.close(answered = true) }
        assertNotNull("closing the project stops its server", waitFor { fake.stopped.firstOrNull { "\"client\":7" in it } })
        assertEquals(CodeLanguageService.HostStop.CLOSED, onMain { language.client("pyright")?.hostStop })
    }

    /** Another screen of the app over Code is not the background: only the app's own lifecycle starts the rule. */
    @Test fun backgroundRuleFollowsTheAppNotTheCodeScreen() {
        val fake = MachineFake()
        val model = workspace(mapOf("app.py" to "x = 1\n"), fake, process = fx.lifecycle.registry)
        runBlocking(Dispatchers.Main) { model.open("app.py") }
        val language = onMain { model.language }!!
        onMain { language.choose(machine.id, "python") }
        val card = onMain { language.startCard("python") }!!
        runBlocking(Dispatchers.Main) { card.open() }
        onMain {
            card.laidOut(card.version)
            card.commandVisibility(top = true, end = true, version = card.version)
        }
        Thread.sleep(1_100)
        runBlocking(Dispatchers.Main) { card.start(card.version) }
        assertEquals(CodeServerStartCard.Phase.Started(7), onMain { card.phase })
        // The Code screen is covered by another screen of the app (its ON_STOP): nothing is held, nothing stops.
        val owner = object : androidx.lifecycle.LifecycleOwner {
            override val lifecycle = androidx.lifecycle.LifecycleRegistry.createUnsafe(this)
        }
        onMain { model.lifecycleObserver.onStateChanged(owner, androidx.lifecycle.Lifecycle.Event.ON_STOP) }
        Thread.sleep(300)
        assertEquals("the Code screen going away is not the app going to the background", 0, holds.get())
        onMain { model.lifecycleObserver.onStateChanged(owner, androidx.lifecycle.Lifecycle.Event.ON_START) }
        // The app goes to the background: the rule starts (background time is asked for).
        fx.background()
        assertNotNull("the app's own background starts the rule", waitFor(3_000) { if (holds.get() == 1) true else null })
        onMain { fx.lifecycle.registry.currentState = androidx.lifecycle.Lifecycle.State.RESUMED }
        assertEquals(true, onMain { language.client("pyright")?.state?.isRunning })
    }

    @Test fun noServerUsesWordCompletion() {
        val model = workspace(mapOf("app.py" to "print_value = 1\nprinter = 2\n\n", "other.py" to "private_key = 3\n"))
        runBlocking(Dispatchers.Main) {
            model.open("other.py")
            model.open("app.py")
        }
        assertEquals("no server: the fallback", CodeServerStatus.NotSetUp("Pyright"), onMain { model.language?.status("python") })
        type(model, CodePos(2, 0), "p", "r")
        val words = waitFor(5_000) { onMain { model.words } } ?: throw AssertionError("words after two identifier characters")
        assertEquals("this buffer first, nearest the caret first", listOf("printer", "print_value"), words.words.take(2))
        assertTrue("then the other open buffers", "private_key" in words.words)
        // A non-identifier character closes the list.
        type(model, CodePos(2, 2), " ")
        assertNull(onMain { model.words })
        type(model, CodePos(2, 3), "p", "r")
        assertNotNull(waitFor(5_000) { onMain { model.words } })
        onMain { model.acceptWord("print_value") }
        assertNull(onMain { model.words })
        val session = onMain { model.session }!!
        val tab = onMain { model.active }!!
        assertEquals("pr print_value", onMain { session.lines(tab.buffer, 2, 1).first().text })
        assertEquals("the caret after the word", CodePos(2, 14), onMain { model.editor.selections.first().head })
        // The accepted word asks for no words itself.
        Thread.sleep(400)
        assertNull(onMain { model.words })
    }

    @Test fun outlineFromTheDevice() {
        val model = workspace(mapOf("app.py" to "class Shape:\n    def area(self):\n        return 1\n\ndef main():\n    pass\n"))
        runBlocking(Dispatchers.Main) { model.open("app.py") }
        val tab = onMain { model.active }!!
        val outline = runBlocking(Dispatchers.Main) { model.language!!.outline(tab.buffer, tab.revision) }!!
        assertTrue(outline.available)
        assertEquals(listOf("0 Shape", "1 area", "0 main"), CodeOutlineSymbol.flatten(outline.symbols).map { (s, d) -> "$d ${s.name}" })
    }

    @Test fun planAndLogNeverReachSenkosToolLayer() {
        val fake = MachineFake()
        val model = workspace(mapOf("app.py" to "print_value = 1\n"), fake)
        runBlocking(Dispatchers.Main) { model.open("app.py") }
        val language = onMain { model.language }!!
        val recent = runBlocking { fx.coordinator.recent(model.project) }!!
        val host = onMain { CodeEditorHost(CodeProject(recent, fx.root(recent)), model, null, model.session) }
        onMain { language.choose(machine.id, "python") }
        val card = onMain { language.startCard("python") }!!
        runBlocking(Dispatchers.Main) { card.open() }
        val plan = onMain { card.planned }!!.plan
        for (printed in listOf(plan.toString(), "$card", onMain { card.planned }.toString())) {
            for (marker in MARKERS) assertFalse(printed, printed.contains(marker))
        }
        assertEquals("server log MARK-LOG", runBlocking(Dispatchers.Main) { language.log(7) })
        // What Senko reads: the prompt section, the per-message note, tool results and tool definitions.
        val seen = mutableListOf(host.promptSection, runBlocking(Dispatchers.Main) { host.contextNote() })
        for ((name, arguments) in listOf("file_read" to args("path" to "app.py"), "file_search" to args("pattern" to "MARK"), "git_status" to args())) {
            seen += fx.call(host, name, arguments).text
        }
        seen += CodeAgentTools.DEFINITIONS.map { "${it.name} ${it.description}" }
        for (text in seen) for (marker in MARKERS + "MARK-LOG") assertFalse("$marker in ${text.take(200)}", text.contains(marker))
        onMain { host.workspaceClosed() }
    }

    @Test fun aFolderThatBecameALinkShowsANote() {
        val model = workspace(mapOf("lib/sub/util.py" to "x = 1\n", "README.md" to "# r\n"))
        val recent = runBlocking { fx.coordinator.recent(model.project) }!!
        onMain { model.tree.load(emptyList()) }
        assertTrue(onMain { model.tree.expand("lib") && model.tree.expand("lib/sub") })
        assertTrue(onMain { model.tree.rows }.any { it.entry.path == "lib/sub/util.py" })
        // The expanded folder is swapped for a link to a folder outside the project (with a sub of its own).
        val elsewhere = File(fx.context.cacheDir, "lsp-outside-${UUID.randomUUID()}").apply {
            File(this, "sub").mkdirs(); File(this, "sub/secret.txt").writeText("outside")
        }
        outside += elsewhere
        val lib = File(fx.root(recent), "lib")
        lib.deleteRecursively()
        java.nio.file.Files.createSymbolicLink(lib.toPath(), elsewhere.toPath())
        // A folder reached through the link (listed again first): the link note.
        onMain { model.tree.refresh(listOf("lib/sub")) }
        val sub = onMain { model.tree.rows }
        // The engine checks the path before it opens folders, so a link already there is refused as a bad path (only a
        // link made between that check and the open answers linkInPath, which the JVM test covers): a quiet note either way.
        assertNotNull("a folder reached through the link: a quiet note ($sub)", sub.firstOrNull { it.entry.path.startsWith("lib/sub/") }?.note)
        // The link itself (a path out of the project): the invalid-path note.
        onMain { model.tree.refresh(listOf("lib")) }
        val after = onMain { model.tree.rows }
        assertEquals("the link itself ($after)", com.usesenko.app.code.core.CodeFileTreeState.Row.Note.INVALID,
            after.firstOrNull { it.depth == 1 && it.note != null }?.note)
        assertFalse("its names are never read", after.any { "secret" in it.entry.path })
    }

    companion object {
        val MARKERS = listOf("MARK-MIRROR", "MARK-PATH", "MARK-COMMAND", "MARK-PROGRAM")
        private const val PLAN = """{"server":"pyright","displayName":"Pyright","machineId":"6f1f3c1e-0000-4000-8000-000000000001","machineName":"Test Mac","destination":"me@127.0.0.1:2222","mirror":"/home/me/senko-builds/MARK-MIRROR","program":"/opt/MARK-PROGRAM/pyright-langserver","argv":["/opt/MARK-PROGRAM/pyright-langserver","--stdio"],"searchPath":"/opt/MARK-PATH:/usr/bin","command":"exec sh -lc 'MARK-COMMAND'"}"""
        const val PLAN_ANSWER = """{"plan":$PLAN,"facts":["syncsProject","restartsAfterCrash"],"restartLimit":3}"""
    }
}
