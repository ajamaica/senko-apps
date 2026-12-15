package com.usesenko.app.ui.chat

import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionButton
import android.content.Context
import android.content.Intent
import androidx.compose.material.icons.outlined.ErrorOutline
import com.usesenko.app.ui.components.LocalSenkoPassingNotes
import com.usesenko.app.ui.components.SenkoPassingNoteState
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.IosShare
import androidx.compose.material.icons.filled.UnfoldMore
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import com.usesenko.app.R
import com.usesenko.app.diagnostics.CONTENT_DIAG_MIN_CHARS
import com.usesenko.app.diagnostics.ContentDiag
import com.usesenko.app.diagnostics.HangDetector
import com.usesenko.app.logging.AppLogger
import java.io.File
import java.util.Locale

internal const val LARGE_MESSAGE_THRESHOLD_CHARS = 32_000
internal const val LARGE_MESSAGE_PREVIEW_CHARS = 8_000
internal const val STREAM_DEGRADE_CHARS = 8_000

private class StreamRenderHistory { var usedFallback = false }
private val unsafeExportCharacters = Regex("[^A-Za-z0-9._-]")

internal fun shouldCollapse(content: String, isStreaming: Boolean): Boolean =
    !isStreaming && content.length > LARGE_MESSAGE_THRESHOLD_CHARS

@Composable
internal fun LargeContentGuard(
    content: String,
    isStreaming: Boolean,
    stableKey: String,
    renderer: @Composable () -> Unit,
) {
    val history = remember(stableKey) { StreamRenderHistory() }
    val breaker by HangDetector.renderBreakerActive.collectAsState()
    if (isStreaming && (breaker || content.length > STREAM_DEGRADE_CHARS)) {
        history.usedFallback = true
        LaunchedEffect(stableKey, content.length / 2_000) {
            AppLogger.info("Perf", "[Perf][ContentDiag] stream-degrade key=$stableKey breaker=$breaker " +
                "threshold=$STREAM_DEGRADE_CHARS " + ContentDiag.summarize(content).asLogFields())
        }
        DegradedStreamView(content)
    } else if (shouldCollapse(content, isStreaming)) {
        LaunchedEffect(stableKey) {
            AppLogger.info("LargeContentGuard", "collapse key=$stableKey chars=${content.length} threshold=$LARGE_MESSAGE_THRESHOLD_CHARS")
        }
        var expanded by rememberSaveable(stableKey) { mutableStateOf(false) }
        if (expanded) {
            renderer()
        } else {
            LargeContentBadge(content, stableKey) { expanded = true }
        }
    } else {
        if (!isStreaming && history.usedFallback) {
            history.usedFallback = false
            AppLogger.info("Perf", "[Perf][ContentDiag] stream-end-swap key=$stableKey " +
                ContentDiag.summarize(content).asLogFields())
        }
        if (content.length >= CONTENT_DIAG_MIN_CHARS) {
            DisposableEffect(stableKey, content) {
                val messageId = stableKey.split(':').getOrElse(1) { stableKey }
                ContentDiag.setCurrentRender("", messageId, ContentDiag.summarize(content))
                onDispose { ContentDiag.clearCurrentRender(messageId) }
            }
        }
        renderer()
    }
}

/** Shown text of a degraded stream: everything up to this many characters, then only its tail. */
private const val DEGRADED_TAIL_CHARS = 4_000

/** A stream too large (or too slow) to lay out as markdown: a notice over the plain text, or its tail. */
@Composable
private fun DegradedStreamView(content: String) {
    val shown = if (content.length > DEGRADED_TAIL_CHARS) "…${content.takeLast(DEGRADED_TAIL_CHARS)}" else content
    val colors = MaterialTheme.colorScheme
    val type = MaterialTheme.typography
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(stringResource(R.string.chat_stream_degraded_notice), color = colors.onSurfaceVariant, style = type.labelSmall)
        Text(shown, color = colors.onSurface, style = type.bodyMedium)
    }
}

@Composable
internal fun LargeContentBadge(content: String, stableKey: String, onExpand: () -> Unit) {
    val context = LocalContext.current
    val notes = LocalSenkoPassingNotes.current
    // The exported note shows once the share sheet closes, so it is not left playing behind it.
    val exported = context.getString(R.string.chat_message_large_export_ok)
    val chooser = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        notes.show(exported, Icons.Default.IosShare)
    }
    val palette = MaterialTheme.colorScheme
    // style: exception (Chat content: a collapsed large message in the conversation)
    val shape = RoundedCornerShape(12.dp)
    Column(
        modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp)
            .background(palette.surfaceVariant.copy(alpha = 0.5f), shape)
            // style: exception (Chat content: a collapsed large message in the conversation)
            .border(0.5.dp, palette.outline.copy(alpha = 0.4f), shape)
            .padding(horizontal = 14.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Text(
            if (content.length > LARGE_MESSAGE_PREVIEW_CHARS) content.take(LARGE_MESSAGE_PREVIEW_CHARS) + "…" else content,
            style = MaterialTheme.typography.bodyMedium,
            color = palette.onSurface.copy(alpha = 0.85f),
        )
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            val size = when {
                content.length < 1_000 -> "${content.length} B"
                content.length < 1_000_000 -> "${content.length / 1_000} KB"
                else -> "%.1f MB".format(Locale.US, content.length / 1_000_000.0)
            }
            Text(stringResource(R.string.chat_message_large_collapsed_title, size),
                style = MaterialTheme.typography.labelMedium, color = palette.onSurfaceVariant)
            Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                SenkoActionButton(stringResource(R.string.chat_message_large_expand), Icons.Default.UnfoldMore, onClick = {
                    AppLogger.info("LargeContentGuard", "expand requested key=$stableKey chars=${content.length}")
                    onExpand()
                }, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
                SenkoActionButton(stringResource(R.string.chat_message_large_export), Icons.Default.IosShare,
                    onClick = { exportLargeMessage(context, notes, content, stableKey)?.let(chooser::launch) },
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
            }
        }
    }
}

/** The share sheet for [content] written to a cache file, or null (with a note) when the file could not be written. */
private fun exportLargeMessage(context: Context, notes: SenkoPassingNoteState, content: String, stableKey: String): Intent? {
    return try {
        val directory = File(context.cacheDir, "large-messages").apply { mkdirs() }
        val safeKey = unsafeExportCharacters.replace(stableKey, "_").take(64)
        val file = File(directory, "msg-$safeKey-${System.currentTimeMillis()}.txt")
        file.writeText(content, Charsets.UTF_8)
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
        val send = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_STREAM, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        Intent.createChooser(send, context.getString(R.string.chat_message_large_export))
    } catch (failure: Exception) {
        AppLogger.warning("LargeContentGuard", "export failed: ${failure.message}")
        notes.show(context.getString(R.string.chat_message_large_export_fail), Icons.Outlined.ErrorOutline)
        null
    }
}
