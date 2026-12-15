package com.usesenko.app.ui.settings

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ChatBubble
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Inventory2
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material3.Switch
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import com.usesenko.app.data.repository.SkillRepository
import com.usesenko.app.ui.settings.kit.SettingsItem

@Composable
fun SkillRowItem(name: String, description: String, importSource: SkillRepository.ImportSource,
                 isEnabled: Boolean, onToggle: (Boolean) -> Unit, onClick: (() -> Unit)? = null) {
    SettingsItem(userContent = true, title = name, subtitle = stripMarkdown(description).takeIf { it.isNotEmpty() },
        icon = skillSourceIcon(importSource), onClick = onClick ?: { onToggle(!isEnabled) }, showChevron = onClick != null,
        trailing = { Switch(checked = isEnabled, onCheckedChange = onToggle, modifier = Modifier.semantics { contentDescription = name }) })
}

/** Icon for where a skill came from. */
fun skillSourceIcon(source: SkillRepository.ImportSource): ImageVector = when (source) {
    SkillRepository.ImportSource.URL -> Icons.Outlined.Link
    SkillRepository.ImportSource.FILE -> Icons.Outlined.Description
    SkillRepository.ImportSource.BUNDLED -> Icons.Outlined.Inventory2
    SkillRepository.ImportSource.SESSION -> Icons.Outlined.ChatBubble
}

internal fun stripMarkdown(text: String): String {
    return text
        .replace(Regex("```[\\s\\S]*?```"), "")
        .replace(Regex("`([^`]+)`"), "$1")
        .replace(Regex("!?\\[([^\\]]+)\\]\\([^)]+\\)"), "$1")
        .replace(Regex("^#+ ", RegexOption.MULTILINE), "")
        .replace(Regex("^> ", RegexOption.MULTILINE), "")
        .replace(Regex("\\*\\*([^*]+)\\*\\*"), "$1")
        .replace(Regex("__([^_]+)__"), "$1")
        .replace(Regex("\\*([^*]+)\\*"), "$1")
        .replace(Regex("_([^_]+)_"), "$1")
        .replace(Regex("\\s+"), " ")
        .trim()
        .take(120)
}
