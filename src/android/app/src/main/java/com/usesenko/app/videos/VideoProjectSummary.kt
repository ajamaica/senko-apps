package com.usesenko.app.videos

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import org.json.JSONObject

/** The project summary's values, as the title row writes them. iOS twin: VideoProjectSummary's statics. */
object VideoProjectSummaryRules {
    private fun rate(sequence: JSONObject) = sequence.optJSONObject("settings")?.optJSONObject("frame_rate")

    /** `1920 × 1080`. */
    fun size(sequence: JSONObject): String {
        val settings = sequence.optJSONObject("settings")
        return "${settings?.optLong("width") ?: 0} × ${settings?.optLong("height") ?: 0}"
    }

    /** `30 fps`, `29.97 fps` ([fps] puts the number in the translated `videos_fps`). */
    fun frameRate(sequence: JSONObject, fps: (String) -> String = { "$it fps" }): String = // l10n-ok: a JVM-test default
        VideosChrome.frameRateText(rate(sequence)?.optLong("num", 30) ?: 30, rate(sequence)?.optLong("den", 1) ?: 1, fps)

    /** `0:12` (`1:02:05` from an hour up). */
    fun length(sequence: JSONObject): String =
        VideosChrome.durationText(sequence.optLong("durationFrames"), rate(sequence)?.optLong("num", 30) ?: 30, rate(sequence)?.optLong("den", 1) ?: 1)
}

/**
 * The wide inspector's Properties with nothing selected and no form open (`videos.inspector.project`): the project's name,
 * picture size, frame rate and length, and Project settings, which opens its form (`sequence.settings`) in place
 * ([openSettings]). iOS twin: VideoProjectSummary.
 */
@Composable
internal fun VideoProjectSummary(model: VideosModel, openSettings: () -> Unit) {
    val sequence = model.sequence
    val fps = stringResource(R.string.videos_fps, "%s")
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 12.dp).testTag("videos.inspector.project"),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        VideoFormSection {
            SummaryRow(stringResource(R.string.videos_label_name), model.projectTitle.ifBlank { stringResource(R.string.videos_untitled) }, "name")
            SummaryRow(stringResource(R.string.videos_label_size), VideoProjectSummaryRules.size(sequence), "size")
            SummaryRow(stringResource(R.string.videos_label_frame_rate), VideoProjectSummaryRules.frameRate(sequence) { fps.replace("%s", it) }, "frameRate")
            SummaryRow(stringResource(R.string.videos_project_length), VideoProjectSummaryRules.length(sequence), "length")
        }
        VideoFormSection {
            VideoActionRow(stringResource(R.string.videos_label_project_settings), Icons.Outlined.Settings,
                !model.editsRefused && model.commands.objects().any { it.optString("id") == "sequence.settings" },
                Modifier.testTag("videos.inspector.project.settings"), onClick = openSettings)
        }
    }
}

/** A summary row: the label in ink, the value secondary and trailing (tabular figures, one line). */
@Composable private fun SummaryRow(label: String, value: String, id: String) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).semantics(mergeDescendants = true) {}.testTag("videos.inspector.project.$id"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(label, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurface)
        Text(value, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium.copy(fontFeatureSettings = "tnum", textAlign = TextAlign.End),
            color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
    }
}
