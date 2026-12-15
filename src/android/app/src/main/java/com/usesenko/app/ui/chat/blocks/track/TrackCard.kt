package com.usesenko.app.ui.chat.blocks.track

import com.usesenko.app.ui.theme.ChatColors
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Flight
import androidx.compose.material.icons.filled.LocalShipping
import androidx.compose.material.icons.filled.OpenInBrowser
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoBadge
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.SenkoTone
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.chat.blocks.CardErrorLine
import com.usesenko.app.ui.chat.blocks.RichBlockRenderer
import com.usesenko.app.ui.chat.blocks.RichCard
import com.usesenko.app.ui.chat.blocks.RichCardActions
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.chat.blocks.RichFullScreenDialog
import com.usesenko.app.ui.chat.blocks.rememberRichCardActions
import kotlinx.coroutines.launch
import com.usesenko.app.ui.theme.SenkoIconSize

object TrackBlockRenderer : RichBlockRenderer {
    override val language = "track"
    override val maxBytes = TrackBlock.MAX_BYTES
    @Composable override fun Render(body: String): Boolean = TrackCard(body)
}

/**
 * ```track card: status snapshot with "As of", "Refresh" (sendPrompt) and a full-screen timeline
 * with the source link (openURL). Returns false when [body] is not a valid block.
 */
