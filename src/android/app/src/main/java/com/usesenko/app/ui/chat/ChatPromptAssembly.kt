package com.usesenko.app.ui.chat

import com.usesenko.app.agent.SystemPromptBuilder
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.managed.SenkoApiClient
import com.usesenko.app.ui.chat.engine.context.SystemPromptText
import java.time.LocalDate
import java.util.TimeZone

/**
 * The chat's system prompt: the identity section and the fixed text for the
 * memory switch, then the skills, MCP, memory and editor fragments, then the
 * runtime context. Reloads the skill and MCP lists from disk. Never null;
 * the type is nullable for the callers.
 *
 * A Code conversation ([codeConversation]; [systemPromptFor] asks the store, fail closed) gets no skills list, MCP notes
 * or memory (a hostile repository could make the agent send them off the device) and ends with
 * [SystemPromptText.CODE_MEMORY_STATUS]. Every other chat's prompt is today's, byte for byte.
 */
internal fun ChatViewModel.buildSystemPrompt(codeConversation: Boolean = isCodeConversationNow): String? {
    val language = context.resources.configuration.locales[0].toLanguageTag()
    // Date and zone are read before the disk reloads.
    val date = LocalDate.now().toString()
    val zone = TimeZone.getDefault().id
    val memoryOn = _memoryEnabled.value
    val usesSenko = activeEntryUsesSenko()

    if (codeConversation) {
        AppLogger.info("XSessionDiag", "[XSessionDiag] system prompt: session=${activeSessionId.take(8)} code conversation, no saved context")
        return composeSystemPrompt(
            base = SystemPromptBuilder.identitySection(context) + SystemPromptText.codeConversationBase(),
            fragments = listOf(editorPromptFragment()),
            dateStr = date,
            tzId = zone,
            lang = language,
            modelUseCount = modelUseCount(),
        ) + SystemPromptText.CODE_MEMORY_STATUS
    }

    skillRepository?.reloadFromDisk()
    val skills = skillRepository?.skillPromptFragment(activeSessionId, usesSenko = usesSenko)
    mcpRepository?.reloadFromDisk()
    val mcp = mcpRepository?.mcpPromptFragment(activeSessionId, usesSenko = usesSenko)
    val globalMemory = if (memoryOn) memoryRepository?.loadGlobalMemoryFragment() else null
    // While the chat is busy its recent notes stay as first sent: a note saved
    // a minute ago is already in the chat, and changing the prompt for it makes
    // the provider read the whole chat again uncached.
    val dailyMemory = if (memoryOn) {
        recentNotes.value(activeSessionId, System.currentTimeMillis()) { memoryRepository?.loadRecentDailyMemoryFragment() }
    } else {
        null
    }
    AppLogger.info(
        "XSessionDiag",
        "[XSessionDiag] system prompt: session=${activeSessionId.take(8)} memory=$memoryOn " +
            "global=${globalMemory?.length ?: 0} daily=${dailyMemory?.length ?: 0}",
    )

    return composeSystemPrompt(
        base = SystemPromptBuilder.identitySection(context) + SystemPromptText.base(memoryOn, code = promptOffersSenkoCode),
        fragments = listOf(skills, mcp, globalMemory, dailyMemory, editorPromptFragment()),
        dateStr = date,
        tzId = zone,
        lang = language,
        modelUseCount = modelUseCount(),
    )
}

private fun ChatViewModel.modelUseCount(): Int = try {
    providerRepository.resolvedAgentLoopEntries().size
} catch (e: Exception) {
    0
}

/**
 * A part of the prompt kept as first built while its chat is in use, and built
 * again once the chat has been quiet for [QUIET_MS]. Providers keep a cached
 * prompt for a few minutes after its last use; past that nothing is lost by
 * sending the newer text.
 */
internal class WarmPromptPart {
    private var chat: String? = null
    private var text: String? = null
    private var lastUsed: Long? = null

    /** [chat] is the session the prompt is for: another chat never gets this one's text. */
    @Synchronized
    fun value(chat: String, now: Long, build: () -> String?): String? {
        val last = lastUsed
        if (chat != this.chat || last == null || now < last || now - last >= QUIET_MS) text = build()
        this.chat = chat
        lastUsed = now
        return text
    }

    companion object {
        const val QUIET_MS = 300_000L
    }
}

/** [base], each fragment that is there, then the runtime context. */
internal fun composeSystemPrompt(
    base: String,
    fragments: List<String?>,
    dateStr: String,
    tzId: String,
    lang: String,
    modelUseCount: Int,
): String = buildString {
    append(base)
    for (fragment in fragments) if (fragment != null) append("\n\n").append(fragment)
    append("\n\nRuntime context:\n- Current date: ").append(dateStr).append(" (").append(tzId).append(')')
    append("\n- Device language: ").append(lang)
    append("\n- senko-model-use models available: ").append(modelUseCount)
}

/** The active entry is on the Senko managed provider, and the first instance with that id is enabled. */
private fun ChatViewModel.activeEntryUsesSenko(): Boolean {
    val entry = _activeEntryId.value?.let { id -> providerRepository.config.value.modelEntries.find { it.id == id } } ?: return false
    if (entry.providerInstanceId != SenkoApiClient.INSTANCE_ID) return false
    return providerRepository.instance(entry.providerInstanceId)?.isEnabled == true
}

/**
 * `senko-code`'s and `senko-machines`'s prompt lines: with Code's flag on, in every chat but a Code conversation (stored kind `code`, or one
 * known to own its shell), whose shell refuses both tools.
 */
internal val ChatViewModel.promptOffersSenkoCode: Boolean
    get() = com.usesenko.app.code.core.CodeFeature.isEnabled &&
        documentRef?.kind != com.usesenko.app.code.senko.CodeEditorHost.KIND && !isCodeConversationNow
