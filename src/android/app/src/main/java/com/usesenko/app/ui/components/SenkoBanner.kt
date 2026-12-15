package com.usesenko.app.ui.components

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.editor.EditorBannerProgress
import com.usesenko.app.ui.editor.EditorBannerRules
import com.usesenko.app.ui.theme.SenkoOpacity

/**
 * Senko Style 1.0 notice banner (moved from `EditorBanner`). An inset banner (ember 8%, radius 12): leading icon, the text, its [detail] (a percentage: tabular, never cut; only the
 * text ellipsizes), a [progress] bar while the card is at least [EditorBannerRules.PROGRESS_MIN_WIDTH_DP] wide, then icon
 * actions ([SenkoBannerAction]). Tags: [tag], its text `tag.text`, detail `tag.detail`, bar `tag.progress`.
 */
@Composable
fun SenkoBanner(text: String, icon: @Composable () -> Unit, tag: String, floating: Boolean = false, detail: String? = null,
                 progress: EditorBannerProgress? = null, wrapLines: Int = 1, actions: @Composable RowScope.() -> Unit) {
    val primary = MaterialTheme.colorScheme.primary
    // [wrapLines] > 1 (Code's sentences): the sentence wraps to that many lines with the actions on a row under it.
    if (wrapLines > 1 && detail == null && progress == null) {
        val frame = if (floating) Modifier.fillMaxWidth() else Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 4.dp)
        Surface(frame.testTag(tag), shape = RoundedCornerShape(12.dp), color = if (floating) Color.Transparent else primary.copy(alpha = SenkoOpacity.bannerTint)) {
            Column(Modifier.padding(start = 12.dp, end = 4.dp, top = 10.dp)) {
                Row(Modifier.padding(end = 8.dp).semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.Top,
                    horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    CompositionLocalProvider(LocalContentColor provides primary) { icon() }
                    Text(text, Modifier.testTag("$tag.text"), style = MaterialTheme.typography.labelLarge, maxLines = wrapLines,
                        overflow = TextOverflow.Ellipsis)
                }
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End, verticalAlignment = Alignment.CenterVertically) {
                    CompositionLocalProvider(LocalContentColor provides primary) { actions() }
                }
            }
        }
        return
    }
    // [floating]: inside a card that already is the surface, so no tint and no outer margin of its own.
    val frame = if (floating) Modifier.fillMaxWidth() else Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 4.dp)
    Surface(frame.testTag(tag), shape = RoundedCornerShape(12.dp), color = if (floating) Color.Transparent else primary.copy(alpha = SenkoOpacity.bannerTint)) {
        BoxWithConstraints {
            val bar = progress != null && EditorBannerRules.showsProgress(maxWidth.value)
            Row(Modifier.heightIn(min = if (floating) 48.dp else 0.dp).padding(start = if (floating) 14.dp else 12.dp, end = 4.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                CompositionLocalProvider(LocalContentColor provides primary) { icon() }
                // One TalkBack node ("Working, 42 %"), as before the detail had its own text.
                Row(Modifier.weight(1f).semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(text, Modifier.weight(1f, fill = false).testTag("$tag.text"), style = MaterialTheme.typography.labelLarge, maxLines = 1,
                        overflow = TextOverflow.Ellipsis)
                    if (detail != null) Text(detail, Modifier.testTag("$tag.detail"), style = MaterialTheme.typography.labelLarge.copy(fontFeatureSettings = "tnum"),
                        maxLines = 1, softWrap = false)
                }
                if (bar) when (progress) {
                    is EditorBannerProgress.Fraction -> LinearProgressIndicator(progress = { progress.value.coerceIn(0f, 1f) }, modifier = Modifier.width(64.dp).testTag("$tag.progress"))
                    else -> LinearProgressIndicator(Modifier.width(64.dp).testTag("$tag.progress"))
                }
                CompositionLocalProvider(LocalContentColor provides primary) { actions() }
            }
        }
    }
}

/**
 * A [SenkoBanner] action (moved from `EditorBannerAction`): icon and semibold label in the banner's
 * ember, 48 dp tall, tagged [tag].
 */
@Composable
fun SenkoBannerAction(label: String, icon: ImageVector, enabled: Boolean, tag: String, onClick: () -> Unit) {
    TextButton(enabled = enabled, onClick = onClick, modifier = Modifier.heightIn(min = 48.dp).testTag(tag)) {
        Icon(icon, null, Modifier.size(18.dp)); Spacer(Modifier.width(6.dp)); Text(label, fontWeight = FontWeight.SemiBold)
    }
}
