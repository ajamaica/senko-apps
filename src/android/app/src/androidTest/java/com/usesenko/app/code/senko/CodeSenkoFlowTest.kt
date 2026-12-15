package com.usesenko.app.code.senko

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Rect
import android.os.Bundle
import android.view.accessibility.AccessibilityNodeInfo
import androidx.core.view.drawToBitmap
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry
import androidx.test.runner.lifecycle.Stage
import com.usesenko.app.SenkoApp
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.core.CodeRecent
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeStore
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
import com.usesenko.app.ui.chat.editorHost
import com.usesenko.app.ui.chat.sendMessage
import com.usesenko.app.ui.editor.host.EditorContextNote
import com.usesenko.app.ui.editor.host.EditorDocumentCatalog
import java.io.File
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A Code project's Senko chat on the device (Phase 3 Task 3; iOS twin CodeSenkoUITests and the workspace cases of
 * CodeEditorHostTests), on the real engine, chat store and CodeActivity, the chat answering from a script (the DEBUG
 * `codeAskFake` extra; no model call). A project opens on the Senko tab with the shared panel filling it (no grabber, no
 * ✕) and Code's empty state; Ask Senko puts the selection on the chip; a send gets the reply; reopened, the history is
 * there; the chat is one row in the chat list, and tapping it (or a row of an open project) shows the project on Senko.
 * The chat stays attached while other tabs show and a running reply stops when the workspace closes; a failed load lets
 * the chat go.
 */
