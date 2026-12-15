package com.usesenko.app.ui.components

import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.RadioButtonUnchecked
import androidx.compose.material.icons.outlined.Bolt
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.MutableState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.R
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.SystemVoiceEntries
import com.usesenko.app.ui.theme.SenkoIconSize

/** A caller-owned selection surface; each visible model is its own lazy item. */
fun LazyListScope.modelEntryPickerItems(
    instances: List<ProviderInstance>,
    availableEntries: List<ModelEntry>,
    selectedIds: Set<String>,
    onToggleSelection: (String) -> Unit,
    searchQuery: MutableState<String>,
    collapsedInstanceIds: MutableState<Set<String>>,
    @StringRes emptyTextRes: Int,
    @StringRes emptySearchTextRes: Int,
    @StringRes searchPlaceholderRes: Int,
    @StringRes clearContentDescriptionRes: Int,
    onQuickTest: ((ModelEntry) -> Unit)? = null,
    modalityFilter: PickerModalityFilter? = null,
    excludeIds: Set<String> = emptySet(),
    systemProviderLabel: String = "System",
) {
    val sections = modelEntrySections(instances, availableEntries, searchQuery.value,
        collapsedInstanceIds.value, modalityFilter, excludeIds, systemProviderLabel)
    item(key = "model-picker:search", contentType = "search") {
        PickerSearch(searchQuery.value, { searchQuery.value = it }, searchPlaceholderRes, clearContentDescriptionRes)
    }
    sections.forEach { section ->
        providerItems(section, selectedIds, onToggleSelection, onQuickTest) {
            val previous = collapsedInstanceIds.value
            val id = section.provider.id
            collapsedInstanceIds.value = if (section.collapsed) previous - id else previous + id
        }
    }
    if (sections.isEmpty()) item(key = "model-picker:empty", contentType = "empty") {
        Text(stringResource(if (searchQuery.value.isBlank()) emptyTextRes else emptySearchTextRes),
            modifier = Modifier.padding(16.dp), color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

private fun LazyListScope.providerItems(
    section: ModelEntrySection,
    selectedIds: Set<String>,
    onToggleSelection: (String) -> Unit,
    onQuickTest: ((ModelEntry) -> Unit)?,
    onToggleCollapsed: () -> Unit,
) {
    val provider = section.provider
    item(key = "model-picker:provider:${provider.id}", contentType = "provider") {
        ProviderDisclosure(section, onToggleCollapsed)
    }
    val shown = if (section.collapsed) section.choices.take(1) else section.choices
    shown.forEachIndexed { index, entry ->
        item(key = "model-picker:entry:${entry.id}", contentType = "model") {
            PickerChoice(entry, selected = entry.id in selectedIds, color = providerDotColor(provider.providerType),
                first = index == 0, last = index == shown.lastIndex,
                count = section.choices.size.takeIf { section.collapsed },
                onToggle = { onToggleSelection(entry.id) },
                onTest = onQuickTest?.takeUnless { section.collapsed || SystemVoiceEntries.isSystemEntryId(entry.id) }
                    ?.let { test -> { test(entry) } })
        }
    }
}

@Composable
private fun PickerSearch(value: String, change: (String) -> Unit, @StringRes hint: Int, @StringRes clear: Int) {
    SenkoSearchField(value, change, stringResource(hint),
        Modifier.padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s8), testTag = "model-picker:search",
        trailing = if (value.isEmpty()) null else ({
            SenkoIconButton(Icons.Default.Close, stringResource(clear), { change("") }, selected = null)
        }))
}

@Composable
private fun ProviderDisclosure(section: ModelEntrySection, toggle: () -> Unit) {
    val action = stringResource(if (section.collapsed) R.string.group_expand else R.string.group_collapse)
    Column(Modifier.padding(start = 20.dp, end = 16.dp, top = 8.dp)) {
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
            .testTag("model-picker:provider:${section.provider.id}")
            .clickable(role = Role.Button, onClickLabel = action, onClick = toggle),
            verticalAlignment = Alignment.CenterVertically) {
            Text(section.provider.label.ifEmpty { section.provider.providerType.displayName },
                modifier = Modifier.weight(1f), style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurfaceVariant)
            // The old 20 glyph's frame keeps the header's height (its touch area); the glyph is the control token inside it.
            Box(Modifier.padding(12.dp).size(20.dp), contentAlignment = Alignment.Center) {
                Icon(if (section.collapsed) Icons.Default.KeyboardArrowDown else Icons.Default.KeyboardArrowUp,
                    contentDescription = null, modifier = Modifier.size(SenkoIconSize.control))
            }
        }
        HorizontalDivider(thickness = 0.5.dp, color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.35f))
    }
}

