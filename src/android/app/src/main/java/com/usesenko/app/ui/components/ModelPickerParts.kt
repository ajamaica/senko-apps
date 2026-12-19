package com.usesenko.app.ui.components

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material.icons.outlined.KeyboardArrowUp
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ModelGroup
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.data.model.normalizeModalities
import com.usesenko.app.i18n.uppercaseForDisplay
import com.usesenko.app.ui.direction.withContentDirection
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * Shared pieces of Senko's model pickers (the chat/default-model picker in
 * ChatModelPickerSheet and the voice pickers in UnifiedModelPickerSheet): the
 * sheet frame, section cards, choice rows and the plain-language capability
 * line. Settings-page anatomy — uppercase section labels over 20dp
 * surfaceContainer cards, 60dp rows, ember accents, a 680dp content cap.
 */

/** Selection rules the pickers share; pure so they can be unit tested. */
internal object ModelPickerSelection {
    enum class EntryState { SELECTED, IN_USE, NONE }

    const val MANAGED_INSTANCE_ID = "senko-managed"
    const val MANAGED_DEFAULT_GROUP_ID = "senko-managed-default"
    const val FOLD_THRESHOLD = 6
    const val FOLDED_PREVIEW_LIMIT = 3
    private const val INTERNAL_CHOICE_PREFIX = "senko-choice-"
    private val managedMediaGroupIds = setOf("senko-managed-images", "senko-managed-voice")

    /**
     * Groups the chat picker offers: the default group (Recommended) first, then
     * the session's own group when it is a different one. Listing the session's
     * group is what keeps a group-bound chat's choice visible — its member rows
     * only say "in use", never "selected".
     */
    fun chatGroupIds(selectedGroupId: String?, defaultGroupId: String?): List<String> =
        listOfNotNull(defaultGroupId, selectedGroupId).distinct()

    /**
     * A model row is SELECTED when the chat is bound to that model directly, and
     * IN_USE when a group is bound and currently routes to it.
     */
    fun entryState(entryId: String, activeEntryId: String?, selectedGroupId: String?): EntryState = when {
        entryId != activeEntryId -> EntryState.NONE
        selectedGroupId == null -> EntryState.SELECTED
        else -> EntryState.IN_USE
    }

    /** True for internal single-model wrapper groups represented directly on their model row. */
    fun isSingleModelWrapperGroup(group: ModelGroup): Boolean =
        group.id.startsWith(INTERNAL_CHOICE_PREFIX) ||
            (group.id == MANAGED_DEFAULT_GROUP_ID && group.memberEntryIds.size <= 1)

    /** Collapses single-model wrapper groups to null so the underlying model row shows a direct checkmark. */
    fun effectiveGroupId(groupId: String?, groups: List<ModelGroup>): String? {
        if (groupId == null) return null
        if (groupId.startsWith(INTERNAL_CHOICE_PREFIX)) return null
        val group = groups.firstOrNull { it.id == groupId }
        return if (group != null && isSingleModelWrapperGroup(group)) null else groupId
    }

    /** Chat-usable groups shown in both Settings (Default model) and the Chat model picker. */
    fun isSelectableChatGroup(group: ModelGroup, excludedSlotIds: Set<String>): Boolean =
        !isSingleModelWrapperGroup(group) && group.id !in managedMediaGroupIds && group.id !in excludedSlotIds

    fun isChatCapable(entry: ModelEntry): Boolean {
        val outs = entry.model.outputModalities.normalizeModalities()
        return outs == null || "text" in outs
    }

    /** Consistent label for the default model across Settings → AI connection and the Chat title pill. */
    fun defaultDisplayName(defaultGroupId: String?, groups: List<ModelGroup>, entryName: (String) -> String?): String? {
        val group = defaultGroupId?.let { id -> groups.firstOrNull { it.id == id } } ?: return null
        if (group.id.startsWith(INTERNAL_CHOICE_PREFIX)) {
            group.memberEntryIds.firstOrNull()?.let(entryName)?.let { return it }
        }
        return group.name
    }

