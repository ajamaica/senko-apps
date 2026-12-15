package com.usesenko.app.code.run

import android.graphics.Bitmap
import android.os.Bundle
import android.view.accessibility.AccessibilityNodeInfo
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodeOpenFolder
import com.usesenko.app.code.core.CodeRecent
import com.usesenko.app.code.senko.CodeSenkoFixture
import com.usesenko.app.code.ui.CodeActivity
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.office.editor.click
import com.usesenko.app.office.editor.idle
import com.usesenko.app.office.editor.node
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.requireEnglishStrings
import com.usesenko.app.office.editor.resetWindow
import com.usesenko.app.office.editor.shell
import com.usesenko.app.office.editor.waitFor
import java.io.File
import java.util.UUID
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Phase 4 Task 9c: the Run tab in the real CodeActivity on emulator-5614 (phone window 1080×2400 @420). Runs on this
 * device are real commands in the runtime; runs on a build machine go to the loopback SSH server on the Mac
 * (`scripts/tests/code_ssh_test_server.sh`, reached through `adb reverse`; [CodeSshTestServer]: its own engine state, test
 * key and provider, put back after). Tests that need the server are skipped without it. `testConnectionLostEndsRunWithNotice`
 * stops the server (the command writes `stop` to its control file, `codeSshState`): run it alone, last. Screenshots go to
 * the app's external files folder (`code-gates/9c/`). iOS twin: SenkoUITests/CodeRunUITests.swift (its Duo side-rail test is
 * iOS only).
 */
