package com.usesenko.app.code.ui


import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoSheetScaffold
import com.usesenko.app.code.core.CodeRecent
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import androidx.compose.ui.graphics.vector.ImageVector
import kotlinx.coroutines.launch

/**
 * + › New project: a name, a line saying where it lives, and Create project. A refused name shows under the field
 * instead of closing the sheet. iOS twin: Code/UI/CodeNewSheet.swift.
 */
@Composable
// style: exception (Style composition: composes SenkoSheetScaffold with a SenkoField (CodeSheetField) and a SenkoActionButton; draws no control look of its own)
internal fun CodeNewDialog(create: suspend (String) -> CodeRecent, onCreated: (CodeRecent) -> Unit, onDismiss: () -> Unit) {
    var name by rememberSaveable { mutableStateOf("") }
    var problem by remember { mutableStateOf<Int?>(null) }
    var busy by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val focus = remember { FocusRequester() }
    val submit = submit@{
        if (busy || name.isEmpty()) return@submit
        busy = true
        scope.launch {
            runCatching { create(name) }
                .onSuccess { onDismiss(); onCreated(it) }
                .onFailure { problem = codeErrorString(it) }
            busy = false
        }
        Unit
    }
    SenkoSheetScaffold(stringResource(R.string.code_new_project), "code.create.close", onDismiss, footer = {
        CodePrimaryAction(stringResource(R.string.code_create_project), Icons.Outlined.Add, submit, "code.create.confirm",
            enabled = !busy && name.isNotEmpty())
    }) {
        CodeSheetField(stringResource(R.string.code_name), name, { name = it; problem = null }, "code.create.name",
            Modifier.focusRequester(focus), imeAction = ImeAction.Done, onImeAction = submit)
        val problemText = problem
        if (problemText != null) Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.testTag("code.create.problem")) {
            Icon(Icons.Outlined.WarningAmber, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.error)
            Spacer(Modifier.width(SenkoSpace.s6))
            Text(stringResource(problemText), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
        } else Text(stringResource(R.string.code_new_hint), style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
}

/** A labelled field (the mockups' `.field`): the Style field with Code's tag, its typed text in `bodyLarge` (monospace for
 *  paths and commands) and the keyboard's action. */
@Composable
// style: exception (Style composition: composes SenkoField with Code's tag, text face and keyboard action; draws no control look of its own)
internal fun CodeSheetField(label: String, value: String, onValueChange: (String) -> Unit, tag: String,
                            modifier: Modifier = Modifier, enabled: Boolean = true, monospace: Boolean = false,
                            keyboard: KeyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.None, autoCorrectEnabled = false),
                            imeAction: ImeAction = ImeAction.Next, onImeAction: () -> Unit = {}) {
    val base = MaterialTheme.typography.bodyLarge
    SenkoField(label, value, onValueChange, enabled = enabled, testTag = tag, modifier = modifier,
        textStyle = if (monospace) base.copy(fontFamily = com.usesenko.app.ui.terminal.JetBrainsMonoFontFamily) else base,
        keyboardOptions = keyboard.copy(imeAction = imeAction), keyboardActions = KeyboardActions(onAny = { onImeAction() }))
}

/** A full-width primary action with its icon and label. */
@Composable
internal fun CodePrimaryAction(label: String, icon: ImageVector, onClick: () -> Unit, tag: String, enabled: Boolean = true) =
    SenkoActionButton(label, icon, onClick, enabled = enabled, fillWidth = true, modifier = Modifier.fillMaxWidth().testTag(tag))

/** A full-width secondary action with its icon and label. */
@Composable
internal fun CodeSecondaryAction(label: String, icon: ImageVector, onClick: () -> Unit, tag: String, enabled: Boolean = true) =
    SenkoActionButton(label, icon, onClick, kind = SenkoActionKind.Secondary, enabled = enabled, fillWidth = true,
        modifier = Modifier.fillMaxWidth().testTag(tag))

/** A secondary action at its own width, with its icon and label: empty-state and row actions. */
@Composable
internal fun CodeOutlinedAction(label: String, icon: ImageVector, onClick: () -> Unit, tag: String, enabled: Boolean = true) =
    SenkoActionButton(label, icon, onClick, kind = SenkoActionKind.Secondary, enabled = enabled, modifier = Modifier.testTag(tag))