    /** Orders enabled providers consistently: Senko first, on-device second, then custom providers. */
    fun orderedInstances(instances: List<ProviderInstance>): List<ProviderInstance> =
        instances.filter { it.isEnabled }.sortedWith(
            compareBy<ProviderInstance> {
                when {
                    it.id == MANAGED_INSTANCE_ID -> 0
                    it.providerType == ProviderType.onDevice -> 1
                    else -> 2
                }
            }
        )

    /** Up to [FOLDED_PREVIEW_LIMIT] entries shown when a large provider catalog is folded, keeping [activeEntryId] visible. */
    fun previewEntries(entries: List<ModelEntry>, activeEntryId: String?): List<ModelEntry> {
        val base = entries.take(FOLDED_PREVIEW_LIMIT)
        val active = activeEntryId?.let { id -> entries.firstOrNull { it.id == id } } ?: return base
        if (base.any { it.id == active.id }) return base
        return listOf(active) + base.take((FOLDED_PREVIEW_LIMIT - 1).coerceAtLeast(0))
    }
}

/** A long-press action on a model row (also exposed to TalkBack). */
internal class ModelRowAction(val label: String, val onClick: () -> Unit)

/**
 * "Images · PDFs", or "Creates images" for a non-text model: what a model can
 * take in or make, in words. Null for a text-only model.
 */
@Composable
internal fun modelCapabilitySummary(model: LLMModel): String? {
    val ins = model.inputModalities.normalizeModalities().orEmpty()
    val outs = model.outputModalities.normalizeModalities().orEmpty()
    val makes = buildList {
        if ("image" in outs) add(stringResource(R.string.model_capability_creates_images))
        if ("audio" in outs) add(stringResource(R.string.model_capability_speaks))
        if ("video" in outs) add(stringResource(R.string.model_capability_creates_video))
    }
    // A model that makes images, speech or video is described by that alone.
    if (makes.isNotEmpty()) return makes.joinToString(" · ")
    val parts = buildList {
        if ("image" in ins) add(stringResource(R.string.model_capability_images))
        if ("audio" in ins) add(stringResource(R.string.model_capability_audio))
        if ("video" in ins) add(stringResource(R.string.model_capability_video))
        if ("pdf" in ins) add(stringResource(R.string.model_capability_pdfs))
    }
    return parts.takeIf { it.isNotEmpty() }?.joinToString(" · ")
}

/**
 * Bottom sheet with a centered title, Done, a search field and a list capped at
 * 680dp so the open Fold and tablets get a readable column.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ModelPickerSheetFrame(
    title: String,
    searchText: String,
    onSearchChange: (String) -> Unit,
    onDismiss: () -> Unit,
    content: LazyListScope.() -> Unit,
) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = MaterialTheme.colorScheme.background,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .fillMaxHeight(0.9f)
                .navigationBarsPadding()
                .wrapContentWidth(Alignment.CenterHorizontally)
                .widthIn(max = 680.dp),
        ) {
            SenkoNavigationBar(title = { Text(title) }, insetTop = false) {
                SenkoActionButton(stringResource(R.string.model_picker_done), Icons.Rounded.Check, onDismiss,
                    SenkoActionKind.Secondary, SenkoActionSize.Compact)
            }
            SenkoSearchField(searchText, onSearchChange, stringResource(R.string.model_picker_search_placeholder),
                Modifier.padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s4),
                trailing = if (searchText.isEmpty()) null else ({
                    SenkoIconButton(Icons.Rounded.Close, stringResource(R.string.model_picker_search_clear), { onSearchChange("") },
                        selected = null)
                }))
            LazyColumn(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f, fill = false),
                contentPadding = PaddingValues(bottom = 24.dp),
            ) {
                content()
            }
        }
    }
}

/** Uppercase label over a rounded surfaceContainer card, as on the settings pages. */
@Composable
internal fun ModelPickerSection(
    title: String?,
    modifier: Modifier = Modifier,
    trailing: (@Composable () -> Unit)? = null,
    footer: String? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    Column(modifier.fillMaxWidth().padding(top = 16.dp)) {
        if (title != null) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 32.dp)
                    .padding(start = 32.dp, end = 20.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    title.uppercaseForDisplay(),
                    style = MaterialTheme.typography.labelSmall,
                    fontWeight = FontWeight.Medium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.weight(1f),
                )
                trailing?.invoke()
            }
        }
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .clip(RoundedCornerShape(SenkoRadius.lg))
                .background(MaterialTheme.colorScheme.surfaceContainer),
            content = content,
        )
        if (footer != null) {
            Text(
                footer,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 32.dp, vertical = 6.dp),
            )
        }
    }
}

