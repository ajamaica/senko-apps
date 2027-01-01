package com.usesenko.app.videos

import android.content.Context
import android.text.format.Formatter
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Build
import androidx.compose.material.icons.outlined.ContentCut
import androidx.compose.material.icons.outlined.GraphicEq
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.Tonality
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.outlined.Warning
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoEditorApp
import com.usesenko.app.ui.components.SenkoToolStripItem
import com.usesenko.app.ui.components.SenkoToolStripMetrics
import com.usesenko.app.ui.editor.EditorHeaderRules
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

// Videos in the Studio app shell (docs/design/senko-style.md, "Studio app shell"): what the editor puts in the shell's bar,
// Project menu and tools, and the form its layout mode takes. The slots' content is VideosEditor's. iOS twin:
// VideosShell.swift.

/** [ShellIds.menu] isn't "videos.menu", whose Copy and Delete are the clip's own menu's. */
internal val videosShellIds = ShellIds(close = "videos.editor.done", title = "videos.editor.title", undo = "videos.undo", redo = "videos.redo",
    ask = "videos.ask", action = "videos.action", menu = "videos.projectMenu", keyboard = "videos.keyboard")

/** What the Project menu opens over the editor. */
internal class VideosShellActions(val export: (VideoShareFormat) -> Unit, val history: () -> Unit, val delete: () -> Unit)

// MARK: The bar

@Composable
internal fun videosDocument(model: VideosModel): ShellDocument {
    val (busy, saved, failed) = model.saveState
    return ShellDocument(SenkoEditorApp.Videos, model.projectTitle.ifEmpty { stringResource(R.string.videos_untitled) },
        stringResource(EditorHeaderRules.saveState(busy, saved, failed)), stateIsError = failed)
}

/** Close stays usable while Ask Senko works: closing stops it and waits for it. It is off while an export runs and while a
 *  voice-over records, which it would lose. */
@Composable
internal fun videosCommands(model: VideosModel) = ShellCommands(
    close = model::close,
    undo = { model.dismissSenkoUpdate(); model.undo() }, redo = model::redo,
    canUndo = model.canUndo, canRedo = model.canRedo,
    ask = { model.openAsk() },
    canClose = model.recordingSince == null && (!model.busy || model.askHolding || model.askPanel.busy),
    canAsk = model.askEntryEnabled, askWorking = askSenkoWorking(model.askPanel), askOpen = model.askOpen,
)

// MARK: The Project menu

/** The Project menu's values. While a voice-over records or Ask Senko holds the project, what needs it is off. */
internal fun VideosModel.shellMenu(context: Context, actions: VideosShellActions): ShellMenu {
    val free = recordingSince == null && !askHolding
    val empty = sequence.optLong("durationFrames") <= 0
    return ShellMenu(
        rename = if (free) ::renameFromMenu else null,
        renamesRefused = renamesRefused,
        share = { whenAvailable { share(VideoShareFormat.H264, VideoShareKind.SHARE) } },
        // Every format, the MP4 that Share sends first: someone looking for the finished video looks under Export too. Each asks
        // whether to share the file or save it: the system's share sheet has no way to save one.
        export = VideoShareFormat.entries.map { format ->
            ShellMenuRow(format.tag, context.getString(format.label), format.icon, enabled = !empty || !format.isVideo) { actions.export(format) }
        },
        exportNote = if (empty) context.getString(R.string.videos_share_empty) else null,
        copy = { whenAvailable { duplicateProject() } },
        appSection = ShellMenuSection(context.getString(R.string.model_capability_video), videoRows(context, free && !formChangeWaits)),
        info = { infoLines(context) },
        // A step taken back could take the open form's clip with it: the form closes first.
        projectRows = if (!VideosChrome.showsHistoryMenu(layoutMode)) emptyList() else listOf(
            ShellMenuRow("videos.menu.history", context.getString(R.string.editor_history_title), Icons.Outlined.History,
                enabled = free && !formChangeWaits) { closeForms(); actions.history() }),
        delete = { whenAvailable(command = actions.delete) },
        canDelete = free,
        tilesOff = when {
            !free -> ShellMenu.Tile.entries.toSet()
            empty -> setOf(ShellMenu.Tile.Share)
            else -> emptySet()
        },
    )
}

