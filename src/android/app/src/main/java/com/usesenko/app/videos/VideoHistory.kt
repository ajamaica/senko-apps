package com.usesenko.app.videos

import android.content.res.Resources
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import com.usesenko.app.ui.editor.EditorHistoryRow
import com.usesenko.app.ui.editor.EditorHistorySheet
import org.json.JSONObject

/** A formatted label: [prefix] and the argument after it, shown through [format] (its `%@`). [effect]: the argument is an
 *  effect id or name, shown as the app names that effect when it is one; otherwise (a file, a generator) it shows as is. */
internal data class VideoHistoryPattern(val prefix: String, val format: String, val effect: Boolean)

/**
 * History's step labels: FilmCraft's undo label ("Add Edit", "Apply Cross Dissolve") → the text the row shows, in the
 * editor's words. A literal label is looked up in [VideoHistoryLabelTable] (mirroring src/shared/videos/ui/history-labels.json);
 * a formatted one by its prefix, whose format takes the rest of the label; anything else shows verbatim. iOS twin:
 * VideoHistoryLabels (VideoHistory.swift).
 */
internal object VideoHistoryLabels {
    /** The row text for [engineLabel]. [effects]: the project's effect ids → names (the engine's catalog). [text]: an English
     *  display string in the app's language; [format]: a pattern's format with its argument; [effectText]: an effect name
     *  as the app shows it (sentence case, translated). The defaults give the English. */
    fun display(engineLabel: String, effects: Map<String, String> = emptyMap(), text: (String) -> String = { it },
                format: (String, String) -> String = ::substitute, effectText: (String) -> String = ::videoTitle): String {
        VideoHistoryLabelTable.labels[engineLabel]?.let { return text(it) }
        for (pattern in VideoHistoryLabelTable.patterns) {
            if (!engineLabel.startsWith(pattern.prefix)) continue
            val argument = engineLabel.substring(pattern.prefix.length)
            if (argument.isBlank()) continue
            val shown = if (pattern.effect) effectName(argument, effects, effectText) ?: argument else argument
            return format(pattern.format, shown)
        }
        return engineLabel
    }

    /** [argument] as the app shows that effect, or null when it is no effect: an id of the project's effect list, one of its
     *  names, or a name the effect catalog has a string for. Any other snake_case word is no effect. */
    private fun effectName(argument: String, effects: Map<String, String>, effectText: (String) -> String): String? {
        effects[argument]?.takeIf { it.isNotEmpty() }?.let { return effectText(it) }
        if (argument in effects.values) return effectText(argument)
        if (VideoEffectStrings.key(videoTitle(argument), VideoEffectRole.NAME) in VideoEffectStrings.table) return effectText(argument)
        return null
    }

    /** [format] with its one argument (`%@`, `%s` or `%1$s`) replaced by [argument] as text: a `%` in a file name stays. */
    fun substitute(format: String, argument: String): String {
        val match = Regex("%(?:1\\$)?[@s]").find(format) ?: return format
        return format.substring(0, match.range.first) + argument + format.substring(match.range.last + 1)
    }

    /** The row text in the app's language: resources for the table's strings (English for any it lacks). */
    fun display(engineLabel: String, effects: Map<String, String>, resources: Resources): String = display(engineLabel, effects,
        text = { english -> VideoHistoryLabelTable.strings[english]?.let(resources::getString) ?: english },
        format = { format, argument -> VideoHistoryLabelTable.strings[format]?.let { resources.getString(it, argument) } ?: substitute(format, argument) },
        effectText = { videoEffectText(it, VideoEffectRole.NAME, resources) })
}

/** What History's jump needs from the editor (VideosModel; a recorder in VideoHistoryTest). */
interface VideoHistoryHost {
    val snapshot: JSONObject
    /** A jump waits: no project, work running, a voice-over recording, or a clip action's commands on their way. */
    val locked: Boolean
    /** Drops a preview gesture (a handle drag) and a ruler scrub without committing them. */
    fun cancelPreviewGesture()
    /** Stops playback without committing; the frame it reached, or null when it was not playing. */
    fun stopPlayback(): Long?
    /** Commits the playhead at [frame] (a jump dropped after playback stopped). */
    fun restorePlayhead(frame: Long)
    /** [action] once a title being typed (and a Title panel change) is written and has landed. */
    fun afterSettling(action: () -> Unit)
    /** Runs [steps] in order as one piece of work (commands, and the [VideoHistoryModel.JUMP_OP] host op), then refreshes. */
    fun runJump(steps: List<Pair<String, JSONObject>>)
}

