package com.usesenko.app.ui.chat

import androidx.lifecycle.viewModelScope
import com.usesenko.app.R
import com.usesenko.app.agent.PromptTags
import com.usesenko.app.agent.shell.BashismDetector
import com.usesenko.app.agent.shell.BashismReminder
import com.usesenko.app.agent.shell.OnDemandBash
import com.usesenko.app.data.EnvVarRedactor
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.sandbox.ExecutionCoordinator
import com.usesenko.app.sandbox.ShellScope
import com.usesenko.app.terminal.SenkoOpenRecord
import com.usesenko.app.terminal.SenkoOpenUrlBroker
import com.usesenko.app.terminal.SenkoUrlMarker
import com.usesenko.app.tools.ToolExecutionResult
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import com.usesenko.app.ui.chat.engine.tools.BashWrapper
import com.usesenko.app.ui.chat.engine.tools.ShellCall
import com.usesenko.app.ui.chat.engine.tools.ToolOutputText
import com.usesenko.app.ui.editor.host.EditorShellPolicy
import com.usesenko.app.ui.editor.host.EditorToolCall
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// `shell_execute`: one command in the chat's sandbox shell, run under bash
// when the script needs it, its lines shown live in the tool's block.

/** Runs a `shell_execute` call. Never throws: a failure is the result's `Error: <message>`. */
internal suspend fun ChatViewModel.runShellTool(
    argsJson: String,
    toolId: String,
    toolBlocks: MutableList<AssistantBlock>,
    assistantId: String,
    currentText: String,
): ToolExecutionResult = try {
    val call = ShellCall.parse(argsJson)
    // Who holds the shell is read once, here: a host that detaches later can't turn this call into the chat's own shell.
    // A conversation that owns its shell (Code) and has no host has none.
    val host = editorHost
    val policy = host?.shellPolicy
    if (call.command.isBlank()) {
        ToolExecutionResult("Error: 'command' is required", false, toolTitle = call.title)
    } else if (policy == null && conversationOwnsShell) {
        markShellOwned()
        ToolExecutionResult(NO_SHELL_TEXT, false, toolTitle = call.title)
    } else {
        if (call.delaySeconds > 0) waitBeforeCommand(call.delaySeconds, toolId, toolBlocks, assistantId, currentText)
        // A Code conversation's output is plain text: no marker in it is acted on (no link opens, nothing is offered),
        // whatever it names. Decided by the stored kind too, failing closed (ExecutionCoordinator.ownsShell).
        val plain = policy != null || isCodeConversation()
        if (host != null && policy != null) {
            runWithPolicy(host, policy, call, toolId, toolBlocks, assistantId, currentText)
        } else {
            runCommand(call, toolId, toolBlocks, assistantId, currentText, ShellScope.Chat, plain = plain)
        }
    }
} catch (e: Exception) {
    ToolExecutionResult("Error: ${e.message}", false)
}

/**
 * A command for an attached host that holds the shell (Code's project shell): its message opens first, as for a host
 * tool, then its preflight decides whether the command runs (its answer is the output when it says no); the command runs
 * in the policy's scope, and [EditorShellPolicy.finished] follows.
 */
private suspend fun ChatViewModel.runWithPolicy(
    host: com.usesenko.app.ui.editor.host.ChatEditorHost,
    policy: EditorShellPolicy,
    call: ShellCall,
    toolId: String,
    toolBlocks: MutableList<AssistantBlock>,
    assistantId: String,
    currentText: String,
): ToolExecutionResult {
    openEditorMessage(host)
    val refusal = withContext(Dispatchers.Main.immediate + EditorToolCall(toolId)) { policy.preflight(call.command, toolId) }
    if (refusal != null) return ToolExecutionResult(refusal, false, toolTitle = call.title)
    currentCoroutineContext().ensureActive()
    // A policy with no scope said no in its preflight; this is the second check.
    val scope = policy.scope ?: run {
        markShellOwned()
        return ToolExecutionResult(NO_SHELL_TEXT, false, toolTitle = call.title)
    }
    var result: ToolExecutionResult? = null
    var exit: Int? = null
    try {
        result = runCommand(call, toolId, toolBlocks, assistantId, currentText, scope, plain = true) { exit = it }
        return result
    } finally {
        // After a command that ran, whatever its outcome (a Stop included): the host rescans.
        val output = result?.output.orEmpty()
        withContext(kotlinx.coroutines.NonCancellable + Dispatchers.Main.immediate + EditorToolCall(toolId)) {
            runCatching { policy.finished(call.command, toolId, exit, output) }
        }
    }
}

/** Counts down a delayed command in its block, one second at a time. */
private suspend fun ChatViewModel.waitBeforeCommand(
    seconds: Int,
    toolId: String,
    toolBlocks: MutableList<AssistantBlock>,
    assistantId: String,
    currentText: String,
) {
    for (left in seconds downTo 1) {
        val label = "⏳ " + context.getString(R.string.chat_tool_waiting_before_exec, ShellCall.waitLabel(left))
        if (setBlockContent(toolBlocks, toolId, label)) {
            withContext(Dispatchers.Main) { updateAssistantMessage(assistantId, currentText, true, toolBlocks) }
        }
        delay(1_000L)
    }
    setBlockContent(toolBlocks, toolId, "")
}