@RunWith(AndroidJUnit4::class)
class CodeSenkoFlowTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val coordinator = CodeCoordinator.shared(context)
    private val store = CodeStore.application(context)
    private val made = mutableListOf<CodeRecent>()
    private var scenario: ActivityScenario<CodeActivity>? = null
    private val chats get() = (context.applicationContext as SenkoApp).chatRepositoryOrNull!!

    @Before fun setUp() {
        requireEnglishStrings()
        // A phone-sized window: the Senko tab, not the wide panes.
        shell("wm size 1080x2400")
        shell("wm density 420")
        idle(1200)
    }

    /** Chats of projects made without a folder (the chat-only tests). */
    private val extra = mutableListOf<CodeProjectId>()

    @After fun tearDown() {
        scenario?.close()
        resumedCodeActivities().forEach { activity -> onMain { activity.finish() } }
        idle(800)
        runBlocking {
            for (id in extra) {
                while (true) {
                    val row = chats.newestSessionForDocument("code", id.raw) ?: break
                    chats.deleteSession(row.id)
                    onMain { ChatViewModelStore.release(row.id) }
                }
            }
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
        resetWindow()
    }

    /** A library project with a README and a source file. */
    private fun project(): CodeRecent = runBlocking {
        val recent = coordinator.create("SenkoFlow${UUID.randomUUID().toString().take(6)}")
        val folder = File(store.library, recent.title)
        File(folder, "README.md").writeText("# Demo\n\nA test project.\n")
        File(folder, "src").mkdirs()
        File(folder, "src/Main.kt").writeText("fun main() {\n    println(\"hi\")\n}\n")
        made += recent
        recent
    }

    private fun launch(recent: CodeRecent, fake: String? = "YES") {
        val intent = CodeActivity.intent(context, recent.id)
        fake?.let { intent.putExtra(CodeActivity.EXTRA_FAKE_ASK, it) }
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

    private fun resumedCodeActivities(): List<CodeActivity> = onMain {
        ActivityLifecycleMonitorRegistry.getInstance().getActivitiesInStage(Stage.RESUMED).filterIsInstance<CodeActivity>()
    }

    private fun type(tag: String, text: String) {
        val field = waitFor { node(tag) } ?: throw AssertionError("no node $tag")
        val args = Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text) }
        check(field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)) { "$tag refused the text" }
        idle(300)
    }

    private fun replies(): List<String> = onMain { vm.uiMessages.value.filter { it.role == "assistant" }.map { it.content } }

    /** The transcript as roles, text and tool blocks, for a failure's message. */
    private fun transcript(): String = onMain {
        vm.uiMessages.value.joinToString(" | ") { m -> "${m.role}: ${m.content.take(60)} ${m.toolBlocks.map { "${it.kind}/${it.toolName}/${it.toolStatus}/${it.content.take(40)}" }}" } +
            " streaming=${vm.isStreaming.value} error=${vm.error.value}"
    }

    @Test fun openProjectStartsOnSenkoAndSends() {
        val recent = project()
        launch(recent)
        // The Senko tab is first, with the shared panel filling it and Code's empty state; nothing to drag or close.
        assertEquals(CodePhoneTab.SENKO, onMain { workspace.phoneTab })
        assertNotNull(waitFor { node("code.senko.panel") })
        assertNotNull(waitFor { node("code.senko.empty") })
        assertNotNull(node("code.senko.empty.title"))
        for (i in 0..2) assertNotNull("example $i", node("code.senko.empty.example.$i"))
        assertNull(node("code.senko.grabber"))
        assertNull(node("code.senko.close"))
        assertNull(node("code.senko.expand"))
        assertNotNull(node("code.senko.field"))

        // An example goes into the composer.
        click("code.senko.empty.example.0")
        assertEquals("Explain this project", onMain { vm.inputText.value })

        // Ask Senko (Ctrl+K, the palette row, the selection menu) on a selection in Code: the chip, and Senko in view.
        runBlocking(Dispatchers.Main) { workspace.open("README.md") }
        onMain {
            workspace.phoneTab = CodePhoneTab.CODE
            val index = workspace.activeIndex!!
            workspace.editTabs { this[index] = this[index].copy(selections = listOf(CodeSel(CodePos(0, 0), CodePos(0, 6)))) }
            host!!.askAboutSelection()
        }
        idle(600)
        assertEquals(CodePhoneTab.SENKO, onMain { workspace.phoneTab })
        assertNotNull(waitFor { node("code.senko.chip") })
        assertEquals("README.md:1", onMain { host!!.state.chip.value?.label })
        assertTrue(onMain { host!!.state.contextLine.value }, onMain { host!!.state.contextLine.value }.startsWith("README.md · line"))

        // A send: the scripted turns run (read, edit, reply), the read and the edit through the project's engine (Code's
        // own file tools, Task 6), so no runtime has to start: a short wait. (This README has several line breaks, so the
        // script's edit of "\n" is refused as ambiguous and the file stays as it was; CodeAgentToolsTest covers the edit.)
        type("code.senko.field", "Add a line to the README")
        click("code.senko.send")
        waitFor(30_000) { replies().firstOrNull { it.contains("I read README.md") } } ?: throw AssertionError("no reply: ${transcript()}")
        assertEquals("# Demo\n\nA test project.\n", File(File(store.library, recent.title), "README.md").readText())
        waitFor(10_000) { true.takeIf { !onMain { vm.isStreaming.value } } }
        val row = runBlocking { chats.newestSessionForDocument("code", recent.id.raw) } ?: throw AssertionError("no chat row")
        // The saved user message has the typed text and the chip's About line, never the note.
        val saved = runBlocking { chats.loadMessages(row.id) }.filter { it.role == "user" }.joinToString("\n") { it.partsJson }
        assertTrue(saved, saved.contains("Add a line to the README"))
        assertTrue(saved, saved.contains("README.md:1"))
        assertFalse(saved, saved.contains("Open file:"))
        assertFalse(saved, saved.contains(EditorContextNote.OPEN))

        // Reopened: the history is there and the empty state stays away.
        scenario!!.close()
        idle(1500)
        launch(recent, fake = "YES")
        waitFor(15_000) { replies().firstOrNull { it.contains("I read README.md") } } ?: throw AssertionError("history not loaded")
        assertNull(node("code.senko.empty"))
        // One row in the chat list and its search, with Code's look.
        val rows = runBlocking { chats.searchSessions(recent.title) }.filter { it.documentRef?.contains(recent.id.raw) == true }
        assertEquals(1, rows.size)
        assertEquals("the row is named after the project", recent.title, rows.single().title)
        assertEquals(1, runBlocking { chats.searchSessions("Add a line to the README") }.count { it.id == rows.single().id })
        scenario!!.close()
        scenario = null
        idle(1500)

        // Tapping the row opens the project on Senko.
        assertTrue(onMain { EditorDocumentCatalog.open(context, recent.let { CodeProject(it, File(store.library, it.title)).documentRef }) })
        val opened = waitFor(20_000) { resumedCodeActivities().firstOrNull()?.takeIf { it.workspace?.senko?.chat?.isOpen?.value == true } }
            ?: throw AssertionError("the row didn't open the project")
        assertEquals(CodePhoneTab.SENKO, onMain { opened.workspace!!.phoneTab })
        assertEquals(recent.id, onMain { opened.workspace!!.project })
    }

    @Test fun rowTapOnOpenProjectBringsItForward() {
        val recent = project()
        launch(recent)
        val first = onActivity { it }
        onMain { workspace.phoneTab = CodePhoneTab.FILES }
        val ref = CodeProject(recent, File(store.library, recent.title)).documentRef
        assertTrue(onMain { EditorDocumentCatalog.open(context, ref) })
        waitFor(10_000) { true.takeIf { onMain { first.workspace?.phoneTab } == CodePhoneTab.SENKO } }
            ?: throw AssertionError("the open project didn't come forward on Senko")
        idle(800)
        val resumed = resumedCodeActivities()
        assertEquals("no second activity", 1, resumed.size)
        assertSame(first, resumed.single())
        assertEquals(Lifecycle.State.RESUMED, scenario!!.state)
    }

    @Test fun rowTapOnAnotherProjectSwitchesToIt() {
        val first = project()
        val second = project()
        launch(first)
        val open = onActivity { it }
        val ref = CodeProject(second, File(store.library, second.title)).documentRef
        assertTrue(onMain { EditorDocumentCatalog.open(context, ref) })
        val switched = waitFor(20_000) {
            resumedCodeActivities().firstOrNull { it !== open && it.workspace?.senko?.chat?.isOpen?.value == true }
        } ?: throw AssertionError("the other project didn't open")
        assertEquals(second.id, onMain { switched.workspace!!.project })
        assertEquals(CodePhoneTab.SENKO, onMain { switched.workspace!!.phoneTab })
        waitFor(10_000) { true.takeIf { open.isFinishing || open.isDestroyed } } ?: throw AssertionError("the first project stayed open")
        waitFor(10_000) { true.takeIf { onMain { CodeEditorHost.live(first.id) } == null } } ?: throw AssertionError("the first workspace kept its chat")
        onMain { switched.finish() }
    }

    /** Switches from [first] (its activity open) to [second] through [second]'s chat row; [second]'s activity, once its chat is up. */
    private fun switchTo(first: CodeActivity, second: CodeRecent): CodeActivity {
        val ref = CodeProject(second, File(store.library, second.title)).documentRef
        assertTrue(onMain { EditorDocumentCatalog.open(context, ref) })
        val switched = waitFor(30_000) {
            resumedCodeActivities().firstOrNull { it !== first && it.workspace?.senko?.chat?.isOpen?.value == true }
        } ?: throw AssertionError("the other project didn't open")
        waitFor(10_000) { true.takeIf { first.isDestroyed } } ?: throw AssertionError("the first project stayed open")
        return switched
    }

    /** [recent] opened again, after [other] goes: its Main.kt as the engine holds it, the tab and the file on disk. */
    private fun reopen(recent: CodeRecent, other: CodeActivity): Triple<String, com.usesenko.app.code.core.CodeTab, String> {
        onMain { other.finish() }
        idle(1500)
        scenario?.close()
        launch(recent, fake = null)
        val model = workspace
        waitFor(15_000) { true.takeIf { onMain { !model.loading && model.tabs.any { it.path == "src/Main.kt" } } } }
            ?: throw AssertionError("Main.kt's tab didn't come back: ${onMain { model.tabs.map { it.path } }}")
        return onMain {
            val tab = model.tabs.first { it.path == "src/Main.kt" }
            Triple(model.session!!.wholeText(tab.buffer), tab, File(File(store.library, recent.title), "src/Main.kt").readText())
        }
    }

    private fun edit(model: CodeWorkspaceModel, text: String) {
        runBlocking(Dispatchers.Main) { model.open("src/Main.kt") }
        onMain {
            model.phoneTab = CodePhoneTab.CODE
            model.perform(com.usesenko.app.code.core.CodeCommand.Insert(text))
        }
        assertTrue("the tab has unsaved edits", onMain { model.active!!.dirty })
    }

    /** A dirty tab, then another project's row: the edits are saved (or kept for a recovery offer), never lost. */
    @Test fun switchingProjectsKeepsUnsavedEdits() {
        val first = project()
        val second = project()
        launch(first)
        val open = onActivity { it }
        edit(workspace, "// edited before the switch\n")
        val other = switchTo(open, second)
        val (engine, tab, disk) = reopen(first, other)
        val kept = disk.contains("edited before the switch") ||
            (engine.contains("edited before the switch") && (tab.dirty || tab.notice != null))
        assertTrue("disk: $disk / engine: $engine / dirty ${tab.dirty} notice ${tab.notice}", kept)
    }

    /** The unsaved-changes question is up (a file changed on disk under edits) when the row is tapped: the edits stay. */
    @Test fun switchingProjectsWithTheUnsavedQuestionUpKeepsEdits() {
        val first = project()
        val second = project()
        launch(first)
        val open = onActivity { it }
        val model = workspace
        edit(model, "// mine\n")
        // The file changes on disk under the edits: the tab asks (Disk changed), and ✕ holds the close with the question.
        File(File(store.library, first.title), "src/Main.kt").writeText("// theirs\nfun main() {}\n")
        runBlocking(Dispatchers.Main) { model.foregrounded() }
        assertFalse("the close waits for an answer", runBlocking(Dispatchers.Main) { model.requestClose() })
        assertNotNull(onMain { model.unsaved })
        idle(600)
        val other = switchTo(open, second)
        val (engine, tab, disk) = reopen(first, other)
        assertTrue("theirs on disk is untouched: $disk", disk.contains("// theirs"))
        assertTrue("mine is kept: engine $engine dirty ${tab.dirty} notice ${tab.notice}",
            engine.contains("// mine") && (tab.dirty || tab.notice != null))
    }

    /** Two hosts on one project share one chat ViewModel; the first send makes one row named after the project; another project gets its own. */
    @Test fun oneChatPerProject() {
        val loader = CodeAskLaunch.chats(context, fake = "[{\"text\":\"Hello there.\"}]")
        fun project(title: String) = CodeProject(CodeProjectId.random(), title, File(store.library, title), null).also { extra += it.id }
        val a = project("OneChatA${UUID.randomUUID().toString().take(4)}")
        val b = project("OneChatB${UUID.randomUUID().toString().take(4)}")
        val first = onMain { CodeEditorHost(a, null, loader) }
        runBlocking(Dispatchers.Main) { first.attach() }
        val vm = onMain { first.chat.vm.value!! }
        assertTrue("no row before the first send", runBlocking { chats.newestSessionForDocument("code", a.id.raw) } == null)
        onMain { vm.sendMessage("hi") }
        val row = waitFor(20_000) { runBlocking { chats.newestSessionForDocument("code", a.id.raw) } }
            ?: throw AssertionError("no row after the send")
        assertEquals(a.title, row.title)
        waitFor(10_000) { true.takeIf { !onMain { vm.isStreaming.value } } }
        // The same project from another host (the chat screen, a second open): the same chat.
        onMain { first.workspaceClosed() }
        val again = onMain { CodeEditorHost(a, null, loader) }
        runBlocking(Dispatchers.Main) { again.attach() }
        assertSame(vm, onMain { again.chat.vm.value })
        // Another project: its own chat.
        val other = onMain { CodeEditorHost(b, null, loader) }
        runBlocking(Dispatchers.Main) { other.attach() }
        assertTrue(onMain { other.chat.vm.value } !== vm)
        onMain { again.workspaceClosed(); other.workspaceClosed() }
        assertEquals(1, runBlocking { chats.searchSessions(a.title) }.count { it.documentRef?.contains(a.id.raw) == true })
    }

    /** A Code chat is an ordinary row: in the chat list and found by its title and its messages' text. */
    @Test fun codeChatsAppearInListAndSearch() {
        val loader = CodeAskLaunch.chats(context, fake = "[{\"text\":\"The parser lives in src.\"}]")
        val title = "Listed${UUID.randomUUID().toString().take(6)}"
        val project = CodeProject(CodeProjectId.random(), title, File(store.library, title), null).also { extra += it.id }
        val host = onMain { CodeEditorHost(project, null, loader) }
        runBlocking(Dispatchers.Main) { host.attach() }
        val vm = onMain { host.chat.vm.value!! }
        val word = "zebrafish${UUID.randomUUID().toString().take(4)}"
        onMain { vm.sendMessage("Where is the $word parser?") }
        val row = waitFor(20_000) { runBlocking { chats.newestSessionForDocument("code", project.id.raw) } }
            ?: throw AssertionError("no row")
        waitFor(10_000) { true.takeIf { !onMain { vm.isStreaming.value } } }
        val listed = runBlocking { chats.observeSessions().first() }
        assertTrue("in the chat list", listed.any { it.id == row.id })
        assertTrue("found by its title", runBlocking { chats.searchSessions(title) }.any { it.id == row.id })
        assertTrue("found by its text", runBlocking { chats.searchSessions(word) }.any { it.id == row.id })
        onMain { host.workspaceClosed() }
    }

    @Test fun workspaceKeepsChatAttachedAndStopsOnClose() {
        val recent = project()
        // One turn that runs until the message stops.
        launch(recent, fake = "[{\"text\":\"Working on it \",\"wait\":true}]")
        val chat = vm
        type("code.senko.field", "Keep going")
        click("code.senko.send")
        waitFor(15_000) { true.takeIf { onMain { chat.isStreaming.value } } } ?: throw AssertionError("the turn never started")
        // Other tabs never detach it.
        for (tab in listOf(CodePhoneTab.FILES, CodePhoneTab.CODE, CodePhoneTab.GIT, CodePhoneTab.RUN, CodePhoneTab.SENKO)) {
            onMain { workspace.phoneTab = tab }
            idle(200)
            assertSame(host, onMain { chat.editorHost })
            assertTrue(onMain { chat.isStreaming.value })
        }
        // Closing the workspace stops the reply and lets the chat go.
        val model = workspace
        runBlocking(Dispatchers.Main) { model.close(answered = true) }
        waitFor(10_000) { true.takeIf { !onMain { chat.isStreaming.value } } } ?: throw AssertionError("the reply didn't stop")
        assertNull(onMain { chat.editorHost })
        assertNull(onMain { CodeEditorHost.live(recent.id) })
    }

    @Test fun failedLoadLetsTheChatGo() {
        val recent = project()
        var seen: CodeEditorHost? = null
        lateinit var model: CodeWorkspaceModel
        model = onMain {
            CodeWorkspaceModel(recent.id, coordinator, CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate),
                loadPausedForTests = {
                    seen = model.senko
                    throw IllegalStateException("load failed for the test")
                },
                senkoChats = CodeAskLaunch.chats(context))
        }
        val failure = runCatching { runBlocking(Dispatchers.Main) { model.load() } }.exceptionOrNull()
        assertTrue(failure is IllegalStateException)
        val host = seen ?: throw AssertionError("the host wasn't made before the failure")
        idle(500)
        assertNull("the workspace lets its host go", onMain { model.senko })
        assertFalse(onMain { host.chat.isOpen.value })
        assertNull(onMain { CodeEditorHost.live(recent.id) })
        assertNull(onMain { host.chat.vm.value?.editorHost })
        runBlocking(Dispatchers.Main) { model.close() }
    }

    @Test fun emptyStateUsesSenkoMark() {
        val recent = project()
        launch(recent)
        val mark = waitFor { node("code.senko.empty.mark") } ?: throw AssertionError("no mark")
        idle(800)
        val bounds = Rect().also(mark::getBoundsInScreen)
        // The window as drawn (a screenshot of the screen can come back empty on a secure or busy emulator).
        val shot: Bitmap = onMain {
            onActivity { activity ->
                val decor = activity.window.decorView
                val at = IntArray(2).also(decor::getLocationOnScreen)
                bounds.offset(-at[0], -at[1])
                decor.drawToBitmap()
            }
        }
        var ember = 0
        for (x in bounds.left until bounds.right) for (y in bounds.top until bounds.bottom) {
            val p = shot.getPixel(x.coerceIn(0, shot.width - 1), y.coerceIn(0, shot.height - 1))
            // Copper/ember: red well above green and blue.
            if (Color.red(p) > 140 && Color.red(p) - Color.blue(p) > 60 && Color.red(p) - Color.green(p) > 30) ember++
        }
        assertTrue("the mark is drawn in ember ($ember px)", ember > 20)
    }
}
