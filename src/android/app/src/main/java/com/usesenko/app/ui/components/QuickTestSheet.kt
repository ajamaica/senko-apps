package com.usesenko.app.ui.components

import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.ui.DisplayBitmapLimits
import com.usesenko.app.ui.camera.findActivity
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

@Composable
fun QuickTestSheet(entry: ModelEntry, providerRepository: ProviderRepository, onDismiss: () -> Unit) {
    val context = LocalContext.current
    key(entry) {
        ModelProbeSheet(entry.model.displayName, entry.model.id, applicableKinds(entry), onDismiss, key = entry.id) {
            performTest(it, entry, providerRepository, context)
        }
    }
}

/**
 * The quick test caller [tag] has open, if any. The open entry is kept with its run in [ModelProbeHolder], so a
 * rotation shows the same sheet and result; when the caller leaves for any other reason, the quick test closes and its
 * run stops. Open one with `viewModel<ModelProbeHolder>().openQuickTest(tag, entry)`.
 */
@Composable
fun OpenQuickTestSheet(tag: String, providerRepository: ProviderRepository) {
    val holder = viewModel<ModelProbeHolder>()
    val activity = LocalContext.current.findActivity()
    DisposableEffect(tag) {
        holder.quickTestShown(tag)
        onDispose { holder.quickTestLeft(tag, activity?.isChangingConfigurations == true) }
    }
    holder.openQuickTest(tag)?.let { entry ->
        QuickTestSheet(entry, providerRepository, onDismiss = { holder.closeQuickTest(tag) })
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ModelProbeSheet(name: String, modelId: String, kinds: List<QuickTestKind>, onDismiss: () -> Unit,
                             key: String = modelId, perform: suspend (QuickTestKind) -> QuickTestState) {
    // The run is held by the screen's view model and kept by [key] (the model entry): a rotation shows the same run and
    // its result, and does not send the (possibly paid) probes again. Leaving for any other reason stops it.
    val holder = viewModel<ModelProbeHolder>()
    val activity = LocalContext.current.findActivity()
    val currentOperation = rememberUpdatedState(perform)
    val session = holder.session(key, kinds) { currentOperation.value(it) }
    LaunchedEffect(key) { holder.ensureStarted(key) }
    DisposableEffect(key) { onDispose { holder.left(key, activity?.isChangingConfigurations == true) } }
    val snapshot by session.state.collectAsState()
    val close = { holder.close(key); onDismiss() }
    ModalBottomSheet(onDismissRequest = close, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        ProbeSheetContent(name, modelId, snapshot, onRerun = session::start, onDone = close)
    }
}

@Composable
private fun ProbeSheetContent(name: String, modelId: String, snapshot: ModelProbeSession.Snapshot,
                              onRerun: () -> Unit, onDone: () -> Unit) {
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.quicktest_title), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
            SenkoIconButton(Icons.Default.Refresh, stringResource(R.string.quicktest_run_again), onRerun, selected = null,
                enabled = !snapshot.running, modifier = Modifier.testTag("probe.rerun"))
            SenkoActionButton(stringResource(R.string.quicktest_done), Icons.Default.Check, onDone, SenkoActionKind.Secondary,
                SenkoActionSize.Compact)
        }
        Column {
            Text(name, style = MaterialTheme.typography.titleMedium)
            Text(modelId, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        snapshot.rows.forEach { row -> key(snapshot.generation, row.kind) { ProbeResultCard(row) } }
    }
}

@Composable
private fun ProbeResultCard(row: ModelProbeSession.Row) {
    Surface(shape = MaterialTheme.shapes.medium, color = MaterialTheme.colorScheme.surfaceContainerLow) {
        Column(Modifier.fillMaxWidth().padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            ProbeHeader(row)
            Box(Modifier.testTag("probe.result.${row.kind.name}")) { ProbeBody(row.result) }
        }
    }
}

@Composable
private fun ProbeHeader(row: ModelProbeSession.Row) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(when (row.kind) {
            QuickTestKind.TEXT -> R.string.quicktest_kind_text
            QuickTestKind.IMAGE_GEN -> R.string.quicktest_kind_image
            QuickTestKind.SPEECH_OUT -> R.string.quicktest_kind_speech
            QuickTestKind.TRANSCRIPTION -> R.string.quicktest_kind_transcription
        }), Modifier.weight(1f), style = MaterialTheme.typography.titleSmall)
        when (row.result) {
            QuickTestState.Running -> SenkoSpinner(size = SenkoControl.Spinner.regular, color = MaterialTheme.colorScheme.primary)
            is QuickTestState.Failure -> Icon(Icons.Default.Cancel, null, tint = MaterialTheme.colorScheme.error)
            else -> {
                Icon(Icons.Default.CheckCircle, null, tint = MaterialTheme.colorScheme.primary)
                if (row.elapsedMs > 0) Text("%.1fs".format(row.elapsedMs / 1000.0), style = MaterialTheme.typography.labelSmall)
            }
        }
    }
}

