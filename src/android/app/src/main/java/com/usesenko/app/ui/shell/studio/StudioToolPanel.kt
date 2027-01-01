package com.usesenko.app.ui.shell.studio

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.SubcomposeLayout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoSpace

/** What a command's settings end with, in place of Close. */
class StudioPanelApply(val enabled: Boolean, val apply: () -> Unit)

/**
 * What the studio shell's tool panel shows: a tool's options, or with [command] one command's settings, which end with
 * Cancel and Apply. [accessory] follows the title. [contentScrolls]: the content is a list that scrolls itself. [back] leads
 * to the page before this one. [close] is Close for a tool and Cancel for a command.
 */
class StudioPanel(
    val id: String,
    val title: String,
    val room: StudioPanelRoom,
    val close: () -> Unit,
    val command: StudioPanelApply? = null,
    val contentScrolls: Boolean = false,
    val back: (() -> Unit)? = null,
    val accessory: (@Composable () -> Unit)? = null,
    val content: @Composable () -> Unit,
)

/**
 * The studio shell's tool panel (docs/design/senko-style.md, "Studio app shell", zone 7), in place over the tool strip: a
 * pinned header over the app's content, which scrolls, as tall as they are up to the room it is given. Where the header
 * would leave less than a control row, the title leads the scrolling content and only the buttons stay pinned. Back closes
 * it, unless a sheet is over it ([closesOnBack]). iOS twin: SenkoShell/Studio/StudioToolPanel.swift.
 */
@Composable
internal fun StudioToolPanel(panel: StudioPanel, modifier: Modifier = Modifier, closesOnBack: Boolean = true) {
    val colors = MaterialTheme.colorScheme
    BackHandler(closesOnBack) { (panel.back ?: panel.close)() }
    BoxWithConstraints(modifier.fillMaxWidth().background(colors.surfaceContainer).semantics { paneTitle = panel.title }.testTag(panel.id)) {
        var header by remember(panel.id) { mutableIntStateOf(0) }
        val row = with(LocalDensity.current) { SenkoControl.hitArea.roundToPx() }
        val titleScrolls = !panel.contentScrolls && header > 0 && constraints.maxHeight - header < row
        Column {
            HorizontalDivider(thickness = SenkoBorder.regular, color = colors.outlineVariant)
            Box(Modifier.onSizeChanged { if (!titleScrolls) header = it.height }.padding(start = SenkoSpace.s16, end = SenkoSpace.s8).padding(vertical = SenkoSpace.s4)) {
                StudioPanelHeader(panel, headed = !titleScrolls)
            }
            val body = Modifier.weight(1f, fill = false).fillMaxWidth()
            if (panel.contentScrolls) Box(body) { panel.content() }
            // Each tool starts at its top.
            else key(panel.id) {
                Column(body.verticalScroll(rememberScrollState()).padding(bottom = SenkoSpace.s8)) {
                    if (titleScrolls) Box(Modifier.padding(horizontal = SenkoSpace.s16).padding(bottom = SenkoSpace.s8)) { Heading(panel) }
                    panel.content()
                }
            }
        }
    }
}

/**
 * A panel's header: Back on a page the tool opened, the title and the accessory at the reading start, then Close, or Cancel
 * and Apply for a command. The shell's panel has it on top; where the panel's content is in the inspector, the app puts it
 * there. A long title costs Cancel its word first, then Apply its own (TalkBack still says them); only when two icons don't
 * fit beside it are the buttons on a row of their own.
 */
@Composable
fun StudioPanelHeader(panel: StudioPanel, modifier: Modifier = Modifier, headed: Boolean = true) {
    Row(modifier.fillMaxWidth().heightIn(min = SenkoControl.hitArea), verticalAlignment = Alignment.CenterVertically) {
        panel.back?.let {
            SenkoIconButton(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.back), it, tone = SenkoIconTone.Ink,
                modifier = Modifier.testTag("studio.panel.back"))
        }
        val command = panel.command
        if (command == null) {
            Box(Modifier.weight(1f)) { if (headed) Heading(panel) }
            SenkoCloseButton(panel.close, Modifier.testTag("studio.panel.close"))
        } else {
            val words = listOf(true to true, false to true, false to false)
            FirstThatFits(Modifier.weight(1f), words.map { (cancel, apply) -> @Composable {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.weight(1f).padding(end = SenkoSpace.s12)) { if (headed) Heading(panel, oneRow = true) }
                    Buttons(panel, command, cancel, apply)
                }
            } } + { Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
                FirstThatFits(Modifier.fillMaxWidth(), words.map { (cancel, apply) -> @Composable {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) { Buttons(panel, command, cancel, apply) }
                } })
                if (headed) Heading(panel)
            } })
        }
    }
}

@Composable
private fun Buttons(panel: StudioPanel, command: StudioPanelApply, cancelWord: Boolean, applyWord: Boolean) =
    Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8), verticalAlignment = Alignment.CenterVertically) {
        val cancel = stringResource(R.string.editor_cancel)
        val apply = stringResource(R.string.editor_apply)
        if (cancelWord) SenkoActionButton(cancel, Icons.Outlined.Close, panel.close, SenkoActionKind.Secondary, SenkoActionSize.Compact,
            singleLine = true, modifier = Modifier.testTag("studio.panel.cancel"))
        else SenkoIconButton(Icons.Outlined.Close, cancel, panel.close, modifier = Modifier.testTag("studio.panel.cancel"), tone = SenkoIconTone.Ink)
        if (applyWord) SenkoActionButton(apply, Icons.Outlined.Check, command.apply, SenkoActionKind.Primary, SenkoActionSize.Compact,
            enabled = command.enabled, singleLine = true, modifier = Modifier.testTag("studio.panel.apply"))
        else SenkoIconButton(Icons.Outlined.Check, apply, command.apply, enabled = command.enabled, modifier = Modifier.testTag("studio.panel.apply"),
            tone = SenkoIconTone.Ember)
    }

/** The title and the accessory: side by side, or the accessory under the title when they don't fit. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Heading(panel: StudioPanel, oneRow: Boolean = false) {
    val title = @Composable { Text(panel.title, Modifier.semantics { heading() }, style = MaterialTheme.typography.titleMedium,
        color = MaterialTheme.colorScheme.onSurface, softWrap = !oneRow, maxLines = if (oneRow) 1 else Int.MAX_VALUE) }
    val accessory = panel.accessory
    if (accessory == null) title()
    else if (oneRow) Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s12), verticalAlignment = Alignment.CenterVertically) { title(); accessory() }
    else FlowRow(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s12), verticalArrangement = Arrangement.Center, itemVerticalAlignment = Alignment.CenterVertically) { title(); accessory() }
}

/** The first of [choices] whose natural width fits, else the last. What is only measured has no semantics: one copy is heard. */
@Composable
private fun FirstThatFits(modifier: Modifier, choices: List<@Composable () -> Unit>) = SubcomposeLayout(modifier) { constraints ->
    val fits = choices.indices.firstOrNull { i ->
        i == choices.lastIndex || subcompose("measured $i") { Box(Modifier.clearAndSetSemantics {}) { choices[i]() } }
            .maxOf { it.maxIntrinsicWidth(constraints.maxHeight) } <= constraints.maxWidth
    } ?: return@SubcomposeLayout layout(constraints.minWidth, constraints.minHeight) {}
    val shown = subcompose("shown", choices[fits]).map { it.measure(constraints.copy(minWidth = 0, minHeight = 0)) }
    layout(constraints.maxWidth, shown.maxOf { it.height }) { shown.forEach { it.placeRelative(0, 0) } }
}
