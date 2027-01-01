package com.usesenko.app.office.editor

import android.content.Context
import android.text.format.Formatter
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Article
import androidx.compose.material.icons.automirrored.outlined.FormatListBulleted
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.PictureAsPdf
import androidx.compose.material.icons.outlined.RateReview
import androidx.compose.material.icons.outlined.TextFields
import androidx.compose.runtime.Composable
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import com.usesenko.app.office.core.DocumentSession
import com.usesenko.app.office.docs.editor.DocsEditorTool
import com.usesenko.app.office.docs.editor.DocsPageGeometry
import com.usesenko.app.office.docs.editor.DocsToolGroup
import com.usesenko.app.office.shell.OfficeToolGroup
import com.usesenko.app.ui.components.SenkoEditorApp
import com.usesenko.app.ui.shell.ShellDocument
import com.usesenko.app.ui.shell.ShellInfoLine
import com.usesenko.app.ui.shell.ShellMenu
import com.usesenko.app.ui.shell.ShellMenuRow
import com.usesenko.app.ui.shell.ShellZoom
import java.text.DateFormat
import java.text.NumberFormat
import java.util.Date
import kotlin.math.roundToInt

// Docs in the Office app shell (docs/design/senko-style.md, "Office app shell"): what the document puts in the shell's
// slots. iOS twin: DocsShell.swift.

/** The ids of Docs' tool groups. */
internal object DocsGroup {
    const val FORMAT = "format"
    const val INSERT = "insert"
    const val STYLES = "styles"
    const val REVIEW = "review"
}

/** What Share and Export hand on. */
internal enum class DocsExport { Word, Pdf, Markdown }

/** The document bar's title: the name and its save state. */
@Composable
internal fun docsDocument(model: OfficeEditorModel): ShellDocument {
    val state = when (model.state) {
        DocumentSession.SaveState.Saved -> R.string.office_state_saved
        DocumentSession.SaveState.Dirty -> R.string.office_state_editing
        DocumentSession.SaveState.Conflict -> R.string.office_state_conflict
        is DocumentSession.SaveState.Failed -> R.string.office_state_failed
    }
    val failed = model.state == DocumentSession.SaveState.Conflict || model.state is DocumentSession.SaveState.Failed
    return ShellDocument(SenkoEditorApp.Docs, model.title, stringResource(state), stateIsError = failed)
}

/**
 * The dock's groups; the Format panel also holds the Layout tools. While Ask Senko holds the document nothing can be
 * inserted or restyled; Format and Review stay open to look at.
 */
@Composable
internal fun docsToolGroups(model: OfficeEditorModel): List<OfficeToolGroup> = listOf(
    OfficeToolGroup(DocsGroup.FORMAT, stringResource(R.string.office_format), Icons.Outlined.TextFields, "office.dock.format"),
    OfficeToolGroup(DocsGroup.INSERT, stringResource(R.string.office_format_insert), Icons.Outlined.Add, "office.dock.insert", model.acceptsInput),
    OfficeToolGroup(DocsGroup.STYLES, stringResource(R.string.office_format_styles), Icons.AutoMirrored.Outlined.FormatListBulleted,
        "office.dock.styles", model.acceptsInput),
    OfficeToolGroup(DocsGroup.REVIEW, stringResource(R.string.office_tool_review), Icons.Outlined.RateReview, "office.dock.review"),
)

/** The tools of the view that is on (Reading View's text and page, Outline's levels); the switches are in the menu. */
internal val OfficeEditorModel.viewOptions: List<DocsEditorTool>
    get() = tools(DocsToolGroup.VIEW).filter { it.id !in VIEW_SWITCHES }

private val VIEW_SWITCHES = setOf("reading", "outline")

/**
 * The Document menu's values. [exporting]: a file is being made. [zoomBy]: the page view scales its pages by a factor; null
 * in the phone layout, whose page has no zoom row. While Ask Senko holds the document what would change or save its file is off.
 */
internal fun OfficeEditorModel.shellMenu(
    context: Context, exporting: Boolean, zoomBy: ((Float) -> Unit)?,
    onShare: (DocsExport) -> Unit, onPrint: () -> Unit, onCopy: () -> Unit, onFind: () -> Unit, onDelete: () -> Unit,
): ShellMenu {
    val scale = wordcraft?.zoom ?: 1f
    return ShellMenu(
        rename = if (askHolding) null else ::rename,
        renamesRefused = renamesRefused,
        share = { onShare(DocsExport.Word) },
        export = listOf(
            ShellMenuRow("docs.menu.exportPDF", context.getString(R.string.office_share_pdf), Icons.Outlined.PictureAsPdf) { onShare(DocsExport.Pdf) },
            ShellMenuRow("docs.menu.exportMarkdown", context.getString(R.string.office_share_markdown), Icons.AutoMirrored.Outlined.Article) {
                onShare(DocsExport.Markdown)
            },
        ),
        print = onPrint,
        copy = onCopy,
        zoom = zoomBy?.let { zoom ->
            ShellZoom(
                percent = (scale * 100).roundToInt(),
                canZoomOut = scale > DocsPageGeometry.MIN_USER_SCALE + ZOOM_SLACK, canZoomIn = scale < DocsPageGeometry.MAX_USER_SCALE - ZOOM_SLACK,
                zoomOut = { zoom((scale - ZOOM_STEP) / scale) }, zoomIn = { zoom((scale + ZOOM_STEP) / scale) },
            )
        },
        // A switch of WordCraft's between the page and another view of the same document: it changes nothing in the file.
        view = tools(DocsToolGroup.VIEW).filter { it.id in VIEW_SWITCHES }.map { tool ->
            ShellMenuRow("docs.menu.${tool.id}", tool.title.text(context), tool.icon, isOn = tool.on == true, enabled = canRun(tool)) { run(tool) }
        },
        find = onFind,
        info = {
            val info = documentInfo()
            val numbers = NumberFormat.getIntegerInstance()
            listOfNotNull(
                ShellInfoLine(context.getString(R.string.office_info_words), numbers.format(info.words)),
                ShellInfoLine(context.getString(R.string.office_info_characters), numbers.format(info.characters)),
                ShellInfoLine(context.getString(R.string.office_info_paragraphs), numbers.format(info.paragraphs)),
                info.modifiedMs?.let {
                    ShellInfoLine(context.getString(R.string.office_info_modified),
                        DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(it)))
                },
                info.bytes?.let { ShellInfoLine(context.getString(R.string.office_info_size), Formatter.formatShortFileSize(context, it)) },
            )
        },
        delete = onDelete,
        canDelete = !askHolding,
        tilesOff = when {
            exporting -> ShellMenu.Tile.entries.toSet()
            askHolding -> setOf(ShellMenu.Tile.Share, ShellMenu.Tile.Copy)
            else -> emptySet()
        },
    )
}

private const val ZOOM_STEP = 0.1f
/** Two zooms closer than this are one. */
private const val ZOOM_SLACK = 0.001f
