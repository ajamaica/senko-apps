package com.usesenko.app.ui.settings

import com.usesenko.app.ui.components.senkoDisclosure
import com.usesenko.app.ui.settings.kit.SettingsMetrics
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.settings.kit.SettingsReveal
import com.usesenko.app.ui.components.SenkoDisclosureChevron
import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoIconButton
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material.icons.outlined.KeyboardArrowUp
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.provider.thinking.ThinkingRule
import com.usesenko.app.provider.thinking.ThinkingWireFormat
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Check

internal data class ThinkingRulesSnapshot(
    val custom: List<ThinkingRule> = emptyList(),
    val builtIns: List<ThinkingRule> = emptyList(),
    val sample: String? = null,
    val readFailed: Boolean = false,
)

/** A provider's custom rules, its collapsed built-ins, Add rule, and which rule its first model hits. */
@Composable
fun ThinkingRulesSection(instance: ProviderInstance, providerRepository: ProviderRepository) {
    if (!instance.supportsCustomThinkingRules) {
        SettingsGroup(header = stringResource(R.string.thinking_rules_section)) {
            SettingsItem(
                icon = Icons.Outlined.Info,
                title = stringResource(R.string.thinking_rules_official_protocol_notice),
            )
        }
        return
    }

    val context = LocalContext.current
    fun load() = ThinkingRulesSnapshot(providerRepository.thinkingRulesForSettings(instance.id),
        providerRepository.builtInThinkingRulesForDisplay(instance.id), providerRepository.firstModelId(instance.id))
    var snapshot by remember(instance) {
        mutableStateOf(runCatching { load() }.getOrElse { ThinkingRulesSnapshot(readFailed = true) })
    }
    fun reload() {
        snapshot = snapshot.reloaded(::load)
    }
    var defaultsExpanded by remember(instance.id) { mutableStateOf(false) }
    var editorRequest by remember(instance.id) { mutableStateOf<ThinkingRuleEditorRequest?>(null) }
    // The rule (id and label) whose Delete was tapped; it is deleted only when the question is confirmed.
    var ruleToDelete by remember(instance.id) { mutableStateOf<Pair<String, String>?>(null) }
    val customRules = snapshot.custom
    val builtIns = snapshot.builtIns
    fun mutate(action: () -> Unit) {
        snapshot = snapshot.afterMutation(action, ::load)
    }
    fun move(from: Int, to: Int) {
        if (to !in customRules.indices || customRules[from].id.isBlank() || customRules[to].id.isBlank()) return
        val order = customRules.map { it.id }.toMutableList()
        order.add(to, order.removeAt(from))
        mutate { providerRepository.reorderThinkingRules(instance.id, order) }
    }

    SettingsGroup(
        header = stringResource(R.string.thinking_rules_section),
        footer = stringResource(R.string.thinking_rules_footer),
    ) {
        if (snapshot.readFailed) {
            SettingsItem(icon = Icons.Outlined.Info, title = stringResource(R.string.retry), onClick = ::reload)
            if (customRules.isEmpty() && builtIns.isEmpty()) return@SettingsGroup
        }
        customRules.forEachIndexed { idx, rule ->
            val ruleId = actionableRuleId(rule, snapshot.readFailed)
            key(rule.id.ifEmpty { "invalid-$idx" }) {
                ThinkingRuleRow(
                rule = rule,
                locked = false,
                onClick = ruleId?.let { id -> { editorRequest = ThinkingRuleEditorRequest(id, rule, false) } },
                onMoveUp = if (idx > 0 && ruleId != null) ({ move(idx, idx - 1) }) else null,
                onMoveDown = if (idx < customRules.lastIndex && ruleId != null) ({ move(idx, idx + 1) }) else null,
                onDelete = if (ruleId != null) {
                    { ruleToDelete = ruleId to rule.label }
                } else {
                    null
                },
                )
            }
        }

        SettingsItem(
            icon = Icons.Outlined.Lock,
            title = stringResource(R.string.thinking_rules_default_rules_count, builtIns.size),
            onClick = { defaultsExpanded = !defaultsExpanded },
            modifier = Modifier.senkoDisclosure(defaultsExpanded) { defaultsExpanded = !defaultsExpanded },
            trailing = {
                SenkoDisclosureChevron(defaultsExpanded, size = SenkoIconSize.large)
            },
            onClickLabel = stringResource(if (defaultsExpanded) R.string.hide else R.string.show),
        )
        SettingsReveal(defaultsExpanded, dividerStart = SettingsMetrics.LabelInsetWithIcon) {
            builtIns.forEach { rule ->
                ThinkingRuleRow(
                    rule = rule,
                    locked = true,
                    // A built-in seeds a new custom rule (duplicate to override).
                    onClick = {
                        editorRequest = ThinkingRuleEditorRequest(
                            existingId = null,
                            seed = rule.copy(kind = ThinkingRule.Kind.CUSTOM, label = context.getString(R.string.thinking_rules_copy_name, rule.label)),
                            isNew = true,
                        )
                    },
                )
            }
        }

        SettingsItem(
            icon = Icons.Outlined.Add,
            title = stringResource(R.string.thinking_rules_add_rule),
            titleColor = MaterialTheme.colorScheme.primary,
            onClick = {
                editorRequest = ThinkingRuleEditorRequest(
                    existingId = null,
                    isNew = true,
                    seed = ThinkingRule(
                        kind = ThinkingRule.Kind.CUSTOM,
                        scope = ThinkingRule.Scope.AllModels,
                        label = "",
                        wireFormat = ThinkingWireFormat.ReasoningEffort(null),
                    ),
                )
            },
        )
    }

    // Trace line: which rule the provider's first model would hit.
    val hit = snapshot.sample?.let { resolveHitDescription(customRules, builtIns, it) }
    if (hit != null) {
        Text(
            hit,
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.primary,
            modifier = Modifier.padding(start = 20.dp, end = 20.dp, top = 4.dp),
        )
    }

    ruleToDelete?.let { (ruleId, label) ->
        SenkoDialog(
            title = stringResource(R.string.thinking_rules_delete_confirm_title,
                label.ifBlank { stringResource(R.string.thinking_rules_unnamed) }),
            text = stringResource(R.string.thinking_rules_delete_confirm_text),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = { ruleToDelete = null }),
                SenkoDialogAction(stringResource(R.string.common_delete), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = {
                    ruleToDelete = null
                    mutate { providerRepository.deleteThinkingRule(instance.id, ruleId) }
                }),
            ),
            onDismiss = { ruleToDelete = null },
        )
    }

    // The editor is a Dialog with its own window, hoisted here rather than in a row.
    editorRequest?.let { request ->
        ThinkingRuleEditor(
            request,
            onDismiss = { editorRequest = null },
            onSave = { draft ->
                val saved = commitThinkingRule(draft, { providerRepository.thinkingRulesForSettings(instance.id) },
                    { rule, id -> providerRepository.saveThinkingRule(instance.id, rule, id) })
                // Also after a failure: the list may be stale, and a failed read must show Retry.
                reload()
                saved
            },
        )
    }
}

