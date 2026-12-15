package com.usesenko.app.code.senko

import android.content.Context
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.ViewModelProvider
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.SenkoApp
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodeRecent
import com.usesenko.app.code.core.CodeStore
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.chat.sendMessage
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import com.usesenko.app.ui.editor.host.EditorToolCall
import com.usesenko.app.ui.editor.host.ScriptedEditorChatProvider
import com.usesenko.app.ui.editor.host.ScriptedEditorTurns
import com.usesenko.app.ui.editor.panel.EditorChatSession
import java.io.File
import java.util.UUID
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.runBlocking
import org.json.JSONObject

/**
 * Projects, workspaces, hosts and scripted chats for Code's tool tests on the device (Phase 3 Task 6; iOS twin
 * CodeSenkoFixture): projects in the app's library (the one the runtime mounts), each opened in a real workspace on the
 * real engine; a host of the test's own on that workspace (its approval clock and settings the test's), attached to a
 * chat whose model is a script. Everything made is removed by [tearDown].
 */
class CodeSenkoFixture(private val prefix: String) {
    val context: Context = InstrumentationRegistry.getInstrumentation().targetContext
    val coordinator = CodeCoordinator.shared(context)
    val store = CodeStore.application(context)
    private val app get() = context.applicationContext as SenkoApp
    private val made = mutableListOf<CodeRecent>()
    private val models = mutableListOf<CodeWorkspaceModel>()
    private val hosts = mutableListOf<CodeEditorHost>()

    /** The app's background, as the host sees it: [background] moves it to the background (ON_STOP). */
    val lifecycle = AppLifecycle()

    class AppLifecycle : LifecycleOwner {
        val registry = LifecycleRegistry.createUnsafe(this).apply { currentState = Lifecycle.State.RESUMED }
        override val lifecycle: Lifecycle get() = registry
    }

    fun background() = onMain { lifecycle.registry.currentState = Lifecycle.State.CREATED }

    /** A library project with [files] (relative path to text). */
    fun project(files: Map<String, String> = emptyMap()): CodeRecent = runBlocking {
        val recent = coordinator.create("$prefix${UUID.randomUUID().toString().take(6)}")
        made += recent
        for ((path, text) in files) File(root(recent), path).apply { parentFile?.mkdirs() }.writeText(text)
        recent
    }

    fun root(recent: CodeRecent) = File(store.library, recent.title)

    fun text(recent: CodeRecent, path: String) = File(root(recent), path).readText()

    /** The chat's model: set per turn with [script]. */
    @Volatile var provider: ScriptedEditorChatProvider? = null

    val chats = object : CodeSenkoChats {
        override fun contextLine(file: String, line: Int) = "$file · line $line"

        // As the app's (CodeAskLaunch): the project's newest stored chat, for dropping a deleted chat's cards.
        override suspend fun newestSessionId(ref: com.usesenko.app.ui.editor.host.DocumentRef): String? =
            app.chatRepositoryOrNull?.newestSessionForDocument(ref.kind, ref.id)?.id

        override suspend fun load(session: EditorChatSession): ChatViewModel? {
            val chats = app.chatRepositoryOrNull ?: return null
            val providers = app.providerRepositoryOrNull ?: return null
            val id = session.resolveSessionId(context)
            val vm = ViewModelProvider(
                ChatViewModelStore.ownerFor(id),
                ChatViewModel.factory(id, chats, providers, context, null, null, null),
            )[ChatViewModel::class.java]
            vm.providerOverride = { provider ?: error("no script") }
            vm.titleGenerationAttempts = vm.TITLE_MAX_ATTEMPTS
            return vm
        }
    }

