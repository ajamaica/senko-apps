package com.usesenko.app.code.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.components.SenkoSearchField
import com.usesenko.app.ui.components.SenkoChipRole
import com.usesenko.app.ui.components.SenkoChip
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.code.core.CodeSearchError
import com.usesenko.app.ui.terminal.JetBrainsMonoFontFamily

/** A search error under its fields: a bad pattern, a bad file filter, or a search that failed. */
@Composable
internal fun CodeSearchErrorLine(error: CodeSearchError, tag: String) {
    val text = when (error) {
        CodeSearchError.BAD_PATTERN -> stringResource(R.string.code_search_bad_regex)
        CodeSearchError.BAD_FILTER -> stringResource(R.string.code_search_bad_filter)
        CodeSearchError.FAILED -> stringResource(R.string.code_search_failed)
    }
    Row(Modifier.testTag(tag), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Icon(Icons.Outlined.WarningAmber, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.error)
        Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
    }
}

/** A compact action beside a field (Replace, All): icon and label, 48 dp tall (a secondary Style action). */
@Composable
internal fun CodeCompactAction(label: String, icon: ImageVector, tag: String, enabled: Boolean = true, description: String? = null,
                               onClick: () -> Unit) {
    SenkoActionButton(label, icon, onClick, kind = SenkoActionKind.Secondary, enabled = enabled, singleLine = true,
        modifier = Modifier.testTag(tag).let { m -> description?.let { d -> m.semantics { contentDescription = d } } ?: m })
}

/** An option as a switch chip with its label (Match case, Whole word, Regex, Files): raised with an ember glyph when on. */
@Composable
internal fun CodeOptionToggle(label: String, icon: ImageVector, checked: Boolean, tag: String, onChange: (Boolean) -> Unit) {
    SenkoChip(label, icon, selected = checked, onClick = { onChange(!checked) }, modifier = Modifier.testTag(tag), role = SenkoChipRole.Switch,
        emberIcon = checked, singleLine = true)
}

/**
 * The find and search fields: monospaced, 48 dp, an ember border while focused. Only committed text reaches [onChange]:
 * an IME composition stays in the field until it is committed, so a half-converted query or replacement never reaches
 * the engine. Enter / Shift+Enter and Escape are the field's own ([onReturn], [onEscape]); every other shortcut leaves
 * it for the workspace's keys (Ctrl+F again, Ctrl+P…). A new [focusRequest] puts the keys in it.
 */
@Composable
// style: exception (Style composition: composes SenkoSearchField's committed-text form with Code's keys and monospaced face; draws no control look of its own)
internal fun CodeSearchField(placeholder: String, text: String, onChange: (String) -> Unit, tag: String, modifier: Modifier = Modifier,
                             focusRequest: Int = 0, icon: ImageVector? = null, onReturn: (shift: Boolean) -> Unit = {},
                             onEscape: () -> Unit = {}, dismissOnReturn: Boolean = false,
                             trailing: @Composable RowScope.() -> Unit = {}) {
    val keyboard = LocalSoftwareKeyboardController.current
    // Return also puts the keyboard away when asked (project search: the results show).
    val returned = { shift: Boolean -> onReturn(shift); if (dismissOnReturn) keyboard?.hide() }
    var value by remember { mutableStateOf(TextFieldValue(text, TextRange(text.length))) }
    if (value.composition == null && value.text != text) value = TextFieldValue(text, TextRange(text.length))
    val requester = remember { FocusRequester() }
    LaunchedEffect(focusRequest) { if (focusRequest > 0) runCatching { requester.requestFocus() } }
    SenkoSearchField(value, { next ->
        value = next
        // Only committed text: a composition still open stays here.
        if (next.composition == null) onChange(next.text)
    }, placeholder, modifier, trailing = {
        // What the caller adds (the find count) at the field's end, inside its side padding.
        Row(Modifier.padding(start = SenkoSpace.s8, end = SenkoSpace.s14), verticalAlignment = Alignment.CenterVertically, content = trailing)
    }, testTag = tag, icon = icon,
        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.None, autoCorrectEnabled = false, imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions(onAny = { returned(false) }),
        fieldModifier = Modifier.focusRequester(requester).onPreviewKeyEvent { event ->
            if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
            when (event.key) {
                Key.Enter, Key.NumPadEnter -> { returned(event.isShiftPressed); true }
                Key.Escape -> { onEscape(); true }
                else -> false
            }
        },
        textStyle = SenkoType.body.copy(fontFamily = JetBrainsMonoFontFamily))
}
