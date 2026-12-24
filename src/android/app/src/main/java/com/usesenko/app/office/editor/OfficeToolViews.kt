package com.usesenko.app.office.editor

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ArrowDropDown
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.office.docs.editor.DocsEditorTool
import com.usesenko.app.office.docs.editor.DocsToolForm
import com.usesenko.app.office.docs.editor.DocsToolGroup
import com.usesenko.app.office.docs.editor.DocsToolTitle
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTone
import com.usesenko.app.ui.components.SenkoToolRow
import com.usesenko.app.ui.theme.SenkoType
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset

/** A tool's or a field's name in the user's language (or the document's own text). */
@Composable
internal fun DocsToolTitle.text(): String = text ?: if (arg != null) stringResource(res, arg) else stringResource(res)

internal fun toolTag(id: String) = "office.tool.$id"

/**
 * One tool of the ribbon's row or the format sheet's list (DocsTools): its icon and name on a tile. A switch shows
 * tinted while on; a menu opens its entries (the current one ticked); a form asks the screen for its dialog.
 * iOS mirror: OfficeToolCell.
 */
// style: exception (Style composition: composes SenkoToolRow, SenkoMenu and SenkoMenuItem; draws no control look of its own)
@OptIn(ExperimentalComposeUiApi::class)
@Composable
internal fun OfficeToolCell(tool: DocsEditorTool, model: OfficeEditorModel, ribbon: Boolean, modifier: Modifier = Modifier) {
    var open by remember { mutableStateOf(false) }
    val enabled = model.canRun(tool)
    val state = tool.on?.let { stringResource(if (it) R.string.office_toggle_on else R.string.office_toggle_off) }
    Box(modifier) {
        SenkoToolRow(
            tool.icon, tool.title.text(), { if (tool.menu.isNotEmpty()) open = true else model.run(tool) },
            Modifier.testTag(toolTag(tool.id)).semantics { if (state != null) stateDescription = state },
            enabled = enabled, compact = ribbon, highlight = tool.on == true,
            trailing = if (tool.menu.isEmpty()) null else ({ Icon(Icons.Outlined.ArrowDropDown, null, tint = MaterialTheme.colorScheme.onSurfaceVariant) }),
        )
        if (tool.menu.isNotEmpty()) {
            // The menu is a window of its own: its tags are exposed there too.
            SenkoMenu(open && enabled, { open = false }, modifier = Modifier.semantics { testTagsAsResourceId = true }, minWidth = MENU_MIN_WIDTH) {
                for (entry in tool.menu) {
                    SenkoMenuItem(
                        entry.title.text(), { open = false; model.run(entry) }, Modifier.hand().testTag(toolTag(entry.id)), icon = entry.icon,
                        enabled = model.canRun(entry), tone = if (entry.destructive) SenkoMenuTone.Destructive else SenkoMenuTone.Default,
                        selected = entry.on,
                    )
                }
            }
        }
    }
}

/**
 * The format sheet's More tab (phones): the contextual tools first, then Review, Layout and View, each a titled list.
 * iOS mirror: OfficeToolSections.
 */
@Composable
internal fun OfficeToolSections(model: OfficeEditorModel) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (model.contextTitle != 0) ToolSection(model, model.contextTitle, DocsToolGroup.CONTEXT)
        ToolSection(model, R.string.office_tool_review, DocsToolGroup.REVIEW)
        ToolSection(model, R.string.office_tool_layout, DocsToolGroup.LAYOUT)
        ToolSection(model, R.string.office_tool_view, DocsToolGroup.VIEW)
    }
}

@Composable
private fun ToolSection(model: OfficeEditorModel, title: Int, group: DocsToolGroup) {
    val tools = model.tools(group)
    if (tools.isEmpty()) return
    Text(stringResource(title), color = OfficeChrome.ink, style = SenkoType.emphasis(SenkoType.body),
        modifier = Modifier.padding(top = 8.dp).testTag("office.tools.${group.name.lowercase()}"))
    for (tool in tools) OfficeToolCell(tool, model, ribbon = false)
}

