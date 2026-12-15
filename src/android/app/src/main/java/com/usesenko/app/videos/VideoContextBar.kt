package com.usesenko.app.videos

import androidx.compose.ui.res.vectorResource
import com.usesenko.app.ui.components.SenkoMenuPlacement
import com.usesenko.app.ui.components.SenkoMenuDivider
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoChip
import androidx.annotation.StringRes
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Density
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.VolumeUp
import androidx.compose.material.icons.outlined.ChatBubbleOutline
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.ContentCut
import androidx.compose.material.icons.outlined.ContentPaste
import androidx.compose.material.icons.outlined.ContentPasteGo
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.LibraryAdd
import androidx.compose.material.icons.outlined.Speed
import androidx.compose.material.icons.outlined.Tonality
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.SemanticsPropertyReceiver
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.editor.EditorTip
import org.json.JSONArray
import org.json.JSONObject
import androidx.compose.ui.AbsoluteAlignment
import androidx.compose.foundation.layout.absoluteOffset
import com.usesenko.app.ui.direction.ReadingDirection
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTone

/** A timeline clip an action works on: its id, its track and where it sits (ticks). */
data class VideoClipRef(val clip: Long, val track: Long, val start: Long, val end: Long)

/** Where a clip's long-press menu is open: on its timeline tile or on its box on the preview. */
data class VideoClipMenuTarget(val clip: Long, val preview: Boolean)

/**
 * The long-press menu's actions (tags `videos.menu.<key>`). Each sends its commands in order; `timeline.select` is no undo
 * step, so every action is one step.
 * - Duplicate is `timeline.move {copy, insert}` to the clip's end: FilmCraft's `edit.duplicate` copies a Project-panel
 *   item, not a timeline clip (task 12 ruling).
 * - Split selects the clip first, so `sequence.addEdit` cuts that clip at the playhead (and only it).
 * - Ask Senko (V5) sends nothing: it opens the Ask card about the menu's clip (or the preview's title), in a section of its
 *   own; its row draws the Senko mark ([icon] is unused for it).
 * iOS twin: `VideoMenuAction` (VideoContextBar.swift).
 */
enum class VideoMenuAction(val key: String, val icon: ImageVector, @StringRes val label: Int) {
    Cut("cut", Icons.Outlined.ContentPasteGo, R.string.videos_action_cut),
    Copy("copy", Icons.Outlined.ContentCopy, R.string.videos_label_copy),
    Paste("paste", Icons.Outlined.ContentPaste, R.string.videos_action_paste),
    Duplicate("duplicate", Icons.Outlined.LibraryAdd, R.string.videos_action_duplicate),
    Delete("delete", Icons.Outlined.Delete, R.string.videos_delete),
    Split("split", Icons.Outlined.ContentCut, R.string.videos_tool_split),
    AskSenko("askSenko", Icons.Outlined.ChatBubbleOutline, R.string.editor_ask);

    val isDestructive: Boolean get() = this == Delete
    /** Opens Ask Senko instead of sending commands. */
    val opensAsk: Boolean get() = this == AskSenko
    /** A divider goes above it. */
    val startsSection: Boolean get() = this == Duplicate || this == Delete || this == AskSenko

    fun commands(selection: VideoClipRef): List<Pair<String, JSONObject>> {
        val select = "timeline.select" to JSONObject().put("clips", JSONArray().put(selection.clip))
        return when (this) {
            Cut -> listOf(select, "edit.cut" to JSONObject())
            Copy -> listOf(select, "edit.copy" to JSONObject())
            Paste -> listOf("edit.paste" to JSONObject())
            Duplicate -> listOf("timeline.move" to JSONObject()
                .put("moves", JSONArray().put(JSONObject().put("clip", selection.clip).put("track", selection.track).put("time", selection.end)))
                .put("insert", true).put("copy", true))
            Delete -> listOf("edit.clear" to JSONObject().put("clips", JSONArray().put(selection.clip)))
            Split -> listOf(select, "sequence.addEdit" to JSONObject())
            AskSenko -> emptyList()
        }
    }

    companion object {
        /** The menu's order: the clipboard, then the clip, Delete, then Ask Senko in its own section. */
        val menuOrder = listOf(Cut, Copy, Paste, Duplicate, Split, Delete, AskSenko)
    }
}

/**
 * The context bar's actions (tags `videos.context.<key>`): Split, Duplicate and Delete send commands as the menu's do; Trim,
 * Speed, Volume and Effects open the form the editor already has for them; Ask Senko (last, the Senko mark) opens the Ask
 * card about the clip. iOS twin: `VideoContextAction`.
 */