@Composable
private fun ProbeBody(result: QuickTestState) {
    when (result) {
        QuickTestState.Running -> Text(stringResource(R.string.quicktest_testing), style = MaterialTheme.typography.bodySmall)
        is QuickTestState.TextReply -> SelectionContainer { Text(result.text) }
        is QuickTestState.Failure -> SelectionContainer { Text(result.message, style = MaterialTheme.typography.bodySmall) }
        is QuickTestState.ImageReply -> ProbeImageResult(result.data)
        is QuickTestState.AudioReply -> ProbeAudioResult(result.data)
    }
}

private sealed interface ProbeImage {
    data object Decoding : ProbeImage
    data object Unreadable : ProbeImage
    data class Ready(val bitmap: ImageBitmap) : ProbeImage
}

@Composable
private fun ProbeImageResult(data: ByteArray) {
    val image by produceState<ProbeImage>(ProbeImage.Decoding, data) { value = decodeProbeImage(data) }
    when (val current = image) {
        ProbeImage.Decoding -> Unit
        ProbeImage.Unreadable -> Text(pluralStringResource(R.plurals.quicktest_received_bytes_undecodable, data.size, data.size))
        is ProbeImage.Ready -> Image(current.bitmap, null, modifier = Modifier.fillMaxWidth().heightIn(max = 220.dp))
    }
}

/** A provider decides the image's size, so it decodes off the main thread and capped. */
private suspend fun decodeProbeImage(data: ByteArray): ProbeImage = withContext(Dispatchers.Default) {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(data, 0, data.size, bounds)
    val options = BitmapFactory.Options().apply {
        inSampleSize = probeSampleSize(bounds.outWidth, bounds.outHeight, DisplayBitmapLimits.MAX_DISPLAY_EDGE_PX)
    }
    BitmapFactory.decodeByteArray(data, 0, data.size, options)
        ?.let { ProbeImage.Ready(it.asImageBitmap()) } ?: ProbeImage.Unreadable
}

/** The smallest power of two that brings both edges within [maxEdge]. */
internal fun probeSampleSize(width: Int, height: Int, maxEdge: Int): Int {
    var sample = 1
    while (maxOf(width, height) / sample > maxEdge) sample *= 2
    return sample
}

@Composable
private fun ProbeAudioResult(data: ByteArray) {
    val context = LocalContext.current
    val player = remember(data) {
        runCatching { ProbePlayback(context, data) }
            .onFailure { AppLogger.warning("QuickTest", "Audio reply can't play: ${it.javaClass.simpleName}") }
            .getOrNull()
    }
    var playing by remember { mutableStateOf(false) }
    fun play() { playing = player?.play { playing = false } == true }
    DisposableEffect(player) { onDispose { player?.close() } }
    LaunchedEffect(player) { play() }
    Row(verticalAlignment = Alignment.CenterVertically) {
        SenkoIconButton(if (playing) Icons.Default.GraphicEq else Icons.Default.PlayArrow,
            stringResource(if (playing) R.string.quicktest_audio_play else R.string.quicktest_audio_replay),
            { if (!playing) play() }, selected = null, modifier = Modifier.testTag("probe.play"))
        Text("%.1f KB".format(data.size / 1024.0), style = MaterialTheme.typography.bodySmall)
    }
}
