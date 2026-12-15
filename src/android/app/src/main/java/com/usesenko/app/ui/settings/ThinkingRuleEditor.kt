package com.usesenko.app.ui.settings

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ArrowDropDown
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.provider.thinking.ThinkingResolveContext
import com.usesenko.app.provider.thinking.ThinkingRule
import com.usesenko.app.provider.thinking.ThinkingWireFormat
import com.usesenko.app.ui.settings.kit.RowSwitch
import com.usesenko.app.provider.thinking.ThinkingRequestPolicy
import org.json.JSONObject
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.components.SenkoMenuItem

/** What the editor opens with: a non-null [existingId] edits that rule, null creates one from [seed]. */
data class ThinkingRuleEditorRequest(val existingId: String?, val seed: ThinkingRule, val isNew: Boolean)

/** Edits or creates one rule, with a live preview of what it sends. */
@Composable
fun ThinkingRuleEditor(
    request: ThinkingRuleEditorRequest,
    onDismiss: () -> Unit,
    onSave: (ThinkingRuleDraft) -> Boolean,
) {
    var draft by remember(request) { mutableStateOf(ThinkingRuleDraft(request)) }
    var failed by remember(request) { mutableStateOf(false) }
    var closed by remember(request) { mutableStateOf(false) }
    fun close() {
        if (!closed) { closed = true; onDismiss() }
    }
    val choice = draft.choice
    SenkoDialog(
        title = stringResource(if (request.isNew) R.string.thinking_rules_new_rule else R.string.thinking_rules_edit_rule),
        text = null,
        actions = listOf(
            SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = ::close),
            SenkoDialogAction(stringResource(R.string.common_save), Icons.Outlined.Check, SenkoActionKind.Primary, enabled = draft.isValid && !closed, onClick = {
                if (draft.isValid && !closed) {
                    val saved = runCatching { onSave(draft) }.getOrDefault(false)
                    if (saved) close() else failed = true
                }
            }),
        ),
        onDismiss = ::close,
    ) {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                SenkoField(label = stringResource(R.string.thinking_rules_rule_name), value = draft.label, onValueChange = { draft = draft.copy(label = it) }, modifier = Modifier.fillMaxWidth())
                DialogSwitchRow(stringResource(R.string.thinking_rules_all_models), draft.allModels) { draft = draft.copy(allModels = it) }
                if (!draft.allModels) {
                    SenkoField(label = stringResource(R.string.thinking_rules_model_pattern), value = draft.pattern, onValueChange = { draft = draft.copy(pattern = it) }, modifier = Modifier.fillMaxWidth())
                    HintText(stringResource(R.string.thinking_rules_glob_hint))
                }
                EditorLabel(stringResource(R.string.thinking_rules_what_to_send), Modifier.padding(top = 8.dp))
                FormatPicker(choice) { draft = draft.replaceFormat(it) }
                if (choice != null) HintText(stringResource(choice.explanationRes))
                when (choice) {
                    FormatChoice.BOOLEAN_TOGGLE, FormatChoice.EXTRA_BODY_TOGGLE, FormatChoice.CUSTOM_PATH -> {
                        SenkoField(
                            label = stringResource(if (choice == FormatChoice.CUSTOM_PATH) R.string.thinking_rules_dotted_path else R.string.thinking_rules_field_path),
                            value = draft.path, onValueChange = { draft = draft.copy(path = it, pathEdited = true) }, modifier = Modifier.fillMaxWidth(),
                        )
                        if (choice == FormatChoice.CUSTOM_PATH) {
                            SenkoField(label = stringResource(R.string.thinking_rules_value_at_high), value = draft.highValue, onValueChange = { draft = draft.copy(highValue = it) }, modifier = Modifier.fillMaxWidth())
                        }
                    }
                    else -> Unit
                }
                if (choice == FormatChoice.REASONING_EFFORT || choice == FormatChoice.REASONING_EFFORT_NESTED || choice == FormatChoice.CUSTOM_PATH) {
                    DialogSwitchRow(stringResource(R.string.thinking_rules_send_off_value), draft.sendOffValue) {
                        draft = draft.copy(sendOffValue = it, offEdited = true)
                    }
                    if (draft.sendOffValue) SenkoField(
                        label = stringResource(R.string.thinking_rules_off_value), value = draft.offValue,
                        onValueChange = { draft = draft.copy(offValue = it, offEdited = true) }, modifier = Modifier.fillMaxWidth(),
                    )
                }
                EditorLabel(stringResource(R.string.thinking_rules_request_preview), Modifier.padding(top = 8.dp))
                Text(previewJson(draft.saveValue), style = MaterialTheme.typography.bodySmall, fontFamily = FontFamily.Monospace,
                    color = MaterialTheme.colorScheme.onSurface,
                    modifier = Modifier.fillMaxWidth().heightIn(max = 160.dp).verticalScroll(rememberScrollState()))
                if (failed) Text(stringResource(R.string.soul_save_error_generic), color = MaterialTheme.colorScheme.error)
            }
    }
}