enum class VideoContextAction(val key: String, val icon: ImageVector, @StringRes val label: Int) {
    Split("split", Icons.Outlined.ContentCut, R.string.videos_tool_split),
    Trim("trim", com.usesenko.app.ui.editor.EditorGlyphs.Trim, R.string.videos_label_trim),
    Speed("speed", Icons.Outlined.Speed, R.string.videos_action_speed),
    Volume("volume", Icons.AutoMirrored.Outlined.VolumeUp, R.string.videos_label_volume),
    // A filter, never a sparkle (Senko's mark is for Senko's own features).
    Effects("effects", Icons.Outlined.Tonality, R.string.videos_tool_effects),
    Duplicate("duplicate", Icons.Outlined.LibraryAdd, R.string.videos_action_duplicate),
    Delete("delete", Icons.Outlined.Delete, R.string.videos_delete),
    AskSenko("askSenko", Icons.Outlined.ChatBubbleOutline, R.string.editor_ask);

    val isDestructive: Boolean get() = this == Delete
    /** Opens Ask Senko (no form, no commands); the chip draws the Senko mark. */
    val opensAsk: Boolean get() = this == AskSenko

    /** The form it opens (the Trim form, `clip.speedDuration`, `clip.audioGain`, the Effects tool), or null. */
    val form: String? get() = when (this) {
        Trim -> "timeline.trim"
        Speed -> "clip.speedDuration"
        Volume -> "clip.audioGain"
        Effects -> "effects.apply"
        else -> null
    }

    /** The menu action with the same commands (null for a form). */
    val menuAction: VideoMenuAction? get() = when (this) {
        Split -> VideoMenuAction.Split
        Duplicate -> VideoMenuAction.Duplicate
        Delete -> VideoMenuAction.Delete
        else -> null
    }

    fun commands(selection: VideoClipRef): List<Pair<String, JSONObject>> = menuAction?.commands(selection).orEmpty()
}

/**
 * The phone bar's room: the clip's name leads ([NAME_MAX_DP] at most, [LEADING_DP] in from the edge), the actions take the
 * rest and never less than [ACTIONS_MIN_DP] (about two chips): the name truncates first, and the actions scroll sideways
 * when they don't fit. iOS twin: VideoContextBar's name frame and its actions' `minWidth`.
 */
internal object VideoContextBarRules {
    const val NAME_MAX_DP = 140f
    const val ACTIONS_MIN_DP = 96f
    const val LEADING_DP = 16f
    const val TRAILING_DP = 8f
    const val GAP_DP = 8f
    /** Text in the bar stops growing here, so the row keeps its 48 dp (its height is shared with the layouts). */
    const val TEXT_SCALE_CAP = 1.3f
    /** The name's width in a bar [barDp] wide. */
    fun nameWidth(barDp: Float): Float = (barDp - LEADING_DP - TRAILING_DP - GAP_DP - ACTIONS_MIN_DP).coerceIn(0f, NAME_MAX_DP)
}

/** The selected clip, as the timeline holds it. */
internal val VideosModel.selectedClipRef: VideoClipRef? get() = selected?.optLong("clip")?.let { timeline.clipRef(it) }

/**
 * The selected clip's bar on phones and tabletop (above the tool strip; wide and landscape put Split, Duplicate and Delete
 * on the timeline toolbar and the rest in the Clip list): the clip's name
 * leading, then every action as an ember icon-and-label button in a 48 dp target (Ask Senko last, with the Senko mark),
 * packed trailing; when they don't fit they scroll sideways ([VideoContextBarRules]). Disabled actions are dimmed. One 48 dp
 * row (its height is shared with the layouts), its text capped. [locked]: a form is open beside it (the Fold, tablets): its
 * actions wait. [open] opens a form by its command id, as the tool strip does. iOS twin: `VideoContextBar`.
 */
@Composable internal fun VideoContextBar(model: VideosModel, locked: Boolean, modifier: Modifier = Modifier, open: (String) -> Unit) {
    val ref = model.selectedClipRef ?: return
    val name = model.selected?.mediaName().orEmpty()
    val hasCommand: (String) -> Boolean = { id -> model.commands.objects().any { it.optString("id") == id } }
    val outer = LocalDensity.current
    CompositionLocalProvider(LocalDensity provides Density(outer.density, minOf(outer.fontScale, VideoContextBarRules.TEXT_SCALE_CAP))) {
        BoxWithConstraints(modifier.fillMaxWidth().height(48.dp).testTag("videos.context"), contentAlignment = Alignment.CenterStart) {
            val nameWidth = VideoContextBarRules.nameWidth(maxWidth.value)
            Row(Modifier.fillMaxWidth().padding(start = VideoContextBarRules.LEADING_DP.dp, end = VideoContextBarRules.TRAILING_DP.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(VideoContextBarRules.GAP_DP.dp)) {
                Text(name, Modifier.widthIn(max = nameWidth.dp), style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold),
                    color = MaterialTheme.colorScheme.onSurface, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                BoxWithConstraints(Modifier.weight(1f)) {
                    val room = maxWidth
                    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState())) {
                        Row(Modifier.widthIn(min = room), horizontalArrangement = Arrangement.spacedBy(2.dp, Alignment.End),
                            verticalAlignment = Alignment.CenterVertically) {
                            for (action in VideoContextAction.entries) {
                                val enabled = !locked && model.timeline.actionEnabled(action, ref, hasCommand)
                                ContextChip(action, enabled) { model.timeline.performContext(action, ref, open) }
                            }
                        }
                    }
                }
            }
        }
    }
}

