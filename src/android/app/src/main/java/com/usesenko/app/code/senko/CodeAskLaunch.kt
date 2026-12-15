package com.usesenko.app.code.senko

import android.content.Context
import androidx.lifecycle.ViewModelProvider
import com.usesenko.app.BuildConfig
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import com.usesenko.app.provider.LLMProvider
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.editor.host.ScriptedEditorChatProvider
import com.usesenko.app.ui.editor.host.ScriptedEditorTurns
import com.usesenko.app.ui.editor.panel.EditorChatSession
import kotlinx.coroutines.delay
import org.json.JSONObject

/**
 * Where a Code project's chat comes from: the project's own chat in ChatViewModelStore (the chat screen's store and key,
 * so both show one ViewModel); in debug builds with the `codeAskFake` extra on CodeActivity (UI tests, screenshots), a
 * scripted chat model on that ViewModel only: `YES` runs [scriptedTurns], anything else is a ScriptedEditorTurns.parse
 * script. iOS twin: Code/Senko/CodeAskLaunch.swift (`-codeAskFake YES|NOMODEL`).
 */
object CodeAskLaunch {
    /** The app's chats for Code; [fake] is the `codeAskFake` extra (ignored in release builds). */
    fun chats(context: Context, fake: String? = null): CodeSenkoChats = AppChats(context.applicationContext, if (BuildConfig.DEBUG) fake else null)

    private class AppChats(private val context: Context, private val fake: String?) : CodeSenkoChats {
        override fun contextLine(file: String, line: Int): String = context.getString(R.string.code_senko_context_line, file, line)

        override fun string(id: Int): String = context.getString(id)

        override suspend fun newestSessionId(ref: com.usesenko.app.ui.editor.host.DocumentRef): String? =
            (context as? SenkoApp)?.chatRepositoryOrNull?.newestSessionForDocument(ref.kind, ref.id)?.id

        override suspend fun load(session: EditorChatSession): ChatViewModel? {
            val app = context as? SenkoApp ?: return null
            // A cold start opens the chat store in the background first (safe mode never does).
            var waited = 0
            while ((app.chatRepositoryOrNull == null || app.providerRepositoryOrNull == null) && waited < STORE_WAIT_MS) {
                delay(100)
                waited += 100
            }
            val chats = app.chatRepositoryOrNull ?: return null
            val providers = app.providerRepositoryOrNull ?: return null
            val id = session.resolveSessionId(context)
            val vm = ViewModelProvider(
                ChatViewModelStore.ownerFor(id),
                ChatViewModel.factory(id, chats, providers, context, runCatching { app.memoryRepository }.getOrNull(), app.skillRepositoryOrNull,
                    runCatching { app.mcpRepository }.getOrNull()),
            )[ChatViewModel::class.java]
            scriptedProvider(fake)?.let { provider ->
                vm.providerOverride = { provider }
                // No title request to a model that isn't there.
                vm.titleGenerationAttempts = vm.TITLE_MAX_ATTEMPTS
            }
            return vm
        }
    }

    /** Debug builds only: the scripted model for [fake] (`YES` or a script), else null. */
    internal fun scriptedProvider(fake: String?): LLMProvider? {
        if (!BuildConfig.DEBUG || fake.isNullOrEmpty()) return null
        if (fake == "FIXTURES" || fake == "ACTIONFIXTURES") com.usesenko.app.code.senko.cards.CodeCardFixtures.enabled = true
        val turns = when (fake) {
            "YES" -> scriptedTurns()
            "RUN" -> runTurns()
            "CHECK" -> checkTurns()
            "TYPING" -> typingTurns()
            "FIXTURES" -> fixtureTurns()
            "ACTIONFIXTURES" -> actionFixtureTurns()
            else -> ScriptedEditorTurns.parse(fake, delayMs = 60, defaultName = "file_read")
        }
        return ScriptedEditorChatProvider(turns, app = "Code")
    }

