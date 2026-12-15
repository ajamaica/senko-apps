package com.usesenko.app.videos

import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoRadius
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.AudioFile
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R

// The Media list's parts (the wide inspector's Media tab and the phone's Media sheet; MediaPanel in VideosScreen.kt).

/**
 * The Media list's "Import from" row (the wide inspector's Media tab and the phone's Media sheet): Photos, Files, Audio and Record
 * as four equal tiles (64 dp high, radius 10, raised), an ember icon over each label; TalkBack hears "From Photos", "From
 * Files" and "Record voice-over". Tags `<prefix>.photos`, `.files`, `.record`. iOS twin: VideoMediaImportRow.
 */
@Composable
internal fun VideoMediaImportRow(prefix: String, enabled: Boolean, photos: () -> Unit, files: () -> Unit, audio: () -> Unit, record: () -> Unit) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        ImportTile(stringResource(R.string.videos_media_photos), stringResource(R.string.videos_media_from_photos), Icons.Outlined.PhotoLibrary, enabled, "$prefix.photos", photos)
        ImportTile(stringResource(R.string.videos_media_files), stringResource(R.string.videos_media_from_files), Icons.Outlined.Folder, enabled, "$prefix.files", files)
        ImportTile(stringResource(R.string.videos_tool_audio), stringResource(R.string.videos_tool_audio), Icons.Outlined.AudioFile, enabled, "$prefix.audio", audio)
        ImportTile(stringResource(R.string.videos_media_record), stringResource(R.string.videos_speech_record), Icons.Outlined.Mic, enabled, "$prefix.record", record)
    }
}

@Composable private fun RowScope.ImportTile(label: String, spoken: String, icon: ImageVector, enabled: Boolean, tag: String, onClick: () -> Unit) {
    val ember = MaterialTheme.colorScheme.primary.let { if (enabled) it else it.copy(alpha = SenkoOpacity.disabled) }
    val ink = MaterialTheme.colorScheme.onSurface.let { if (enabled) it else it.copy(alpha = SenkoOpacity.disabled) }
    Surface(onClick = onClick, enabled = enabled, shape = RoundedCornerShape(SenkoRadius.md), color = MaterialTheme.colorScheme.surfaceContainerHigh,
        modifier = Modifier.weight(1f).heightIn(min = 64.dp).semantics { contentDescription = spoken }.testTag(tag)) {
        Column(Modifier.padding(horizontal = 4.dp, vertical = 8.dp), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterVertically)) {
            Icon(icon, null, tint = ember)
            Text(label, style = MaterialTheme.typography.labelMedium, color = ink, maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
        }
    }
}

/** The Media list's empty "Project media": a dashed box (1 dp, the line colour) saying what will be kept there
 *  (`<prefix>.empty`). iOS twin: VideoMediaEmptyBox. */
@Composable
internal fun VideoMediaEmptyBox(prefix: String) {
    val line = MaterialTheme.colorScheme.outlineVariant
    Box(Modifier.fillMaxWidth().heightIn(min = 64.dp)
        .drawBehind {
            val stroke = 1.dp.toPx()
            drawRoundRect(line, topLeft = Offset(stroke / 2, stroke / 2),
                size = Size(size.width - stroke, size.height - stroke), cornerRadius = CornerRadius(10.dp.toPx()),
                style = Stroke(stroke, pathEffect = PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 3.dp.toPx()))))
        }
        .padding(horizontal = 12.dp, vertical = 8.dp).testTag("$prefix.empty"), contentAlignment = Alignment.Center) {
        Text(stringResource(R.string.videos_media_kept_here), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center)
    }
}
