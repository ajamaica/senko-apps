package com.usesenko.app.code.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.automirrored.outlined.KeyboardTab
import androidx.compose.material.icons.automirrored.outlined.Redo
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.ArrowDownward
import androidx.compose.material.icons.outlined.ArrowUpward
import androidx.compose.material.icons.outlined.KeyboardHide
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.SubdirectoryArrowRight
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.code.core.CodeBarKey
import com.usesenko.app.code.core.CodeKeyboardBarLayout
import com.usesenko.app.ui.components.SenkoMenuItem

/**
 * The keyboard bar above the software keyboard (the workspace's last row; its `imePadding` lifts it over the keyboard):
 * the keys of src/shared/code/ui/keyboard-bar.json this phase shows, in its order, scrolling sideways, with Hide keyboard
 * pinned at the end. Every key is an icon with a content description (bracket and punctuation glyphs are Code's own
 * drawables, never text), 48 dp square, tag `code.keys.<id>`. A key runs through [CodeCommands.run]; one that can't run
 * now (Find until Task 10, edits on a read-only tab) is disabled. The workspace leaves it out while a hardware keyboard
 * is attached. The bar keeps its left-to-right order in right-to-left layouts (brackets are code and arrows are physical
 * directions), and the arrows' glyphs keep their direction, as their action does. iOS twin: Code/UI/CodeKeyboardBar.swift.
 */
@Composable
fun CodeKeyboardBar(commands: CodeCommands, onHideKeyboard: () -> Unit, modifier: Modifier = Modifier) {
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) { BarRow(commands, onHideKeyboard, modifier) }
}