/** They open another form: not over one that holds a change. */
private fun VideosModel.videoRows(context: Context, enabled: Boolean): List<ShellMenuRow> = buildList {
    add(ShellMenuRow("videos.menu.settings", context.getString(R.string.videos_menu_settings), Icons.Outlined.Settings, value = VideoProjectSummaryRules.size(sequence),
        enabled = enabled) { whenAvailable { choose("sequence.settings") } })
    if (missingMedia.isNotEmpty()) add(ShellMenuRow("videos.menu.relink", context.getString(R.string.videos_menu_relink, missingMedia.size),
        Icons.Outlined.Warning, enabled = enabled) { whenAvailable { openTools() } })
}

/** The sequence's frame and rate: "1920 × 1080 · 30 fps". */
private fun VideosModel.formatText(context: Context): String =
    "${VideoProjectSummaryRules.size(sequence)} · ${VideoProjectSummaryRules.frameRate(sequence) { context.getString(R.string.videos_fps, it) }}"

private suspend fun VideosModel.infoLines(context: Context): List<ShellInfoLine> = listOfNotNull(
    ShellInfoLine(context.getString(R.string.videos_project_length), VideoProjectSummaryRules.length(sequence)),
    ShellInfoLine(context.getString(R.string.videos_form_format), formatText(context)),
    projectSize()?.let { ShellInfoLine(context.getString(R.string.images_info_file_size), Formatter.formatShortFileSize(context, it)) },
)

// MARK: Tools

/**
 * The strip's and the rail's six tools, or the wide [column]'s five: its inspector has its own Media tab and shows the clip in
 * Properties. A tool opens in place of the one that is open, and its tile, tapped again, closes it. All off, for TalkBack too,
 * while work runs and while the open form holds a change another tool would lose: its Cancel and Apply come first.
 */
@Composable
internal fun videosTools(model: VideosModel, column: Boolean): List<SenkoToolStripItem> {
    val clip = model.selected != null
    val needsClipText = stringResource(R.string.videos_needs_clip)
    val form = model.selectedCommand?.optString("id")
    val ownForms = listOf("effects.apply", "mixer.setStrip")
    val free = !model.editsRefused && !model.formChangeWaits
    @Composable fun tool(id: String, label: Int, icon: ImageVector, selected: Boolean = false, needsClip: Boolean = false, action: () -> Unit) =
        SenkoToolStripItem("videos.tool.$id", stringResource(label), icon, selected = selected, enabled = free && (clip || !needsClip),
            hint = needsClipText.takeIf { needsClip && !clip }) { if (selected) model.closeForms() else action() }
    // A form opened from the Clip panel is the clip's, but for one that has a tile of its own.
    val clipOpen = if (column) model.inspectorTab == VideoInspectorTab.PROPERTIES && !model.formOpen && clip
        else model.panel == VideoPanels.CLIP && !model.toolsOpen && form !in ownForms
    val tools = mapOf(
        "media" to tool("media", R.string.videos_tool_media, Icons.Outlined.PhotoLibrary, model.panel == VideoPanels.MEDIA) { model.show(VideoPanels.MEDIA) },
        "clip" to tool("clip", R.string.videos_tool_clip, Icons.Outlined.Tune, clipOpen, needsClip = true) { model.show(VideoPanels.CLIP) },
        "split" to tool("split", R.string.videos_tool_split, Icons.Outlined.ContentCut, needsClip = true) { model.closeForms(); model.runEdit("sequence.addEdit") },
        "effects" to tool("effects", R.string.videos_tool_effects, Icons.Outlined.Tonality, form == ownForms[0], needsClip = true) { model.choose(ownForms[0]) },
        "audio" to tool("audio", R.string.videos_tool_audio, Icons.Outlined.GraphicEq, form == ownForms[1]) { model.choose(ownForms[1]) },
        "tools" to tool("tools", R.string.videos_tool_tools, Icons.Outlined.Build, model.toolsOpen) { model.openTools() },
    )
    return VideoInspectorRules.toolIds(if (column) VideosLayoutMode.WIDE else VideosLayoutMode.COMPACT).map(tools::getValue)
}