    /**
     * [recent] open in a workspace with [open] in tabs, and a host of the test's on it: [clock] its approval timeout's,
     * [settings] its build-machine grants. With [attach], the host's chat is open (a scripted chat).
     */
    fun workspace(
        recent: CodeRecent,
        open: List<String> = emptyList(),
        clock: CodeApprovalClock = CodeApprovalClock.SYSTEM,
        settings: CodeProjectSettingsStore? = null,
        attach: Boolean = false,
        project: (CodeProject) -> CodeProject = { it },
    ): Pair<CodeWorkspaceModel, CodeEditorHost> {
        val model = onMain { CodeWorkspaceModel(recent.id, coordinator, CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate), appContext = context) }
        models += model
        runBlocking(Dispatchers.Main) { model.load() }
        for (path in open) runBlocking(Dispatchers.Main) { model.open(path) }
        val host = onMain {
            CodeEditorHost(project(CodeProject(recent, root(recent))), model, if (attach) chats else null, model.session, clock, settings)
        }
        hosts += host
        if (attach) {
            onMain { host.bindAppBackground(lifecycle.registry) }
            runBlocking(Dispatchers.Main) { host.attach() }
            waitFor(20_000) { onMain { host.chat.vm.value } } ?: throw AssertionError("the chat never attached")
        }
        return model to host
    }

    fun vm(host: CodeEditorHost): ChatViewModel = onMain { host.chat.vm.value!! }

    /** Calls [name] on [host] as the chat would (main thread, the tool-use id in the context). */
    fun call(host: CodeEditorHost, name: String, args: JSONObject, id: String = "t1"): EditorHostToolResult =
        runBlocking(Dispatchers.Main + EditorToolCall(id)) { host.handle(name, args.toString()) }

    /**
     * Sends a message whose model makes one call [name] with [args] (tool id `call-0`), then, unless [closing] is false,
     * answers "done". A [gate] holds the closing turn.
     */
    fun send(host: CodeEditorHost, name: String, args: JSONObject, closing: Boolean = true): ScriptedEditorTurns {
        val turns = ScriptedEditorTurns(listOfNotNull(
            ScriptedEditorTurns.Turn(tool = args.put("tool_title", "t"), name = name),
            if (closing) ScriptedEditorTurns.Turn("done") else ScriptedEditorTurns.Turn(waitForever = true),
        ), defaultName = name)
        provider = ScriptedEditorChatProvider(turns, app = "Code")
        val vm = vm(host)
        onMain { vm.sendMessage("go") }
        return turns
    }

    /** The result the model got for tool call [id], once there is one. */
    fun result(vm: ChatViewModel, id: String = "call-0"): String? = onMain {
        vm.agentHistory.flatMap { it.contentParts }.filterIsInstance<AgentContentPart.ToolResult>().lastOrNull { it.id == id }?.content
    }

    /** Waits until [vm]'s reply has ended and tool call [id] has its result. */
    fun awaitResult(vm: ChatViewModel, id: String = "call-0", timeoutMs: Long = 120_000): String =
        waitFor(timeoutMs) { result(vm, id)?.takeIf { !onMain { vm.isStreaming.value } } }
            ?: throw AssertionError("no result for $id (streaming=${onMain { vm.isStreaming.value }})")

    fun awaitIdle(vm: ChatViewModel, timeoutMs: Long = 60_000) {
        waitFor(timeoutMs) { true.takeIf { !onMain { vm.isStreaming.value } } } ?: throw AssertionError("the reply never ended")
    }

    fun tearDown() {
        onMain { hosts.forEach { it.workspaceClosed() } }
        for (model in models) runCatching { runBlocking(Dispatchers.Main) { model.close(answered = true) } }
        runBlocking {
            val chats = app.chatRepositoryOrNull
            for (recent in made) {
                while (chats != null) {
                    val row = chats.newestSessionForDocument("code", recent.id.raw) ?: break
                    chats.deleteSession(row.id)
                    onMain { ChatViewModelStore.release(row.id) }
                }
                runCatching { coordinator.deleteProject(recent.id) }
                runCatching { coordinator.forget(recent.id) }
            }
        }
    }
}

/** An approval clock whose sleeps end only when the test says so; it records how long each was asked to be. */
class HandClock : CodeApprovalClock {
    val asked = java.util.Collections.synchronizedList(ArrayList<Long>())
    private val gates = java.util.Collections.synchronizedList(ArrayList<CompletableDeferred<Unit>>())

    override suspend fun sleep(millis: Long) {
        val gate = CompletableDeferred<Unit>()
        asked += millis
        gates += gate
        gate.await()
    }

    /** Ends the latest sleep: its time is up. */
    fun elapse() { gates.lastOrNull()?.complete(Unit) }
}

/** `{…}` from pairs. */
fun args(vararg pairs: Pair<String, Any>): JSONObject = JSONObject().apply { pairs.forEach { (k, v) -> put(k, v) } }
