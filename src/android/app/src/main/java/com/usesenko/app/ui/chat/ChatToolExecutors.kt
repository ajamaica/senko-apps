package com.usesenko.app.ui.chat

import com.usesenko.app.R
import com.usesenko.app.agent.PromptTags
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.sandbox.ExecutionCoordinator
import com.usesenko.app.sandbox.GuestPaths
import com.usesenko.app.suggestions.SuggestionFollowUpRule
import com.usesenko.app.suggestions.SuggestionKind
import com.usesenko.app.suggestions.SuggestionSettings
import com.usesenko.app.tools.FileEditTool
import com.usesenko.app.tools.FileReadTool
import com.usesenko.app.tools.FileWriteTool
import com.usesenko.app.tools.MemoryTools
import com.usesenko.app.tools.ReadImageTool
import com.usesenko.app.tools.ToolExecutionResult
import com.usesenko.app.tools.VisionGroupResolver
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import com.usesenko.app.ui.chat.engine.tools.ToolCallNotes
import com.usesenko.app.ui.chat.engine.tools.ToolOutputText
import kotlin.math.abs
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.flow.update
import org.json.JSONObject

// The tools the chat runs itself: files, images, memory, and the routing to
// the shell, the browser and an attached editor. Runs on the caller's thread.

private const val MEMORY_WRITES_OFF =
    "Memory writes are disabled for this session (user toggled /memory off). Reads remain available."
private const val MEMORY_UNAVAILABLE = "Error: Memory not available"
private const val TOOL_NOT_ALLOWED =
    "Error: The user did not allow this action, so it was not run. Do not try it again; answer without it, or say what you could not do."

/**
 * Runs tool [name] with [argsJson]. [toolBlocks] is the reply's block list,
 * which a running shell command writes its live output into, and
 * [assistantId] / [currentText] the reply it publishes with.
 */
internal suspend fun ChatViewModel.executeTool(
    name: String,
    argsJson: String,
    toolId: String,
    toolBlocks: MutableList<AssistantBlock>,
    assistantId: String,
    currentText: String,
): ToolExecutionResult {
    toolApproval?.let { approve ->
        if (!approve(name, argsJson)) return ToolExecutionResult(TOOL_NOT_ALLOWED, success = false)
    }
    val result = executeToolAsIs(name, argsJson, toolId, toolBlocks, assistantId, currentText)
    // A Code conversation's tool results carry no host-read sequence either (no card field Senko would draw, no terminal
    // control record), whichever tool made them. By the stored kind too, failing closed. The project's own file tools
    // are the exception: their text is the file as it is, so an edit that copies read lines writes them back unchanged
    // (links in a Code conversation are inert either way). iOS twin: ToolInvocationPipeline's plain-output step.
    if (editorHost != null && name in CODE_FILE_TOOLS_AS_IS && (replacedBuiltIn(name) || name == "file_search")) return result
    val plain = isCodeConversation()
    return if (plain) result.copy(output = CodePlainOutput.plain(result.output)) else result
}

/** The Code host's file tools whose results are the file's text as it is. */
private val CODE_FILE_TOOLS_AS_IS = setOf("file_read", "file_write", "file_edit", "file_search")

private suspend fun ChatViewModel.executeToolAsIs(
    name: String,
    argsJson: String,
    toolId: String,
    toolBlocks: MutableList<AssistantBlock>,
    assistantId: String,
    currentText: String,
): ToolExecutionResult = when {
    // A Code conversation runs only its allowlist (codeConversationAllows), by its stored kind, failing closed. Without its
    // project (closed, a scheduled or resumed run) it has no file tools at all: no engine, no .git check, no undo.
    isCodeConversation() && !codeConversationAllows(name, offering = false) -> ToolExecutionResult(when {
        // Taken for Code only because the store couldn't answer: maybe an ordinary chat, so nothing names Code.
        !isCodeConversationNow -> STORE_UNAVAILABLE_TEXT
        editorHost == null && name in HOSTLESS_REFUSED_TOOLS -> NO_HOST_WRITE_TEXT
        else -> codeToolUnavailableText(name)
    }, false)
    // A built-in file tool the attached host takes over (Code's project files) goes to the host, before the chat's own.
    replacedBuiltIn(name) -> runEditorTool(name, argsJson, toolId)
    else -> executeBuiltInOrEditorTool(name, argsJson, toolId, toolBlocks, assistantId, currentText)
}

