package com.usesenko.app.code.ui

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.FindInPage
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeTab
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoStageBar
import com.usesenko.app.ui.editor.SuiteFileIcon
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import kotlinx.coroutines.launch

/**
 * The editor's bar ([SenkoStageBar]): the open tabs, then Go to file at its trailing end, with or without a tab open. A tab
 * has its file icon and name (italic while a preview), a dot when edited, and ✕ on the active one. Tap shows a tab, tapping it
 * twice pins it. iOS twin: Code/UI/CodeTabStrip.swift.
 */
@Composable
fun CodeTabStrip(model: CodeWorkspaceModel, onGoToFile: () -> Unit, modifier: Modifier = Modifier) {
    val scope = rememberCoroutineScope()
    val state = rememberLazyListState()
    val reduceMotion = LocalReduceMotion.current
    LaunchedEffect(model.activeTab, model.peekShown) {
        val index = if (model.peekShown) model.tabs.size else model.tabs.indexOfFirst { it.id == model.activeTab }
        if (index >= 0) { if (reduceMotion) state.scrollToItem(index) else state.animateScrollToItem(index) }
    }
    SenkoStageBar(modifier, lineBelow = true) {
        if (model.tabs.isEmpty() && model.peek == null) Spacer(Modifier.weight(1f))
        else LazyRow(Modifier.weight(1f).height(SenkoControl.hitArea).testTag("code.tabs"), state = state) {
            items(model.tabs, key = { it.id }) { tab ->
                TabItem(tab, selected = model.activeTab == tab.id && !model.peekShown, onShow = { model.activate(tab.id) }, onPin = { model.pin(tab.id) },
                    onClose = { scope.launch { model.closeTab(tab.id) } })
            }
            // The peek of a file outside the project: never a project tab, last in the strip (Phase 5).
            model.peek?.let { peek ->
                item(key = "code.peek.${peek.id}") { PeekTab(peek.name, selected = model.peekShown, onShow = { model.showPeek() }, onClose = { model.closePeek() }) }
            }
        }
        SenkoIconButton(Icons.Outlined.FindInPage, stringResource(R.string.code_go_to_file), onGoToFile, enabled = model.session != null,
            modifier = Modifier.padding(horizontal = SenkoSpace.s4).testTag("code.workspace.quickOpen"))
    }
}

/** The peek's tab: an ember lock, the file name (plain), its ✕ (which drops it and its text). Spoken as read-only, outside the project. */
@Composable
private fun PeekTab(name: String, selected: Boolean, onShow: () -> Unit, onClose: () -> Unit) {
    val shown = com.usesenko.app.code.senko.cards.CodeVisibleText.plain(name)
    val value = stringResource(R.string.code_peek_value)
    val color = if (selected) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant
    Box(Modifier.background(if (selected) MaterialTheme.colorScheme.surfaceContainerHigh else MaterialTheme.colorScheme.surfaceContainer)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Row(Modifier.heightIn(min = 48.dp).widthIn(max = 220.dp).clickable(onClick = onShow)
                .semantics {
                    this.selected = selected
                    contentDescription = shown
                    stateDescription = value
                }
                .testTag("code.peek.tab").padding(start = 14.dp, end = 2.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Icon(androidx.compose.material.icons.Icons.Filled.Lock, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.primary)
                Text(shown, maxLines = 1, overflow = TextOverflow.Ellipsis, color = color, style = MaterialTheme.typography.bodyMedium,
                    fontStyle = FontStyle.Italic)
            }
            SenkoIconButton(Icons.Outlined.Close, stringResource(R.string.code_tabs_close, shown), onClose, selected = null,
                modifier = Modifier.testTag("code.peek.close"), tone = SenkoIconTone.Muted)
        }
        if (selected) Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(2.dp).background(MaterialTheme.colorScheme.primary))
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun TabItem(tab: CodeTab, selected: Boolean, onShow: () -> Unit, onPin: () -> Unit, onClose: () -> Unit) {
    val unsaved = stringResource(R.string.code_tabs_unsaved)
    val color = if (selected) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant
    Box(Modifier.background(if (selected) MaterialTheme.colorScheme.surfaceContainerHigh else MaterialTheme.colorScheme.surfaceContainer)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Row(Modifier.heightIn(min = 48.dp).widthIn(max = 220.dp)
                .combinedClickable(onClick = onShow, onDoubleClick = onPin)
                .semantics {
                    this.selected = selected
                    contentDescription = tab.name
                    // TalkBack: the file's name, then "Unsaved" while it has edits not on disk yet.
                    if (tab.dirty) stateDescription = unsaved
                }
                .testTag("code.tabs.tab.${tab.path}")
                .padding(start = 14.dp, end = if (selected) 2.dp else 14.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Icon(SuiteFileIcon.icon(tab.name, directory = false), null, Modifier.size(SenkoIconSize.inline), tint = color)
                Text(tab.name, maxLines = 1, overflow = TextOverflow.Ellipsis, color = color,
                    style = MaterialTheme.typography.bodyMedium,
                    fontStyle = if (tab.preview) FontStyle.Italic else FontStyle.Normal,
                    fontWeight = if (selected) FontWeight.Medium else FontWeight.Normal)
                if (tab.dirty) Box(Modifier.size(7.dp).background(MaterialTheme.colorScheme.primary, CircleShape))
            }
            if (selected) {
                SenkoIconButton(Icons.Outlined.Close, stringResource(R.string.code_tabs_close, tab.name), onClose, selected = null,
                    modifier = Modifier.testTag("code.tabs.close"), tone = SenkoIconTone.Muted)
            }
        }
        if (selected) Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(2.dp).background(MaterialTheme.colorScheme.primary))
    }
}
