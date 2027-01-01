package com.usesenko.app.images.ui

import android.content.Context
import android.text.format.Formatter
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.RotateLeft
import androidx.compose.material.icons.automirrored.outlined.RotateRight
import androidx.compose.material.icons.outlined.AspectRatio
import androidx.compose.material.icons.outlined.Flip
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Replay
import androidx.compose.material.icons.outlined.Save
import androidx.compose.material.icons.outlined.SwapVert
import androidx.compose.runtime.Composable
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import com.usesenko.app.images.ImagesEditorLayout
import com.usesenko.app.images.ImagesExportKind
import com.usesenko.app.images.ImagesLayoutMode
import com.usesenko.app.images.ImagesModel
import com.usesenko.app.images.ImagesState
import com.usesenko.app.images.ImagesTabletopSplit
import com.usesenko.app.images.ImagesTools
import com.usesenko.app.images.activeLayer
import com.usesenko.app.images.canRedoNow
import com.usesenko.app.images.canUndoNow
import com.usesenko.app.ui.components.SenkoEditorApp
import com.usesenko.app.ui.components.SenkoToolStripItem
import com.usesenko.app.ui.components.SenkoToolStripMetrics
import com.usesenko.app.ui.editor.panel.askSenkoWorking
import com.usesenko.app.ui.shell.ShellCommands
import com.usesenko.app.ui.shell.ShellDocument
import com.usesenko.app.ui.shell.ShellIds
import com.usesenko.app.ui.shell.ShellInfoLine
import com.usesenko.app.ui.shell.ShellMenu
import com.usesenko.app.ui.shell.ShellMenuRow
import com.usesenko.app.ui.shell.ShellMenuSection
import com.usesenko.app.ui.shell.ShellMetrics
import com.usesenko.app.ui.shell.studio.StudioForm
import com.usesenko.app.ui.shell.studio.StudioPanelRoom
import java.text.NumberFormat

// Photos in the Studio app shell (docs/design/senko-style.md, "Studio app shell"): what the editor puts in the shell's bar,
// Project menu and tools, and the form its layout mode takes. The slots' content is ImagesEditor's. iOS twin:
// ImagesShell.swift.

/** [ShellIds.menu] isn't "images.menu", whose Copy and Delete are the canvas's own menu's. */
internal val imagesShellIds = ShellIds(close = "images.editor.done", title = "images.editor.title", undo = "images.undo", redo = "images.redo",
    ask = "images.ask", action = "images.action", menu = "images.project", keyboard = "images.keyboard")

/** What the Project menu opens over the editor. [export] takes the format. */
internal class ImagesShellActions(val export: (String) -> Unit, val imageSize: () -> Unit, val history: () -> Unit, val delete: () -> Unit)

@Composable
internal fun imagesDocument(state: ImagesState) = ShellDocument(SenkoEditorApp.Photos, state.project?.title.orEmpty(),
    stringResource(ImagesChrome.saveState(state.busy, !state.dirty, state.saveFailed)), stateIsError = state.saveFailed)

/** Close and Ask Senko work while Ask Senko holds the image: closing stops it and waits for it. */
@Composable
internal fun imagesCommands(state: ImagesState, model: ImagesModel) = ShellCommands(
    close = model::close,
    undo = { model.apply("""{"op":"undo"}""") }, redo = { model.apply("""{"op":"redo"}""") },
    // Undo also clears Adjust's pending values (Reset); Redo waits while any are pending. Both would leave a command's open
    // settings behind: its Cancel and Apply come first.
    canUndo = !state.busy && state.canUndoNow && model.commandSettings == null,
    canRedo = !state.busy && state.canRedoNow && model.commandSettings == null,
    // With the selection on its chip when there is one.
    ask = { model.openAsk(withSelection = true) },
    canClose = !state.busy || state.askHolding,
    askWorking = askSenkoWorking(model.askPanel), askOpen = model.askOpen,
)

