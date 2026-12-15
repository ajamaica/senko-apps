package com.usesenko.app.code

import android.graphics.Bitmap
import android.view.accessibility.AccessibilityNodeInfo
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.run.BuildMachine
import com.usesenko.app.code.run.BuildMachineHostKey
import com.usesenko.app.code.run.BuildMachineStore
import com.usesenko.app.code.run.CodeBuildMachineEngine
import com.usesenko.app.code.run.CodeDeviceKey
import com.usesenko.app.code.run.CodeSshTestServer
import com.usesenko.app.code.senko.CodeEditorHost
import com.usesenko.app.code.senko.CodeSenkoFixture
import com.usesenko.app.code.ui.CodeActivity
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.office.editor.idle
import com.usesenko.app.office.editor.node
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.requireEnglishStrings
import com.usesenko.app.office.editor.resetWindow
import com.usesenko.app.office.editor.shell
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.ui.chat.sendMessage
import java.io.File
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Phase 5 Task 10b on screen in the real CodeActivity (emulator-5614, phone window 1080×2400 @420): Senko's
 * language-server question (the scripted chat calls `lsp_diagnostics` on app.py). While no server runs the call's row
 * shows the server's start card, idle, and nothing is asked of the machine; the person's taps (Show how it would start,
 * read the whole command, Start) start it; asked again, the row shows the lookup card with Senko's counts. The build
 * machine is the loopback test machine (`CODE_SSH_LSP=1 scripts/tests/code_ssh_test_server.sh`, scenario
 * `intelligence`: the fake server plays src/shared/code/lsp-fixtures/intelligence.json, through `adb reverse`). No test
 * leaves the Mac. Screenshots go to the app's external files folder (`code-gates/p5/android10/`). iOS twin:
 * SenkoUITests/CodeLspToolsUITests.swift.
 */
@RunWith(AndroidJUnit4::class)
class CodeLspToolsUiTest {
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
        shell("cmd uimode night no")
        idle(800)
        machinesBefore = machinesFile.takeIf { it.exists() }?.readBytes()
        keyBefore = File(context.noBackupFilesDir, "code/device_ed25519.bin").exists()
        server.require("A")
        assumeTrue("runs in the intelligence scenario (now: $scenarioName)", scenarioName == "intelligence")
        machine()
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

    private fun machine() {
        runBlocking { CodeCoordinator.prepareEngine(context) }
        server.configure()
        runBlocking { CodeBuildMachineEngine({ true }).trust(BuildMachineHostKey("127.0.0.1", server.port!!, server.fingerprintA!!)) }
        machines.save(BuildMachine(name = MACHINE, host = "127.0.0.1", port = server.port!!, user = "me"))
    }

    /** Two scripted messages, each one `lsp_diagnostics` on app.py and a reply. */
    private fun script(): String {
        val call = JSONObject().put("name", "lsp_diagnostics").put("tool", JSONObject().put("path", "app.py").put("tool_title", "Check app.py"))
        return JSONArray().put(call).put(JSONObject().put("text", "Done.")).put(JSONObject(call.toString())).put(JSONObject().put("text", "Done.")).toString() // l10n-ok: scripted test replies
    }

