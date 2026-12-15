package com.usesenko.app.ui.chat

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Build
import androidx.compose.material.icons.outlined.Extension
import com.usesenko.app.R
import com.usesenko.app.ui.chat.core.SlashCatalog
import com.usesenko.app.ui.chat.core.SlashMenuMachine
import com.usesenko.app.ui.chat.core.SlashMenuState

// Glue between the composer's "/" menu flows and the pure SlashMenuMachine /
// SlashCatalog. The command dispatcher (executeSlashCommand) lives in
// ChatSlashCommands.kt.

/** The menu's current state, read from the ViewModel's flows. */
private val ChatViewModel.slashState: SlashMenuState
    get() = SlashMenuState(
        visible = _showSlashMenu.value,
        filter = _slashFilter.value,
        highlighted = _slashMenuSelectedIndex.value,
        savedOriginal = savedInputBeforeSlash,
    )

/** Publish [state] back to the flows (unchanged values do not re-emit). */
private fun ChatViewModel.publish(state: SlashMenuState) {
    savedInputBeforeSlash = state.savedOriginal
    _slashFilter.value = state.filter
    _showSlashMenu.value = state.visible
    _slashMenuSelectedIndex.value = state.highlighted
}

/**
 * Rows of the "/" menu for the current filter: the built-ins with
 * live, localized subtitles, then every skill and MCP server enabled for THIS
 * session (a per-session override beats the global toggle), each list sorted
 * case-insensitively.
 */
internal fun ChatViewModel.filteredSlashCommands(): List<SlashCommand> =
    SlashCatalog.narrow(builtInSlashRows() + skillSlashRows() + serverSlashRows(), _slashFilter.value) { it.title }

private fun ChatViewModel.builtInSlashRows(): List<SlashCommand> = availableSlashCommands.map { command ->
    val subtitle = when (command.id) {
        "clear" -> context.getString(R.string.slash_clear_subtitle)
        "compact" -> context.getString(R.string.slash_compact_subtitle)
        "memory" -> context.getString(
            if (_memoryEnabled.value) R.string.slash_memory_writes_on else R.string.slash_memory_writes_off,
        )
        "thinking" -> if (currentModelSupportsReasoning) {
            context.getString(R.string.slash_thinking_subtitle, _thinkingLevel.value.localizedName(context))
        } else {
            context.getString(R.string.slash_thinking_unsupported)
        }
        else -> return@map command
    }
    command.copy(subtitle = subtitle)
}

private fun ChatViewModel.skillSlashRows(): List<SlashCommand> {
    val repo = skillRepository ?: return emptyList()
    val session = activeSessionId
    val enabled = repo.userSkills.filter { repo.isEnabledForSession(it.id, session) }
    return SlashCatalog.orderSkills(enabled) { it.name }.map { skill ->
        val source = SlashCatalog.SkillSource(skill.id, skill.name, skill.description, skill.version)
        SlashCommand(
            id = SlashCatalog.SKILL_ID_PREFIX + skill.id,
            icon = Icons.Outlined.Extension,
            title = skill.name,
            subtitle = SlashCatalog.skillSubtitle(source) { version ->
                context.getString(R.string.slash_skill_version_subtitle, version)
            },
            isSkill = true,
        )
    }
}

private fun ChatViewModel.serverSlashRows(): List<SlashCommand> {
    val repo = mcpRepository ?: return emptyList()
    val session = activeSessionId
    val enabled = repo.servers.value.filter { !it.isSenkoManaged && repo.isEnabledForSession(it.id, session) }
    return SlashCatalog.orderServers(enabled) { it.id }.map { server ->
        SlashCommand(
            id = SlashCatalog.MCP_ID_PREFIX + server.id,
            icon = Icons.Outlined.Build,
            title = server.id,
            subtitle = SlashCatalog.mcpSubtitle(SlashCatalog.McpSource(server.id, server.note, server.transportSummary)),
            isMcp = true,
        )
    }
}

/** Recompute the menu after the composer text changed (iOS updateSlashMenuState). */
internal fun ChatViewModel.updateSlashMenuState(text: String) {
    publish(SlashMenuMachine.onTextChanged(slashState, text))
}

/**
 * The "/" button was tapped. Returns the composer's new text: "/" for an
 * empty composer, `/ <text>` over existing text (which is saved for restore),
 * or the text itself when it already starts with a slash.
 */
internal fun ChatViewModel.showSlashMenuOverInput(currentInput: String): String {
    val step = SlashMenuMachine.openFromButton(slashState, currentInput)
    publish(step.state)
    step.caret?.let { _pendingCaret.value = it }
    return step.composer
}

/**
 * Close the menu without choosing. Returns what the composer should show:
 * the saved original (opened over text), "" (the input was the slash query),
 * or the input unchanged.
 */
internal fun ChatViewModel.dismissSlashMenu(currentInput: String): String {
    val step = SlashMenuMachine.dismiss(slashState, currentInput)
    publish(step.state)
    step.caret?.let { _pendingCaret.value = it }
    return step.composer
}

/**
 * The composer was sent: close the menu and forget the saved original so the
 * sent text cannot reappear in the cleared composer. Safe to call always.
 */
internal fun ChatViewModel.endSlashSessionForSend() {
    publish(SlashMenuMachine.endForSend(slashState))
}

internal fun ChatViewModel.slashMenuSetSelectedIndex(index: Int) {
    _slashMenuSelectedIndex.value = index
}