@Composable
private fun BarRow(commands: CodeCommands, onHideKeyboard: () -> Unit, modifier: Modifier) {
    val keys = remember(commands) { CodeKeyboardBarLayout.shown(commands.bar) }
    val line = MaterialTheme.colorScheme.outlineVariant
    Row(
        modifier.fillMaxWidth().height(56.dp).background(MaterialTheme.colorScheme.background)
            .drawBehind { drawLine(line, Offset(0f, 0f), Offset(size.width, 0f), 1.dp.toPx()) }
            .testTag("code.keys"),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Row(Modifier.weight(1f).horizontalScroll(rememberScrollState()).padding(start = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            for (key in keys) {
                if (key.divider) BarDivider()
                if (key.command == com.usesenko.app.code.core.CodeCommandID.GO_TO_DEFINITION) DefinitionKey(commands, key)
                else BarKey(barIcon(key), stringResource(barLabel(key)), "code.keys.${key.id}", enabled = commands.canRun(key.command)) { commands.run(key.command) }
            }
        }
        BarDivider()
        BarKey(rememberVectorPainter(Icons.Outlined.KeyboardHide), stringResource(R.string.code_key_hide_keyboard), "code.keys.hideKeyboard",
            enabled = true, onClick = onHideKeyboard)
    }
}

@Composable
private fun BarKey(icon: Painter, label: String, tag: String, enabled: Boolean, onClick: () -> Unit) {
    // The Style toolbar icon in its 48 dp key; the glyph is Code's own drawable, so it takes the drawn-glyph form.
    SenkoIconButton(label, onClick, selected = null, enabled = enabled, modifier = Modifier.testTag(tag)) {
        Icon(icon, null, Modifier.size(SenkoIconSize.control))
    }
}

/**
 * Go to definition's key: a tap goes to the definition; a long press shows Go back and Go forward (this window's history),
 * which are also the key's accessibility actions.
 */
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
private fun DefinitionKey(commands: CodeCommands, key: CodeBarKey) {
    var menu by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    val label = stringResource(barLabel(key))
    val backLabel = stringResource(R.string.code_cmd_navigate_back)
    val forwardLabel = stringResource(R.string.code_cmd_navigate_forward)
    val enabled = commands.canRun(key.command)
    val back = com.usesenko.app.code.core.CodeCommandID.NAVIGATE_BACK
    val forward = com.usesenko.app.code.core.CodeCommandID.NAVIGATE_FORWARD
    Box {
        Box(Modifier.size(48.dp)
            .combinedClickable(enabled = enabled, onClick = { commands.run(key.command) }, onLongClick = { menu = true })
            .semantics {
                contentDescription = label
                role = androidx.compose.ui.semantics.Role.Button
                if (!enabled) disabled()
                customActions = listOf(
                    androidx.compose.ui.semantics.CustomAccessibilityAction(backLabel) { commands.run(back); true },
                    androidx.compose.ui.semantics.CustomAccessibilityAction(forwardLabel) { commands.run(forward); true },
                )
            }
            .testTag("code.keys.${key.id}"), contentAlignment = Alignment.Center) {
            Icon(barIcon(key), null, Modifier.size(SenkoIconSize.control),
                tint = if (enabled) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurface.copy(alpha = SenkoOpacity.disabled))
        }
        SenkoMenu(menu, { menu = false }, Modifier.semantics { testTagsAsResourceId = true }) {
            SenkoMenuItem(
                backLabel,
                onClick = { menu = false; commands.run(back) },
                modifier = Modifier.testTag("code.keys.${key.id}.navigateBack"),
                icon = Icons.AutoMirrored.Outlined.ArrowBack,
                enabled = commands.canRun(back),
            )
            SenkoMenuItem(
                forwardLabel,
                onClick = { menu = false; commands.run(forward) },
                modifier = Modifier.testTag("code.keys.${key.id}.navigateForward"),
                icon = Icons.AutoMirrored.Outlined.ArrowForward,
                enabled = commands.canRun(forward),
            )
        }
    }
}

@Composable
private fun BarDivider() {
    Box(Modifier.padding(horizontal = 4.dp).width(1.dp).height(24.dp).background(MaterialTheme.colorScheme.outlineVariant))
}

/** A key's label: its command's title. */
private fun barLabel(key: CodeBarKey): Int = CodeKeys.title(key.command)

/** The key's glyph by its keyboard-bar.json `android` name: Code's own drawable (`ic_code_*`) or a Material icon. */
@Composable
internal fun barIcon(key: CodeBarKey): Painter = when (key.android) {
    "ic_code_brace_open" -> painterResource(R.drawable.ic_code_brace_open)
    "ic_code_brace_close" -> painterResource(R.drawable.ic_code_brace_close)
    "ic_code_paren_open" -> painterResource(R.drawable.ic_code_paren_open)
    "ic_code_paren_close" -> painterResource(R.drawable.ic_code_paren_close)
    "ic_code_bracket_open" -> painterResource(R.drawable.ic_code_bracket_open)
    "ic_code_bracket_close" -> painterResource(R.drawable.ic_code_bracket_close)
    "ic_code_quote" -> painterResource(R.drawable.ic_code_quote)
    "ic_code_semicolon" -> painterResource(R.drawable.ic_code_semicolon)
    else -> rememberVectorPainter(barVector(key.android))
}

/** The Material icons keyboard-bar.json names. */
internal fun barVector(name: String): ImageVector = when (name) {
    "KeyboardTab" -> Icons.AutoMirrored.Outlined.KeyboardTab
    "ArrowBack" -> Icons.AutoMirrored.Outlined.ArrowBack
    "ArrowForward" -> Icons.AutoMirrored.Outlined.ArrowForward
    "ArrowUpward" -> Icons.Outlined.ArrowUpward
    "ArrowDownward" -> Icons.Outlined.ArrowDownward
    "Undo" -> Icons.AutoMirrored.Outlined.Undo
    "Redo" -> Icons.AutoMirrored.Outlined.Redo
    "Search" -> Icons.Outlined.Search
    "SubdirectoryArrowRight" -> Icons.Outlined.SubdirectoryArrowRight
    "Info" -> Icons.Outlined.Info
    else -> Icons.Outlined.Search.also { android.util.Log.w("CodeKeyboardBar", "no icon named $name") }
}
