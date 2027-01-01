package com.usesenko.app.ui.shell

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.HelpOutline
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.FileDownload
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Print
import androidx.compose.material.icons.outlined.Remove
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material.icons.outlined.ZoomIn
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusTarget
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionTile
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoFootnote
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuCheck
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTone
import com.usesenko.app.ui.components.SenkoMenuTrailing
import com.usesenko.app.ui.components.SenkoReveal
import com.usesenko.app.ui.components.SenkoSectionLabel
import com.usesenko.app.ui.components.SenkoSheetScaffold
import com.usesenko.app.ui.components.senkoDisclosure
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import java.text.NumberFormat

/**
 * An app shell's menu, opened from the editor's title: a sheet on phone, a [popover] 320 wide under the title on wide.
 * Every row and tile commits a typed name, closes the menu and runs; Zoom and Info work in place.
 * iOS twin: SenkoShell/AppShell/ShellMenuView.swift.
 */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
internal fun ShellMenuView(document: ShellDocument, menu: ShellMenu, ids: ShellIds, state: ShellMenuState, popover: Boolean) {
    val close = { state.close(document, menu) }
    if (popover) SenkoMenu(true, close, Modifier.testTag(ids.menu).semantics { testTagsAsResourceId = true }, width = ShellMetrics.menuWidth) {
        // Opened by a key or TalkBack the focus starts on the menu: in the Name field it would raise the keyboard over the rows.
        val start = remember { FocusRequester() }
        LaunchedEffect(start) { start.requestFocus() }
        Column(Modifier.focusRequester(start).focusTarget().padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s12), Arrangement.spacedBy(SenkoSpace.s12)) {
            MenuSections(document, menu, ids, state)
        }
    } else SenkoSheetScaffold(stringResource(document.app.menuNoun), "${ids.menu}.close", close, fitsContent = true) {
        Column(Modifier.fillMaxWidth().testTag(ids.menu), Arrangement.spacedBy(SenkoSpace.s12)) { MenuSections(document, menu, ids, state) }
    }
}

@Composable
private fun MenuSections(document: ShellDocument, menu: ShellMenu, ids: ShellIds, state: ShellMenuState) {
    fun run(action: () -> Unit) { state.close(document, menu); action() }
    for (section in menu.sections) when (section) {
        ShellMenu.SectionKind.Name -> NameSection(document, menu, ids, state)
        ShellMenu.SectionKind.Actions -> Tiles(menu, ids, ::run)
        ShellMenu.SectionKind.View -> Section(stringResource(R.string.office_tool_view)) {
            menu.zoom?.let { ZoomRow(it, ids) }
            for (row in menu.view) Row(row, ::run)
            menu.find?.let { Row(ShellMenuRow("${ids.menu}.find", stringResource(R.string.office_find), Icons.Outlined.Search, action = it), ::run) }
        }
        ShellMenu.SectionKind.App -> menu.appSection?.let { app -> Section(app.title) { for (row in app.rows) Row(row, ::run) } }
        ShellMenu.SectionKind.Document -> Section(stringResource(document.app.menuNoun)) {
            menu.info?.let { InfoRows(it, ids) }
            for (row in menu.projectRows) Row(row, ::run)
            menu.preferences?.let {
                Row(ShellMenuRow("${ids.menu}.preferences", stringResource(R.string.deck_prefs_title), Icons.Outlined.Settings, action = it), ::run)
            }
            menu.about?.let {
                Row(ShellMenuRow("${ids.menu}.about", stringResource(R.string.about_title), Icons.AutoMirrored.Outlined.HelpOutline, action = it), ::run)
            }
            menu.delete?.let { delete ->
                Row(ShellMenuRow("${ids.menu}.delete", stringResource(R.string.office_delete), Icons.Outlined.Delete, destructive = true,
                    enabled = menu.canDelete, action = delete)) { action -> state.close(document, menu, committing = false); action() }
            }
        }
    }
}

@Composable
private fun Section(title: String, rows: @Composable () -> Unit) = Column(Modifier.fillMaxWidth()) {
    SenkoSectionLabel(title, Modifier.semantics { heading() })
    rows()
}

@Composable
private fun NameSection(document: ShellDocument, menu: ShellMenu, ids: ShellIds, state: ShellMenuState) {
    val colors = MaterialTheme.colorScheme
    val focus = LocalFocusManager.current
    Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(SenkoSpace.s6)) {
        Row(Modifier.semantics(mergeDescendants = true) {}, Arrangement.spacedBy(SenkoSpace.s6), Alignment.CenterVertically) {
            Icon(document.app.icon, null, Modifier.size(SenkoIconSize.small), tint = colors.primary)
            Text(stringResource(document.app.label), style = SenkoType.caption, color = colors.onSurfaceVariant)
            Text(document.state, style = SenkoType.caption, color = if (document.stateIsError) colors.error else colors.onSurfaceVariant)
        }
        if (menu.rename == null) Text(document.name, Modifier.testTag("${ids.menu}.name"), style = SenkoType.headline, color = colors.onSurface)
        else SenkoField(
            stringResource(R.string.office_tool_name), state.name(document, menu), { state.type(it, document, menu) }, showsLabel = false,
            testTag = "${ids.menu}.name", keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { state.commitName(document, menu); focus.clearFocus() }),
        )
    }
}