private suspend fun ChatViewModel.executeBuiltInOrEditorTool(
    name: String,
    argsJson: String,
    toolId: String,
    toolBlocks: MutableList<AssistantBlock>,
    assistantId: String,
    currentText: String,
): ToolExecutionResult = when (name) {
    FileReadTool.NAME -> readFileTool(argsJson)
    FileWriteTool.NAME -> afterFileChange(argsJson, FileWriteTool.execute(argsJson, activeSessionId, context))
    FileEditTool.NAME -> afterFileChange(argsJson, FileEditTool.execute(argsJson, activeSessionId, context))
    ReadImageTool.NAME -> readImageTool(argsJson)
    "shell_execute" -> runShellTool(argsJson, toolId, toolBlocks, assistantId, currentText)
    "browser_use" -> runBrowserTool(argsJson)
    "memory_write" -> memoryWriteTool(argsJson)
    "memory_get" -> memoryGetTool(argsJson)
    else -> if (name in editorToolNames(currentCoroutineContext()[EditorRunState])) runEditorTool(name, argsJson, toolId) else ToolExecutionResult(ToolCallNotes.unknownTool(name), false)
}

/**
 * The note a text-only model gets in place of an image at [path]: present
 * only when a Vision Group can describe the image for it.
 */
internal fun ChatViewModel.visionPlaceholderFor(path: String?): String? {
    if (currentModelHasNativeVision) return null
    if (!VisionGroupResolver.isConfigured(providerRepository, context)) return null
    return VisionGroupResolver.noVisionImagePlaceholder(path)
}

/** The args' `path`, normalised as the sandbox sees it; null when missing, empty or unreadable. */
private fun guestPathOf(argsJson: String): String? =
    runCatching { JSONObject(argsJson).optString("path").takeIf { it.isNotEmpty() }?.let(GuestPaths::normalize) }.getOrNull()

private fun ChatViewModel.readFileTool(argsJson: String): ToolExecutionResult {
    val result = FileReadTool.execute(argsJson, activeSessionId, context)
    if (result.success) {
        try {
            val repository = skillRepository
            val path = guestPathOf(argsJson)
            val skillId = if (repository != null && path != null) repository.skillIdFromPath(path) else null
            if (skillId != null) repository?.recordSkillUse(skillId)
        } catch (e: Throwable) {
            AppLogger.warning(TAG, "[Tools] skill use not recorded: ${e.message}")
        }
    }
    return result.copy(output = PromptTags.neutralizeReminders(result.output))
}

/** A written or edited `SKILL.md` under a skills folder reloads the skills. */
private fun ChatViewModel.afterFileChange(argsJson: String, result: ToolExecutionResult): ToolExecutionResult {
    if (!result.success) return result
    val path = guestPathOf(argsJson) ?: return result
    if (path.contains("/skills/") && path.endsWith("SKILL.md")) {
        try {
            skillRepository?.reloadFromDisk()
        } catch (e: Throwable) {
            AppLogger.warning(TAG, "[Tools] skills not reloaded after $path: ${e.message}")
        }
    }
    return result
}

/**
 * `read_image`: a model that sees gets the image (and the question asked of
 * it); any other gets the Vision Group's description in its place.
 */
private suspend fun ChatViewModel.readImageTool(argsJson: String): ToolExecutionResult {
    val result = ReadImageTool.execute(argsJson, activeSessionId, context)
    val prompt = runCatching { JSONObject(argsJson).optString("prompt").trim() }.getOrNull()?.takeIf { it.isNotEmpty() }
    val bytes = result.imageData
    if (!result.success || bytes == null) return result
    if (currentModelHasNativeVision) {
        return if (prompt == null) result else result.copy(output = result.output + "\n\n[Requested focus: $prompt]")
    }
    val vision = VisionGroupResolver.describe(
        providerRepository,
        context,
        bytes,
        result.imageMimeType ?: "image/jpeg",
        seed = abs(argsJson.hashCode()),
        customPrompt = prompt,
        onAttempt = { attempt -> AppLogger.info(TAG, "[Vision] attempt ${attempt.index}/${attempt.total}: ${attempt.modelName}") },
    )
    val described = when (vision) {
        is VisionGroupResolver.VisionResult.Success ->
            VisionGroupResolver.framedDescription(vision, VisionGroupResolver.groupName(providerRepository), question = prompt)
        is VisionGroupResolver.VisionResult.Failure -> VisionGroupResolver.failureText(vision.reason)
    }
    return result.copy(output = result.output + "\n\n" + described, imageData = null, imageMimeType = null)
}

