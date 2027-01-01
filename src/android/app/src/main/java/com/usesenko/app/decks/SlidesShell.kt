package com.usesenko.app.decks

import android.content.Context
import android.text.format.Formatter
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.FormatListBulleted
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Collections
import androidx.compose.material.icons.outlined.FitScreen
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.InsertDriveFile
import androidx.compose.material.icons.outlined.MotionPhotosOn
import androidx.compose.material.icons.outlined.Palette
import androidx.compose.material.icons.outlined.PictureAsPdf
import androidx.compose.material.icons.outlined.SkipPrevious
import androidx.compose.material.icons.outlined.Slideshow
import androidx.compose.material.icons.outlined.TextFormat
import androidx.compose.material.icons.outlined.Timer
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.outlined.ViewCarousel
import androidx.compose.runtime.Composable
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import com.usesenko.app.decks.office.SlideCanvas
import com.usesenko.app.decks.office.SlideRibbon
import com.usesenko.app.decks.office.SlidesFormatTab
import com.usesenko.app.decks.office.SlidesIcons
import com.usesenko.app.decks.office.SlidesRouter
import com.usesenko.app.decks.office.SlidesSheet
import com.usesenko.app.decks.office.SlidesWords
import com.usesenko.app.office.shell.OfficeToolGroup
import com.usesenko.app.ui.components.SenkoEditorApp
import com.usesenko.app.ui.editor.panel.askSenkoWorking
import com.usesenko.app.ui.shell.ShellAction
import com.usesenko.app.ui.shell.ShellCommands
import com.usesenko.app.ui.shell.ShellDocument
import com.usesenko.app.ui.shell.ShellInfoLine
import com.usesenko.app.ui.shell.ShellMenu
import com.usesenko.app.ui.shell.ShellMenuRow
import com.usesenko.app.ui.shell.ShellMenuSection
import com.usesenko.app.ui.shell.ShellZoom
import org.json.JSONObject
import java.text.DateFormat
import java.text.NumberFormat
import java.util.Date
import kotlin.math.roundToInt

// Slides in the Office app shell (docs/design/senko-style.md, "Office app shell"): what the presentation puts in the
// shell's slots. iOS twin: SlidesShell.swift.

/** The ids of Slides' tool groups, and what each shows when the window turns wide. */
internal object SlidesGroup {
    const val FORMAT = "format"
    const val INSERT = "insert"
    const val DESIGN = "design"
    const val ANIMATE = "animate"

    /** The ribbon tab that takes over the open [group]; Format's goes by its own [tab]. */
    fun ribbonTab(group: String, tab: SlidesFormatTab): SlideRibbon.Tab = when (group) {
        INSERT -> SlideRibbon.Tab.INSERT
        DESIGN -> SlideRibbon.Tab.DESIGN
        ANIMATE -> SlideRibbon.Tab.ANIMATE
        else -> SlideRibbon.Tab.carrying(tab)
    }
}

/** The document bar's title: the name and its save state. */
@Composable
internal fun slidesDocument(model: DeckModel): ShellDocument {
    val state = when {
        model.saveFailed -> R.string.office_state_failed
        model.busy -> R.string.office_state_editing
        else -> R.string.office_state_saved
    }
    return ShellDocument(SenkoEditorApp.Slides, model.title, stringResource(state), stateIsError = model.saveFailed)
}

/** The dock's groups: while Ask Senko holds the presentation only Format can be looked at. */
@Composable
internal fun slidesToolGroups(model: DeckModel): List<OfficeToolGroup> = listOf(
    OfficeToolGroup(SlidesGroup.FORMAT, stringResource(R.string.office_format), Icons.Outlined.TextFormat, "office.dock.format"),
    OfficeToolGroup(SlidesGroup.INSERT, stringResource(R.string.office_format_insert), Icons.Outlined.Add, "office.dock.insert", !model.askHolding),
    OfficeToolGroup(SlidesGroup.DESIGN, stringResource(R.string.deck_ribbon_tab_design), Icons.Outlined.Palette, "office.dock.design", !model.askHolding),
    OfficeToolGroup(SlidesGroup.ANIMATE, stringResource(R.string.deck_ribbon_tab_animate), Icons.Outlined.MotionPhotosOn, "office.dock.animate", !model.askHolding),
)

