package com.usesenko.app.ui.chat

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.RadioButtonUnchecked
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoSearchField
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.data.repository.SkillRepository
import com.usesenko.app.ui.settings.SkillRowItem

@Composable
fun SessionSkillsSheet(sessionId: String, skillRepository: SkillRepository, onDismiss: () -> Unit) {
    val skills by skillRepository.skills.collectAsState()
    var query by rememberSaveable(sessionId) { mutableStateOf("") }
    var revision by remember(sessionId, skillRepository) { mutableIntStateOf(0) }
    val selection = remember(sessionId, skillRepository) {
        ChatSkillSelection(
            rows = { skillRepository.skills.value.map { ChatSkillChoice(it.id, it.name, it.description, it.isSenkoManaged) } },
            read = { skillRepository.isEnabledForSession(it, sessionId) },
            write = { id, enabled -> skillRepository.setSessionOverride(sessionId = sessionId, skillId = id, enabled = enabled) },
        )
    }
    val rows = remember(skills, query, revision, selection) { selection.visible(query) }
    val byID = remember(skills) { skills.associateBy { it.id } }
    LaunchedEffect(skillRepository, sessionId) { skillRepository.reloadFromDisk() }
    StandardChatSheet(
        title = stringResource(R.string.session_skills_title),
        onDismiss = onDismiss,
        leadingAction = {
            if (rows.isNotEmpty()) {
                val allEnabled = selection.allEnabled(rows)
                SenkoActionButton(
                    label = stringResource(if (allEnabled) R.string.session_skills_disable_all else R.string.session_skills_enable_all),
                    icon = if (allEnabled) Icons.Outlined.CheckCircle else Icons.Outlined.RadioButtonUnchecked,
                    onClick = { selection.apply(rows, !allEnabled); revision++ },
                    kind = SenkoActionKind.Secondary,
                    size = SenkoActionSize.Compact,
                    modifier = Modifier.padding(bottom = SenkoSpace.s8).testTag("chat.skills.bulk"),
                )
            }
        },
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            SenkoSearchField(query, { query = it }, stringResource(R.string.skills_search_placeholder),
                Modifier.padding(horizontal = SenkoSpace.s20).testTag("chat.skills.search"))
            LazyColumn(modifier = Modifier.weight(1f)) {
                if (rows.isEmpty()) {
                    item {
                        val none = selection.visible("").isEmpty()
                        SenkoSectionEmpty(
                            title = if (none) stringResource(R.string.session_skills_empty_title) else stringResource(R.string.skills_search_no_match, query),
                            message = if (none) stringResource(R.string.session_skills_empty_subtitle) else null,
                        )
                    }
                }
                items(rows, key = { it.id }) { row ->
                    val skill = byID[row.id]
                    if (skill != null) SkillRowItem(name = row.name, description = row.description, importSource = skill.importSource,
                        isEnabled = selection.enabled(row.id), onToggle = { selection.apply(listOf(row), it); revision++ })
                }
                item { Text(stringResource(R.string.session_skills_footer), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(20.dp)) }
            }
        }
    }
}
