package com.usesenko.app.code.senko

import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.SenkoApp
import com.usesenko.app.code.core.CodeCommand
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.core.CodeRecent
import com.usesenko.app.code.core.CodeStore
import com.usesenko.app.code.senko.cards.CodeDiffCard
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
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.chat.sendMessage
import java.io.File
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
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
 * Code's cards on screen (Phase 3 Task 8; iOS twin CodeSenkoUITests), on the real engine, chat store and CodeActivity,
 * the chat answering from a script (`codeAskFake`): an edit's diff card and the panel's Updated row, the card's Undo,
 * a pending suggestion while the person types (card and editor bar), an approval card (Allow on at once for a short
 * command; for a long one only once the person scrolled to its end), the banner on other tabs, the command card, and the
 * commit and checks fixtures with their buttons off. With the `shots` instrumentation argument (a folder on the device)
 * it saves screenshots there; `dark=yes` runs in the dark theme.
 */
@RunWith(AndroidJUnit4::class)
class CodeCardsFlowTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val coordinator = CodeCoordinator.shared(context)
    private val store = CodeStore.application(context)
    private val made = mutableListOf<CodeRecent>()
    private var scenario: ActivityScenario<CodeActivity>? = null
    private val chats get() = (context.applicationContext as SenkoApp).chatRepositoryOrNull!!
    private val shots: String? = InstrumentationRegistry.getArguments().getString("shots")
    private val dark = InstrumentationRegistry.getArguments().getString("dark") == "yes"

    @Before fun setUp() {
        requireEnglishStrings()
        shell("wm size 1080x2400")
        shell("wm density 420")
        shell("cmd uimode night ${if (dark) "yes" else "no"}")
        idle(1200)
    }

    @After fun tearDown() {
        scenario?.close()
        idle(800)
        runBlocking {
            for (recent in made) {
                while (true) {
                    val row = chats.newestSessionForDocument("code", recent.id.raw) ?: break
                    chats.deleteSession(row.id)
                    onMain { ChatViewModelStore.release(row.id) }
                }
                runCatching { coordinator.deleteProject(recent.id) }
                runCatching { coordinator.forget(recent.id) }
            }
        }
        if (dark) shell("cmd uimode night no")
        resetWindow()
    }

    private fun project(readme: String = "# Demo\n"): CodeRecent = runBlocking {
        val recent = coordinator.create("CardsFlow${UUID.randomUUID().toString().take(6)}")
        File(File(store.library, recent.title), "README.md").writeText(readme)
        made += recent
        recent
    }

    private fun readme(recent: CodeRecent) = File(File(store.library, recent.title), "README.md").readText()

    private fun launch(recent: CodeRecent, fake: String) {
        val intent = CodeActivity.intent(context, recent.id).putExtra(CodeActivity.EXTRA_FAKE_ASK, fake)
        scenario = ActivityScenario.launch(intent)
        waitFor(20_000) { host?.takeIf { it.chat.isOpen.value } } ?: throw AssertionError("the project's chat never attached")
        idle(600)
    }

    private fun <T> onActivity(block: (CodeActivity) -> T): T {
        var out: Result<T>? = null
        scenario!!.onActivity { out = runCatching { block(it) } }
        return out!!.getOrThrow()
    }

    private val workspace: CodeWorkspaceModel get() = onActivity { it.workspace!! }
    private val host: CodeEditorHost? get() = runCatching { onActivity { it.workspace?.senko } }.getOrNull()
    private val vm: ChatViewModel get() = onMain { host!!.chat.vm.value!! }

    private fun send(text: String) = onMain { vm.sendMessage(text) }

    private fun need(tag: String, timeoutMs: Long = 30_000) = waitFor(timeoutMs) { node(tag) } ?: throw AssertionError("no $tag")

    private fun shot(name: String) {
        val folder = shots ?: return
        idle(700)
        shell("mkdir -p $folder")
        shell("screencap -p $folder/${if (dark) "dark-" else ""}$name.png")
    }

    /** Swipes the transcript up (its content moves up: what is below comes into view). */
    private fun swipeUp() {
        shell("input swipe 540 1500 540 900 400")
        idle(500)
    }

    @Test fun editKeepUndoAndPendingFlow() {
        val recent = project()
        // Two messages, each a read, an edit after the title and a reply.
        val one = listOf(
            JSONObject().put("tool", JSONObject().put("path", "README.md")).put("name", "file_read"),
            JSONObject().put("tool", JSONObject().put("path", "README.md").put("old_string", "\n").put("new_string", "\n\nEdited by Senko.\n")).put("name", "file_edit"),
            JSONObject().put("text", "I added a line under the title."),
        )
        launch(recent, JSONArray(one + one).toString())
        send("Add a line to the README")
        need("code.card.diff")
        need("code.senko.updated")
        waitFor(15_000) { true.takeIf { !onMain { vm.isStreaming.value } } }
        assertEquals("# Demo\n\nEdited by Senko.\n", readme(recent))
        assertNotNull("+/− counts", node("code.card.diff.counts"))
        shot("1-diff-card")

        // The card's Undo takes the edit back, and the card says so.
        click("code.card.diff.undo")
        waitFor(15_000) { readme(recent).takeIf { it == "# Demo\n" } } ?: throw AssertionError("Undo didn't take it back: ${readme(recent)}")
        need("code.card.diff.state")
        assertNull("an undone card offers no Undo", node("code.card.diff.undo"))
        shot("6-undo-result")

        // Typing in the file, then the same ask: the edit waits for the person.
        runBlocking(Dispatchers.Main) { workspace.open("README.md") }
        onMain { workspace.perform(CodeCommand.Insert("Hi ")) }
        send("Add a line to the README")
        need("code.card.diff.accept")
        waitFor(15_000) { true.takeIf { !onMain { vm.isStreaming.value } } }
        val typed = onMain { host!!.session!!.wholeText(workspace.active!!.buffer) }
        assertTrue("the typing is the person's, Senko's edit waits: $typed", typed.contains("Hi ") && !typed.contains("Edited by Senko."))
        onMain { workspace.phoneTab = CodePhoneTab.CODE }
        need("code.pending.accept")
        shot("5-pending-suggestion")
        click("code.pending.accept")
        waitFor(15_000) { onMain { host!!.session!!.wholeText(workspace.active!!.buffer) }.takeIf { it.contains("Edited by Senko.") } }
            ?: throw AssertionError("Accept didn't apply")
        assertEquals(CodeDiffCard.State.ACCEPTED, onMain { host!!.cards.records.values.mapNotNull { it.diff }.last().state })
        assertNotNull("the bar goes once it is answered", waitFor(5_000) { true.takeIf { node("code.pending") == null } })
    }

    /** A short command the classifier can't read: its card shows at once with Allow on; Deny runs nothing. The banner from Files. */
    @Test fun approvalCardAndBanner() {
        val recent = project()
        launch(recent, "CHECK")
        send("Clean the build")
        need("code.card.approval")
        val allow = need("code.approve.allow")
        assertTrue("a short command: Allow is on at once", waitFor(5_000) { node("code.approve.allow")?.takeIf { it.isEnabled } } != null)
        assertTrue("its top is on screen", need("code.approve.title").isVisibleToUser)
        assertTrue(allow.isVisibleToUser)
        assertNotNull(node("code.approve.risk.0"))
        assertNull("no running bar while Senko waits for the answer", node("chat.tools.running"))
        shot("3-approval-card")

        onMain { workspace.phoneTab = CodePhoneTab.FILES }
        need("code.approve.banner")
        shot("4-approval-banner-files")
        click("code.approve.banner.show")
        assertEquals(CodePhoneTab.SENKO, onMain { workspace.phoneTab })
        click("code.approve.deny")
        need("code.approve.decision")
        assertNull(node("code.approve.allow"))
        assertNull(node("code.approve.banner"))
    }

    /** A command taller than the transcript: the card's top comes on screen first, and Allow turns on only once its end was on screen. */
    @Test fun longCommandNeedsScrollBeforeAllow() {
        val recent = project()
        val command = "eval \"\$(printf x)\"\n" + (1..59).joinToString("\n") { "echo line $it" }
        val script = JSONArray().put(JSONObject().put("tool", JSONObject().put("command", command)).put("name", "shell_execute"))
            .put(JSONObject().put("text", "done"))
        launch(recent, script.toString())
        send("Run it")
        need("code.card.approval")
        idle(1200)
        assertTrue("the card's top is on screen", need("code.approve.title").isVisibleToUser)
        assertTrue("the hint says to scroll, by the title", need("code.approve.more").isVisibleToUser)
        assertNull("no running bar while Senko waits for the answer", node("chat.tools.running"))
        assertTrue("Allow is off (or still below the screen) until the whole command was on screen", node("code.approve.allow")?.isEnabled != true)
        assertTrue("its start shows", need("code.approve.detail").isVisibleToUser)
        shot("3b-approval-long-top")
        var tries = 0
        while (node("code.approve.allow")?.isEnabled != true && tries++ < 15) swipeUp()
        assertTrue("scrolled to its end, Allow is on", node("code.approve.allow")?.isEnabled == true)
        shot("3c-approval-long-end")
        // The buttons can sit under the chat's floating tool bar at that point: on to the card's end.
        swipeUp()
        assertTrue("Deny is on", need("code.approve.deny").isEnabled)
        assertNull("the hint goes", node("code.approve.more"))
        click("code.approve.deny")
        need("code.approve.decision")
    }

    /** A command that ran: its card shows the command, This device, the exit code and the last lines. */
    @Test fun commandCard() {
        val recent = project()
        launch(recent, "RUN")
        send("Run the tests")
        need("code.card.command", timeoutMs = 120_000)
        need("code.card.command.exit", timeoutMs = 120_000)
        need("code.card.command.tail", timeoutMs = 30_000)
        assertNotNull(node("code.card.command.target"))
        waitFor(30_000) { true.takeIf { !onMain { vm.isStreaming.value } } }
        shot("2-command-card")
    }

    @Test fun commitAndChecksButtonsAreInert() {
        val recent = project()
        launch(recent, "FIXTURES")
        send("Show the commit")
        need("code.card.commit")
        assertFalse(need("code.card.commit.push").isEnabled)
        assertFalse(need("code.card.commit.pr").isEnabled)
        assertNull("no Arrives with Git caption now that Git exists", node("code.card.commit.later"))
        need("code.card.checks")
        assertFalse(need("code.card.checks.fix").isEnabled)
        shot("7-commit-checks")
    }
}