// MARK: The form

/**
 * How the editor lays out in the shell's box, in dp: the form, and the monitor's height. A pure function of that box, so a
 * fold, a rotation or the keyboard never changes what is being edited. The mode is [VideosLayout.mode] for the room under the
 * bar. iOS twin: VideosShellLayout.
 *
 * [width] is between the side insets; [height] the shell's own, above the keyboard; [top] and [bottom] its insets, and
 * [keyboard] what the keyboard takes of the window besides them. [crease]: a half-open fold's, from the shell's top edge.
 */
internal class VideosShellLayout(width: Float, height: Float, top: Float, bottom: Float, keyboard: Float, val keyboardUp: Boolean, crease: Float?,
                                 fontScale: Float, wideMinWidth: Float = VideosLayout.wideMinWidth) {
    /** The bar's foot, from the shell's top edge: every height below is measured from it. */
    private val barFoot = top + ShellMetrics.bar.value
    private val visible = (height - bottom - barFoot).coerceAtLeast(0f)
    /** The keyboard counts: typing never changes the arrangement. */
    private val resting = visible + keyboard
    private val line = crease?.minus(barFoot)
    private val largeText = fontScale >= VideosLayout.LARGE_FONT_SCALE
    val mode = VideosLayout.mode(width, resting, fontScale, line, wideMinWidth)
    val form: StudioForm
    /** The viewer's bar and the timeline scroll together: a fold's flat half too short for them, and large text. */
    val scrolls: Boolean
    /** The monitor's greatest height; the stage's own where there is none. */
    val monitorMost: Float?
    /** Tabletop: the sheets' height, at most the flat half above the navigation bar. From the split at rest, so typing never
     *  resizes a sheet. */
    val sheetMost: Float?
    val landscapeStageWidth = width * 0.42f
    /** Landscape: the most Ask Senko's sheet takes from the stage, which keeps [ASK_STAGE_LEAST] above its bar. */
    val askReserveMost = (visible - VideosLayout.VIEWER_BAR_HEIGHT - ASK_STAGE_LEAST).coerceAtLeast(0f)

    init {
        when (mode) {
            VideosLayoutMode.COMPACT -> {
                form = StudioForm.Compact
                scrolls = largeText
                val room = visible - if (keyboardUp) 0f else SenkoToolStripMetrics.STRIP
                // The context bar counts whether or not it shows, so selecting a clip never moves the monitor.
                monitorMost = if (largeText) minOf(200f, room * 0.3f) else VideosLayout.compactMonitorHeight(width, room - CONTEXT_BAR, fontScale)
                sheetMost = null
            }
            VideosLayoutMode.WIDE -> {
                form = StudioForm.Wide
                scrolls = false
                monitorMost = VideosLayout.wideTopRow(width, visible) - VideosLayout.VIEWER_BAR_HEIGHT
                sheetMost = null
            }
            VideosLayoutMode.LANDSCAPE -> {
                form = StudioForm.Landscape
                scrolls = false
                monitorMost = null
                sheetMost = null
            }
            VideosLayoutMode.TABLETOP -> {
                val at = line ?: 0f
                val split = VideosLayout.tabletopSplit(at, visible, keyboard)
                form = StudioForm.Tabletop(upper = split.upper + barFoot, flatTop = split.flatTop + barFoot)
                scrolls = VideosLayout.tabletopFlatScrolls(resting, at, fontScale)
                monitorMost = null
                sheetMost = resting - VideosLayout.tabletopSplit(at, resting, 0f).flatTop
            }
        }
    }

    private companion object {
        const val CONTEXT_BAR = 48f
        const val ASK_STAGE_LEAST = 48f
    }
}