@RunWith(AndroidJUnit4::class)
class CodeRunTabTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val fx = CodeSenkoFixture("RunTab")
    private val server = CodeSshTestServer(context)
    private val machines = BuildMachineStore.application(context)
    private val machinesFile = File(machines.root, "build-machines.json")
    private val testsFile = File(machines.root, "build-machine-tests.json")
    private var machinesBefore: ByteArray? = null
    private var testsBefore: ByteArray? = null
    /** Whether the app's device key existed before the test (opening Build machines makes it). */
    private var keyBefore = true
    private val runIds = mutableListOf<String>()
    private var scenario: ActivityScenario<CodeActivity>? = null
    private val folders = mutableListOf<File>()
    private val forget = mutableListOf<CodeRecent>()
    private val state: String? = InstrumentationRegistry.getArguments().getString("codeSshState")

    @Before fun setUp() {
        requireEnglishStrings()
        shell("wm size 1080x2400")
        shell("wm density 420")
        idle(800)
        machinesBefore = machinesFile.takeIf { it.exists() }?.readBytes()
        testsBefore = testsFile.takeIf { it.exists() }?.readBytes()
        keyBefore = File(context.noBackupFilesDir, "code/device_ed25519.bin").exists()
    }

    @After fun tearDown() {
        scenario?.close()
        idle(800)
        for (machine in machines.machines.value.filter { it.name == "Test Mac" }) machines.delete(machine.id)
        restore(machinesFile, machinesBefore)
        restore(testsFile, testsBefore)
        server.close()
        if (!keyBefore) CodeDeviceKey.app(context).delete()
        runIds.forEach { com.usesenko.app.code.senko.CodeShellConfinement.scratchDirectory(context, it).deleteRecursively() }
        for (recent in forget) runCatching { runBlocking { fx.coordinator.forget(recent.id) } }
        folders.forEach { it.deleteRecursively() }
        fx.tearDown()
        resetWindow()
    }

    private fun restore(file: File, bytes: ByteArray?) { if (bytes == null) file.delete() else file.writeBytes(bytes) }

    // Setup

    /** The project open in the real CodeActivity, on its Run tab. */
    private fun runTab(recent: CodeRecent) {
        runIds += CodeLocalRunner.runId(recent.id)
        scenario = ActivityScenario.launch(CodeActivity.intent(context, recent.id))
        waitFor(20_000) { runCatching { workspace.takeIf { !it.loading } }.getOrNull() } ?: throw AssertionError("the project never opened")
        click("code.tab.run")
        assertNotNull("the Run tab shows", waitFor(15_000) { node("code.run.tab") })
        idle(400)
    }

    private val workspace: CodeWorkspaceModel
        get() {
            var found: CodeWorkspaceModel? = null
            scenario!!.onActivity { found = it.workspace }
            return found!!
        }

    private val run: CodeRunController get() = onMain { workspace.run!! }

    /** "Test Mac" (me@127.0.0.1:<server port>) in the app's store; with [pin], its host key A trusted on this test's engine state. */
    private fun machine(pin: Boolean = true): BuildMachine {
        if (pin) {
            runBlocking { CodeCoordinator.prepareEngine(context) }
            server.configure()
            runBlocking { CodeBuildMachineEngine({ true }).trust(BuildMachineHostKey("127.0.0.1", server.port!!, server.fingerprintA!!)) }
        }
        val machine = BuildMachine(name = "Test Mac", host = "127.0.0.1", port = server.port ?: 9, user = "me")
        machines.save(machine)
        return machine
    }

    // Helpers

    private fun waitShown(tag: String, timeout: Long = 30_000) = assertNotNull("$tag shows (tags on screen: ${tags()})", waitFor(timeout) { node(tag) })

    /**
     * Clicks [tag], looking for it for up to [timeout]: while a run animates (its spinner, the terminal's cursor) the
     * accessibility tree read from the test is now and then missing the app's window for several seconds.
     */
    private fun clickSlow(tag: String, timeout: Long = 30_000) {
        val target = waitFor(timeout) { node(tag) } ?: throw AssertionError("no node $tag (tags on screen: ${tags()})")
        check(target.performAction(AccessibilityNodeInfo.ACTION_CLICK)) { "$tag refused the click" }
        idle(300)
    }

    /** Every test tag on screen (for a failure's message). */
    private fun tags(): List<String> {
        val automation = instrumentation.uiAutomation
        val found = mutableListOf<String>()
        fun walk(node: AccessibilityNodeInfo?) {
            node ?: return
            node.viewIdResourceName?.takeIf { it.startsWith("code.") }?.let { found += it }
            for (i in 0 until node.childCount) walk(node.getChild(i))
        }
        automation.windows.mapNotNull { it.root }.forEach(::walk)
        return found
    }

    private fun said(node: AccessibilityNodeInfo?): String {
        node ?: return ""
        val parts = mutableListOf(node.text?.toString().orEmpty(), node.contentDescription?.toString().orEmpty())
        for (i in 0 until node.childCount) parts += said(node.getChild(i))
        return parts.filter { it.isNotEmpty() }.joinToString(" ")
    }

    private fun saidBy(tag: String) = said(node(tag))

    private fun waitSays(tag: String, text: String, timeout: Long = 30_000) =
        assertNotNull("$tag says $text (it says ${saidBy(tag)})", waitFor(timeout) { if (saidBy(tag).contains(text)) true else null })

    private fun type(tag: String, text: String) {
        val field = waitFor { node(tag) } ?: throw AssertionError("no field $tag")
        val args = Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text) }
        check(field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)) { "$tag refused the text" }
        idle(300)
    }

    private fun transcript() = onMain { run.transcriptForTests.toString(Charsets.UTF_8.name()) }.replace("\r", "")

    private fun terminalShows(text: String, timeout: Long = 30_000) =
        assertNotNull("the terminal shows $text: ${transcript()}", waitFor(timeout) { if (transcript().contains(text)) true else null })

    private fun shot(name: String) {
        idle(700)
        val bitmap = instrumentation.uiAutomation.takeScreenshot() ?: return
        val folder = File(context.getExternalFilesDir(null), "code-gates/9c").apply { mkdirs() }
        File(folder, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    /** Add command: the editor with [label], [command] and [target] (`code.run.editor.target.*`), then Save. */
    private fun addCommand(label: String, command: String, target: String = "code.run.editor.target.device", shotName: String? = null) {
        click("code.run.add")
        waitShown("code.run.editor.save")
        type("code.run.editor.label", label)
        type("code.run.editor.command", command)
        click(target)
        shotName?.let(::shot)
        click("code.run.editor.save")
        assertNotNull("the editor closes", waitFor { if (node("code.run.editor.save") == null) true else null })
        idle(400)
    }

    // Tests

    @Test fun testEmptyRunTabAndLocalRun() {
        runTab(fx.project(mapOf("README.md" to "# run\n")))
        waitShown("code.run.empty")
        assertTrue("Add command and Open Terminal", node("code.run.add") != null && node("code.run.openTerminal") != null)
        shot("android-run-empty")
        addCommand("Hello", "printf 'hello from the run\\n'; exit 4", shotName = "android-run-add-command")
        waitShown("code.run.command.0")
        assertTrue(saidBy("code.run.commandText"), saidBy("code.run.commandText").contains("printf 'hello from the run\\n'; exit 4"))
        shot("android-run-saved-commands")
        click("code.run.start")
        waitSays("code.run.exit", "Exited with code 4")
        terminalShows("hello from the run")
        assertTrue("the panel shows what ran", saidBy("code.run.output.command").contains("exit 4") && saidBy("code.run.output.target").contains("This device"))
        shot("android-run-local-output")
        // Edit opens the saved command with Delete.
        click("code.run.command.0.edit")
        waitShown("code.run.editor.delete")
        shot("android-run-edit-command")
        click("code.run.editor.close")
        idle(500)
    }

    @Test fun testStopButton() {
        runTab(fx.project())
        addCommand("Long", "trap '' INT; echo armed; sleep 60")
        click("code.run.start")
        terminalShows("armed")
        waitShown("code.run.stop")
        assertTrue(saidBy("code.run.stop"), saidBy("code.run.stop").contains("Stop"))
        shot("android-run-stop")
        clickSlow("code.run.stop")
        waitSays("code.run.exit", "Stopped by signal KILL", 10_000)
        waitShown("code.run.again")
        shot("android-run-stopped")
    }

    /**
     * Final fix wave (I3, ruling 11): Run again sits under the whole command and stays off until the panel was scrolled to
     * the command's end; a command that fits is on at once.
     */
    @Test fun testRunAgainWaitsForTheWholeCommand() {
        runTab(fx.project())
        val long = "printf 'end of the long command\\n'" + "; true".repeat(500)
        addCommand("Long text", long)
        // The whole command is drawn above Run: scroll the tab to it.
        repeat(20) { node("code.run.tab")?.performAction(AccessibilityNodeInfo.ACTION_SCROLL_FORWARD); idle(100) }
        clickSlow("code.run.start")
        terminalShows("end of the long command")
        waitSays("code.run.exit", "Exited with code 0", 60_000)
        idle(500)
        // Under the whole command: off screen until the panel is scrolled, and off until then.
        assertFalse("off until the whole command was on screen", node("code.run.again")?.isEnabled == true)
        waitShown("code.run.again.scroll")
        // Scroll the panel to its end, as the person would.
        repeat(30) {
            var scrollable: AccessibilityNodeInfo? = node("code.run.output.command")
            while (scrollable != null && !scrollable.isScrollable) scrollable = scrollable.parent
            scrollable?.performAction(AccessibilityNodeInfo.ACTION_SCROLL_FORWARD)
            idle(150)
        }
        assertNotNull("on once the end was on screen", waitFor { node("code.run.again")?.takeIf { it.isEnabled } })
        assertNull("the hint goes", node("code.run.again.scroll"))
    }

    /** A suggestion chip opens the editor filled in (nothing runs); saved, it becomes a command and its chip goes. */
    @Test fun testSuggestionsAddCommand() {
        machine(pin = false)
        val recent = fx.project(mapOf("Cargo.toml" to "[package]\nname = \"demo\"\n", "package.json" to "{\"scripts\":{\"test\":\"touch ran-$TAG\",\"lint\":\"eslint .\"}}",
            "gradlew" to "#!/bin/sh\ntouch ran-$TAG\n"))
        runTab(recent)
        waitShown("code.run.suggestion.0")
        val labels = (0 until 6).map { saidBy("code.run.suggestion.$it") }.filter { it.isNotEmpty() }
        assertTrue("labels from kind and name: $labels", labels.any { it.contains("Cargo tests") } && labels.any { it.contains("npm script: lint") } &&
            labels.any { it.contains("Gradle tests") })
        shot("android-run-suggestions")
        val gradle = (0 until 6).first { saidBy("code.run.suggestion.$it").contains("Gradle tests") }
        click("code.run.suggestion.$gradle")
        waitShown("code.run.editor.save")
        assertTrue(saidBy("code.run.editor.command"), saidBy("code.run.editor.command").contains("./gradlew test"))
        shot("android-run-suggestion-editor")
        click("code.run.editor.save")
        waitShown("code.run.command.0")
        assertFalse("the saved suggestion's chip goes", (0 until 6).any { saidBy("code.run.suggestion.$it").contains("Gradle tests") })
        assertEquals(CodeRunState.Idle, onMain { run.state })
        assertFalse("nothing ran", File(fx.root(recent), "ran-$TAG").exists())
    }

    @Test fun testRunSavedCommandOnMachine() {
        server.require("A")
        machine()
        runTab(fx.project(mapOf("notes.txt" to "synced\n")))
        addCommand("Remote", "echo started; cat notes.txt; sleep 2; printf 'a\\nb\\n'; exit 3", "code.run.editor.target.Test Mac")
        click("code.run.command.0")
        waitSays("code.run.target", "Test Mac")
        waitSays("code.run.machineNote", "Test Mac")
        click("code.run.start")
        terminalShows("started", 60_000)
        terminalShows("synced")
        shot("android-run-remote-running")
        waitSays("code.run.exit", "Exited with code 3", 60_000)
        terminalShows("a\nb")
        assertTrue(saidBy("code.run.output.target"), saidBy("code.run.output.target").contains("me@127.0.0.1:${server.port}"))
        shot("android-run-remote-finished")
    }

    @Test fun testHostKeyChangedBlocksRun() {
        server.require("B")
        machine()
        runTab(fx.project())
        addCommand("Remote", "echo should-not-run", "code.run.editor.target.Test Mac")
        click("code.run.start")
        waitShown("code.run.notice.hostKeyChanged", 60_000)
        assertTrue(saidBy("code.run.notice.hostKeyChanged"), saidBy("code.run.notice.hostKeyChanged").contains("The key of Test Mac changed"))
        assertFalse("nothing ran", transcript().contains("should-not-run"))
        shot("android-run-host-key")
        click("code.run.openMachines")
        waitShown("code.machines.list")
        assertTrue("no Trust from a run", node("code.machines.hostKey.trust") == null)
        shot("android-run-host-key-machines")
    }

    @Test fun testConnectionLostEndsRunWithNotice() {
        server.require("A")
        val control = state ?: throw org.junit.AssumptionViolatedException("needs codeSshState")
        machine()
        runTab(fx.project())
        addCommand("Long", "echo started; sleep 1; echo stop > '$control/control'; sleep 60", "code.run.editor.target.Test Mac")
        click("code.run.start")
        terminalShows("started", 60_000)
        waitShown("code.run.notice.connectionLost", 60_000)
        assertTrue(saidBy("code.run.notice.connectionLost"),
            saidBy("code.run.notice.connectionLost").contains("Connection to Test Mac was lost. The command may still be running there."))
        waitShown("code.run.again")
        assertTrue("the output so far stays", transcript().contains("started"))
        shot("android-run-connection-lost")
    }

    @Test fun testProjectOutsideTheRuntimeHasNoLocalRuns() {
        val folder = File(context.filesDir, "t9c-outside-$TAG").apply { mkdirs(); File(this, "a.txt").writeText("a\n") }
        folders += folder
        val opened = fx.store.openFolder(folder.path) as CodeOpenFolder.Opened
        forget += opened.recent
        runTab(opened.recent)
        waitShown("code.run.noLocal")
        assertTrue(saidBy("code.run.noLocal"), saidBy("code.run.noLocal").contains("outside Code’s library"))
        click("code.run.add")
        waitShown("code.run.editor.target.device")
        assertFalse("This device is off", node("code.run.editor.target.device")!!.isEnabled)
        shot("android-run-no-local")
        click("code.run.editor.close")
        idle(400)
        assertFalse(onMain { run.localRunsAvailable })
    }

    companion object {
        private val TAG = UUID.randomUUID().toString().take(8)
    }
}