/** Inset hairline between rows in a section card. */
@Composable
internal fun ModelRowDivider(startInset: Dp = 16.dp) {
    Box(
        Modifier
            .fillMaxWidth()
            .padding(start = startInset, end = 16.dp)
            .heightIn(min = 0.5.dp, max = 0.5.dp)
            .background(MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f)),
    )
}

/**
 * One selectable model (or group) row. Tap selects; long-press opens [actions]
 * (test, copy id), which TalkBack also offers as custom actions. Selection is
 * an ember check and is announced through the radio-button role.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun ModelChoiceRow(
    title: String,
    subtitle: String?,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    icon: ImageVector? = null,
    /** Drawn instead of [icon]: the Senko mark marks what Senko recommends. */
    iconPainter: Painter? = null,
    indent: Dp = 0.dp,
    stateLabel: String? = null,
    actions: List<ModelRowAction> = emptyList(),
    trailing: (@Composable () -> Unit)? = null,
) {
    var menuOpen by remember { mutableStateOf(false) }
    Box(modifier) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .combinedClickable(
                    enabled = enabled,
                    onClick = onClick,
                    onLongClick = if (actions.isEmpty()) null else ({ menuOpen = true }),
                )
                .semantics(mergeDescendants = true) {
                    role = Role.RadioButton
                    this.selected = selected
                    if (stateLabel != null) stateDescription = stateLabel
                    if (actions.isNotEmpty()) {
                        customActions = actions.map { a -> CustomAccessibilityAction(a.label) { a.onClick(); true } }
                    }
                }
                .heightIn(min = 60.dp)
                .padding(start = 16.dp + indent, end = 12.dp, top = 10.dp, bottom = 10.dp)
                .alpha(if (enabled) 1f else 0.45f),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (icon != null || iconPainter != null) {
                val iconModifier = Modifier.size(22.dp)
                val tint = MaterialTheme.colorScheme.primary
                if (iconPainter != null) {
                    Icon(iconPainter, contentDescription = null, modifier = iconModifier, tint = tint)
                } else if (icon != null) {
                    Icon(icon, contentDescription = null, modifier = iconModifier, tint = tint)
                }
                Spacer(Modifier.width(14.dp))
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                // A model or group name: it reads in its own direction ("claude-3.5 sonnet" in an Arabic UI).
                Text(
                    title,
                    style = MaterialTheme.typography.bodyLarge.withContentDirection(),
                    color = MaterialTheme.colorScheme.onSurface,
                )
                // A subtitle that only repeats the name (a group named after its
                // model) adds nothing.
                val detail = listOfNotNull(stateLabel, subtitle?.takeIf { it != title })
                    .joinToString(" · ").ifEmpty { null }
                if (detail != null) {
                    Text(
                        detail,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
            trailing?.invoke()
            Box(Modifier.size(40.dp), contentAlignment = Alignment.Center) {
                if (selected) {
                    Icon(
                        Icons.Rounded.Check,
                        contentDescription = null,
                        modifier = Modifier.size(SenkoIconSize.large),
                        tint = MaterialTheme.colorScheme.primary,
                    )
                }
            }
        }
        SenkoMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }, minWidth = 112.dp) {
            actions.forEach { action ->
                SenkoMenuItem(
                    action.label,
                    onClick = {
                        menuOpen = false
                        action.onClick()
                    },
                )
            }
        }
    }
}

/** "Show N models" / collapse control at the end of a provider card. */
@Composable
internal fun ModelSectionToggleRow(label: String, expanded: Boolean, onClick: () -> Unit) {
    // A disclosure across the card's width: label at the start, chevron at the end.
    Box(Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s12, vertical = SenkoSpace.s4)) {
        SenkoActionButton(label, if (expanded) Icons.Outlined.KeyboardArrowUp else Icons.Outlined.KeyboardArrowDown, onClick,
            SenkoActionKind.Secondary, SenkoActionSize.Compact, arrangement = SenkoActionArrangement.Forward)
    }
}
