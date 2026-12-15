package com.usesenko.app.code

import android.graphics.Bitmap
import android.graphics.Rect
import android.view.accessibility.AccessibilityNodeInfo
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.code.core.CodeCommand
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodeLanguageService
import com.usesenko.app.code.core.CodeLspServerRow
import com.usesenko.app.code.core.CodeLspState
import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeRecent
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.run.BuildMachine
import com.usesenko.app.code.run.BuildMachineHostKey
import com.usesenko.app.code.run.BuildMachineStore
import com.usesenko.app.code.run.CodeBuildMachineEngine
import com.usesenko.app.code.run.CodeDeviceKey
import com.usesenko.app.code.run.CodeSshTestServer
import com.usesenko.app.code.senko.CodeSenkoFixture
import com.usesenko.app.code.ui.CodeActivity
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.code.ui.engineEdited
import com.usesenko.app.office.editor.idle
import com.usesenko.app.office.editor.node
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.requireEnglishStrings
import com.usesenko.app.office.editor.resetWindow
import com.usesenko.app.office.editor.shell
import com.usesenko.app.office.editor.waitFor
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Phase 5 Android-A: the language server by touch in the real CodeActivity on emulator-5614 (phone window 1080×2400 @420),
 * against the loopback build machine on the Mac (`CODE_SSH_LSP=1 scripts/tests/code_ssh_test_server.sh`, through
 * `adb reverse`; [CodeSshTestServer]) whose login PATH finds the engine's scripted fake server under Pyright's program
 * name. The emulator can't write the Mac's files, so the Mac side sets each scenario up between runs and says which in
 * `codeLspScenario`: `normal` (the fake plays basic.json, a short PATH), `long` (a long PATH, so a long command),
 * `badPath` (an empty PATH entry), `crash` (the fake crashes on start). A test runs only in its scenario. Without the
 * server the tests that need it are skipped; [testNoServerUsesWordCompletion] and [testOutlineWithoutServer] need none.
 * Screenshots go to the app's external files folder (`code-gates/p5/androidA/`). iOS twin: SenkoUITests/CodeServerUITests.swift.
 */