internal fun ThinkingRulesSnapshot.reloaded(load: () -> ThinkingRulesSnapshot): ThinkingRulesSnapshot =
    runCatching(load).getOrElse { copy(readFailed = true) }

/**
 * The list after [action]. Delete and move read the rules before they write, so
 * a failure means this list can no longer be trusted: its rows stop acting and
 * Retry appears.
 */
internal fun ThinkingRulesSnapshot.afterMutation(
    action: () -> Unit,
    load: () -> ThinkingRulesSnapshot,
): ThinkingRulesSnapshot = if (runCatching(action).isSuccess) reloaded(load) else copy(readFailed = true)

/** A rule's id while its row may act on it: not after a failed read, when the list may be out of date. */
internal fun actionableRuleId(rule: ThinkingRule, readFailed: Boolean): String? =
    rule.id.takeIf { it.isNotBlank() && !readFailed }

/**
 * One rule: name, scope and wire format. Built-ins carry a lock; custom rules
 * get move up, move down and delete buttons.
 */
@Composable
private fun ThinkingRuleRow(
    rule: ThinkingRule,
    locked: Boolean,
    onClick: (() -> Unit)?,
    onMoveUp: (() -> Unit)? = null,
    onMoveDown: (() -> Unit)? = null,
    onDelete: (() -> Unit)? = null,
) {
    val hasActions = onMoveUp != null || onMoveDown != null || onDelete != null
    SettingsItem(
        icon = if (locked) Icons.Outlined.Lock else null,
        iconTint = MaterialTheme.colorScheme.onSurfaceVariant,
        title = rule.label.ifEmpty { stringResource(R.string.thinking_rules_unnamed) },
        userContent = true,
        subtitle = ruleScopeSummary(rule) + " · " + wireFormatSummary(rule.wireFormat),
        onClick = onClick,
        trailing = if (!hasActions) null else {
            {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    RuleAction(onMoveUp, Icons.Outlined.KeyboardArrowUp, R.string.thinking_rules_move_up)
                    RuleAction(onMoveDown, Icons.Outlined.KeyboardArrowDown, R.string.thinking_rules_move_down)
                    RuleAction(onDelete, Icons.Outlined.Delete, R.string.common_delete, destructive = true)
                }
            }
        },
    )
}

@Composable
private fun RuleAction(action: (() -> Unit)?, icon: ImageVector, label: Int, destructive: Boolean = false) {
    if (action != null) SenkoIconButton(icon, stringResource(label), action, selected = null, tone = if (destructive) SenkoIconTone.Error else SenkoIconTone.Ember)
}
