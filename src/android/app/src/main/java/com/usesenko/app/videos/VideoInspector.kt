package com.usesenko.app.videos

import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoRadius
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.editor.EditorHistoryList
import com.usesenko.app.ui.editor.EditorPanelTab
import com.usesenko.app.ui.editor.EditorPanelTabs
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/**
 * Where the editor's panels go (V4): wide windows show the tools, History, the forms and the Media and Clip panels in the
 * inspector beside the preview; the other arrangements show them as sheets (the forms as the bottom panel, or landscape's
 * side column). Share is the system's share sheet everywhere. iOS twin: VideoInspectorRules (VideoInspector.swift).
 */
object VideoInspectorRules {
    enum class Host { TOOLS, HISTORY, COMMAND, SHARE, PANEL }
    fun isSheet(host: Host, mode: VideosLayoutMode): Boolean = mode != VideosLayoutMode.WIDE || host == Host.SHARE

    /** What the Properties tab shows: the open form first (a command form, the Title and Transition panels among them),
     *  then Editing tools, then the selected clip's actions, else the project's summary ([VideoProjectSummary]). */
    enum class Properties { COMMAND, TOOLS, CLIP, PROJECT }
    fun properties(command: Boolean, tools: Boolean, clip: Boolean): Properties = when {
        command -> Properties.COMMAND
        tools -> Properties.TOOLS
        clip -> Properties.CLIP
        else -> Properties.PROJECT
    }

    /** The tab a project opens on (once, as it opens; never on a fold, unfold or rotation): the tab last chosen for this
     *  project in this session ([saved]), else Media for a project with no clips yet (its import row), else Properties. */
    fun initialTab(hasClips: Boolean, saved: VideoInspectorTab?): VideoInspectorTab =
        saved ?: if (hasClips) VideoInspectorTab.PROPERTIES else VideoInspectorTab.MEDIA

    /** A panel's inspector tab: Media for the media list ("media"), Properties for the clip ("clip"). */
    fun tab(panel: String): VideoInspectorTab = if (panel == "media") VideoInspectorTab.MEDIA else VideoInspectorTab.PROPERTIES

    /** The tab on entering wide: an open History sheet becomes the History tab, a form or Editing tools Properties, a Media
     *  or Clip panel its tab ([panel]); with nothing up the tab is kept. */
    fun tabEnteringWide(current: VideoInspectorTab, history: Boolean, form: Boolean, panel: String?): VideoInspectorTab = when {
        history -> VideoInspectorTab.HISTORY
        form -> VideoInspectorTab.PROPERTIES
        panel != null -> tab(panel)
        else -> current
    }

    /** A tab's test tag (the same ids as iOS). */
    fun tag(tab: VideoInspectorTab): String = "videos.inspector.tab.${tab.name.lowercase()}"

    /** The tools of the strip, the rail or the tool column, in order: wide has no Media tool (the inspector's Media tab is
     *  it). */
    fun toolIds(mode: VideosLayoutMode): List<String> =
        listOf("media", "clip", "split", "effects", "audio", "tools").filter { mode != VideosLayoutMode.WIDE || it != "media" }
}

/**
 * The inspector tab a project opens on ([VideoInspectorRules.initialTab]), for VideosModel: [opened] arms it as a project
 * opens, and the first refresh after that [apply]s it, once; a fold, unfold, rotation or later refresh never does (the
 * model outlives them). Every other tab assignment is the person's choice ([chose]), remembered per project for the
 * session; the automatic one is not. iOS twin: VideosModel.applyInitialInspectorTab.
 */
class VideoInspectorTabMemory {
    private val saved = HashMap<java.util.UUID, VideoInspectorTab>()
    private var pending = false
    private var applying = false

    /** A project opened: its first refresh sets the tab. */
    fun opened() { pending = true }
    /** The project closed: nothing is pending. */
    fun closed() { pending = false }
    /** The tab became [tab] for [project]: saved, unless it is the automatic one being applied. */
    fun chose(project: java.util.UUID?, tab: VideoInspectorTab) { if (!applying && project != null) saved[project] = tab }
    /** Sets the opened project's tab through [set] when one is pending (true), else does nothing (false). */
    fun apply(project: java.util.UUID?, hasClips: Boolean, set: (VideoInspectorTab) -> Unit): Boolean {
        if (!pending) return false
        pending = false
        applying = true
        try { set(VideoInspectorRules.initialTab(hasClips, project?.let { saved[it] })) } finally { applying = false }
        return true
    }
}

/**
 * The open form and its generation (V4). The generation bumps whenever the open form changes (a close or a replacement;
 * Editing tools count as a form), never when a form only moves between its bottom panel and the inspector or hides
 * behind another inspector tab. On a change the closing form's work ends at once, whichever host showed it: [closed] (the
 * eyedropper, a Title panel typing session and its debounced write) and its own mask or points on the preview (owner
 * scoped: a shape the next form shows is never touched). No timers. iOS twin: VideosModel.formChanged.
 */
class VideoFormOwner(private val preview: VideoPreviewModel, private val closed: () -> Unit) {
    /** The open form ([key]): null when none is. */
    var key: String? = null
        private set
    var generation = 0
        private set

    /** The open form is now [key]: true when that is a change (and the closing form's work has ended). */
    fun update(key: String?): Boolean {
        if (key == this.key) return false
        val ending = generation
        this.key = key
        generation += 1
        preview.formGeneration = generation
        closed()
        preview.endShape(owner = ending)
        return true
    }