@Composable
private fun Tiles(menu: ShellMenu, ids: ShellIds, run: (() -> Unit) -> Unit) {
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(SenkoSpace.s8)) {
        for (tile in menu.tiles) {
            val on = tile !in menu.tilesOff
            when (tile) {
                ShellMenu.Tile.Share -> SenkoActionTile(stringResource(R.string.office_share), Icons.Outlined.Share, { menu.share?.let(run) },
                    Modifier.weight(1f).testTag("${ids.menu}.share"), on, menu.exportNote.takeIf { !on })
                ShellMenu.Tile.Export -> ExportTile(menu, ids, on, Modifier.weight(1f), run)
                ShellMenu.Tile.Print -> SenkoActionTile(stringResource(R.string.action_print), Icons.Outlined.Print, { menu.print?.let(run) },
                    Modifier.weight(1f).testTag("${ids.menu}.print"), on)
                ShellMenu.Tile.Copy -> SenkoActionTile(stringResource(R.string.common_copy), Icons.Outlined.ContentCopy, { menu.copy?.let(run) },
                    Modifier.weight(1f).testTag("${ids.menu}.copy"), on)
            }
        }
    }
}

/** One format exports at once; several are chosen from a menu at the tile. */
@Composable
private fun ExportTile(menu: ShellMenu, ids: ShellIds, enabled: Boolean, modifier: Modifier, run: (() -> Unit) -> Unit) {
    var choosing by remember { mutableStateOf(false) }
    Box(modifier) {
        SenkoActionTile(stringResource(R.string.deck_export_action), Icons.Outlined.FileDownload, {
            val only = menu.export.singleOrNull()
            if (only != null) run(only.action) else choosing = true
        }, Modifier.fillMaxWidth().testTag("${ids.menu}.export"), enabled)
        ShellRowsMenu(choosing, { choosing = false }, menu.export.map { row ->
            ShellMenuRow(row.id, row.title, row.icon, row.value, row.isOn, row.destructive, row.enabled) { run(row.action) }
        }) {
            menu.exportNote?.let { SenkoFootnote(it, Modifier.padding(SenkoSpace.s12).testTag("${ids.menu}.export.note")) }
        }
    }
}

@Composable
private fun Row(row: ShellMenuRow, run: (() -> Unit) -> Unit) = SenkoMenuItem(
    row.title, { run(row.action) }, Modifier.testTag(row.id), row.icon, row.enabled,
    tone = if (row.destructive) SenkoMenuTone.Destructive else SenkoMenuTone.Default,
    selected = row.isOn, check = SenkoMenuCheck.Trailing, value = row.value, sidePadding = SenkoSpace.s0,
)

@Composable
private fun ZoomRow(zoom: ShellZoom, ids: ShellIds) {
    val colors = MaterialTheme.colorScheme
    val locale = LocalConfiguration.current.locales[0]
    Row(Modifier.fillMaxWidth().heightIn(min = SenkoControl.hitArea), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Outlined.ZoomIn, null, Modifier.size(SenkoIconSize.large), tint = colors.onSurface)
        Text(stringResource(R.string.deck_cat_zoom), Modifier.weight(1f).padding(start = SenkoSpace.s12), color = colors.onSurface,
            style = MaterialTheme.typography.labelLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
        SenkoIconButton(Icons.Outlined.Remove, stringResource(R.string.deck_canvas_zoom_out), zoom.zoomOut, enabled = zoom.canZoomOut,
            modifier = Modifier.testTag("${ids.menu}.zoomOut"))
        Text(remember(zoom.percent, locale) { NumberFormat.getPercentInstance(locale).format(zoom.percent / 100.0) },
            Modifier.testTag("${ids.menu}.zoom"), color = colors.onSurface, style = SenkoType.footnote)
        SenkoIconButton(Icons.Outlined.Add, stringResource(R.string.deck_canvas_zoom_in), zoom.zoomIn, enabled = zoom.canZoomIn,
            modifier = Modifier.testTag("${ids.menu}.zoomIn"))
    }
}

/** Info opens in place: the row, then each label over its value, read anew each time it opens. */
@Composable
private fun InfoRows(info: suspend () -> List<ShellInfoLine>, ids: ShellIds) {
    val colors = MaterialTheme.colorScheme
    var open by rememberSaveable { mutableStateOf(false) }
    var lines by remember { mutableStateOf(emptyList<ShellInfoLine>()) }
    val read by rememberUpdatedState(info)
    LaunchedEffect(open) { if (open) lines = read() }
    val spoken = stringResource(if (open) R.string.office_expanded else R.string.office_collapsed)
    SenkoMenuItem(stringResource(R.string.deck_cat_option_info), { open = !open },
        Modifier.testTag("${ids.menu}.info").semantics { stateDescription = spoken }.senkoDisclosure(open) { open = !open },
        Icons.Outlined.Info, trailing = SenkoMenuTrailing.Disclosure(open), sidePadding = SenkoSpace.s0)
    SenkoReveal(open && lines.isNotEmpty()) {
        // Under the row's label, past its glyph.
        for (line in lines) Column(
            Modifier.fillMaxWidth().padding(start = SenkoIconSize.large + SenkoSpace.s12, top = SenkoSpace.s4, bottom = SenkoSpace.s4)
                .semantics(mergeDescendants = true) {},
            Arrangement.spacedBy(SenkoSpace.s2)) {
            Text(line.label, style = SenkoType.caption, color = colors.onSurfaceVariant)
            Text(line.value, style = SenkoType.body, color = colors.onSurface)
        }
    }
}