@RunWith(AndroidJUnit4::class)
class CodeServerTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val fx = CodeSenkoFixture("Shapes")
    private val server = CodeSshTestServer(context)
    private val scenarioName: String? = InstrumentationRegistry.getArguments().getString("codeLspScenario")
    private val machines = BuildMachineStore.application(context)
    private val machinesFile = File(machines.root, "build-machines.json")
    private var machinesBefore: ByteArray? = null
    private var keyBefore = true
    private var scenario: ActivityScenario<CodeActivity>? = null

    @Before fun setUp() {
        requireEnglishStrings()
        shell("wm size 1080x2400")
        shell("wm density 420")
        idle(800)
        machinesBefore = machinesFile.takeIf { it.exists() }?.readBytes()
        keyBefore = File(context.noBackupFilesDir, "code/device_ed25519.bin").exists()
    }

    @After fun tearDown() {
        scenario?.close()
        idle(800)
        for (machine in machines.machines.value.filter { it.name == MACHINE }) machines.delete(machine.id)
        if (machinesBefore == null) machinesFile.delete() else machinesFile.writeBytes(machinesBefore!!)
        server.close()
        if (!keyBefore) CodeDeviceKey.app(context).delete()
        fx.tearDown()
        resetWindow()
    }

    // Setup

    private fun needs(name: String) {
        server.require("A")
        assumeTrue("runs in the $name scenario (now: $scenarioName)", scenarioName == name)
    }

    /** "Build Mac" (me@127.0.0.1:<port>) in the app's store, its host key A trusted on this test's engine state. */
    private fun machine(): BuildMachine {
        runBlocking { CodeCoordinator.prepareEngine(context) }
        server.configure()
        runBlocking { CodeBuildMachineEngine({ true }).trust(BuildMachineHostKey("127.0.0.1", server.port!!, server.fingerprintA!!)) }
        val machine = BuildMachine(name = MACHINE, host = "127.0.0.1", port = server.port!!, user = "me")
        machines.save(machine)
        return machine
    }

    /** A project with app.py, open in the real CodeActivity on its Code tab with app.py shown. */
    private fun openProject(): CodeRecent {
        val recent = fx.project(mapOf("app.py" to SEED))
        launch(recent)
        return recent
    }

    private fun launch(recent: CodeRecent) {
        scenario = ActivityScenario.launch(CodeActivity.intent(context, recent.id))
        waitFor(20_000) { runCatching { workspace.takeIf { !it.loading } }.getOrNull() } ?: throw AssertionError("the project never opened")
        runBlocking(Dispatchers.Main) { workspace.open("app.py") }
        onMain { workspace.phoneTab = CodePhoneTab.CODE }
        waitShown("code.status.server")
        idle(500)
    }

    private val workspace: CodeWorkspaceModel
        get() {
            var found: CodeWorkspaceModel? = null
            scenario!!.onActivity { found = it.workspace }
            return found!!
        }

    private val language: CodeLanguageService get() = onMain { workspace.language!! }

    /** Chip → sheet → this machine → Start on this machine…: the card plans and shows. */
    private fun openCard(machineIndex: Int = 0) {
        clickSlow("code.status.server")
        waitShown("code.server.sheet")
        clickSlow("code.server.machine.$machineIndex")
        waitSays("code.server.state", "Not started")
        idle(500)
        // The sheet may still be settling after the choice: tap again if no card came.
        repeat(3) {
            if (node("code.server.card") == null) clickSlow("code.server.setUp")
            if (waitFor(5_000) { node("code.server.card") } != null) return
        }
        waitShown("code.server.card")
    }

    /** Scrolls the sheet (never past what a person would) until Start is on screen; true when it is on. */
    private fun startOnScreen(maxSwipes: Int = 30): Boolean {
        var swipes = 0
        while (node("code.server.card.start") == null && swipes < maxSwipes) { swipeUp(); swipes += 1 }
        return waitFor(10_000) { if (enabled("code.server.card.start")) true else null } == true
    }

    /** The engine's own count of this project's Pyright clients (SE_LSP_SERVERS, no network). */
    private fun engineClients(): List<CodeLspServerRow.Client> {
        val session = onMain { workspace.session }!!
        val rows = CodeLspServerRow.list(session.lsp(CodeNative.LSP_SERVERS, "{}".toByteArray()).bytes)
        return rows.first { it.server == "pyright" }.clients
    }

    // Helpers

    private fun waitShown(tag: String, timeout: Long = 30_000) = assertNotNull("$tag shows (tags on screen: ${tags()})", waitFor(timeout) { node(tag) })

    private fun waitGone(tag: String, timeout: Long = 30_000) = assertNotNull("$tag goes", waitFor(timeout) { if (node(tag) == null) true else null })

    private fun clickSlow(tag: String, timeout: Long = 30_000) {
        val target = waitFor(timeout) { node(tag) } ?: throw AssertionError("no node $tag (tags on screen: ${tags()})")
        check(target.performAction(AccessibilityNodeInfo.ACTION_CLICK)) { "$tag refused the click" }
        idle(300)
    }

    private fun tags(): List<String> {
        val found = mutableListOf<String>()
        fun walk(node: AccessibilityNodeInfo?) {
            node ?: return
            node.viewIdResourceName?.takeIf { it.startsWith("code.") }?.let { found += it }
            for (i in 0 until node.childCount) walk(node.getChild(i))
        }
        instrumentation.uiAutomation.windows.mapNotNull { it.root }.forEach(::walk)
        return found
    }

    private fun said(node: AccessibilityNodeInfo?): String {
        node ?: return ""
        val parts = mutableListOf(node.text?.toString().orEmpty(), node.contentDescription?.toString().orEmpty())
        for (i in 0 until node.childCount) parts += said(node.getChild(i))
        return parts.filter { it.isNotEmpty() }.joinToString(" ")
    }

    private fun saidBy(tag: String) = said(node(tag))

    private fun waitSays(tag: String, text: String, timeout: Long = 60_000) =
        assertNotNull("$tag says $text (it says ${saidBy(tag)})", waitFor(timeout) { if (saidBy(tag).contains(text)) true else null })

    private fun enabled(tag: String): Boolean = node(tag)?.isEnabled == true

    private fun bounds(tag: String): Rect? = node(tag)?.let { n -> Rect().also(n::getBoundsInScreen) }

    /** One swipe up inside the sheet (the content scrolls under the finger). */
    private fun swipeUp() {
        shell("input swipe 540 1700 540 900 400")
        idle(400)
    }

    private fun shot(name: String) {
        idle(700)
        val bitmap = instrumentation.uiAutomation.takeScreenshot() ?: return
        val folder = File(context.getExternalFilesDir(null), "code-gates/p5/androidA").apply { mkdirs() }
        File(folder, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    // Tests

    @Test fun testServerSheetByTouchOnly() {
        needs("normal")
        machine()
        openProject()
        assertTrue(saidBy("code.status.server"), saidBy("code.status.server").contains("Pyright"))
        shot("android-server-editor-chip")
        clickSlow("code.status.server")
        waitShown("code.server.sheet")
        waitShown("code.server.machine.none")
        shot("android-server-sheet-none")
        // Choosing a machine starts nothing and asks the machine nothing.
        clickSlow("code.server.machine.0")
        waitSays("code.server.state", "Not started")
        assertEquals(emptyList<CodeLspServerRow.Client>(), engineClients())
        assertNull("no card before the person asks for one", node("code.server.card"))
        repeat(3) {
            if (node("code.server.card") == null) clickSlow("code.server.setUp")
            if (waitFor(5_000) { node("code.server.card") } != null) return@repeat
        }
        waitShown("code.server.card.command", 60_000)
        assertTrue(saidBy("code.server.card.warning"), saidBy("code.server.card.warning").contains("with your account there"))
        assertEquals("a plan starts nothing", emptyList<CodeLspServerRow.Client>(), engineClients())
        // Read to the end (the command fits) and past the one-second wait: Start comes on.
        assertTrue("Start comes on", startOnScreen())
        clickSlow("code.server.card.start")
        waitGone("code.server.card")
        waitSays("code.server.state", "Ready", 90_000)
        assertTrue(saidBy("code.server.state"), saidBy("code.server.state").contains(MACHINE))
        assertEquals(1, engineClients().count { it.state.isRunning })
        shot("android-server-sheet-ready")
        clickSlow("code.server.log")
        waitShown("code.server.log.copy")
        clickSlow("code.server.stop")
        waitSays("code.server.state", "Stopped")
        waitSays("code.server.stopReason", "You stopped it.")
        clickSlow("code.server.done")
        waitGone("code.server.sheet")
    }

    @Test fun testShortCommandEnablesStartWithoutScrolling() {
        needs("normal")
        machine()
        openProject()
        openCard()
        waitShown("code.server.card.command", 60_000)
        // No swipe: the command fits, so it counts as read as soon as it is laid out (the hint goes by itself).
        val command = bounds("code.server.card.command")!!
        assertTrue("the whole command is on screen ($command)", command.top > 0 && command.bottom < 2400)
        assertNotNull("read without scrolling", waitFor(5_000) { if (node("code.server.card.more") == null) true else null })
        shot("android-server-start-card-short")
        // Then Start is on as soon as it is brought on screen.
        assertTrue(startOnScreen())
        assertEquals("nothing ran", emptyList<CodeLspServerRow.Client>(), engineClients())
    }

    @Test fun testStartDisabledUntilWholeCommandShownAndDoubleTapStartsOnce() {
        needs("long")
        machine()
        openProject()
        openCard()
        waitShown("code.server.card.command", 60_000)
        idle(1_500)
        shot("android-server-start-card-long")
        // Not read yet: the hint shows, and Start is off (it is under the command, off screen).
        waitShown("code.server.card.more")
        assertFalse("Start stays off until the command's end has been on screen", enabled("code.server.card.start"))
        var swipes = 0
        while (!enabled("code.server.card.start") && swipes < 30) {
            assertFalse("never on while the hint still shows", node("code.server.card.more") != null && enabled("code.server.card.start"))
            swipeUp(); swipes += 1
        }
        assertTrue("on once the end was read ($swipes swipes)", enabled("code.server.card.start"))
        assertTrue("it took scrolling", swipes > 0)
        shot("android-server-start-card-read")
        // Two taps as fast as they come: one start.
        val start = node("code.server.card.start")!!
        start.performAction(AccessibilityNodeInfo.ACTION_CLICK)
        start.performAction(AccessibilityNodeInfo.ACTION_CLICK)
        waitFor(60_000) { if (onMain { language.clients }.isNotEmpty()) true else null }
        idle(3_000)
        assertEquals("one client from two taps", 1, onMain { language.clients }.size)
        assertEquals("the engine started one", 1, engineClients().size)
    }

    @Test fun testRefusedStartExplainsBadPath() {
        needs("badPath")
        machine()
        openProject()
        openCard()
        waitShown("code.server.card.refused.badPath", 60_000)
        assertTrue(saidBy("code.server.card.refused.badPath"), saidBy("code.server.card.refused.badPath").contains("empty entry"))
        assertFalse("never says the PATH", saidBy("code.server.card.refused.badPath").contains("/usr/bin"))
        waitShown("code.server.card.checkAgain")
        assertNull("nothing to start", node("code.server.card.start"))
        shot("android-server-refused-badpath")
        assertEquals(emptyList<CodeLspServerRow.Client>(), engineClients())
    }

    @Test fun testCrashLoopShowsStoppedChip() {
        needs("crash")
        machine()
        openProject()
        openCard()
        assertTrue(startOnScreen())
        clickSlow("code.server.card.start")
        waitSays("code.server.state", "Stopped", 120_000)
        waitSays("code.server.stopReason", "kept crashing")
        waitShown("code.server.startAgain")
        waitShown("code.server.log")
        assertTrue(saidBy("code.server.startAgain"), saidBy("code.server.startAgain").contains("Start again"))
        clickSlow("code.server.done")
        // Typing still works.
        val before = onMain { workspace.active!!.revision }
        onMain {
            workspace.editor.select(listOf(CodeSel.caret(CodePos(0, 0))))
            workspace.perform(CodeCommand.Insert("#"))
        }
        assertTrue(onMain { workspace.active!!.revision } > before)
        waitSays("code.status.server", "Stopped")
    }

    @Test fun testProjectCloseStopsServerAndReopenAsksAgain() {
        needs("normal")
        machine()
        val recent = openProject()
        openCard()
        assertTrue(startOnScreen())
        clickSlow("code.server.card.start")
        waitSays("code.server.state", "Ready", 90_000)
        clickSlow("code.server.done")
        val service = language
        runBlocking(Dispatchers.Main) { workspace.requestClose() }
        scenario?.close()
        scenario = null
        assertEquals(CodeLanguageService.HostStop.CLOSED, onMain { service.client("pyright")?.hostStop })
        // The engine says nothing of it runs (the project may stay open while unheld, or have been closed). The Mac side
        // checks the server's process ended (the runner's `still running` check over ~/lsp-runs).
        val (session, _) = runBlocking { fx.coordinator.open(recent.id) }
        try {
            val stopped = waitFor(10_000) {
                CodeLspServerRow.list(session.lsp(CodeNative.LSP_SERVERS, "{}".toByteArray()).bytes).first { it.server == "pyright" }
                    .clients.takeIf { list -> list.none { it.state.isRunning } }
            }
            assertNotNull("closing the project stopped its server", stopped)
        } finally {
            runBlocking { fx.coordinator.close(recent.id) }
        }
        // Opened again: nothing starts; the machine is still chosen, and the next start is a new card and a new tap.
        launch(recent)
        waitSays("code.status.server", "Not started")
        assertEquals(emptyMap<Long, CodeLanguageService.Client>(), onMain { language.clients })
    }

    @Test fun testNoServerUsesWordCompletion() {
        openProject()
        onMain {
            workspace.editor.select(listOf(CodeSel.caret(CodePos(12, 0))))
            workspace.perform(CodeCommand.Insert("p"))
            workspace.perform(CodeCommand.Insert("r"))
        }
        waitShown("code.completion.words", 10_000)
        assertTrue(saidBy("code.completion.word.0"), saidBy("code.completion.word.0").contains("print"))
        shot("android-server-word-completion")
        clickSlow("code.completion.word.0")
        waitGone("code.completion.words")
        val tab = onMain { workspace.active }!!
        val line = onMain { workspace.session!!.lines(tab.buffer, 12, 1).first().text }
        assertTrue(line, line.startsWith("print"))
    }

    @Test fun testOutlineWithoutServer() {
        openProject()
        clickSlow("code.status.server")
        waitShown("code.server.sheet")
        clickSlow("code.server.outline")
        waitShown("code.outline.rows")
        assertTrue(saidBy("code.outline.row.0"), saidBy("code.outline.row.0").contains("Shape"))
        assertTrue(saidBy("code.outline.row.1"), saidBy("code.outline.row.1").contains("area"))
        shot("android-server-outline")
        clickSlow("code.outline.row.2")
        waitGone("code.outline.rows")
        assertEquals(5, onMain { workspace.editor.selections.first().head.line })
    }

    /**
     * The ledger's owed test (10b M10; final fix wave): the REAL engine turns the server's own `publishDiagnostics` (with
     * the document's version) into a `diagnostics` event with `source` and `version`, and `settled` follows it. Scenario
     * `diagnostics`: the fake plays diagnostics.json, which publishes for the changed version on every didChange.
     */
    @Test fun testRealEngineDiagnosticsEventSettlesSenkosEdit() {
        needs("diagnostics")
        machine()
        openProject()
        openCard()
        waitShown("code.server.card.command", 60_000)
        assertTrue("Start comes on", startOnScreen())
        clickSlow("code.server.card.start")
        waitGone("code.server.card")
        waitSays("code.server.state", "Ready", 90_000)
        clickSlow("code.server.done")
        waitGone("code.server.sheet")
        // Senko's edit to the open file, as file_edit makes it: the engine sends didChange, the server publishes for it.
        val started = System.nanoTime()
        val (revision, awaited) = onMain {
            assertTrue("a server serves python", language.serving("python"))
            val tab = workspace.active!!
            val result = workspace.session!!.edit(tab.buffer, tab.revision,
                listOf(com.usesenko.app.code.core.CodeTextEdit(CodePos(0, 0), CodePos(0, 0), "# Senko\n")), com.usesenko.app.code.core.CodeOrigin.SENKO)
            workspace.engineEdited(tab.buffer, result)
            language.senkoEdited("app.py", "python", result.revision)
            // Checked in the same main-thread turn: the server's publish can be handled right after it.
            result.revision to ("app.py" in language.awaitingPublish)
        }
        assertTrue("waited for", awaited)
        val settled = runBlocking(Dispatchers.Main) { language.waitForPublish("app.py") }
        val waited = (System.nanoTime() - started) / 1_000_000
        assertTrue("settled by the server's own versioned publish for revision $revision", settled)
        assertTrue("before the timeout ($waited ms)", waited < 5_000)
        // The answer read after it is the server's for that change (its one error on line 11).
        val read = runBlocking(Dispatchers.Main) { language.diagnostics("app.py") }!!
        assertTrue(read.diagnostics.toString(), read.diagnostics.any { it.message == "undefined name 'boom'" })
    }

    companion object {
        /** Not this Mac's name. */
        const val MACHINE = "Build Mac"
        const val SEED = "class Shape:\n    def area(self):\n        return 0\n\n\ndef print_value(value):\n    print(value)\n\n\ndef printer():\n    print_value(1)\n\n\n"
    }
}
