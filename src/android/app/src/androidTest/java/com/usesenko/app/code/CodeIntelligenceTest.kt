package com.usesenko.app.code

import android.graphics.Bitmap
import android.view.accessibility.AccessibilityNodeInfo
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.code.core.CodeCommand
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.run.BuildMachine
import com.usesenko.app.code.run.BuildMachineHostKey
import com.usesenko.app.code.run.BuildMachineStore
import com.usesenko.app.code.run.CodeBuildMachineEngine
import com.usesenko.app.code.run.CodeDeviceKey
import com.usesenko.app.code.run.CodeSshTestServer
import com.usesenko.app.code.senko.CodeContextChip
import com.usesenko.app.code.senko.CodeSenkoFixture
import com.usesenko.app.code.ui.CodeActivity
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.code.ui.showHover
import com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride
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
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Phase 5 Android-B by touch in the real CodeActivity on emulator-5614 (phone window 1080×2400 @420), with Pyright started
 * on the loopback build machine by a tapped start card (`CODE_SSH_LSP=1 scripts/tests/code_ssh_test_server.sh`, through
 * `adb reverse`; scenario `intelligence`: the fake server plays src/shared/code/lsp-fixtures/intelligence.json): the
 * completion popup with a detail line, signature help, underlines that follow an edit, the counts in the status line,
 * Problems (groups, a jump, Ask Senko to fix putting the chip on the composer), the Info card from the keyboard bar's key,
 * and the hover's link and HTML staying text. Screenshots go to the app's external files folder (`code-gates/p5/androidB/`).
 * iOS twin: SenkoUITests/CodeIntelligenceUITests.swift.
 */
