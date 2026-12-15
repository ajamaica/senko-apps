package com.usesenko.app.code

import android.graphics.Bitmap
import android.os.Bundle
import android.view.accessibility.AccessibilityNodeInfo
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.code.core.CodeCommandID
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodePeekTab
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.core.CodePos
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
import com.usesenko.app.code.ui.findReferences
import com.usesenko.app.code.ui.formatDocument
import com.usesenko.app.code.ui.startRename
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
 * Phase 5 Android-C by touch in the real CodeActivity on emulator-5614 (phone window 1080×2400 @420), with Pyright started
 * on the loopback build machine by a tapped start card; the fake server plays src/shared/code/lsp-fixtures/navigation.json
 * (scenario `nav`; `navMany`: two definitions; `navLong`: a rename whose preview is taller than the screen), every edit going
 * through the real engine's preview and apply. Screenshots go to the app's external files folder (`code-gates/p5/androidC/`).
 * iOS twin: SenkoUITests/CodeNavigationUITests.swift.
 */
@RunWith(AndroidJUnit4::class)
class CodeNavigationUiTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val fx = CodeSenkoFixture("nav")
    private val server = CodeSshTestServer(context)
    private val scenarioName: String? = InstrumentationRegistry.getArguments().getString("codeLspScenario")
    private val machines = BuildMachineStore.application(context)
    private val machinesFile = File(machines.root, "build-machines.json")
    private var machinesBefore: ByteArray? = null
    private var keyBefore = true
    private var scenario: ActivityScenario<CodeActivity>? = null
    private lateinit var root: File

    @Before fun setUp() {
        requireEnglishStrings()
        shell("wm size 1080x2400")
        shell("wm density 420")
        idle(800)
        machinesBefore = machinesFile.takeIf { it.exists() }?.readBytes()
        keyBefore = File(context.noBackupFilesDir, "code/device_ed25519.bin").exists()
        server.require("A")
        assumeTrue("runs in the nav scenarios (now: $scenarioName)", scenarioName?.startsWith("nav") == true)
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

    // Setup (as Android-B's CodeIntelligenceTest)

    private fun machine(): BuildMachine {
        runBlocking { CodeCoordinator.prepareEngine(context) }
        server.configure()
        runBlocking { CodeBuildMachineEngine({ true }).trust(BuildMachineHostKey("127.0.0.1", server.port!!, server.fingerprintA!!)) }
        val machine = BuildMachine(name = MACHINE, host = "127.0.0.1", port = server.port!!, user = "me")
        machines.save(machine)
        return machine
    }

    private fun openProject() {
        val recent = fx.project(mapOf("app.py" to CodeNavigationTest.NAV_SEED, "other.py" to "old = 1\nprint(old)\n"))
        root = fx.root(recent)
        scenario = ActivityScenario.launch(CodeActivity.intent(context, recent.id))
        waitFor(20_000) { runCatching { workspace.takeIf { !it.loading } }.getOrNull() } ?: throw AssertionError("the project never opened")
        runBlocking(Dispatchers.Main) { workspace.open("app.py") }
        onMain { workspace.phoneTab = CodePhoneTab.CODE }
        waitShown("code.status.server")
        idle(500)
    }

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
    }

    private val workspace: CodeWorkspaceModel
        get() {
            var found: CodeWorkspaceModel? = null
            scenario!!.onActivity { found = it.workspace }
            return found!!
        }

    private fun caret(line: Int, col: Int) = onMain { workspace.editor.select(listOf(CodeSel.caret(CodePos(line, col)))) }

    private fun lineText(line: Int): String = onMain {
        val tab = workspace.active!!
        workspace.session!!.lines(tab.buffer, line, 1).first().text
    }

    /** The software keyboard up (a tap in the editor), so the keyboard bar shows. */
    private fun keyboardBar() {
        onMain { OfficeHardwareKeyboardOverride.attached = false }
        val editor = node("code.editor.text")!!
        val box = android.graphics.Rect().also(editor::getBoundsInScreen)
        shell("input tap ${box.centerX()} ${box.top + 40}")
        idle(800)
        waitShown("code.keys", 15_000)
    }

    /** The bar scrolls sideways on a phone: brings [tag] on screen. */
    private fun barKey(tag: String) {
        repeat(6) {
            if (node(tag) != null) return
            val bar = android.graphics.Rect().also(node("code.keys")!!::getBoundsInScreen)
            shell("input swipe ${bar.right - 200} ${bar.centerY()} ${bar.left + 60} ${bar.centerY()} 300")
            idle(500)
        }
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

    private fun setText(tag: String, text: String) {
        val field = waitFor(10_000) { node(tag) } ?: throw AssertionError("no $tag")
        val args = Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text) }
        check(field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)) { "$tag refused the text" }
        idle(300)
    }

    private fun shot(name: String) {
        idle(900)
        val bitmap = instrumentation.uiAutomation.takeScreenshot() ?: return
        val folder = File(context.getExternalFilesDir(null), "code-gates/p5/androidC").apply { mkdirs() }
        File(folder, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    private fun assume(vararg names: String) = assumeTrue("scenario ${names.toList()}", scenarioName in names)

    // Tests

    /** The keyboard bar's key, by touch: the definition opens with its range selected; a long press on the key goes back. */
    @Test fun testDefinitionByTouchOnly() {
        assume("nav")
        keyboardBar()
        caret(9, 6)
        barKey("code.keys.definition")
        clickSlow("code.keys.definition")
        assertNotNull("the definition's range is selected", waitFor(15_000) {
            onMain { workspace.editor.selections.first().takeIf { it == CodeSel(CodePos(4, 4), CodePos(4, 15)) } }
        })
        val key = node("code.keys.definition")!!
        check(key.performAction(AccessibilityNodeInfo.ACTION_LONG_CLICK)) { "no long press" }
        idle(500)
        clickSlow("code.keys.definition.navigateBack")
        assertNotNull("back where it left", waitFor(10_000) { onMain { workspace.editor.selections.first().head.takeIf { it == CodePos(9, 6) } } })
    }

    @Test fun testManyDefinitionsShowPanel() {
        assume("navMany")
        keyboardBar()
        caret(9, 6)
        barKey("code.keys.definition")
        clickSlow("code.keys.definition")
        waitShown("code.locations", 15_000)
        assertTrue(saidBy("code.locations.file.0").contains("app.py"))
        assertTrue(saidBy("code.locations.file.1").contains("other.py"))
        clickSlow("code.locations.row.1")
        waitGone("code.locations")
        assertNotNull("a row opens its file", waitFor(10_000) { onMain { workspace.active?.path?.takeIf { it == "other.py" } } })
    }

    /** References: the panel groups by file (the outside file by its name and a lock only); its row opens the read-only peek. */
    @Test fun testReferencesPanelJumpsAndOutsideFileOpensReadOnly() {
        assume("nav")
        caret(0, 1)
        onMain { workspace.findReferences() }
        waitShown("code.locations", 15_000)
        assertTrue(saidBy("code.locations.file.0").contains("app.py"))
        assertTrue(saidBy("code.locations.file.1").contains("other.py"))
        val outside = saidBy("code.locations.file.2")
        assertTrue(outside, outside.contains("os_stub.py") && outside.contains("Outside the project"))
        assertFalse("the file name only, never the machine's path", outside.contains("/"))
        shot("android-nav-locations")
        clickSlow("code.locations.row.3")
        waitGone("code.locations")
        waitShown("code.peek.tab")
        assertNotNull("the file shows", waitFor(30_000) { onMain { workspace.peek?.state as? CodePeekTab.State.Ready } })
        val ready = onMain { workspace.peek!!.state as CodePeekTab.State.Ready }
        assertTrue("the bidi override is drawn as an escape", ready.lines.joinToString("\n").contains("\\u{202E}"))
        assertFalse(saidBy("code.peek.header").contains("/"))
        val before = onMain { workspace.session!!.wholeText(workspace.active!!.buffer) }
        // Typing in the peek changes nothing.
        val text = android.graphics.Rect().also(node("code.peek.text")!!::getBoundsInScreen)
        shell("input tap ${text.centerX()} ${text.centerY()}")
        idle(500)
        shell("input text zz")
        idle(600)
        assertEquals(before, onMain { workspace.session!!.wholeText(workspace.active!!.buffer) })
        shot("android-nav-peek")
        clickSlow("code.peek.close")
        waitGone("code.peek.tab")
    }

    private fun previewRename(name: String) {
        caret(0, 0)
        onMain { workspace.startRename() }
        waitShown("code.rename.field", 15_000)
        waitSays("code.rename.current", "old", 15_000)
        setText("code.rename.field", name)
        clickSlow("code.rename.preview")
        waitShown("code.edit.totals", 20_000)
    }

    @Test fun testRenameShowsPreviewAndApplies() {
        assume("nav")
        previewRename("renamed")
        assertTrue(saidBy("code.edit.totals"), saidBy("code.edit.totals").contains("Files: 2"))
        assertNotNull("Rename turns on once the short list was read and a second passed", waitFor(10_000) {
            if (node("code.rename.apply")?.isEnabled == true) true else null
        })
        shot("android-rename-preview")
        clickSlow("code.rename.apply")
        waitGone("code.rename", 15_000)
        assertEquals("renamed = 1", lineText(0))
        assertEquals("the closed file written", "renamed = 1\nprint(old)\n", File(root, "other.py").readText())
    }

    @Test fun testLongRenamePreviewKeepsRenameOffUntilTheEnd() {
        assume("navLong")
        previewRename("renamed")
        idle(1_500)
        assertFalse("not before the end", node("code.rename.apply")!!.isEnabled)
        waitShown("code.edit.more")
        shot("android-rename-preview-long")
        var swipes = 0
        while (node("code.rename.apply")?.isEnabled != true && swipes < 120) { swipe(1700, 500); swipes += 1 }
        assertNotNull("on once the end was on screen", waitFor(5_000) { if (node("code.rename.apply")?.isEnabled == true) true else null })
        assertTrue("it took scrolling", swipes > 1)
    }

    @Test fun testRenameStaleShowsTryAgain() {
        assume("nav")
        previewRename("renamed")
        // other.py changes on disk after the server's answer (it isn't open): the engine refuses the whole edit.
        File(root, "other.py").writeText("old = 22\nprint(old)\n")
        assertNotNull(waitFor(10_000) { if (node("code.rename.apply")?.isEnabled == true) true else null })
        clickSlow("code.rename.apply")
        waitShown("code.edit.refused.stale", 15_000)
        assertTrue(saidBy("code.edit.refused.stale"), saidBy("code.edit.refused.stale").contains("other.py"))
        waitShown("code.rename.tryAgain")
        shot("android-rename-stale")
        assertEquals("nothing changed", "old = 1", lineText(0))
        assertEquals("old = 22\nprint(old)\n", File(root, "other.py").readText())
    }

    /** By touch: the lightbulb on the caret's line opens the list; the command-only action is disabled with its reason; the fix applies. */
    @Test fun testQuickFixByTouchOnly() {
        assume("nav")
        caret(0, 2)
        waitShown("code.editor.lightbulb", 15_000)
        shot("android-lightbulb")
        clickSlow("code.editor.lightbulb")
        waitShown("code.actions.row.1", 15_000)
        assertFalse("the command-only action can't be chosen", node("code.actions.row.1")!!.isEnabled)
        waitSays("code.actions.reason.1", "never runs those")
        shot("android-code-actions")
        clickSlow("code.actions.row.0")
        waitShown("code.edit.totals", 15_000)
        assertNotNull(waitFor(10_000) { if (node("code.actions.apply")?.isEnabled == true) true else null })
        clickSlow("code.actions.apply")
        waitGone("code.actions", 15_000)
        assertEquals("import os", lineText(0))
    }

    @Test fun testFormatDocument() {
        assume("nav")
        caret(10, 0)
        onMain { workspace.formatDocument() }
        assertNotNull("line 11 formatted", waitFor(15_000) { if (lineText(10) == "x = 1") true else null })
        onMain { workspace.editor.select(listOf(CodeSel.caret(CodePos(10, 5)))) }
        shot("android-format")
        onMain { workspace.undo() }
        assertEquals("one undo step", "x=1", lineText(10))
        assertTrue(onMain { workspace.intelligenceNotice == null })
    }

    companion object {
        const val MACHINE = "Build Mac"
    }
}