/** Undo and Redo follow the engine's commands; Close and Ask Senko work while Ask Senko holds the presentation. */
@Composable
internal fun slidesCommands(model: DeckModel, close: () -> Unit) = ShellCommands(
    close = close, undo = { model.command("edit.undo") }, redo = { model.command("edit.redo") },
    canUndo = model.enabled("edit.undo"), canRedo = model.enabled("edit.redo"),
    ask = { model.openAsk(withSelection = false) },
    // Closing stops Ask Senko and waits for it (DeckModel.back).
    canClose = !model.busy || model.askHolding,
    askWorking = askSenkoWorking(model.askPanel), askOpen = model.askOpen,
)

/** Play: a tap plays from the current slide; holding it offers the start, rehearsing and the custom shows. */
internal fun DeckModel.shellAction(context: Context): ShellAction {
    fun play(from: Int? = null, params: JSONObject = JSONObject()) = whenAvailable { show("start", from = from, params = params) }
    val shows = state.optJSONObject("document")?.optJSONArray("customShows").objects()
    return ShellAction(
        context.getString(R.string.deck_play), Icons.Filled.PlayArrow, enabled = !askHolding,
        menu = listOf(
            ShellMenuRow("slides.play.start", context.getString(R.string.deck_play_start), Icons.Outlined.SkipPrevious) { play() },
            ShellMenuRow("slides.play.rehearse", context.getString(R.string.deck_rehearse), Icons.Outlined.Timer) { play(params = JSONObject().put("rehearse", true)) },
        ) + shows.mapIndexed { index, show ->
            val name = show.optString("name")
            ShellMenuRow("slides.play.customShow.$index", name, Icons.Outlined.Slideshow) { play(params = JSONObject().put("customShow", name)) }
        },
    ) { play(from = currentSlide) }
}

/**
 * The Document menu's values. While Ask Senko holds the presentation, what needs it is off; what has no off state is left out.
 */
internal fun DeckModel.shellMenu(context: Context, viewport: SlideViewport, router: SlidesRouter, onDelete: () -> Unit): ShellMenu {
    val free = !askHolding
    return ShellMenu(
        rename = if (free) ::renameFromMenu else null,
        renamesRefused = renamesRefused,
        share = { whenAvailable { export("pptx") } },
        export = exportRows(context),
        print = { whenAvailable { export("pdf", purpose = "print") } },
        copy = { whenAvailable { duplicateOpen() } },
        zoom = if (!showsCanvas) null else ShellZoom(
            percent = (viewport.zoom * 100).roundToInt(),
            canZoomOut = SlideCanvas.canZoom(SlideCanvas.Zoom.OUT, viewport.zoom.toDouble()),
            canZoomIn = SlideCanvas.canZoom(SlideCanvas.Zoom.IN, viewport.zoom.toDouble()),
            zoomOut = { viewport.step(SlideCanvas.Zoom.OUT) }, zoomIn = { viewport.step(SlideCanvas.Zoom.IN) },
        ),
        view = viewRows(context, viewport),
        find = if (free) ({ router.sheet(SlidesSheet.FIND) }) else null,
        appSection = ShellMenuSection(context.getString(R.string.deck_ribbon_tab_review), (SlideRibbon.PHONE_MENU - SlideRibbon.Tool.FIND).map { tool ->
            toolRow(context, tool, enabled = free) {
                whenAvailable {
                    // Compare has its own sheet; the others are the review dialog on their query.
                    val sheet = SlideRibbon.sheet(tool.action)
                    if (sheet != null) router.sheet(sheet) else router.review(tool.native[0])
                }
            }
        }),
        info = { infoLines(context) },
        preferences = if (free) ({ whenAvailable { loadPreferences() } }) else null,
        about = { showingAbout = true },
        delete = onDelete,
        canDelete = free,
        tilesOff = if (free) emptySet() else ShellMenu.Tile.entries.toSet(),
    )
}