/** History (V4): the rows of this editor session's steps and a row's tap, a jump to that step. iOS twin: the History
 *  extension of VideosModel (jumpHistory, historyLocked, historyRows). */
class VideoHistoryModel(private val host: VideoHistoryHost) {
    companion object {
        /** The adapter's host op (action 17) that undoes or redoes to a History row in one revision and one save. */
        const val JUMP_OP = "historyJump"
    }

    val locked: Boolean get() = host.locked

    private fun steps(key: String): List<String> = host.snapshot.optJSONObject("history")?.optJSONArray(key)
        ?.let { array -> (0 until array.length()).map { array.optString(it) } }.orEmpty()

    /** The project's effect list (the engine's catalog), id → name. */
    private val effects: Map<String, String> get() {
        val array = host.snapshot.optJSONArray("effects") ?: return emptyMap()
        val out = linkedMapOf<String, String>()
        for (i in 0 until array.length()) array.optJSONObject(i)?.let { out.putIfAbsent(it.optString("id"), it.optString("name")) }
        return out
    }

    /** History's rows: [base] (the project as this session opened it), the steps oldest first (the current one last), then
     *  the undone steps, next redo first (`snapshot.history`, FilmCraft's undo labels). Senko's own steps (history-labels.json's
     *  `senko`: Ask Senko's "Senko Edit") show the Senko mark. [resources]: null shows English. */
    fun rows(base: String, resources: Resources? = null): List<EditorHistoryRow> {
        val effects = effects
        return EditorHistoryRow.rows(steps("past"), steps("redo"), base,
            label = { if (resources == null) VideoHistoryLabels.display(it, effects) else VideoHistoryLabels.display(it, effects, resources) },
            senko = { it in VideoHistoryLabelTable.senko })
    }

    /** A row the jump can go to: in range, and not the current one (the engine refuses it; it would only cost a revision). */
    fun canJump(index: Int): Boolean {
        val current = steps("past").size
        return !host.locked && index >= 0 && index <= current + steps("redo").size && index != current
    }

    /** A History row's tap: the project as it was at row [index] (0 = as opened), one `historyJump` host op. A preview
     *  gesture is dropped, playback stops (the playhead stays where it reached), and a title being typed is written first,
     *  as Undo does; the row is checked again once that lands (the typing's step clears the redo rows). */
    fun jump(index: Int) {
        if (!canJump(index)) return
        host.cancelPreviewGesture()
        val playbackFrame = host.stopPlayback()
        host.afterSettling {
            if (!canJump(index)) {
                playbackFrame?.let(host::restorePlayhead)
                return@afterSettling
            }
            val steps = listOfNotNull(
                playbackFrame?.let { "playhead.set" to JSONObject().put("frame", it) },
                JUMP_OP to JSONObject().put("index", index))
            host.runJump(steps)
        }
    }
}

/** The phone's History sheet (⋯ › History in compact, landscape and tabletop): the shared list over a sheet, the editor
 *  live behind it; [cap] (tabletop) keeps it on the flat half. Tags: rows `videos.history.row.<n>`, Done `videos.history.done`. iOS twin: VideoHistorySheet. */
@Composable
internal fun VideoHistorySheet(model: VideosModel, cap: androidx.compose.ui.unit.Dp? = null, onDismiss: () -> Unit) {
    val resources = LocalContext.current.resources
    val rows = model.history.rows(stringResource(R.string.videos_history_opened), resources)
    EditorHistorySheet(rows, "videos.history", Icons.Outlined.Movie, { model.history.jump(it) }, onDismiss, enabled = !model.history.locked, cap = cap)
}
