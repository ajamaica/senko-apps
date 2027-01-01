package com.usesenko.app.office.sheets

import android.content.Context
import android.text.format.Formatter
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.GridOn
import androidx.compose.material.icons.outlined.PictureAsPdf
import androidx.compose.material.icons.outlined.SwapVert
import androidx.compose.material.icons.outlined.TextFields
import androidx.compose.runtime.Composable
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import com.usesenko.app.office.shell.OfficeToolGroup
import com.usesenko.app.ui.components.SenkoEditorApp
import com.usesenko.app.ui.shell.ShellDocument
import com.usesenko.app.ui.shell.ShellInfoLine
import com.usesenko.app.ui.shell.ShellMenu
import com.usesenko.app.ui.shell.ShellMenuRow
import com.usesenko.app.ui.shell.ShellZoom
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.text.DateFormat
import java.text.NumberFormat
import java.util.Date

// Sheets in the Office app shell (docs/design/senko-style.md, "Office app shell"): what the spreadsheet puts in the
// shell's slots. iOS twin: SheetsShell.swift.

/** The Format group's id; the others are [SheetsToolsKind]'s. */
internal const val SHEETS_FORMAT_GROUP = "format"

/** The document bar's title: the name and its save state. */
@Composable
internal fun sheetsDocument(model: SheetsModel): ShellDocument {
    val state = when {
        model.saveFailed -> R.string.office_state_failed
        model.unsaved -> R.string.office_state_editing
        else -> R.string.office_state_saved
    }
    return ShellDocument(SenkoEditorApp.Sheets, model.file.nameWithoutExtension, stringResource(state), stateIsError = model.saveFailed)
}

/** The dock's groups. The Data panel also holds the Analyze tools. */
@Composable
internal fun sheetsToolGroups(model: SheetsModel): List<OfficeToolGroup> = listOf(
    OfficeToolGroup(SHEETS_FORMAT_GROUP, stringResource(R.string.office_format), Icons.Outlined.TextFields, "sheets.format", model.editable),
) + SheetsToolsKind.entries.map { kind ->
    val icon = when (kind) {
        SheetsToolsKind.CELLS -> Icons.Outlined.GridOn
        SheetsToolsKind.DATA -> Icons.Outlined.SwapVert
        SheetsToolsKind.INSERT -> Icons.Outlined.Add
    }
    OfficeToolGroup(kind.tag, stringResource(kind.title), icon, "sheets.tool.${kind.tag}", model.editable)
}

/** The Document menu's values. [onPdf] asks for the PDF's options, then shares it (false) or prints it (true). */
internal fun SheetsModel.shellMenu(
    context: Context, scroll: SheetScroll,
    onShare: () -> Unit, onPdf: (print: Boolean) -> Unit, onCopy: () -> Unit, onFind: () -> Unit, onDelete: () -> Unit,
): ShellMenu {
    val ready = phase == SheetsModel.Phase.Ready
    val gridlines = layout?.showGridlines ?: true
    val sheetsLabel = context.getString(R.string.sheets_tabs_label)
    val modifiedLabel = context.getString(R.string.office_info_modified)
    val sizeLabel = context.getString(R.string.office_info_size)
    return ShellMenu(
        rename = if (ownsFile) ::rename else null,
        renamesRefused = renamesRefused,
        share = onShare,
        export = listOf(ShellMenuRow("sheets.menu.pdf", context.getString(R.string.office_share_pdf), Icons.Outlined.PictureAsPdf) { onPdf(false) }),
        print = { onPdf(true) },
        copy = onCopy,
        zoom = if (!ready) null else ShellZoom(
            percent = (scroll.zoom * 100).toInt(),
            canZoomOut = scroll.zoom > SheetScroll.MIN_ZOOM + ZOOM_SLACK, canZoomIn = scroll.zoom < SheetScroll.MAX_ZOOM - ZOOM_SLACK,
            zoomOut = { scroll.zoom = SheetScroll.STEPS.lastOrNull { it < scroll.zoom - ZOOM_SLACK } ?: SheetScroll.MIN_ZOOM },
            zoomIn = { scroll.zoom = SheetScroll.STEPS.firstOrNull { it > scroll.zoom + ZOOM_SLACK } ?: SheetScroll.MAX_ZOOM },
        ),
        view = if (!ready || readOnly != null) emptyList() else listOf(
            ShellMenuRow("sheets.menu.gridlines", context.getString(R.string.deck_cat_gridlines), Icons.Outlined.GridOn, isOn = gridlines, enabled = editable) {
                setGridlines(!gridlines)
            },
        ),
        find = if (ready) onFind else null,
        info = {
            val file = file
            val (modified, size) = withContext(Dispatchers.IO) { file.lastModified() to file.length() }
            listOfNotNull(
                ShellInfoLine(sheetsLabel, NumberFormat.getIntegerInstance().format(sheets.size)).takeIf { ready },
                ShellInfoLine(modifiedLabel, DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(modified))),
                ShellInfoLine(sizeLabel, Formatter.formatShortFileSize(context, size)),
            )
        },
        delete = if (ownsFile) onDelete else null,
        canDelete = !askHolding,
        tilesOff = when {
            !ready -> setOf(ShellMenu.Tile.Export, ShellMenu.Tile.Print, ShellMenu.Tile.Copy)
            exporting -> ShellMenu.Tile.entries.toSet()
            else -> emptySet()
        },
    )
}

/** Two zooms closer than this are one step. */
private const val ZOOM_SLACK = 0.001f