@Composable
private fun PickerChoice(
    entry: ModelEntry, selected: Boolean, color: Color, first: Boolean, last: Boolean,
    count: Int?, onToggle: () -> Unit, onTest: (() -> Unit)?,
) {
    val top = if (first) SenkoRadius.md else SenkoRadius.none
    val bottom = if (last) SenkoRadius.md else SenkoRadius.none
    val shape = RoundedCornerShape(topStart = top, topEnd = top, bottomStart = bottom, bottomEnd = bottom)
    Column(Modifier.padding(horizontal = 16.dp).clip(shape).background(MaterialTheme.colorScheme.surfaceContainer)) {
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).testTag("model-picker:entry:${entry.id}")
            .toggleable(value = selected, role = Role.Checkbox, onValueChange = { onToggle() })
            .padding(horizontal = 16.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Icon(if (selected) Icons.Default.CheckCircle else Icons.Default.RadioButtonUnchecked,
                contentDescription = null, modifier = Modifier.size(SenkoIconSize.control),
                tint = if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.3f))
            Box(Modifier.size(6.dp).background(color, CircleShape))
            ChoiceDetails(entry, showMeta = count == null, Modifier.weight(1f))
            if (count != null) Text(pluralStringResource(R.plurals.model_picker_models_count, count, count),
                style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            if (onTest != null) SenkoIconButton(Icons.Outlined.Bolt, stringResource(R.string.quicktest_button), onTest,
                selected = null, modifier = Modifier.testTag("model-picker:test:${entry.id}"))
        }
        if (!last) HorizontalDivider(modifier = Modifier.padding(start = 52.dp, end = 16.dp),
            color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.3f))
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ChoiceDetails(entry: ModelEntry, showMeta: Boolean, modifier: Modifier) {
    Column(modifier) {
        Text(entry.model.displayName, style = MaterialTheme.typography.bodyMedium)
        if (showMeta) FlowRow(horizontalArrangement = Arrangement.spacedBy(4.dp),
            itemVerticalAlignment = Alignment.CenterVertically) {
            Text(entry.model.id, style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.5f))
            modalityBadges(entry.model).forEach { ModalityBadge(it) }
        }
    }
}

@Composable
private fun ModalityBadge(badge: String) {
    Text(text = badge, maxLines = 1, softWrap = false,
        style = SenkoType.micro,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.clip(RoundedCornerShape(SenkoRadius.xs))
            .background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.08f))
            .padding(horizontal = 4.dp, vertical = 1.dp))
}

private val pickerProviderColors = mapOf(
    ProviderType.openAI to 0xFF4CAF50, ProviderType.openAIResponses to 0xFF4CAF50,
    ProviderType.anthropic to 0xFFAB47BC, ProviderType.gemini to 0xFF42A5F5,
    ProviderType.openRouter to 0xFF00BCD4, ProviderType.xAI to 0xFFFF7043, ProviderType.kimiCode to 0xFF5C6BC0,
)

fun providerDotColor(providerType: ProviderType?): Color = Color(pickerProviderColors[providerType] ?: 0xFF8E8E93)