/** The wire-format menu: a secondary action naming the current choice. */
@Composable
private fun FormatPicker(choice: FormatChoice?, onChoose: (FormatChoice) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        SenkoActionButton(stringResource(choice?.titleRes ?: R.string.thinking_rules_what_to_send), Icons.Outlined.ArrowDropDown,
            { open = true }, kind = SenkoActionKind.Secondary)
        SenkoMenu(expanded = open, onDismissRequest = { open = false }) {
            FormatChoice.entries.forEach { c ->
                SenkoMenuItem(
                    stringResource(c.titleRes),
                    onClick = {
                        onChoose(c)
                        open = false
                    },
                )
            }
        }
    }
}

/** A labelled on/off choice; the whole 48dp row toggles. */
@Composable
private fun DialogSwitchRow(label: String, checked: Boolean, onCheckedChange: (Boolean) -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .toggleable(value = checked, role = Role.Switch, onValueChange = onCheckedChange),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
        Spacer(Modifier.width(12.dp))
        RowSwitch(checked = checked, onCheckedChange = null)
    }
}


@Composable
private fun EditorLabel(text: String, modifier: Modifier = Modifier) {
    Text(
        text,
        modifier = modifier,
        style = MaterialTheme.typography.labelMedium,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
}

@Composable
private fun HintText(text: String) {
    Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

/** The wire formats offered in the menu, in menu order. Gemini and Anthropic formats are not offered. */
enum class FormatChoice(val titleRes: Int, val explanationRes: Int) {
    OMIT(R.string.thinking_fmt_omit_title, R.string.thinking_fmt_omit_desc),
    REASONING_EFFORT(R.string.thinking_fmt_effort_title, R.string.thinking_fmt_effort_desc),
    REASONING_EFFORT_NESTED(R.string.thinking_fmt_effort_nested_title, R.string.thinking_fmt_effort_nested_desc),
    BOOLEAN_TOGGLE(R.string.thinking_fmt_bool_title, R.string.thinking_fmt_bool_desc),
    EXTRA_BODY_TOGGLE(R.string.thinking_fmt_extrabody_title, R.string.thinking_fmt_extrabody_desc),
    DEEPSEEK_SIBLING(R.string.thinking_fmt_deepseek_title, R.string.thinking_fmt_deepseek_desc),
    QWEN_DUAL(R.string.thinking_fmt_qwen_title, R.string.thinking_fmt_qwen_desc),
    CUSTOM_PATH(R.string.thinking_fmt_custom_title, R.string.thinking_fmt_custom_desc),
    ;

    companion object {
        fun from(fmt: ThinkingWireFormat?): FormatChoice? = when (fmt) {
            ThinkingWireFormat.OmitEverything -> OMIT
            is ThinkingWireFormat.ReasoningEffort -> REASONING_EFFORT
            is ThinkingWireFormat.ReasoningEffortNested -> REASONING_EFFORT_NESTED
            is ThinkingWireFormat.BooleanToggle -> BOOLEAN_TOGGLE
            is ThinkingWireFormat.ExtraBodyToggle -> EXTRA_BODY_TOGGLE
            ThinkingWireFormat.DeepSeekSibling -> DEEPSEEK_SIBLING
            ThinkingWireFormat.QwenDual -> QWEN_DUAL
            is ThinkingWireFormat.CustomPath -> CUSTOM_PATH
            else -> null
        }
    }
}

/** Stands in for the model when a rule's scope doesn't name one. It matches no vendor family. */
private const val PREVIEW_MODEL_ID = "sample-model"

/**
 * The request [rule] is previewed against: High effort on a plain endpoint that
 * reasons, for a model the rule applies to. A scoped rule gets its own pattern
 * with each star filled in, so the preview is of a model it matches.
 */
internal fun thinkingPreviewContext(rule: ThinkingRule): ThinkingResolveContext {
    val scope = rule.scope
    return ThinkingResolveContext(
        modelId = if (scope is ThinkingRule.Scope.ModelPattern) scope.pattern.replace("*", "x") else PREVIEW_MODEL_ID,
        supportsReasoning = true,
        declaredEffortValues = null,
        level = ThinkingLevel.HIGH,
        maxTokens = 4096,
        isOpenRouter = false,
        usesUnifiedReasoningEffort = false,
        isMistral = false,
        isDashScope = false,
        offEffort = null,
    )
}

/**
 * The JSON [rule] would send, 2-space indented. Empty when it sends no thinking
 * key, null when the format can't be previewed. Reads and writes no shared state.
 */
internal fun thinkingPreviewBody(rule: ThinkingRule): String? = try {
    val format = rule.wireFormat ?: ThinkingWireFormat.ReasoningEffort(null)
    val body = JSONObject()
    ThinkingRequestPolicy.openAI(format, thinkingPreviewContext(rule)).applyTo(body)
    if (body.length() == 0) "" else body.toString(2)
} catch (_: Exception) {
    null
}

@Composable
private fun previewJson(rule: ThinkingRule): String {
    val body = thinkingPreviewBody(rule)
    return when {
        body == null -> stringResource(R.string.thinking_rules_preview_unavailable)
        body.isEmpty() -> stringResource(R.string.thinking_rules_preview_no_key)
        else -> body
    }
}

/** Looks up a string with its format arguments; screens pass resources, tests a stand-in. */
internal typealias RuleText = (id: Int, args: List<Any>) -> String

@Composable
private fun ruleText(): RuleText {
    val context = LocalContext.current
    return { id, args -> context.getString(id, *args.toTypedArray()) }
}

@Composable
fun ruleScopeSummary(rule: ThinkingRule): String = when (val scope = rule.scope) {
    is ThinkingRule.Scope.AllModels -> stringResource(R.string.thinking_rules_all_models)
    is ThinkingRule.Scope.ModelPattern -> scope.pattern
}

/** A rule row's subtitle. API tokens stay literal; only the words around them are translated. */
@Composable
fun wireFormatSummary(fmt: ThinkingWireFormat?): String = wireFormatSummary(fmt, ruleText())

internal fun wireFormatSummary(fmt: ThinkingWireFormat?, text: RuleText): String {
    fun withOff(token: String, off: String?) =
        if (off == null) token else text(R.string.thinking_summary_with_off, listOf(token, off))
    fun pathKind(kind: Int, path: String) = text(kind, emptyList()) + " · " + path
    return when (fmt) {
        null -> text(R.string.thinking_summary_no_preference, emptyList())
        ThinkingWireFormat.OmitEverything -> text(R.string.thinking_summary_nothing_sent, emptyList())
        is ThinkingWireFormat.ReasoningEffort -> withOff("reasoning_effort", fmt.offValue)
        is ThinkingWireFormat.ReasoningEffortNested -> withOff("reasoning.effort", fmt.offValue)
        ThinkingWireFormat.DeepSeekSibling -> "thinking + reasoning_effort"
        ThinkingWireFormat.QwenDual -> "enable_thinking + budget"
        is ThinkingWireFormat.AnthropicThinking -> text(R.string.thinking_summary_anthropic, emptyList())
        is ThinkingWireFormat.GeminiBudget -> "thinkingBudget ≥ ${fmt.floor}"
        ThinkingWireFormat.GeminiThinkingLevel -> "thinkingLevel"
        is ThinkingWireFormat.BooleanToggle -> pathKind(R.string.thinking_fmt_bool_title, fmt.path)
        is ThinkingWireFormat.ExtraBodyToggle -> pathKind(R.string.thinking_fmt_extrabody_title, fmt.path)
        is ThinkingWireFormat.CustomPath -> pathKind(R.string.thinking_fmt_custom_title, fmt.path)
    }
}

/** Which rule [sampleModelId] hits: custom rules are tried first, then built-ins. */
@Composable
fun resolveHitDescription(custom: List<ThinkingRule>, builtIns: List<ThinkingRule>, sampleModelId: String): String? =
    resolveHitDescription(custom, builtIns, sampleModelId, ruleText())

internal fun resolveHitDescription(
    custom: List<ThinkingRule>,
    builtIns: List<ThinkingRule>,
    sampleModelId: String,
    text: RuleText,
): String? {
    val rules = custom + builtIns
    val index = rules.indexOfFirst { it.scope.matches(sampleModelId) }
    if (index < 0) return null
    return text(R.string.thinking_rules_hit, listOf(sampleModelId, index + 1, rules[index].label))
}

private fun formatOffValue(format: ThinkingWireFormat?): String? = when (format) {
    is ThinkingWireFormat.ReasoningEffort -> format.offValue
    is ThinkingWireFormat.ReasoningEffortNested -> format.offValue
    is ThinkingWireFormat.CustomPath -> format.offValue
    else -> null
}

private fun formatPath(format: ThinkingWireFormat?): String = when (format) {
    is ThinkingWireFormat.BooleanToggle -> format.path
    is ThinkingWireFormat.ExtraBodyToggle -> format.path
    is ThinkingWireFormat.CustomPath -> format.path
    else -> ""
}

private fun formatHigh(format: ThinkingWireFormat?) =
    (format as? ThinkingWireFormat.CustomPath)?.values?.get(ThinkingLevel.HIGH) ?: ""

/** Retains the complete seed and immutable opening record, with only form edits overlaid. */
data class ThinkingRuleDraft(
    val request: ThinkingRuleEditorRequest,
    val label: String = request.seed.label,
    val allModels: Boolean = request.seed.scope is ThinkingRule.Scope.AllModels,
    val pattern: String = (request.seed.scope as? ThinkingRule.Scope.ModelPattern)?.pattern ?: "",
    val baseFormat: ThinkingWireFormat? = request.seed.wireFormat,
    val formatReplaced: Boolean = false,
    val path: String = formatPath(baseFormat),
    val highValue: String = formatHigh(baseFormat),
    val offValue: String = formatOffValue(baseFormat) ?: "",
    val sendOffValue: Boolean = formatOffValue(baseFormat) != null,
    val pathEdited: Boolean = false,
    val offEdited: Boolean = false,
) {
    val opening: ThinkingRule get() = request.seed
    val choice: FormatChoice? get() = FormatChoice.from(baseFormat)
    private val pathChanged get() = pathEdited || path != formatPath(baseFormat)
    private val highChanged get() = highValue != formatHigh(baseFormat)
    private val offChanged get() = offEdited || offValue != (formatOffValue(baseFormat) ?: "") || sendOffValue != (formatOffValue(baseFormat) != null)
    private val rawScope get() = if (allModels) ThinkingRule.Scope.AllModels else ThinkingRule.Scope.ModelPattern(pattern)
    private val editedScope get() = if (allModels) ThinkingRule.Scope.AllModels else ThinkingRule.Scope.ModelPattern(pattern.trim())
    val format: ThinkingWireFormat? get() = patchedFormat(baseFormat)

    fun replaceFormat(choice: FormatChoice): ThinkingRuleDraft {
        val replacement = when (choice) {
            FormatChoice.OMIT -> ThinkingWireFormat.OmitEverything
            FormatChoice.REASONING_EFFORT -> ThinkingWireFormat.ReasoningEffort(null)
            FormatChoice.REASONING_EFFORT_NESTED -> ThinkingWireFormat.ReasoningEffortNested(null)
            FormatChoice.BOOLEAN_TOGGLE -> ThinkingWireFormat.BooleanToggle("thinking")
            FormatChoice.EXTRA_BODY_TOGGLE -> ThinkingWireFormat.ExtraBodyToggle("thinking.enabled")
            FormatChoice.DEEPSEEK_SIBLING -> ThinkingWireFormat.DeepSeekSibling
            FormatChoice.QWEN_DUAL -> ThinkingWireFormat.QwenDual
            FormatChoice.CUSTOM_PATH -> ThinkingWireFormat.CustomPath("", emptyMap(), null)
        }
        return copy(baseFormat = replacement, formatReplaced = true, path = formatPath(replacement),
            highValue = formatHigh(replacement), offValue = formatOffValue(replacement) ?: "",
            sendOffValue = formatOffValue(replacement) != null, pathEdited = false, offEdited = false)
    }

    private fun patchedFormat(latest: ThinkingWireFormat?): ThinkingWireFormat? {
        val off = if (sendOffValue) offValue.ifBlank { null } else null
        return when (latest) {
            is ThinkingWireFormat.ReasoningEffort -> latest.copy(offValue = if (offChanged) off else latest.offValue)
            is ThinkingWireFormat.ReasoningEffortNested -> latest.copy(offValue = if (offChanged) off else latest.offValue)
            is ThinkingWireFormat.BooleanToggle -> latest.copy(path = if (pathChanged) path.ifBlank { "thinking" } else latest.path)
            is ThinkingWireFormat.ExtraBodyToggle -> latest.copy(path = if (pathChanged) path.ifBlank { "thinking.enabled" } else latest.path)
            is ThinkingWireFormat.CustomPath -> latest.copy(path = if (pathChanged) path else latest.path,
                values = if (!highChanged) latest.values else latest.values.toMutableMap().apply {
                    if (highValue.isBlank()) remove(ThinkingLevel.HIGH) else put(ThinkingLevel.HIGH, highValue)
                }, offValue = if (offChanged) off else latest.offValue)
            else -> latest
        }
    }

    val saveValue: ThinkingRule get() = opening.copy(
        kind = if (request.existingId == null) ThinkingRule.Kind.CUSTOM else opening.kind,
        id = request.existingId ?: "",
        label = if (label != opening.label) label.trim() else label,
        scope = if (rawScope != opening.scope) editedScope else opening.scope,
        wireFormat = format,
    )
    val isValid: Boolean get() = valid(saveValue)

    fun patching(latest: ThinkingRule): ThinkingRule? {
        if (latest.id != request.existingId || !latest.isEditable) return null
        val mergedFormat = if (formatReplaced) format else if (pathChanged || offChanged || highChanged) {
            if (FormatChoice.from(latest.wireFormat) != FormatChoice.from(opening.wireFormat)) return null
            patchedFormat(latest.wireFormat)
        } else latest.wireFormat
        return latest.copy(label = if (label != opening.label) label.trim() else latest.label,
            scope = if (rawScope != opening.scope) editedScope else latest.scope, wireFormat = mergedFormat)
    }

    companion object {
        fun valid(rule: ThinkingRule): Boolean {
            val scope = rule.scope
            val format = rule.wireFormat
            return rule.label.isNotBlank() && (scope !is ThinkingRule.Scope.ModelPattern || scope.pattern.isNotBlank()) &&
                (format !is ThinkingWireFormat.CustomPath || format.path.isNotBlank())
        }
    }
}

fun commitThinkingRule(draft: ThinkingRuleDraft, read: () -> List<ThinkingRule>, write: (ThinkingRule, String?) -> Unit): Boolean =
    try {
        val id = draft.request.existingId
        if (!draft.isValid || id?.isBlank() == true) false else {
            val rules = read()
            val value = if (id == null) draft.saveValue else rules.firstOrNull { it.id == id }?.let(draft::patching)
            if (value == null || !ThinkingRuleDraft.valid(value)) false else { write(value, id); true }
        }
    } catch (_: Exception) { false }