private fun ChatViewModel.memoryWriteTool(argsJson: String): ToolExecutionResult {
    val repository = memoryRepository ?: return ToolExecutionResult(MEMORY_UNAVAILABLE, false)
    if (!_memoryEnabled.value) {
        return ToolExecutionResult(MEMORY_WRITES_OFF, false, toolTitle = context.getString(R.string.chat_tool_memory_disabled_title))
    }
    val written = MemoryTools.executeMemoryWrite(argsJson, repository)
    val result = if (written.success) written.copy(output = written.output + keepFollowUp(argsJson, written.output)) else written
    val content = runCatching { JSONObject(argsJson).optString("content") }.getOrDefault("")
    _memoryToolRecords.update {
        it + MemoryToolRecord(
            title = result.toolTitle,
            isWrite = true,
            preview = ToolOutputText.memoryWritePreview(content),
            output = result.output,
            writtenContent = content,
        )
    }
    return ToolExecutionResult(result.output, result.success, toolTitle = result.toolTitle)
}

/** Follow-ups are for chats the person started, while they want suggestions and the app has no lock: a notification would show their words. */
internal val ChatViewModel.offersFollowUps: Boolean
    get() = _sessionSource.value == null && SuggestionKind.FOLLOW_UP in SuggestionSettings(context).enabledKinds &&
        !com.usesenko.app.security.AppLock.isEnabled(context)

private val savedLog = Regex("([0-9]{4}-[0-9]{2}-[0-9]{2}\\.md)")

/** Keeps, replaces or cancels the follow-up that came with a saved note. Returns what to tell the model, if anything. */
private fun ChatViewModel.keepFollowUp(argsJson: String, saved: String): String {
    if (!offersFollowUps || realSessionId.isEmpty()) return ""
    val arguments = runCatching { JSONObject(argsJson) }.getOrNull() ?: return ""
    val given = SuggestionFollowUpRule.fields.filter { (arguments.opt(it) as? String).orEmpty().isNotBlank() }
    if (given.isEmpty()) return ""
    val noteFile = savedLog.find(saved)?.value ?: return ""
    val spoken = _messages.value.filter { it.role == "user" && !it.isQueued }.map { it.content }
    return synchronized(SuggestionSettings.lock) {
        val settings = SuggestionSettings(context)
        if (given == listOf(SuggestionFollowUpRule.TOPIC)) {
            settings.followUps.remove(SuggestionFollowUpRule.normalizedTopic(arguments.getString(SuggestionFollowUpRule.TOPIC)))
            return@synchronized "\nFollow-up cancelled."
        }
        val outcome = SuggestionFollowUpRule.make(
            arguments, note = arguments.optString("content"), noteFile = noteFile, sessionId = realSessionId, spoken = spoken,
            declined = settings.history.declinedTopics, waiting = settings.followUps.all,
            now = System.currentTimeMillis(), zone = java.time.ZoneId.systemDefault(),
        )
        when (outcome) {
            is SuggestionFollowUpRule.Outcome.Kept -> {
                settings.followUps.save(outcome.followUp)
                "\nFollow-up set (${outcome.followUp.topic}). ${SuggestionFollowUpRule.NO_PROMISE}"
            }
            is SuggestionFollowUpRule.Outcome.Refused ->
                "\nNo follow-up was set: ${outcome.refusal.reason}. The note is saved; do not try again."
        }
    }
}

/** Named in `memory_get`, so a later chat can cancel one that no longer applies. */
private fun ChatViewModel.waitingFollowUps(): String {
    if (!offersFollowUps) return ""
    val waiting = SuggestionSettings(context).followUps.all.filter { it.fireAt > System.currentTimeMillis() }
    if (waiting.isEmpty()) return ""
    return "\n\n[Follow-ups waiting; cancel one with memory_write if it no longer applies]\n" +
        waiting.joinToString("\n") { "- ${it.topic}: ${it.text}" }
}

/** `memory_get` works with memory writes off. */
private fun ChatViewModel.memoryGetTool(argsJson: String): ToolExecutionResult {
    val repository = memoryRepository ?: return ToolExecutionResult(MEMORY_UNAVAILABLE, false)
    val result = MemoryTools.executeMemoryGet(argsJson, repository).let { it.copy(output = it.output + waitingFollowUps()) }
    val keywords = runCatching { JSONObject(argsJson).optString("keywords") }.getOrDefault("")
    val preview = ToolOutputText.memoryReadPreview(keywords, result.output) { context.getString(R.string.memory_tool_search_preview, it) }
    _memoryToolRecords.update {
        it + MemoryToolRecord(
            title = result.toolTitle,
            isWrite = false,
            preview = preview,
            output = result.output,
            keywords = keywords,
        )
    }
    return ToolExecutionResult(PromptTags.neutralizeReminders(result.output), result.success, toolTitle = result.toolTitle)
}
