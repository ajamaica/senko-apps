package com.usesenko.app.code.run

import android.content.ClipboardManager
import android.graphics.Bitmap
import androidx.activity.ComponentActivity
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextClearance
import androidx.compose.ui.test.performTextInput
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.ui.settings.SettingsDestination
import com.usesenko.app.ui.settings.SettingsScreen
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import java.security.KeyStore
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Settings › Build machines on the device, opened from the real Settings screen (its Build machines row) and driven by
 * taps: add a machine, the public key with Copy, the work-folder warning, no password field, a first connection's
 * fingerprint with Trust and Cancel, a passed and a failed test, a changed host key that explains and offers no way to
 * connect anyway, and the new-key and no-secure-storage notices. The engine is the real one on a state folder of the
 * test's own, the device key a test key in the real Keystore ([CodeSshTestServer]); connection tests reach the loopback
 * server through `adb reverse`. Screenshots go to the app's external files folder (`code-gates/7b/`). iOS twin:
 * SenkoUITests/BuildMachinesUITests.swift.
 */
@RunWith(AndroidJUnit4::class)
class BuildMachinesScreenTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val server = CodeSshTestServer(context)
    private val store = BuildMachineStore(File(server.base, "machines"))

    @After fun tearDown() = server.close()

    private fun string(id: Int, vararg args: Any) = context.getString(id, *args)

    private fun model(ensure: () -> CodeDeviceKey.Ensured = { server.key.ensure() }, engine: BuildMachineEngine = CodeBuildMachineEngine({ true })) =
        BuildMachinesModel(store, engine, ensureKey = ensure, comment = "senko-test", copy = { copyPublicKey(context, it) })

    /** The real engine with a slow forget (a machine far away): long enough that leaving the page lands mid-delete. */
    private class SlowForget(private val real: BuildMachineEngine) : BuildMachineEngine by real {
        override suspend fun forget(host: String, port: Int) {
            kotlinx.coroutines.delay(1_500)
            real.forget(host, port)
        }
    }

    /** The real Settings screen; its Build machines row opens the real Build machines screen. */
    private fun open(model: BuildMachinesModel) {
        compose.setContent {
            SenkoTheme {
                var machines by remember { mutableStateOf(false) }
                if (machines) BuildMachinesScreen(model, onBack = { machines = false })
                else SettingsScreen(onBack = {}, onNavigate = { if (it == SettingsDestination.BuildMachines) machines = true }, codeEnabled = true)
            }
        }
        tag("settings.buildMachines").performScrollTo().performClick()
        waitFor("code.machines.list")
    }

    private fun tag(id: String): SemanticsNodeInteraction = compose.onNodeWithTag(id, useUnmergedTree = true)

    private fun waitFor(id: String, timeout: Long = 30_000) =
        compose.waitUntil(timeout) { compose.onAllNodesWithTag(id, useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() }

    private fun gone(id: String) = compose.onAllNodesWithTag(id, useUnmergedTree = true).fetchSemanticsNodes().isEmpty()

    private fun type(field: String, text: String) {
        tag("code.machines.field.$field").performScrollTo().performTextClearance()
        tag("code.machines.field.$field").performTextInput(text)
    }

    private fun text(id: String): String = compose.onNodeWithTag(id).fetchSemanticsNode().config.getOrElseNullable(SemanticsProperties.Text) { null }?.joinToString("") { it.text }.orEmpty()

    /** Adds a machine from the list and saves it; the machine's page stays open. */
    private fun add(name: String = "Loopback", port: Int = server.port ?: 9, user: String = "me", workFolder: String? = null) {
        tag("code.machines.add").performScrollTo().performClick()
        waitFor("code.machines.field.name")
        type("name", name)
        type("host", "127.0.0.1")
        type("port", port.toString())
        type("user", user)
        workFolder?.let { type("workFolder", it) }
        tag("code.machines.save").performScrollTo().performClick()
        waitFor("code.machines.test")
    }

    private fun shot(name: String) {
        compose.waitForIdle()
        Thread.sleep(700)
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val bitmap = instrumentation.uiAutomation.takeScreenshot() ?: return
        val folder = File(instrumentation.targetContext.getExternalFilesDir(null), "code-gates/7b").apply { mkdirs() }
        File(folder, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    @Test fun testAddMachineShowsPublicKeyWithCopy() {
        server.configure()
        open(model())
        waitFor("code.machines.empty")
        waitFor("code.machines.publicKey")
        shot("android-empty-list")
        tag("code.machines.add").performScrollTo().performClick()
        waitFor("code.machines.field.name")
        type("name", "Mac mini")
        type("host", "127.0.0.1")
        type("port", "2222")
        type("user", "me")
        shot("android-add-machine")
        tag("code.machines.save").performScrollTo().performClick()
        waitFor("code.machines.test")
        val line = text("code.machines.publicKey")
        assertTrue(line, line.startsWith("ssh-ed25519 AAAAC3NzaC1lZDI1NTE5") && line.endsWith(" senko-test"))
        assertEquals("the seed is never shown", "SHA256:", text("code.machines.deviceFingerprint").take(7))
        tag("code.machines.copyKey").performScrollTo().performClick()
        compose.waitUntil(10_000) {
            compose.onAllNodes(hasTestTag("code.machines.copyKey") and hasText(string(R.string.code_machines_copied))).fetchSemanticsNodes().isNotEmpty()
        }
        val clip = compose.runOnUiThread {
            context.getSystemService(ClipboardManager::class.java).primaryClip?.getItemAt(0)?.text?.toString()
        }
        assertEquals("Copy puts exactly the public line on the clipboard", line, clip)
        tag("code.machines.publicKey").performScrollTo()
        shot("android-public-key")
        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
        waitFor("code.machines.row.Mac mini")
        compose.onNodeWithText("me@127.0.0.1:2222", useUnmergedTree = true).assertExists()
        compose.onNodeWithText(string(R.string.code_machines_not_tested), useUnmergedTree = true).assertExists()
    }

    @Test fun testWorkFolderWarning() {
        server.configure()
        open(model())
        tag("code.machines.add").performScrollTo().performClick()
        waitFor("code.machines.field.name")
        type("name", "Mac")
        type("host", "mac.local")
        type("user", "me")
        type("workFolder", "~/builds")
        val warning = text("code.machines.mirrorWarning")
        assertEquals(string(R.string.code_machines_mirror_warning, "~/builds") + " " + string(R.string.code_machines_runs_warning, "me"), warning)
        assertEquals("Senko Code replaces the contents of ~/builds/<project> on every run. Keep your own work somewhere else. " +
            "Commands you run there use your project’s code, including changes Senko made, with the access me has on that machine.", warning)
        type("workFolder", "~/")
        type("host", "me@mac.local")
        tag("code.machines.save").performScrollTo().performClick()
        waitFor("code.machines.issue.workFolderUnsafe")
        waitFor("code.machines.issue.badHost")
        assertTrue("refused before save", store.machines.value.isEmpty())
        tag("code.machines.issue.badHost").performScrollTo()
        shot("android-add-machine-issues")
    }

    @Test fun testNoPasswordField() {
        server.configure()
        open(model())
        tag("code.machines.add").performScrollTo().performClick()
        waitFor("code.machines.field.name")
        assertEquals(0, compose.onAllNodes(SemanticsMatcher.keyIsDefined(SemanticsProperties.Password), useUnmergedTree = true).fetchSemanticsNodes().size)
        assertEquals(5, compose.onAllNodes(SemanticsMatcher.keyIsDefined(SemanticsProperties.EditableText), useUnmergedTree = true).fetchSemanticsNodes().size)
        assertEquals(0, compose.onAllNodesWithText("Password", substring = true, ignoreCase = true, useUnmergedTree = true).fetchSemanticsNodes().size)
    }

    @Test fun testFirstConnectShowsFingerprint() {
        server.require("A")
        server.configure()
        open(model())
        add()
        tag("code.machines.test").performScrollTo().performClick()
        waitFor("code.machines.hostKey.fingerprint")
        assertEquals(server.fingerprintA, text("code.machines.hostKey.fingerprint"))
        tag("code.machines.trust").assertIsEnabled()
        tag("code.machines.cancel").assertIsEnabled()
        shot("android-host-key")
        tag("code.machines.trust").performClick()
        waitFor("code.machines.result")
        assertTrue(text("code.machines.uname").startsWith("Darwin"))
        assertTrue(text("code.machines.workFolder").endsWith("/senko-builds"))
        tag("code.machines.workFolder").performScrollTo()
        shot("android-test-passed")
        assertEquals(true, store.lastTests.value.values.single().passed)
    }

    /**
     * Fix round 1: Delete from the machine's page removes the machine and forgets its pinned host key, though the page
     * closes at once; a later machine at the same address is asked about its key again (unknown, not changed).
     */
    @Test fun testDeleteForgetsTheMachineAndItsKey() {
        server.require("A")
        server.configure()
        open(model(engine = SlowForget(CodeBuildMachineEngine({ true }))))
        add()
        tag("code.machines.test").performScrollTo().performClick()
        waitFor("code.machines.trust")
        tag("code.machines.trust").performClick()
        waitFor("code.machines.result")
        val pins = File(server.stateDir, "known_hosts.json")
        assertTrue("trusted: ${pins.readText()}", pins.readText().contains("127.0.0.1:${server.port}"))

        tag("code.machines.delete").performScrollTo().performClick()
        waitFor("code.machines.delete.confirm")
        tag("code.machines.delete.confirm").performClick()
        waitFor("code.machines.empty")
        // The list shows only once the delete, the forget included, is done (the page waits for it).
        assertTrue("forgotten before the list came back: ${pins.readText()}", !pins.readText().contains("127.0.0.1:${server.port}"))
        compose.waitUntil(10_000) { !pins.readText().contains("127.0.0.1:${server.port}") }
        assertTrue("the machine is gone", store.machines.value.isEmpty())
        assertTrue("and stays gone", BuildMachineStore(store.root).machines.value.isEmpty())
        assertTrue("its key is forgotten: ${pins.readText()}", !pins.readText().contains("127.0.0.1:${server.port}"))

        // The same address again: its key is asked about as new, not reported as changed.
        add(name = "Again")
        tag("code.machines.test").performScrollTo().performClick()
        waitFor("code.machines.hostKey.fingerprint")
        assertEquals(server.fingerprintA, text("code.machines.hostKey.fingerprint"))
        assertTrue(gone("code.machines.hostKeyChanged"))
        tag("code.machines.cancel").performClick()
    }

    @Test fun testCancelTrustsNothing() {
        server.require("A")
        server.configure()
        open(model())
        add()
        tag("code.machines.test").performScrollTo().performClick()
        waitFor("code.machines.cancel")
        tag("code.machines.cancel").performClick()
        compose.waitUntil(10_000) { gone("code.machines.hostKey") }
        tag("code.machines.test").performScrollTo().performClick()
        waitFor("code.machines.hostKey.fingerprint")
        assertEquals("still unknown: Cancel pinned nothing", server.fingerprintA, text("code.machines.hostKey.fingerprint"))
        tag("code.machines.cancel").performClick()
    }

    @Test fun testConnectionFailureExplains() {
        server.configure()
        open(model())
        add(name = "Nowhere", port = 9)
        tag("code.machines.test").performScrollTo().performClick()
        waitFor("code.machines.failure", timeout = 40_000)
        assertEquals(string(R.string.code_machines_problem_network), text("code.machines.failure"))
        tag("code.machines.failure").performScrollTo()
        shot("android-test-failed")
        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
        waitFor("code.machines.row.Nowhere")
        compose.onNodeWithText(string(R.string.code_machines_couldnt_connect), useUnmergedTree = true).assertExists()
    }

    @Test fun testChangedHostKeyBlocksAndExplains() {
        server.require("B")
        server.configure()
        // Pinned while the machine showed key A (as after an earlier Trust); it now shows key B.
        runBlocking { CodeBuildMachineEngine({ true }).trust(BuildMachineHostKey("127.0.0.1", server.port!!, server.fingerprintA!!)) }
        open(model())
        add()
        tag("code.machines.test").performScrollTo().performClick()
        waitFor("code.machines.hostKeyChanged.explanation")
        assertEquals("The build machine’s identity changed. This can mean it was reinstalled, or that someone is intercepting the connection. " +
            "Senko didn’t connect.", text("code.machines.hostKeyChanged.explanation"))
        assertEquals(server.fingerprintA, text("code.machines.hostKeyChanged.expected"))
        assertEquals(server.fingerprintB, text("code.machines.hostKeyChanged.actual"))
        assertTrue("no Trust for a changed key", gone("code.machines.trust"))
        assertEquals("no way to connect anyway", 0, compose.onAllNodesWithText("anyway", substring = true, ignoreCase = true).fetchSemanticsNodes().size)
        val dialogButtons = compose.onAllNodes(hasClickAction() and hasAnyAncestor(hasTestTag("code.machines.hostKeyChanged")))
            .fetchSemanticsNodes().map { it.config.getOrElseNullable(SemanticsProperties.TestTag) { null } }
        assertEquals("only Forget saved key and Close", setOf("code.machines.hostKeyChanged.forget", "code.machines.hostKeyChanged.close"),
            dialogButtons.toSet())
        shot("android-host-key-changed")
        tag("code.machines.hostKeyChanged.close").performClick()
        waitFor("code.machines.failure")
        assertEquals(string(R.string.code_machines_key_changed_short), text("code.machines.failure"))

        // Re-accepting is a separate, deliberate action in the machine's settings: forget, test, check the new key, trust.
        tag("code.machines.forgetKey").performScrollTo().performClick()
        waitFor("code.machines.note.keyForgotten")
        tag("code.machines.test").performScrollTo().performClick()
        waitFor("code.machines.hostKey.fingerprint")
        assertEquals(server.fingerprintB, text("code.machines.hostKey.fingerprint"))
        tag("code.machines.trust").performClick()
        waitFor("code.machines.result")
        tag("code.machines.field.name").performScrollTo()
        shot("android-machine-detail")
        tag("code.machines.workFolder").performScrollTo()
        shot("android-machine-detail-connected")
    }

    @Test fun testNewKeyNotice() {
        server.configure()
        // The Keystore key is gone (cleared app data, a restore): the file can't be opened, so the screen makes a new key.
        KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.deleteEntry(server.alias)
        open(model())
        waitFor("code.machines.newKey")
        assertEquals(string(R.string.code_machines_new_key), text("code.machines.newKey"))
        tag("code.machines.copyKey").assertIsEnabled()
        shot("android-new-key")
    }

    @Test fun testKeyUnavailableWhenSecureStorageFails() {
        server.configure()
        open(model(ensure = { throw CodeDeviceKey.Unavailable() }))
        waitFor("code.machines.keyUnavailable")
        assertTrue("nothing to copy", gone("code.machines.copyKey"))
        shot("android-key-unavailable")
    }

    @Test fun testSettingsRowOnlyWithCode() {
        compose.setContent { SenkoTheme { SettingsScreen(onBack = {}, onNavigate = {}, codeEnabled = false) } }
        compose.waitForIdle()
        assertTrue(gone("settings.buildMachines"))
        assertEquals(0, compose.onAllNodesWithText(string(R.string.code_machines_title)).fetchSemanticsNodes().size)
    }

}