/** The Project menu's values. While Ask Senko holds the image, what needs it is off. */
internal fun ImagesModel.shellMenu(context: Context, state: ImagesState, mode: ImagesLayoutMode, actions: ImagesShellActions): ShellMenu {
    val free = !state.askHolding
    return ShellMenu(
        rename = if (free) ::renameFromMenu else null,
        renamesRefused = renamesRefused,
        share = { whenAvailable { export(ImagesExportKind.SHARE, ImagesChrome.SHARE_FORMAT) } },
        // Each asks whether to share the file or save it: the system's share sheet has no way to save one.
        export = ImagesChrome.exportFormats.map { format ->
            ShellMenuRow("images.export.$format", format.uppercase(), Icons.Outlined.Image) { actions.export(format) }
        },
        copy = { whenAvailable { duplicateOpen() } },
        appSection = ShellMenuSection(context.getString(R.string.images_image_menu), imageRows(context, state, free, actions)),
        info = { infoLines(context) },
        projectRows = projectRows(context, state, mode, free, actions),
        delete = { whenAvailable(command = actions.delete) },
        canDelete = free,
        tilesOff = if (free) emptySet() else ShellMenu.Tile.entries.toSet(),
    )
}

/** They change the image: not under a command's settings that hold a change. */
private fun ImagesModel.imageRows(context: Context, state: ImagesState, free: Boolean, actions: ImagesShellActions): List<ShellMenuRow> {
    val size = ShellMenuRow("images.menu.imageSize", context.getString(R.string.images_image_size_menu), Icons.Outlined.AspectRatio,
        value = state.preview?.let { context.getString(R.string.editor_dimensions, it.width, it.height) },
        enabled = free && !formChangeWaits && state.preview != null) { whenAvailable(command = actions.imageSize) }
    return listOf(size) + listOf(
        Triple("rotate90", R.string.images_rotate_cw, Icons.AutoMirrored.Outlined.RotateRight) to """{"op":"rotate","degrees":90}""",
        Triple("rotate270", R.string.images_rotate_ccw, Icons.AutoMirrored.Outlined.RotateLeft) to """{"op":"rotate","degrees":270}""",
        Triple("rotate180", R.string.images_rotate_180, Icons.Outlined.Replay) to """{"op":"rotate","degrees":180}""",
        Triple("flipH", R.string.images_flip_horizontal, Icons.Outlined.Flip) to """{"op":"flip_horizontal"}""",
        Triple("flipV", R.string.images_flip_vertical, Icons.Outlined.SwapVert) to """{"op":"flip_vertical"}""",
    ).map { (row, operation) ->
        ShellMenuRow("images.menu.${row.first}", context.getString(row.second), row.third, enabled = free && !formChangeWaits) { whenAvailable { apply(operation) } }
    }
}

/** History where the inspector doesn't have it, and Save while there is something to save. */
private fun ImagesModel.projectRows(context: Context, state: ImagesState, mode: ImagesLayoutMode, free: Boolean, actions: ImagesShellActions) = buildList {
    if (mode != ImagesLayoutMode.WIDE) add(ShellMenuRow("images.menu.history", context.getString(R.string.images_history_title), Icons.Outlined.History,
        enabled = !formChangeWaits, action = actions.history))
    if (state.dirty) add(ShellMenuRow("images.menu.save", context.getString(R.string.images_save), Icons.Outlined.Save, enabled = free) { whenAvailable { save() } })
}

private suspend fun ImagesModel.infoLines(context: Context): List<ShellInfoLine> {
    val now = state.value
    val project = now.project ?: return emptyList()
    return listOfNotNull(
        now.preview?.let { ShellInfoLine(context.getString(R.string.images_param_size), context.getString(R.string.editor_dimensions, it.width, it.height)) },
        ShellInfoLine(context.getString(R.string.images_tool_layers), NumberFormat.getIntegerInstance().format(ImagesNoToolPane.layerCount(now.document))),
        fileSize(project.id)?.let { ShellInfoLine(context.getString(R.string.images_info_file_size), Formatter.formatShortFileSize(context, it)) },
    )
}

/** The strip's tools ([compact]) or the wide column's. All off while a command's settings hold a change another tool would lose. */
@Composable
internal fun imagesTools(state: ImagesState, model: ImagesModel, compact: Boolean): List<SenkoToolStripItem> = ImagesTools.visible(compact).map { tool ->
    // Brush and Erase share the Paint panel: only the one in use is chosen (wide shows both).
    SenkoToolStripItem("images.tool.${tool.id}", stringResource(tool.labelRes), toolIcon(tool.id),
        selected = ImagesTools.selected(tool, state.inspector, model.erasing, compact), enabled = !state.busy && !model.formChangeWaits) {
        val pick = ImagesTools.press(tool, state.inspector, model.erasing, compact)
        model.erasing = pick.erasing
        if (pick.inspector != state.inspector || model.commandSettings != null) model.inspector(pick.inspector)
    }
}

