package com.usesenko.app.code.senko

import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.code.core.CodeLanguageService
import com.usesenko.app.code.core.CodeLspBackend
import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.run.BuildMachine
import com.usesenko.app.code.run.BuildMachineHostKey
import com.usesenko.app.code.senko.cards.CodeServerCardRow
import com.usesenko.app.code.senko.cards.CodeServerStartRecord
import com.usesenko.app.code.ui.CodeServerKeyActions
import com.usesenko.app.code.ui.CodeServerStartCard
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import java.nio.file.Files
import java.util.Collections
import java.util.UUID
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Task 10b fix round 1 on the device: the host-key check on a conversation's start card (CodeServerCardRow), the person's
 * path only. A key refusal (unknown or changed) shows Check again and a live Check the key; the sheet shows the refusal's
 * exact fingerprint; Trust pins exactly that host, port and fingerprint, Forget forgets exactly that host and port; a
 * question the machine no longer asks pins nothing; a restored card offers no key check; an unopened card (as a tool
 * call leaves it) offers none and asks the machine nothing. The machine side is scripted (PLAN refuses); the pins go to
 * a recorder ([CodeServerKeyActions]). iOS twin: SenkoUITests/CodeLspToolsUITests.testUnknownKeyInTheConversationOpensTheKeySheet.
 */
@RunWith(AndroidJUnit4::class)
class CodeServerKeyCardTest {
    @get:Rule val compose = createComposeRule()

    private val machine = BuildMachine(UUID.fromString("6F1F3C1E-0000-4000-8000-000000000004"), "Test Mac", "127.0.0.1", 2222, "me")
    private val base: File = Files.createTempDirectory("CodeServerKeyCardTest").toFile()
    private val plans = AtomicInteger(0)
    @Volatile private var refusal: Pair<String, String> = "hostKeyUnknown" to """{"host":"127.0.0.1","port":2222,"fingerprint":"SHA256:first"}"""
    private val trusted: MutableList<BuildMachineHostKey> = Collections.synchronizedList(mutableListOf())
    private val forgotten: MutableList<Pair<String, Int>> = Collections.synchronizedList(mutableListOf())
    private val keys = CodeServerKeyActions(trust = { trusted += it }, forget = { host, port -> forgotten += host to port })
    private lateinit var service: CodeLanguageService

    private val backend = CodeLspBackend { action, _ ->
        when (action) {
            CodeNative.LSP_SERVERS -> """[{"server":"pyright","displayName":"Pyright","languages":["python"],"host":"machine","rootMarkers":[],"found":[],"clients":[]}]""".toByteArray()
            CodeNative.LSP_PLAN -> {
                plans.incrementAndGet()
                val (code, detail) = refusal
                throw CodeNative.BridgeException(CodeNative.INVALID, code, "x", 0, detail)
            }
            CodeNative.LSP_WAIT -> { Thread.sleep(50); """{"events":[],"more":false}""".toByteArray() }
            else -> throw CodeNative.BridgeException(CodeNative.INVALID, "noServer", "x", 0)
        }
    }

    @After fun tearDown() {
        if (::service.isInitialized) onMain { service.close() }
        base.deleteRecursively()
    }

    private fun card(restored: Boolean = false): CodeServerStartCard {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        service = onMain {
            CodeLanguageService(CodeProjectId.random(), "Demo", backend, CodeProjectSettingsStore(base), { listOf(machine) }, deviceId = { "d" },
                watchKeys = false)
        }
        runBlocking(Dispatchers.Main) { service.loadServers() }
        onMain { service.choose(machine.id, "python") }
        assertTrue(context != null)
        return onMain {
            if (restored) service.restoredCard(CodeServerStartCard.Purpose.Start, service.row("python")!!, machine, "python")
            else service.startCard("python", id = "card-1")!!
        }
    }

    private fun show(card: CodeServerStartCard) {
        compose.setContent {
            SenkoTheme { CodeServerCardRow(CodeServerStartRecord("pyright", "Pyright", "python", machine.id.toString()), card, keys) }
        }
        compose.waitForIdle()
    }

