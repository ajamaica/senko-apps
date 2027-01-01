package com.usesenko.app.code.senko

import android.content.Intent
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.core.CodeProjectLocation
import com.usesenko.app.code.core.CodeRecent
import com.usesenko.app.code.core.CodeStore
import com.usesenko.app.code.ui.CodeActivity
import com.usesenko.app.code.ui.CodeIntentRoute
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatVmHarness
import com.usesenko.app.ui.chat.editorHost
import com.usesenko.app.ui.chat.editorPromptFragment
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorDocumentCatalog
import com.usesenko.app.ui.editor.panel.EditorChatSession
import com.usesenko.app.ui.sessions.DocumentSessionRow
import java.io.File
import java.nio.file.Files
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * A Code project's host on the shared editor chat, on the JVM (Phase 3 Task 3; iOS twin CodeEditorHostTests): the
 * project's ref, the chat-list row and route, the settings file in app data, the prompt section only while attached,
 * and the chat kept attached for the life of the workspace (switching tabs never detaches; the app going to the
 * background detaches and coming back attaches again; closing the workspace lets it go). What needs the engine (a
 * workspace that loads, a turn that runs, the chat store) is CodeSenkoFlowTest on the device.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class CodeEditorHostTest {
    private lateinit var base: File
    private lateinit var store: CodeStore
    private val coordinators = mutableListOf<CodeCoordinator>()

    @Before fun setUp() {
        base = Files.createTempDirectory("CodeEditorHostTest").toFile().canonicalFile
        store = CodeStore(library = File(base, "Library"), appData = File(base, "AppData"), trash = File(base, "Trash"))
        // CodeEditorHost's action cards run their taps on Dispatchers.Main.immediate, which the JVM has no platform
        // dispatcher for: a test one stands in.
        Dispatchers.setMain(UnconfinedTestDispatcher())
    }

    @After fun tearDown() {
        EditorDocumentCatalog.reset()
        coordinators.forEach { it.shutdown() }
        base.deleteRecursively()
        Dispatchers.resetMain()
    }

    private fun recent(title: String = "Demo", location: CodeProjectLocation = CodeProjectLocation.Library(title)) =
        CodeRecent(CodeProjectId.random(), title, location, 0L, isGit = false)

    private fun project(title: String = "Demo") = CodeProject(recent(title), File(base, title))

    private fun vm(): ChatViewModel {
        val vm = ChatVmHarness.allocate(ChatViewModel::class.java)
        ChatVmHarness.set(vm, "agentHistory", mutableListOf<Any>())
        ChatVmHarness.set(vm, "_isStreaming", MutableStateFlow(false))
        ChatVmHarness.set(vm, "_promptQueue", MutableStateFlow(emptyList<com.usesenko.app.ui.chat.QueuedPrompt>()))
        ChatVmHarness.set(vm, "sessionId", "session-1")
        ChatVmHarness.set(vm, "realSessionId", "session-1")
        return vm
    }

    /** Chats that hand out [vm] and count the loads. */
    private class Chats(val vm: ChatViewModel) : CodeSenkoChats {
        var loads = 0
        override fun contextLine(file: String, line: Int) = "$file · line $line"
        override suspend fun load(session: EditorChatSession): ChatViewModel { loads += 1; return vm }
    }

    /** A workspace model that isn't loaded (no engine on the JVM): its tabs and phone tab only. */
    private fun workspace(project: CodeProject): CodeWorkspaceModel {
        val coordinator = CodeCoordinator(store).also { coordinators += it }
        return CodeWorkspaceModel(project.id, coordinator, CoroutineScope(SupervisorJob() + Dispatchers.Unconfined))
    }

    @Test fun documentRefIsKindCodeWithProjectID() {
        val recent = recent("Demo")
        val project = CodeProject(recent, File(base, "Demo"))
        val ref = project.documentRef
        assertEquals("code", ref.kind)
        assertEquals(CodeEditorHost.KIND, ref.kind)
        assertEquals(recent.id.raw, ref.id)
        assertEquals("Demo", ref.name)
        assertEquals("/var/senko/shared/Code/Demo", project.guestRoot)
        // A rename keeps the id (the folder's xattr) and refreshes the name, which is display only.
        val renamed = CodeProject(recent.copy(title = "Renamed", location = CodeProjectLocation.Library("Renamed")), File(base, "Renamed"))
        assertEquals(ref, renamed.documentRef)
        assertEquals("Renamed", renamed.documentRef.name)
        // A folder the person opened elsewhere: the runtime can't see it.
        val outside = CodeProject(recent("Outside", CodeProjectLocation.Folder("/storage/emulated/0/Outside")), File(base, "Outside"))
        assertNull(outside.guestRoot)
        // The host's ref is the project's, and never changes while it is open.
        val host = CodeEditorHost(project, null, null)
        assertEquals(ref, host.documentRef)
        assertSame(host.documentRef, host.documentRef)
        assertEquals(ref, host.chat.ref)
    }

    @Test fun rowLooksLikeCode() {
        assertEquals(R.drawable.home_code, DocumentSessionRow.icon("code"))
        assertEquals(R.string.code_title, DocumentSessionRow.appNameRes("code"))
        // Unknown kinds still read as Docs; the others keep theirs.
        assertEquals(R.drawable.home_doc, DocumentSessionRow.icon("unknown"))
        assertEquals(R.string.document_app_docs, DocumentSessionRow.appNameRes("unknown"))
        assertEquals(R.drawable.home_video, DocumentSessionRow.icon("videos"))
    }

    @Test fun catalogOpensProjectOrFallsBack() {
        val recent = store.create("Demo")
        val opened = mutableListOf<CodeProjectId>()
        assertTrue(CodeEditorDocuments.open(DocumentRef("code", recent.id.raw, "Demo"), store) { opened += it })
        assertEquals(listOf(recent.id), opened)
        // The row's old name doesn't matter, nor the id's case.
        assertTrue(CodeEditorDocuments.open(DocumentRef("code", recent.id.raw.uppercase(), "Old name"), store) { opened += it })
        assertEquals(listOf(recent.id, recent.id), opened)
        // No such project, a bad id, another kind: the row opens as a plain chat.
        assertFalse(CodeEditorDocuments.open(DocumentRef("code", UUID.randomUUID().toString(), "Gone"), store) { error("never") })
        assertFalse(CodeEditorDocuments.open(DocumentRef("code", "not-a-uuid", "Demo"), store) { error("never") })
        assertFalse(CodeEditorDocuments.open(DocumentRef("docs", recent.id.raw, "Demo"), store) { error("never") })
        // A project whose folder is gone.
        File(store.library, "Demo").deleteRecursively()
        assertFalse(CodeEditorDocuments.open(DocumentRef("code", recent.id.raw, "Demo"), store) { error("never") })
        // A closed project's chat lists Code's own two tools as stubs (the built-in file tools stay the chat's), and owns its shell.
        EditorDocumentCatalog.register(CodeEditorDocuments.KIND, CodeAgentTools.STUB_DEFINITIONS, ownsShell = true) { _, _ -> false }
        // The stubs are every Code tool but the three the chat already has (CodeAgentTools.STUB_DEFINITIONS).
        assertEquals(listOf("file_search", "file_delete", "git_status", "git_diff", "git_commit", "git_push", "github_pr_create",
            "github_checks", "build_machine_run", "lsp_diagnostics", "lsp_definition", "lsp_references"), EditorDocumentCatalog.stubTools("code").map { it.name })
        assertTrue(EditorDocumentCatalog.ownsShell("code"))
    }

    @Test fun rowTapOnOpenProjectBringsItForward() {
        // The row's intent brings an open project's activity forward (it gets the intent) instead of a second one.
        val flags = CodeEditorDocuments.LAUNCH_FLAGS
        for (flag in listOf(Intent.FLAG_ACTIVITY_NEW_TASK, Intent.FLAG_ACTIVITY_CLEAR_TOP, Intent.FLAG_ACTIVITY_SINGLE_TOP)) {
            assertEquals(flag, flags and flag)
        }
        val open = CodeProjectId.random()
        val other = CodeProjectId.random()
        assertEquals(CodeIntentRoute.SHOW_SENKO, CodeActivity.route(open, open.raw, CodeActivity.TAB_SENKO))
        assertEquals("the id's case doesn't matter", CodeIntentRoute.SHOW_SENKO, CodeActivity.route(open, open.raw.uppercase(), CodeActivity.TAB_SENKO))
        assertEquals("the same project, no tab asked: nothing changes", CodeIntentRoute.NOTHING, CodeActivity.route(open, open.raw, null))
        assertEquals("another project: this one closes and that one opens", CodeIntentRoute.SWITCH, CodeActivity.route(open, other.raw, CodeActivity.TAB_SENKO))
        assertEquals(CodeIntentRoute.NOTHING, CodeActivity.route(open, null, CodeActivity.TAB_SENKO))
        // Showing Senko on an open workspace opens its panel in place.
        val model = workspace(project())
        model.choose(CodePhoneTab.FILES)
        model.showSenko()
        assertTrue(model.senkoOpen)
        assertEquals("over the mode it was opened on", CodePhoneTab.FILES, model.phoneTab)
    }

    @Test fun settingsLiveInAppDataNotTheProject() {
        val recent = store.create("Demo")
        val folder = File(store.library, "Demo")
        File(folder, "README.md").writeText("# Demo\n")
        val before = folder.walk().map { it.relativeTo(folder).path }.sorted().toList()
        val settings = CodeProjectSettingsStore(store.appData)
        assertEquals(CodeProjectSettings(), settings.settings(recent.id))
        assertTrue(settings.update(recent.id) { it.copy(trustedBuildMachines = setOf("mac-mini")) })
        val file = File(File(store.appData, recent.id.raw), "senko.json")
        assertTrue("senko.json is beside the project's state in app data", file.isFile)
        assertEquals(setOf("mac-mini"), settings.settings(recent.id).trustedBuildMachines)
        // Schema 2 (Phase 4): commit identity, remotes and run commands joined the file.
        assertTrue(file.readText(), file.readText().contains("\"schema\":2"))
        assertEquals("nothing was written in the project folder", before, folder.walk().map { it.relativeTo(folder).path }.sorted().toList())
        // An older or partial file still reads, with defaults.
        file.writeText("{\"schema\":1}")
        assertEquals(CodeProjectSettings(schema = 1), settings.settings(recent.id))
        // Forgetting the project drops its settings.
        settings.forget(recent.id)
        assertFalse(file.exists())
        assertEquals(CodeProjectSettings(), settings.settings(recent.id))
    }

    @Test fun promptSectionIsTheHostsOnly() {
        val project = project("Prompted")
        val host = CodeEditorHost(project, null, null)
        // A test store's library isn't the runtime's, so there is no shell, and the prompt says so.
        assertEquals(CodePrompt.section(project, shellAvailable = false), host.promptSection)
        assertSame("built once per open, immutable", host.promptSection, host.promptSection)
        // Phase 3's file tools, then Phase 4's git, GitHub and build-machine tools (CodeAgentTools.DEFINITIONS).
        assertEquals(listOf("file_read", "file_write", "file_edit", "file_search", "file_delete", "git_status", "git_diff", "git_commit",
            "git_push", "github_pr_create", "github_checks", "build_machine_run", "lsp_diagnostics", "lsp_definition", "lsp_references"), host.tools.map { it.name })
        val vm = vm()
        host.chat.open(vm)
        assertSame(host, vm.editorHost)
        assertEquals(host.promptSection, vm.editorPromptFragment())
        host.workspaceClosed()
        assertNull(vm.editorHost)
        val after = vm.editorPromptFragment()
        assertNotEquals("the section goes with the host", host.promptSection, after)
        assertTrue(after.orEmpty(), after.orEmpty().contains("isn't open"))
        // A Code tool call the host doesn't have is refused, in English for the model.
        val refused = runBlocking { host.handle("senko_code", "{}") }
        assertFalse(refused.success)
    }

    @Test fun workspaceKeepsChatAttached() {
        val project = project("Kept")
        val model = workspace(project)
        val vm = vm()
        val chats = Chats(vm)
        val host = CodeEditorHost(project, model, chats)
        val owner = object : LifecycleOwner {
            val registry = LifecycleRegistry.createUnsafe(this)
            override val lifecycle: Lifecycle get() = registry
        }
        owner.registry.currentState = Lifecycle.State.RESUMED
        host.bindAppBackground(owner.registry)
        runBlocking { host.attach() }
        assertSame(host, vm.editorHost)
        assertTrue(host.chat.isOpen.value)
        assertSame(host, CodeEditorHost.live(project.id))
        // Choosing a mode never detaches.
        for (tab in CodePhoneTab.entries) {
            model.choose(tab)
            assertSame(host, vm.editorHost)
        }
        // A second attach while open loads nothing.
        runBlocking { host.attach() }
        assertEquals(1, chats.loads)
        // The app goes to the background: the chat lets go (a running reply would stop).
        owner.registry.currentState = Lifecycle.State.CREATED
        assertNull(vm.editorHost)
        assertFalse(host.chat.isOpen.value)
        // Back in the foreground (the workspace's ON_START): attached again.
        owner.registry.currentState = Lifecycle.State.RESUMED
        runBlocking { host.attach() }
        assertSame(host, vm.editorHost)
        // The workspace closes: the chat lets go, the chat list no longer finds the host, and the background no longer
        // reaches it.
        host.workspaceClosed()
        assertNull(vm.editorHost)
        assertNull(CodeEditorHost.live(project.id))
        assertEquals(0, owner.registry.observerCount)
        runBlocking { host.attach() }
        assertNull("a closed workspace's host never attaches again", vm.editorHost)
    }
}