/** A panel's title: the tool's name, or what Text is about to do. */
@Composable
internal fun imagesPanelTitle(state: ImagesState, inspector: ImagesTools.Inspector): String = stringResource(
    if (inspector == ImagesTools.Inspector.TEXT) (if (state.activeLayer()?.has("text") == true) R.string.images_text_edit else R.string.images_text_add)
    else ImagesTools.all.first { it.inspector == inspector }.labelRes)

/**
 * How the editor lays out in the shell's box, in dp: the form, and what the panel and the canvas may take. A pure function of
 * that box, so a fold, a rotation or the keyboard never changes what is being edited. iOS twin: ImagesShellLayout.
 *
 * [width] is between the side insets; [height] the shell's own, above the keyboard; [top] and [bottom] its insets, and
 * [keyboard] what the keyboard takes of the window besides them. [crease]: a half-open fold's, from the shell's top edge.
 */
internal class ImagesShellLayout(width: Float, height: Float, top: Float, bottom: Float, keyboard: Float, val keyboardUp: Boolean, crease: Float?,
                                 largeFont: Boolean, wideMinWidth: Float = ImagesEditorLayout.WIDE_MIN_WIDTH) {
    private val visible = (height - top - bottom).coerceAtLeast(0f)
    /** The keyboard counts: typing never turns a wide window compact. */
    val mode = ImagesEditorLayout.mode(width, visible + keyboard, largeFont, crease?.minus(top), wideMinWidth)
    private val split: ImagesTabletopSplit? = if (mode == ImagesLayoutMode.TABLETOP && crease != null)
        ImagesEditorLayout.tabletopSplit(visible, crease - top, keyboardUp) else null
    val form: StudioForm = when {
        split != null -> (height - bottom - split.flatDp).let { StudioForm.Tabletop(upper = it, flatTop = it) }
        mode == ImagesLayoutMode.WIDE -> StudioForm.Wide
        else -> StudioForm.Compact
    }
    /** The room under the bar. */
    private val editor = (visible - ShellMetrics.bar.value).coerceAtLeast(0f)
    /** The strip with its hairline; it steps aside for the keyboard. */
    private val strip = if (keyboardUp) 0f else ImagesEditorLayout.PHONE_STRIP
    /** The canvas's bar, which leads a fold's flat half, gives the panel being typed in its room. */
    private val stageBarFits = !(split != null && keyboardUp)
    /** The flat half around the panel: the canvas's bar over it, the strip under it. */
    private val flatPanel = (split?.flatDp ?: 0f) - (if (stageBarFits) ImagesCanvasBarRules.HEIGHT_DP else 0f) - strip

    fun showsCanvasBar(inspector: ImagesTools.Inspector): Boolean = stageBarFits && ImagesCanvasBarRules.shows(mode, inspector)

    /** The panel's room, its header included: a share of the editor, Layers a larger one. On a fold, the flat half. */
    fun panelRoom(inspector: ImagesTools.Inspector): StudioPanelRoom = when {
        split != null -> StudioPanelRoom.ReplacesWorkspace
        inspector == ImagesTools.Inspector.LAYERS -> StudioPanelRoom.FromStage(ImagesEditorLayout.phoneLayersMaxHeight(editor, strip))
        else -> StudioPanelRoom.FromStage(ImagesEditorLayout.PANEL_HEADER + (editor * 0.42f - 48f).coerceIn(88f, 280f))
    }

    /** What a panel leaves the canvas. */
    val stageLeast = if (split == null) editor * ImagesEditorLayout.PHONE_MIN_CANVAS_SHARE else 0f

    /** The most the phone Layers panel's rows take; they scroll on their own. */
    val layersRowsMax = if (split == null) ImagesEditorLayout.phoneLayersRowsMaxHeight(editor, strip)
        else maxOf(ImagesEditorLayout.LAYER_ROW * (if (keyboardUp) 1 else 3), flatPanel - ImagesEditorLayout.PHONE_LAYERS_CHROME)

    /** On a fold, the room for Adjust's content: it decides whether its looks fit above the dials. */
    val adjustRoom = if (split == null) Float.POSITIVE_INFINITY else flatPanel - ImagesEditorLayout.PANEL_HEADER - ADJUST_MARGIN

    private companion object { const val ADJUST_MARGIN = 24f }
}