    /**
     * Code's UI-test answer, as iOS's ScriptedEditorTurns.code: a new message reads README.md (`file_read`), then edits it
     * (`file_edit`, a line after its title), then streams a reply slowly enough (about 5 s) for a test to act meanwhile.
     * Code's project tools take both calls (Phase 3 Task 6), so the line lands in the project's README.md as one undo step.
     */
    fun scriptedTurns(): ScriptedEditorTurns = ScriptedEditorTurns(listOf(
        ScriptedEditorTurns.Turn(tool = JSONObject().put("path", "README.md"), name = "file_read"),
        ScriptedEditorTurns.Turn(
            tool = JSONObject().put("path", "README.md").put("old_string", "\n").put("new_string", "\n\nEdited by Senko.\n"), // l10n-ok: a scripted test edit
            name = "file_edit",
        ),
        // l10n-ok: a scripted test reply.
        ScriptedEditorTurns.Turn("I read README.md and added a line under its title. Have a look in Code, and tap Undo here if you want it back the way it was."),
    ), delayMs = 200, defaultName = "file_read")

    /** `RUN`: a short command (`shell_execute`), then a reply (iOS `#run`): its card shows the command and its output. */
    fun runTurns(): ScriptedEditorTurns = ScriptedEditorTurns(listOf(
        ScriptedEditorTurns.Turn(tool = JSONObject().put("command", "printf 'Compiling senko\\nLinking\\nAll 12 tests passed\\n' && ls"), name = "shell_execute"), // l10n-ok: a scripted test call
        ScriptedEditorTurns.Turn("The command ran. Its output is on the card."), // l10n-ok: a scripted test reply
    ), delayMs = 200, defaultName = "shell_execute")

    /** `CHECK`: a command the classifier can't read (iOS `#check`), so it asks first. */
    fun checkTurns(): ScriptedEditorTurns = ScriptedEditorTurns(listOf(
        ScriptedEditorTurns.Turn(tool = JSONObject().put("command", "eval \"\$(printf 'echo cleaned')\""), name = "shell_execute"), // l10n-ok: a scripted test call
        ScriptedEditorTurns.Turn("Done. I waited for your answer."), // l10n-ok: a scripted test reply
    ), delayMs = 200, defaultName = "shell_execute")

    /** `TYPING`: as `YES`, with a long lead before the edit (iOS `#typing`), so a test types in the file before it comes. */
    fun typingTurns(): ScriptedEditorTurns = ScriptedEditorTurns(listOf(
        ScriptedEditorTurns.Turn(tool = JSONObject().put("path", "README.md"), name = "file_read"),
        ScriptedEditorTurns.Turn(
            tool = JSONObject().put("path", "README.md").put("old_string", "\n").put("new_string", "\n\nEdited by Senko.\n"), // l10n-ok: a scripted test edit
            name = "file_edit", delayBeforeMs = 12_000,
        ),
        ScriptedEditorTurns.Turn("I added a line under the title."), // l10n-ok: a scripted test reply
    ), delayMs = 200, defaultName = "file_read")

    /** `FIXTURES`: two calls whose rows show the commit and checks fixtures (CodeCardFixtures, iOS `#fixtures`). */
    fun fixtureTurns(): ScriptedEditorTurns = ScriptedEditorTurns(listOf(
        ScriptedEditorTurns.Turn(tool = JSONObject().put("path", "README.md"), name = "file_read", id = CodeCardFixtures_COMMIT),
        ScriptedEditorTurns.Turn(tool = JSONObject().put("path", "README.md"), name = "file_read", id = CodeCardFixtures_CHECKS),
        ScriptedEditorTurns.Turn("Here are the commit and its checks."), // l10n-ok: a scripted test reply
    ), delayMs = 200, defaultName = "file_read")

    /** `ACTIONFIXTURES`: rows that draw Task 10's cards in their states from fixtures (inert; iOS `#cards`). */
    fun actionFixtureTurns(): ScriptedEditorTurns = ScriptedEditorTurns(listOf("merge", "mergeoutside", "push", "pushchecked", "pushdiverged",
        "pr", "prblocked", "restored", "checks").map { name ->
        ScriptedEditorTurns.Turn(tool = JSONObject().put("path", "README.md"), name = "file_read", id = "code-fixture-$name-1")
    } + ScriptedEditorTurns.Turn("Here are the cards."), delayMs = 200, defaultName = "file_read") // l10n-ok: a scripted test reply

    private const val CodeCardFixtures_COMMIT = "code-fixture-commit-1"
    private const val CodeCardFixtures_CHECKS = "code-fixture-checks-1"

    private const val STORE_WAIT_MS = 30_000
}