    companion object {
        /** Editing tools' key. */
        const val TOOLS = "videos.tools"

        /** The open form: the Title panel, else the Transition panel, else the chosen command, else Editing tools. */
        fun key(titlePanel: Boolean, transitionPanel: Boolean, command: String?, tools: Boolean): String? = when {
            titlePanel -> VideoTitleModel.PANEL_ID
            transitionPanel -> VideoTimelineModel.PANEL_ID
            command != null -> command
            tools -> TOOLS
            else -> null
        }
    }
}

/** Whether the form this composes in shows: false while another inspector tab hides it (it stays composed, so its values,
 *  typing and eyedropper wait for it). */
internal val LocalVideoFormVisible = compositionLocalOf { true }

/**
 * A form field's keyboard across a move or a hide: the open form keeps its place in the composition when a layout change
 * moves it (VideoFormPanel), and another inspector tab parks it (taking the keyboard away first). [lost] decides once the
 * change has settled (two frames, no timer): a field that is now parked was hidden, and one whose layout or tab changed
 * since it lost the keyboard was moved (it takes the keyboard back); otherwise it was really left and [left] runs. iOS
 * twin: the live-host rule (VideosModel.formHostIsLive).
 */
internal class VideoFieldFocus(private val view: VideoEditorViewState, private val scope: CoroutineScope) {
    val requester = FocusRequester()
    internal var visible = true

    fun lost(left: () -> Unit) {
        val since = view.hostChanges
        scope.launch {
            withFrameNanos {}; withFrameNanos {}
            when {
                !visible -> {}
                view.hostChanges != since -> runCatching { requester.requestFocus() }
                else -> left()
            }
        }
    }
}

@Composable
internal fun rememberVideoFieldFocus(view: VideoEditorViewState): VideoFieldFocus {
    val scope = rememberCoroutineScope()
    val focus = remember(view) { VideoFieldFocus(view, scope) }
    val visible = LocalVideoFormVisible.current
    SideEffect { focus.visible = visible }
    return focus
}

/** Lays out [Modifier]'s content without placing it (no drawing, no touches) and hides it from TalkBack: an inspector tab's
 *  content that waits behind another tab. */
internal fun Modifier.parked(parked: Boolean): Modifier = if (!parked) this else this
    .clearAndSetSemantics {}
    .layout { measurable, constraints ->
        measurable.measure(constraints)
        layout(0, 0) {}
    }

/** A tab of the inspector for the shared EditorPanelTabs. */
private class VideoInspectorTabItem(val tab: VideoInspectorTab, override val titleRes: Int, override val icon: ImageVector) : EditorPanelTab {
    override val tag: String get() = VideoInspectorRules.tag(tab)
}

private val inspectorTabs = listOf(
    VideoInspectorTabItem(VideoInspectorTab.MEDIA, R.string.videos_tool_media, Icons.Outlined.PhotoLibrary),
    VideoInspectorTabItem(VideoInspectorTab.PROPERTIES, R.string.videos_inspector_properties, Icons.Outlined.Tune),
    VideoInspectorTabItem(VideoInspectorTab.HISTORY, R.string.editor_history_title, Icons.Outlined.History),
)

/**
 * The wide arrangement's inspector (`videos.inspector`), [width] beside the monitor: Media | Properties | History over the
 * chosen tab's content. Media is the media list (`videos.mediaColumn.*`); Properties the open form, Editing tools, the
 * selected clip or the project's summary; History the shared list (`videos.history.row.<n>`), waiting while a form is
 * open as the phone's ⋯ menu does. The tab lives on the model, so a fold or rotation keeps it. An open command form is not
 * composed here: Properties holds its slot, and the editor draws the form over it (VideosScreen), so the form is the same
 * piece in every arrangement and another tab only parks it. iOS twin: VideoInspector.
 */
@Composable
internal fun VideoInspector(model: VideosModel, width: Dp, formOpen: Boolean, modifier: Modifier = Modifier,
                            media: @Composable () -> Unit, properties: @Composable () -> Unit) {
    val focus = LocalFocusManager.current
    val tab = model.inspectorTab
    Surface(modifier.width(width).fillMaxHeight().testTag("videos.inspector"), shape = RoundedCornerShape(SenkoRadius.md), color = MaterialTheme.colorScheme.surface,
        border = BorderStroke(SenkoBorder.regular, MaterialTheme.colorScheme.outlineVariant)) {
        Column(Modifier.fillMaxSize()) {
            EditorPanelTabs(inspectorTabs, inspectorTabs.first { it.tab == tab }, { item ->
                if (item.tab != model.inspectorTab) {
                    // The tab first (the field's keyboard loss then reads as a hide, not a leave), then the keyboard goes.
                    model.inspectorTab = item.tab
                    focus.clearFocus()
                }
            }, Modifier.padding(8.dp))
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            Box(Modifier.weight(1f).fillMaxWidth()) {
                when (tab) {
                    VideoInspectorTab.MEDIA -> media()
                    VideoInspectorTab.HISTORY -> {
                        val resources = LocalContext.current.resources
                        val rows = model.history.rows(stringResource(R.string.videos_history_opened), resources)
                        EditorHistoryList(rows, "videos.history", Icons.Outlined.Movie, { model.history.jump(it) },
                            Modifier.fillMaxSize().padding(horizontal = 8.dp, vertical = 8.dp), enabled = !model.history.locked && !formOpen)
                    }
                    VideoInspectorTab.PROPERTIES -> properties()
                }
            }
        }
    }
}