/**
 * One action as a Style action chip: its icon in ember (Ask Senko: the Senko mark), its label on one line, a 48 dp
 * target; dimmed and inert when disabled. TalkBack reads the label once, as the chip's name.
 */
// style: exception (Style composition: composes EditorTip and SenkoChip; draws no control look of its own)
@Composable private fun ContextChip(action: VideoContextAction, enabled: Boolean, onClick: () -> Unit) {
    val label = stringResource(action.label)
    val icon = if (action.opensAsk) ImageVector.vectorResource(R.drawable.senko_mark) else action.icon
    EditorTip(label) { tip ->
        SenkoChip(label, icon, selected = null, onClick = onClick, modifier = tip.testTag("videos.context.${action.key}"),
            enabled = enabled, emberIcon = true, singleLine = true)
    }
}

/**
 * The clip's long-press menu, a dropdown anchored where it is placed (the clip's timeline tile or its box on the preview):
 * Cut, Copy, Paste, Duplicate, Split and Delete (error color), then Ask Senko (the Senko mark, ember) in its own section.
 * Paste waits for a Cut or Copy in this session.
 */
// style: exception (Style composition: composes SenkoMenu, its divider and rows at a press-point anchor (a 1 dp box); draws no control look of its own)
@Composable internal fun VideoClipMenu(model: VideosModel, target: VideoClipMenuTarget, at: androidx.compose.ui.unit.DpOffset? = null) {
    val timeline = model.timeline
    val expanded = timeline.menu == target
    val ref = timeline.clipRef(target.clip)
    // Anchored at the press point (dp in the anchor): at the finger on a long tile or box, not at the anchor's start edge.
    val point = (at ?: timeline.menuAt).takeIf { expanded } ?: androidx.compose.ui.unit.DpOffset.Zero
    // The press point is physical (pointer coordinates in the anchor), so the anchor is placed physically in every
    // direction; only the menu itself reads in the app direction (the anchor may sit in a timeline or picture island).
    Box(Modifier.pressPointAnchor(point)) {
    ReadingDirection {
    SenkoMenu(expanded && ref != null, onDismissRequest = { if (timeline.menu == target) timeline.menu = null },
        modifier = Modifier.testTag("videos.menu"), placement = SenkoMenuPlacement.InsideMargin) {
        if (ref == null) return@SenkoMenu
        for (action in VideoMenuAction.menuOrder) {
            if (action.startsSection) SenkoMenuDivider()
            SenkoMenuItem(stringResource(action.label), onClick = { timeline.perform(action, ref) },
                modifier = Modifier.testTag("videos.menu.${action.key}"), icon = action.icon, enabled = timeline.actionEnabled(action, ref),
                tone = when {
                    action.isDestructive -> SenkoMenuTone.Destructive
                    // Senko's own action: the ember mark and an ember label, as before and as on iOS.
                    action.opensAsk -> SenkoMenuTone.Senko
                    else -> SenkoMenuTone.Default
                })
        }
    }
    }
    }
}

/**
 * A 1 dp anchor at a physical press point (dp from the parent's top-left), in either layout direction. It fills the
 * parent first, so a mirrored parent's start alignment can't move it; the menu anchors to the inner 1 dp box.
 */
internal fun Modifier.pressPointAnchor(point: androidx.compose.ui.unit.DpOffset): Modifier =
    fillMaxSize().wrapContentSize(AbsoluteAlignment.TopLeft).absoluteOffset(point.x, point.y).size(1.dp).testTag("videos.menu.anchor")

/** TalkBack's custom actions on a clip: the menu's actions that apply now. */
internal fun SemanticsPropertyReceiver.clipMenuActions(model: VideosModel, ref: VideoClipRef?, label: (Int) -> String) {
    if (ref == null) return
    customActions = VideoMenuAction.menuOrder.filter { model.timeline.actionEnabled(it, ref) }.map { action ->
        CustomAccessibilityAction(label(action.label)) { model.timeline.perform(action, ref); true }
    }
}