private fun setBlockContent(blocks: MutableList<AssistantBlock>, id: String, content: String): Boolean = synchronized(blocks) {
    val at = blocks.indexOfFirst { it.id == id }
    if (at < 0) return false
    blocks[at] = blocks[at].copy(content = content)
    true
}

private suspend fun ChatViewModel.runCommand(
    call: ShellCall,
    toolId: String,
    toolBlocks: MutableList<AssistantBlock>,
    assistantId: String,
    currentText: String,
    scope: ShellScope,
    /** True: no marker in the output is acted on (a Code conversation's, CodePlainOutput). */
    plain: Boolean,
    onExit: ((Int) -> Unit)? = null,
): ToolExecutionResult {
    val session = activeSessionId
    // The bash probe and installer run in the same scope as the command. A Code project's shell only looks for bash: its
    // runtime view can't write system folders.
    val probe = OnDemandBash.Executor { command, timeoutMs -> ExecutionCoordinator.execute(session, command, timeoutMs, scope).exitCode }
    val mayInstall = scope !is ShellScope.CodeProject
    BashismDetector.ensureLoaded(context)
    val scan = BashismDetector.detect(call.command)
    var command = call.command
    var wrapped = false
    var reminder: String? = null
    if (scan.needsBash) {
        when (val bash = OnDemandBash.ensureBash(context, probe, mayInstall)) {
            OnDemandBash.Outcome.Available -> if (scan.mustSwitchInterpreter) {
                command = BashWrapper.wrap(call.command, BASH_MISSING_SENTINEL)
                wrapped = true
            }
            is OnDemandBash.Outcome.Unavailable -> reminder = BashismReminder.build(scan.hits, bash.reason)
        }
    }
    val timeoutMs = call.timeoutSeconds * 1_000L
    var run = ExecutionCoordinator.execute(session, command, timeout = timeoutMs, scope = scope) { line ->
        showLiveLine(line, session, toolId, toolBlocks, assistantId, currentText, plain)
    }
    if (wrapped && BashWrapper.bashWentMissing(run.exitCode, BASH_MISSING_SENTINEL)) {
        AppLogger.warning(TAG, "[Shell] bash went missing during the command; checking it again")
        OnDemandBash.markDisappeared()
        val again = OnDemandBash.ensureBash(context, probe, mayInstall)
        // The reminder stays as it was, even when bash is now unavailable.
        val retry = if (again is OnDemandBash.Outcome.Available) BashWrapper.wrap(call.command, BASH_MISSING_SENTINEL) else call.command
        run = ExecutionCoordinator.execute(session, retry, timeout = timeoutMs, scope = scope)
    }

    onExit?.invoke(run.exitCode)
    // Records are the run's: tagged with the session taken when the command started. A Code conversation's output is
    // plain text: no marker is read.
    val visible = if (plain) CodePlainOutput.plain(run.output) else withoutUrlMarkers(run.output, session)
    var text = ToolOutputText.shellText(visible, run.exitCode, PromptTags::neutralizeReminders)
    text = EnvVarRedactor.redactIfEnabled(text).first
    if (run.exitCode == ShellCall.NOT_FOUND_EXIT && scan.mustSwitchInterpreter) OnDemandBash.markDisappeared()
    if (reminder != null && (run.exitCode != 0 || scan.hasSilent)) text += "\n\n" + reminder
    return ToolExecutionResult(
        output = text,
        success = run.exitCode == 0,
        toolTitle = call.title,
        timedOut = run.exitCode == ShellCall.TIMED_OUT_EXIT,
    )
}

/** [text] without its open-URL markers; each URL is offered to the link inbox as [runSession]'s. */
private fun withoutUrlMarkers(text: String, runSession: String): String {
    val (visible, urls) = SenkoUrlMarker.extract(text)
    val refusals = urls.map { SenkoOpenUrlBroker.offer(it, runSession) }
    // A record refused for its host is said in the output the agent reads (the record path is one-way).
    return SenkoOpenRecord.refusalLine(refusals)?.let { line -> if (visible.isEmpty()) line else visible.trimEnd('\n') + "\n" + line } ?: visible
}

/**
 * One line of a running command: added to its block (which keeps its last
 * lines) and published from a separate job on Main. A line left empty by
 * removing its open-URL markers is not shown. [plain]: a Code conversation's
 * line, shown as text and never read for markers.
 */
private fun ChatViewModel.showLiveLine(
    line: String,
    runSession: String,
    toolId: String,
    toolBlocks: MutableList<AssistantBlock>,
    assistantId: String,
    currentText: String,
    plain: Boolean,
) {
    val visible = if (plain) {
        CodePlainOutput.plain(line)
    } else {
        val (shown, urls) = SenkoUrlMarker.extract(line)
        urls.forEach { SenkoOpenUrlBroker.offer(it, runSession) }
        if (shown.isEmpty() && line.isNotEmpty()) return
        shown
    }
    val snapshot = synchronized(toolBlocks) {
        val at = toolBlocks.indexOfFirst { it.id == toolId }
        if (at < 0) return
        toolBlocks[at] = toolBlocks[at].copy(content = ToolOutputText.appendLiveLine(toolBlocks[at].content, visible))
        toolBlocks.toList()
    }
    viewModelScope.launch(Dispatchers.Main) { updateAssistantMessage(assistantId, currentText, true, snapshot) }
}