/**
 * A tool's form (a chart's title or data, a diagram's items, a form field's name and choices, a date): its fields,
 * Cancel and Done. Done keeps it up, with the form's own message, when what was typed can't be used. A date alone is
 * the date picker. iOS mirror: OfficeToolFormSheet.
 */
// style: exception (Style composition: composes SenkoDialog, SenkoField and SenkoToolRow; the date is Material's own date picker dialog, which has no Senko twin)
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun OfficeToolFormDialog(form: DocsToolForm, onDismiss: () -> Unit, submit: (Map<String, String>) -> Boolean) {
    val date = form.fields.singleOrNull()?.takeIf { it.kind == DocsToolForm.Kind.DATE }
    if (date != null) {
        val start = runCatching { LocalDate.parse(date.value) }.getOrNull() ?: LocalDate.now()
        val state = rememberDatePickerState(initialSelectedDateMillis = start.atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli())
        DatePickerDialog(
            onDismissRequest = onDismiss,
            // A dialog is a window of its own: its tags are exposed there too.
            modifier = Modifier.semantics { testTagsAsResourceId = true },
            confirmButton = {
                SenkoActionButton(stringResource(R.string.office_done), Icons.Outlined.Check, {
                    val day = state.selectedDateMillis?.let { Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate() } ?: start
                    if (submit(mapOf(date.key to day.toString()))) onDismiss()
                }, kind = SenkoActionKind.Primary, size = SenkoActionSize.Compact, modifier = Modifier.testTag("office.form.done"))
            },
            dismissButton = {
                SenkoActionButton(stringResource(R.string.office_cancel), Icons.Outlined.Close, onDismiss, kind = SenkoActionKind.Secondary,
                    size = SenkoActionSize.Compact, modifier = Modifier.testTag("office.form.cancel"))
            },
        ) { DatePicker(state, showModeToggle = false) }
        return
    }
    val defaults = form.fields.associate { it.key to if (it.valueRes != 0) stringResource(it.valueRes) else it.value }
    val values = remember(form) { mutableStateMapOf<String, String>().apply { putAll(defaults) } }
    var refused by remember(form) { mutableStateOf(false) }
    SenkoDialog(
        form.title.text(), if (refused && form.problem != 0) stringResource(form.problem) else null,
        listOf(
            SenkoDialogAction(stringResource(R.string.office_cancel), Icons.Outlined.Close, tag = "office.form.cancel", onClick = onDismiss),
            SenkoDialogAction(stringResource(R.string.office_done), Icons.Outlined.Check, SenkoActionKind.Primary, tag = "office.form.done") {
                if (submit(values.toMap())) onDismiss() else refused = true
            },
        ),
        onDismiss = onDismiss,
        modifier = Modifier.semantics { testTagsAsResourceId = true },
    ) {
        Column(Modifier.heightIn(max = 360.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            for (field in form.fields) {
                val label = field.label.text()
                when (field.kind) {
                    DocsToolForm.Kind.CHOICE -> {
                        Text(label, color = OfficeChrome.secondary, style = SenkoType.caption)
                        for (choice in field.choices) {
                            SenkoToolRow(null, choice.title.text(), { values[field.key] = choice.value },
                                Modifier.testTag("office.form.${field.key}.${choice.value}"), compact = false, minHeight = 44.dp,
                                selected = values[field.key] == choice.value, highlight = values[field.key] == choice.value)
                        }
                    }
                    else -> SenkoField(label, values[field.key].orEmpty(), { values[field.key] = it },
                        singleLine = field.kind == DocsToolForm.Kind.TEXT, minLines = if (field.kind == DocsToolForm.Kind.LINES) 4 else 1,
                        supportingText = if (field.hint != 0) stringResource(field.hint) else null, testTag = "office.form.${field.key}")
                }
            }
        }
    }
}