    private fun exists(tag: String) = compose.onAllNodes(androidx.compose.ui.test.hasTestTag(tag)).fetchSemanticsNodes().isNotEmpty()

    private fun waitFor(tag: String) = compose.waitUntil(10_000) { exists(tag) }

    @Test fun unknownKeyTrustPinsExactlyTheShownKey() {
        val card = card()
        show(card)
        assertTrue("a tool's card is idle: no key check", !exists("code.server.card.checkKey"))
        assertEquals("nothing asked of the machine before the tap", 0, plans.get())
        compose.onNodeWithTag("code.server.card.review").performClick()
        waitFor("code.server.card.checkKey")
        compose.onNodeWithTag("code.server.card.checkKey").assertIsEnabled()
        compose.onNodeWithTag("code.server.card.checkAgain").assertIsEnabled()
        compose.onNodeWithTag("code.server.card.checkKey").performClick()
        waitFor("code.machines.hostKey.fingerprint")
        compose.onNodeWithTag("code.machines.hostKey.fingerprint", useUnmergedTree = true).assertTextContains("SHA256:first", substring = true)
        compose.onNodeWithTag("code.machines.trust").performClick()
        compose.waitUntil(5_000) { trusted.isNotEmpty() }
        assertEquals(listOf(BuildMachineHostKey("127.0.0.1", 2222, "SHA256:first")), trusted.toList())
        assertEquals("Trust plans nothing on its own", 1, plans.get())
    }

    @Test fun changedKeyForgetsExactlyTheShownMachine() {
        refusal = "hostKeyChanged" to """{"host":"127.0.0.1","port":2222,"expected":"SHA256:a","actual":"SHA256:b"}"""
        val card = card()
        show(card)
        compose.onNodeWithTag("code.server.card.review").performClick()
        waitFor("code.server.card.checkKey")
        compose.onNodeWithTag("code.server.card.checkAgain").assertIsEnabled()
        compose.onNodeWithTag("code.server.card.checkKey").performClick()
        waitFor("code.machines.hostKeyChanged.forget")
        compose.onNodeWithTag("code.machines.hostKeyChanged.forget").performClick()
        waitFor("code.machines.hostKeyChanged.forget.confirm")
        compose.onNodeWithTag("code.machines.hostKeyChanged.forget.confirm").performClick()
        compose.waitUntil(5_000) { forgotten.isNotEmpty() }
        assertEquals(listOf("127.0.0.1" to 2222), forgotten.toList())
        assertTrue(trusted.isEmpty())
    }

    @Test fun aQuestionTheMachineNoLongerAsksPinsNothing() {
        val card = card()
        show(card)
        compose.onNodeWithTag("code.server.card.review").performClick()
        waitFor("code.server.card.checkKey")
        compose.onNodeWithTag("code.server.card.checkKey").performClick()
        waitFor("code.machines.trust")
        // Meanwhile the machine's answer changed (another key): the open sheet still shows the first.
        refusal = "hostKeyUnknown" to """{"host":"127.0.0.1","port":2222,"fingerprint":"SHA256:second"}"""
        runBlocking(Dispatchers.Main) { card.checkAgain() }
        compose.waitForIdle()
        compose.onNodeWithTag("code.machines.trust").performClick()
        compose.waitForIdle()
        Thread.sleep(500)
        assertTrue("nothing pinned: $trusted", trusted.isEmpty())
        assertTrue("the sheet closed onto the card as it is now", !exists("code.machines.hostKey"))
        compose.onNodeWithTag("code.server.card.checkKey").performClick()
        waitFor("code.machines.hostKey.fingerprint")
        compose.onNodeWithTag("code.machines.hostKey.fingerprint", useUnmergedTree = true).assertTextContains("SHA256:second", substring = true)
    }

    @Test fun restoredCardOffersNoKeyCheck() {
        val card = card(restored = true)
        show(card)
        assertTrue(exists("code.server.card.restored"))
        assertTrue(!exists("code.server.card.checkKey"))
        assertEquals(0, plans.get())
    }
}