@Composable
fun TrackCard(body: String, modifier: Modifier = Modifier): Boolean {
    val block = remember(body) { TrackBlock.parse(body) } ?: return false
    val actions = rememberRichCardActions(TrackBlockRenderer.language)
    val scope = rememberCoroutineScope()
    var fullScreen by remember { mutableStateOf(false) }

    RichCard(
        openLabel = stringResource(R.string.chat_track_open),
        bodyHeight = TrackBlock.bodyHeightDp(block).dp,
        onOpen = { fullScreen = true },
        modifier = modifier,
        footer = {
            Text(
                stringResource(R.string.chat_track_as_of, TrackCardModel.instantText(block.checkedAt)),
                style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f),
            )
            RefreshAction(actions) { scope.launch { actions.send(block.refreshPrompt) } }
        },
    ) {
        Surface(color = ChatColors.secondaryBg, modifier = Modifier.matchParentSize()) {
            Column(Modifier.padding(horizontal = 12.dp, vertical = 6.dp)) {
                TrackHeader(block, Modifier.height(40.dp))
                block.route?.let {
                    Text(it, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.height(20.dp))
                }
                block.eta?.let {
                    Text(stringResource(R.string.chat_track_eta, TrackCardModel.timeText(it)), style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.height(20.dp))
                }
                block.events.firstOrNull()?.let { e ->
                    Column(Modifier.height(38.dp)) {
                        Text(e.text, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(TrackCardModel.eventSubtitle(e), style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
                Box(Modifier.height(16.dp)) { CardErrorLine(actions.lastError) }
            }
        }
    }
    // State lives in this (card) composition, which stays alive while the dialog is up.
    if (fullScreen) {
        TrackFullScreen(
            block, actions,
            onDismiss = { fullScreen = false },
            // Close only once the prompt went out, so a failure stays visible next to the button.
            onRefresh = { scope.launch { if (actions.send(block.refreshPrompt)) fullScreen = false } },
            // The dialog covers the chat, so close it first; a failure then shows on the inline card.
            onOpenSource = { url -> fullScreen = false; scope.launch { actions.open(url) } },
        )
    }
    return true
}

/** The footer's own click target, so a tap on it refreshes instead of opening the card. */
@Composable
private fun RefreshAction(actions: RichCardActions, onClick: () -> Unit) {
    val label = stringResource(R.string.chat_track_refresh)
    Row(
        Modifier.height(28.dp).clickable(enabled = !actions.busy, onClickLabel = label, onClick = onClick).padding(horizontal = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (actions.busy) {
            SenkoSpinner(size = SenkoControl.Spinner.small)
        } else {
            Icon(Icons.Default.Refresh, contentDescription = null, modifier = Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.primary)
            Text(label, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.padding(start = 4.dp))
        }
    }
}

@Composable
private fun TrackHeader(block: TrackBlock, modifier: Modifier = Modifier) {
    Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Icon(
            if (block.kind == TrackKind.FLIGHT) Icons.Default.Flight else Icons.Default.LocalShipping,
            contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(SenkoIconSize.control),
        )
        Spacer(Modifier.width(8.dp))
        Column(Modifier.weight(1f)) {
            block.carrier?.let {
                Text(it, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Text(block.id, style = MaterialTheme.typography.titleSmall.copy(fontFamily = FontFamily.Monospace),
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Spacer(Modifier.width(4.dp))
        SenkoBadge(block.status.label(), TrackCardModel.role(block.status).tone())
    }
}

@Composable
private fun TrackFullScreen(
    block: TrackBlock, actions: RichCardActions,
    onDismiss: () -> Unit, onRefresh: () -> Unit, onOpenSource: (String) -> Unit,
) {
    RichFullScreenDialog(onDismiss) {
        Row(Modifier.fillMaxWidth().padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            TrackHeader(block, Modifier.weight(1f))
            SenkoCloseButton(onDismiss, Modifier.padding(SenkoSpace.s8), description = stringResource(R.string.chat_track_close))
        }
        Column(Modifier.padding(horizontal = 16.dp)) {
            block.route?.let { Text(it, style = MaterialTheme.typography.bodyMedium) }
            block.eta?.let {
                Text(stringResource(R.string.chat_track_eta, TrackCardModel.timeText(it)), style = MaterialTheme.typography.bodyMedium)
            }
            Text(stringResource(R.string.chat_track_as_of, TrackCardModel.instantText(block.checkedAt)),
                style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            CardErrorLine(actions.lastError)
        }
        LazyColumn(Modifier.weight(1f).fillMaxWidth(), contentPadding = PaddingValues(16.dp)) {
            if (block.events.isEmpty()) {
                item {
                    Text(stringResource(R.string.chat_track_no_events), color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            itemsIndexed(TrackCardModel.timeline(block)) { _, row -> TrackEventRow(row.first, latest = row.second) }
        }
        Row(Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s16), horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            SenkoActionButton(stringResource(R.string.chat_track_refresh), Icons.Default.Refresh, onRefresh,
                kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, loading = actions.busy)
            block.sourceUrl?.let { url ->
                SenkoActionButton(stringResource(R.string.chat_track_source), Icons.Default.OpenInBrowser, { onOpenSource(url) },
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, singleLine = true)
            }
        }
    }
}

@Composable
private fun TrackEventRow(event: TrackEvent, latest: Boolean) {
    Row(Modifier.fillMaxWidth().padding(vertical = 8.dp)) {
        Box(
            Modifier.padding(top = 5.dp).size(10.dp).clip(CircleShape)
                .background(if (latest) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outline),
        )
        Spacer(Modifier.width(12.dp))
        Column {
            Text(event.text, style = MaterialTheme.typography.bodyMedium)
            Text(TrackCardModel.eventSubtitle(event), style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun TrackStatus.label(): String = stringResource(
    when (this) {
        TrackStatus.SCHEDULED -> R.string.chat_track_status_scheduled
        TrackStatus.IN_TRANSIT -> R.string.chat_track_status_in_transit
        TrackStatus.OUT_FOR_DELIVERY -> R.string.chat_track_status_out_for_delivery
        TrackStatus.DELIVERED -> R.string.chat_track_status_delivered
        TrackStatus.DEPARTED -> R.string.chat_track_status_departed
        TrackStatus.LANDED -> R.string.chat_track_status_landed
        TrackStatus.DELAYED -> R.string.chat_track_status_delayed
        TrackStatus.CANCELLED -> R.string.chat_track_status_cancelled
        TrackStatus.EXCEPTION -> R.string.chat_track_status_exception
        TrackStatus.UNKNOWN -> R.string.chat_track_status_unknown
    },
)

private fun TrackStatusRole.tone(): SenkoTone = when (this) {
    TrackStatusRole.POSITIVE -> SenkoTone.Success
    TrackStatusRole.WARNING -> SenkoTone.Warning
    TrackStatusRole.NEGATIVE -> SenkoTone.Error
    TrackStatusRole.NEUTRAL -> SenkoTone.Neutral
    TrackStatusRole.ACTIVE -> SenkoTone.Ember
}