/** PowerPoint is Share's own format; the rest are here, and Export Options has their pages and sizes. */
private fun DeckModel.exportRows(context: Context): List<ShellMenuRow> = listOf(
    Triple("pdf", R.string.deck_share_pdf, Icons.Outlined.PictureAsPdf),
    Triple("png", R.string.deck_share_images, Icons.Outlined.Collections),
    Triple("potx", R.string.deck_share_potx, Icons.Outlined.ViewCarousel),
    Triple("ppsx", R.string.deck_share_ppsx, Icons.Outlined.Slideshow),
    Triple("deckcraft", R.string.deck_share_deckcraft, Icons.Outlined.InsertDriveFile),
    Triple("jpeg", R.string.deck_share_jpeg, Icons.Outlined.Image),
    Triple("outline", R.string.deck_text_outline, Icons.AutoMirrored.Outlined.FormatListBulleted),
).map { (format, title, icon) ->
    ShellMenuRow("slides.menu.export.$format", context.getString(title), icon) { whenAvailable { export(format) } }
} + ShellMenuRow("slides.menu.export.options", context.getString(R.string.deck_export_options), Icons.Outlined.Tune) { whenAvailable { exportOptions = true } }

private fun toolRow(context: Context, tool: SlideRibbon.Tool, isOn: Boolean? = null, enabled: Boolean = true, run: () -> Unit) =
    ShellMenuRow("slides.menu.${tool.tag}", context.getString(SlidesWords.name(tool)), SlidesIcons.tool(tool), isOn = isOn, enabled = enabled, action = run)

/** The view modes, then what the canvas shows; Fit Slide while the slide isn't fitted. */
private fun DeckModel.viewRows(context: Context, viewport: SlideViewport): List<ShellMenuRow> = buildList {
    if (showsCanvas && !viewport.isFitted) add(ShellMenuRow("slides.menu.fit", context.getString(R.string.deck_canvas_fit), Icons.Outlined.FitScreen) {
        viewport.step(SlideCanvas.Zoom.FIT)
    })
    // Reading plays the presentation, so it needs it free; the other views are the editor's own.
    fun mode(tool: SlideRibbon.Tool, mode: String) = add(toolRow(context, tool, viewMode == mode, mode != "Reading" || !askHolding) { // l10n-ok: view-mode id
        if (mode == "Reading") whenAvailable { setView(mode) } else setView(mode) // l10n-ok: view-mode id
    })
    mode(SlideRibbon.Tool.NORMAL, "Normal")
    mode(SlideRibbon.Tool.OUTLINE, "Outline")
    mode(SlideRibbon.Tool.SORTER, "Sorter")
    mode(SlideRibbon.Tool.NOTES_PAGE, "Notes page") // l10n-ok: view-mode id
    mode(SlideRibbon.Tool.READING, "Reading")
    add(toolRow(context, SlideRibbon.Tool.GRIDLINES, gridlines) { gridlines = !gridlines })
    add(toolRow(context, SlideRibbon.Tool.GUIDES, guides) { guides = !guides })
    add(toolRow(context, SlideRibbon.Tool.RULER, ruler) { ruler = !ruler })
    add(toolRow(context, SlideRibbon.Tool.GRAYSCALE, grayscale) { grayscale = !grayscale })
    add(toolRow(context, SlideRibbon.Tool.NOTES, showNotes) { showNotes = !showNotes })
    add(toolRow(context, SlideRibbon.Tool.OBJECTS, showObjects) { showObjects = !showObjects })
}

/** The canvas is on screen: the other view modes have no zoom. */
private val DeckModel.showsCanvas: Boolean get() = viewMode !in setOf("Sorter", "Outline", "Notes page") // l10n-ok: view-mode ids

private fun DeckModel.infoLines(context: Context): List<ShellInfoLine> {
    val file = project?.file ?: return emptyList()
    val slides = state.optJSONObject("document")?.optJSONArray("slides")?.length() ?: 0
    return listOf(
        ShellInfoLine(context.getString(R.string.deck_info_slides), NumberFormat.getIntegerInstance().format(slides)),
        ShellInfoLine(context.getString(R.string.deck_info_modified),
            DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(file.lastModified()))),
        ShellInfoLine(context.getString(R.string.deck_info_size), Formatter.formatShortFileSize(context, file.length())),
    )
}