    @Test fun testQuestionRaisesTheStartCardAndAnswersOnceStarted() {
        val recent = fx.project(mapOf("app.py" to CodeServerTest.SEED))
        scenario = ActivityScenario.launch(CodeActivity.intent(context, recent.id).putExtra(CodeActivity.EXTRA_FAKE_ASK, script()))
        waitFor(30_000) { host?.takeIf { it.chat.isOpen.value } } ?: throw AssertionError("the project's chat never attached")
        runBlocking(kotlinx.coroutines.Dispatchers.Main) { workspace.open("app.py") }
        onMain { workspace.phoneTab = CodePhoneTab.CODE }
        // The person chooses the machine for Python (choosing starts nothing) and closes the sheet.
        clickSlow("code.status.server")
        clickSlow("code.server.machine.0")
        clickSlow("code.server.done")
        onMain { workspace.phoneTab = CodePhoneTab.SENKO }
        idle(800)

        send("Check app.py for problems")
        val review = waitFor(40_000) { node("code.server.card.review") } ?: throw AssertionError("the start card on the call's row (tags: ${tags()})")
        assertNotNull(review)
        assertNotNull(node("code.card.serverStart.why"))
        assertNull("nothing asked of the machine yet", node("code.server.card.command"))
        assertNotNull("the call answered without a tap", waitFor(30_000) { true.takeIf { !onMain { host!!.chat.vm.value!!.isStreaming.value } } })
        assertTrue("no client started", onMain { workspace.language!!.clients.isEmpty() })
        idle(1_500)
        assertNull("still nothing asked of the machine", node("code.server.card.command"))
        shot("android10-start-card")

        // The person opens it, reads the whole command top first, and starts it.
        clickSlow("code.server.card.review")
        val shown = waitFor(60_000) { node("code.server.card.machine") ?: tags().firstOrNull { it.startsWith("code.server.card.refused") }?.let { node(it) } }
        assertNotNull("the plan is shown (tags: ${tags()})", shown?.takeIf { it.viewIdResourceName == "code.server.card.machine" })
        // Read it as a person does: the command's top first (the transcript follows the newest row, so scroll back to it),
        // then down to its end and the button.
        var swipes = 0
        // (A node only partly on screen is in the tree: the card's title, above the command, says its top was shown.)
        while (node("code.server.card.title") == null && swipes < 20) { swipe(900, 1500); swipes += 1 }
        assertNotNull("the card's top on screen", node("code.server.card.title"))
        swipes = 0
        while (node("code.server.card.start")?.isEnabled != true && swipes < 30) {
            swipe(1500, 1100)
            swipes += 1
        }
        val on = waitFor(10_000) { if (node("code.server.card.start")?.isEnabled == true) true else null }
        if (on == null) shot("android10-fail-start")
        assertNotNull("Start comes on (${gate()}; tags: ${tags()})", on)
        clickSlow("code.server.card.start")
        assertNotNull("started by the tap", waitFor(90_000) { node("code.server.card.started") })
        assertNotNull("diagnostics arrive", waitFor(30_000) { onMain { workspace.diagnostics.all.takeIf { it.isNotEmpty() } } })

        // Asked again: the server's answer, as Senko's counts.
        send("Check it again")
        assertNotNull("the lookup card", waitFor(60_000) {
            node("code.card.lookup.line.0")?.takeIf { said(it).contains("1 error") && said(it).contains("1 warning") }
        })
        assertTrue(said(node("code.card.lookup.diagnostics")).contains("Check Problems"))
        idle(800)
        shot("android10-tool-result")
    }

    // Helpers

    private val workspace: CodeWorkspaceModel
        get() {
            var found: CodeWorkspaceModel? = null
            scenario!!.onActivity { found = it.workspace }
            return found!!
        }

    private val host: CodeEditorHost? get() = runCatching {
        var out: CodeEditorHost? = null
        scenario!!.onActivity { out = it.workspace?.senko }
        out
    }.getOrNull()

    /** The conversation's start card's read gate, for a failure message. */
    private fun gate(): String = onMain {
        val h = host ?: return@onMain "no host"
        val key = h.cards.records.entries.firstOrNull { it.value.serverStart != null }?.key ?: return@onMain "no record"
        val card = h.serverStartCard(key) ?: return@onMain "no card"
        "phase=${card.phase} version=${card.version} top=${card.readTop} end=${card.readEnd} armed=${card.armed(card.version)}"
    }

    private fun send(text: String) {
        val vm = onMain { host!!.chat.vm.value!! }
        onMain { vm.sendMessage(text) }
        idle(500)
    }

    private fun clickSlow(tag: String, timeout: Long = 30_000) {
        val target = waitFor(timeout) { node(tag) } ?: throw AssertionError("no node $tag (tags on screen: ${tags()})")
        check(target.performAction(AccessibilityNodeInfo.ACTION_CLICK)) { "$tag refused the click" }
        idle(400)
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

    private fun swipe(from: Int, to: Int) {
        shell("input swipe 540 $from 540 $to 400")
        idle(400)
    }

    private fun shot(name: String) {
        idle(900)
        val bitmap = instrumentation.uiAutomation.takeScreenshot() ?: return
        val folder = File(context.getExternalFilesDir(null), "code-gates/p5/android10").apply { mkdirs() }
        File(folder, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    companion object {
        const val MACHINE = "Build Mac"
    }
}