@RunWith(AndroidJUnit4::class)
class CodeIntelligenceTest {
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
        server.require("A")
        assumeTrue("runs in the intelligence scenario (now: $scenarioName)", scenarioName == "intelligence")
        machine()
        openProject()
        startServer()
    }

    @After fun tearDown() {
        onMain { OfficeHardwareKeyboardOverride.attached = null }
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

    private fun machine(): BuildMachine {
        runBlocking { CodeCoordinator.prepareEngine(context) }
        server.configure()
        runBlocking { CodeBuildMachineEngine({ true }).trust(BuildMachineHostKey("127.0.0.1", server.port!!, server.fingerprintA!!)) }
        val machine = BuildMachine(name = MACHINE, host = "127.0.0.1", port = server.port!!, user = "me")
        machines.save(machine)
        return machine
    }

    private fun openProject() {
        val recent = fx.project(mapOf("app.py" to CodeServerTest.SEED))
        scenario = ActivityScenario.launch(CodeActivity.intent(context, recent.id))
        waitFor(20_000) { runCatching { workspace.takeIf { !it.loading } }.getOrNull() } ?: throw AssertionError("the project never opened")
        runBlocking(Dispatchers.Main) { workspace.open("app.py") }
        onMain { workspace.phoneTab = CodePhoneTab.CODE }
        waitShown("code.status.server")
        idle(500)
    }

    /** Chip → sheet → this machine → Start on this machine… → Start (the person's tap) → Ready → Done. */
    private fun startServer() {
        clickSlow("code.status.server")
        waitShown("code.server.sheet")
        clickSlow("code.server.machine.0")
        waitSays("code.server.state", "Not started")
        idle(500)
        repeat(3) {
            if (node("code.server.card") == null) clickSlow("code.server.setUp")
            if (waitFor(5_000) { node("code.server.card") } != null) return@repeat
        }
        waitShown("code.server.card.command", 60_000)
        var swipes = 0
        while (node("code.server.card.start") == null && swipes < 30) { swipe(1700, 900); swipes += 1 }
        assertNotNull("Start comes on", waitFor(10_000) { if (node("code.server.card.start")?.isEnabled == true) true else null })
        clickSlow("code.server.card.start")
        waitSays("code.server.state", "Ready", 90_000)
        clickSlow("code.server.done")
        waitGone("code.server.sheet")
        // The diagnostics the server published when the file opened.
        assertNotNull("diagnostics arrive", waitFor(30_000) { onMain { workspace.diagnostics.all.takeIf { it.isNotEmpty() } } })
    }

    private val workspace: CodeWorkspaceModel
        get() {
            var found: CodeWorkspaceModel? = null
            scenario!!.onActivity { found = it.workspace }
            return found!!
        }

    private fun type(line: Int, col: Int, vararg texts: String) = onMain {
        workspace.editor.select(listOf(CodeSel.caret(CodePos(line, col))))
        for (text in texts) workspace.perform(CodeCommand.Insert(text))
    }

    private fun lineText(line: Int): String = onMain {
        val tab = workspace.active!!
        workspace.session!!.lines(tab.buffer, line, 1).first().text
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

    private fun swipe(from: Int, to: Int) {
        shell("input swipe 540 $from 540 $to 400")
        idle(400)
    }

    private fun shot(name: String) {
        idle(900)
        val bitmap = instrumentation.uiAutomation.takeScreenshot() ?: return
        val folder = File(context.getExternalFilesDir(null), "code-gates/p5/androidB").apply { mkdirs() }
        File(folder, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    // Tests

    @Test fun testServerCompletionShowsDetailAndAccepts() {
        type(12, 0, "p", "r")
        waitShown("code.completion.popup", 15_000)
        assertTrue(saidBy("code.completion.item.0"), saidBy("code.completion.item.0").contains("print_value"))
        waitShown("code.completion.detail.0")
        assertTrue(saidBy("code.completion.detail.0").contains("def print_value(value) -> None"))
        shot("android-intel-completion")
        clickSlow("code.completion.item.0")
        waitGone("code.completion.popup")
        assertEquals("print_value", lineText(12))
    }

    @Test fun testSignatureHelpBanner() {
        type(12, 0, "print_value", "(")
        waitShown("code.signature.banner", 15_000)
        assertTrue(saidBy("code.signature.banner"), saidBy("code.signature.banner").contains("print_value(value, sep=' ')"))
        shot("android-intel-signature")
        type(12, 12, ")")
        waitGone("code.signature.banner")
    }

    @Test fun testUnderlinesFollowEdits() {
        assertNotNull(waitFor(10_000) { onMain { workspace.editor.diagnosticMarks.takeIf { it.size == 3 } } })
        assertEquals(listOf(2, 6, 10), onMain { workspace.editor.diagnosticMarks.map { it.start.line } })
        shot("android-intel-underlines")
        // A line inserted above them: the engine moves them with the text, and the editor draws them there.
        onMain {
            workspace.editor.select(listOf(CodeSel.caret(CodePos(0, 0))))
            workspace.perform(CodeCommand.Named.NEW_LINE)
        }
        assertNotNull("the underlines moved down a line", waitFor(10_000) {
            onMain { workspace.editor.diagnosticMarks.map { it.start.line }.takeIf { it == listOf(3, 7, 11) } }
        })
    }

    @Test fun testCountsInStatusBar() {
        waitSays("code.status.problems", "1 error, 1 warning", 15_000)
    }

    @Test fun testProblemsListGroupsAndJumps() {
        clickSlow("code.status.problems")
        waitShown("code.problems.list")
        assertTrue(saidBy("code.problems.file.0").contains("app.py"))
        assertTrue(saidBy("code.problems.row.0"), saidBy("code.problems.row.0").contains("wrong arguments"))
        shot("android-intel-problems")
        clickSlow("code.problems.row.1")
        waitGone("code.problems.list")
        assertEquals("the caret at the warning", CodePos(2, 15), onMain { workspace.editor.selections.first().head })
    }

    @Test fun testAskSenkoAttachesDiagnosticChip() {
        clickSlow("code.status.problems")
        waitShown("code.problems.ask.0")
        clickSlow("code.problems.ask.0")
        waitGone("code.problems.list")
        assertEquals(CodePhoneTab.SENKO, onMain { workspace.phoneTab })
        val chip = onMain { workspace.senko!!.chip }!!
        assertEquals(CodeContextChip.Kind.DIAGNOSTIC, chip.kind)
        assertEquals("Error on line 11", chip.label)
        assertNotNull("the chip shows on the composer", waitFor(10_000) { if (tags().any { it.contains("chip") }) true else null })
        shot("android-intel-chip")
    }

    @Test fun testHoverFromKeyboardBar() {
        // No hardware keyboard: the editor takes the software one (a tap), the bar shows over it; the caret then goes on
        // print_value's call.
        onMain { OfficeHardwareKeyboardOverride.attached = false }
        val editor = node("code.editor.text")!!
        val box = android.graphics.Rect().also(editor::getBoundsInScreen)
        shell("input tap ${box.centerX()} ${box.top + 40}")
        idle(800)
        onMain { workspace.editor.select(listOf(CodeSel.caret(CodePos(10, 6)))) }
        waitShown("code.keys", 15_000)
        // The bar scrolls sideways on a phone: the Info key is its last.
        repeat(6) {
            if (node("code.keys.hover") != null) return@repeat
            val bar = android.graphics.Rect().also(node("code.keys")!!::getBoundsInScreen)
            shell("input swipe ${bar.right - 200} ${bar.centerY()} ${bar.left + 60} ${bar.centerY()} 300")
            idle(500)
        }
        clickSlow("code.keys.hover")
        waitShown("code.hover.card")
        waitShown("code.hover.part.1", 15_000)
        assertTrue(saidBy("code.hover.part.1"), saidBy("code.hover.part.1").contains("def print_value(value) -> None"))
        assertTrue("the error there", saidBy("code.hover.diagnostic.0").contains("wrong arguments"))
        shot("android-intel-hover")
        clickSlow("code.hover.close")
        waitGone("code.hover.card")
    }

    @Test fun testHoverTextIsPlainAndNothingActs() {
        onMain { workspace.editor.select(listOf(CodeSel.caret(CodePos(5, 6)))) }
        onMain { workspace.showHover() }
        waitShown("code.hover.part.0", 15_000)
        val text = saidBy("code.hover.part.0")
        assertTrue(text, text.contains("[the docs](https://example.com/docs)"))
        assertTrue(text, text.contains("<img src=x onerror=alert(1)>"))
        val part = node("code.hover.part.0")!!
        assertFalse("not a link", part.isClickable)
        part.performAction(AccessibilityNodeInfo.ACTION_CLICK)
        idle(1_000)
        assertNotNull("Code is still in front: nothing opened", node("code.hover.card"))
    }

    companion object {
        const val MACHINE = "Build Mac"
    }
}
