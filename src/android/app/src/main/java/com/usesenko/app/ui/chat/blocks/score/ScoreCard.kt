package com.usesenko.app.ui.chat.blocks.score

import com.usesenko.app.ui.theme.ChatColors
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.OpenInBrowser
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.SportsBaseball
import androidx.compose.material.icons.filled.SportsBasketball
import androidx.compose.material.icons.filled.SportsFootball
import androidx.compose.material.icons.filled.SportsHockey
import androidx.compose.material.icons.filled.SportsRugby
import androidx.compose.material.icons.filled.SportsScore
import androidx.compose.material.icons.filled.SportsSoccer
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
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.chat.blocks.CardErrorLine
import com.usesenko.app.ui.chat.blocks.RichBlockRenderer
import com.usesenko.app.ui.chat.blocks.RichCard
import com.usesenko.app.ui.chat.blocks.RichCardActions
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.components.SenkoBadge
import com.usesenko.app.ui.components.SenkoTone
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.chat.blocks.RichFullScreenDialog
import com.usesenko.app.ui.chat.blocks.rememberRichCardActions
import com.usesenko.app.ui.chat.blocks.track.TrackCardModel
import kotlinx.coroutines.launch

object ScoreBlockRenderer : RichBlockRenderer {
    override val language = ScoreBlock.LANGUAGE
    override val maxBytes = ScoreBlock.MAX_BYTES
    @Composable override fun Render(body: String): Boolean = ScoreCard(body)
}

/** ```score card: one game, Refresh (sendPrompt) and a full screen with periods, events and the source link. */
@Composable
fun ScoreCard(body: String, modifier: Modifier = Modifier): Boolean {
    val block = remember(body) { ScoreBlock.parse(body) } ?: return false
    val actions = rememberRichCardActions(ScoreBlockRenderer.language)
    val scope = rememberCoroutineScope()
    var fullScreen by remember { mutableStateOf(false) }

    RichCard(
        openLabel = stringResource(R.string.chat_score_open),
        bodyHeight = ScoreCardModel.bodyHeightDp(block).dp,
        onOpen = { fullScreen = true },
        modifier = modifier,
        footer = {
            Text(
                block.checkedAt?.let { stringResource(R.string.chat_track_as_of, TrackCardModel.instantText(it)) } ?: "",
                style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f),
            )
            RefreshAction(actions) { scope.launch { actions.send(block.refreshPrompt) } }
        },
    ) {
        Surface(color = ChatColors.secondaryBg, modifier = Modifier.matchParentSize()) {
            Column(Modifier.padding(horizontal = 12.dp, vertical = 6.dp)) {
                Header(block, Modifier.height(ScoreCardModel.HEADER_DP.dp))
                TeamRow(block, ScoreSide.AWAY)
                TeamRow(block, ScoreSide.HOME)
                InfoLine(block)
                Box(Modifier.height(16.dp)) { CardErrorLine(actions.lastError) }
            }
        }
    }
    if (fullScreen) {
        RichFullScreenDialog(onDismiss = { fullScreen = false }) {
            Row(Modifier.fillMaxWidth().padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Header(block, Modifier.weight(1f))
                SenkoCloseButton({ fullScreen = false }, Modifier.padding(SenkoSpace.s8), description = stringResource(R.string.chat_score_close))
            }
            Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp)) {
                TeamRow(block, ScoreSide.AWAY)
                TeamRow(block, ScoreSide.HOME)
                InfoLine(block)
                CardErrorLine(actions.lastError)
                if (block.periods.isNotEmpty()) {
                    SectionTitle(stringResource(R.string.chat_score_periods))
                    PeriodTable(block)
                }
                if (block.events.isNotEmpty()) {
                    SectionTitle(stringResource(R.string.chat_score_events))
                    for (e in block.events) {
                        Row(Modifier.fillMaxWidth().padding(vertical = 4.dp)) {
                            Text(e.time ?: "", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.width(56.dp))
                            e.team?.let {
                                Text(block.team(it).label, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold,
                                    maxLines = 1, modifier = Modifier.width(64.dp))
                            }
                            Text(e.text, style = MaterialTheme.typography.bodyMedium)
                        }
                    }
                }
            }
            Row(Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s16), horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                SenkoActionButton(stringResource(R.string.chat_track_refresh), Icons.Default.Refresh,
                    { scope.launch { if (actions.send(block.refreshPrompt)) fullScreen = false } },
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = !actions.busy)
                block.sourceUrl?.let { url ->
                    SenkoActionButton(stringResource(R.string.chat_score_source), Icons.Default.OpenInBrowser,
                        { fullScreen = false; scope.launch { actions.open(url) } },
                        kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, singleLine = true)
                }
            }
        }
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
            Text(label, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary, modifier = Modifier.padding(start = 4.dp))
        }
    }
}

@Composable
private fun Header(block: ScoreBlock, modifier: Modifier = Modifier) {
    Row(modifier, verticalAlignment = Alignment.CenterVertically) {
        Icon(block.sport.icon(), contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(SenkoIconSize.control))
        Spacer(Modifier.width(6.dp))
        Text(block.league ?: "", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        val live = block.status == ScoreStatus.LIVE
        // A live match keeps its dot, beside the badge.
        if (live) {
            Box(Modifier.size(6.dp).clip(CircleShape).background(MaterialTheme.colorScheme.primary))
            Spacer(Modifier.width(SenkoSpace.s4))
        }
        SenkoBadge(block.status.label() + (if (live && block.clock != null) " · ${block.clock}" else ""), block.status.tone())
    }
}

/** The match status's badge tone, by meaning: live and halftime are active (the match is on), final is done. */
private fun ScoreStatus.tone(): SenkoTone = when (this) {
    ScoreStatus.LIVE -> SenkoTone.Ember
    ScoreStatus.HALFTIME -> SenkoTone.Ember
    ScoreStatus.FINAL -> SenkoTone.Success
    else -> SenkoTone.Neutral
}

@Composable
private fun TeamRow(block: ScoreBlock, side: ScoreSide) {
    val team = block.team(side)
    val bold = block.winner == side
    Row(Modifier.fillMaxWidth().height(ScoreCardModel.TEAM_DP.dp), verticalAlignment = Alignment.CenterVertically) {
        team.abbr?.let {
            Text(it, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.Bold, modifier = Modifier.width(52.dp), maxLines = 1)
        }
        Text(team.name, style = MaterialTheme.typography.bodyMedium, fontWeight = if (bold) FontWeight.Bold else null,
            maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        Text(team.score?.toString() ?: "", style = MaterialTheme.typography.titleLarge.copy(fontFamily = FontFamily.Monospace),
            fontWeight = if (bold || block.winner == null) FontWeight.Bold else FontWeight.Normal,
            color = if (block.winner != null && !bold) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface)
    }
}

@Composable
private fun InfoLine(block: ScoreBlock) {
    val text = if (ScoreCardModel.showsStart(block)) block.start?.let { TrackCardModel.instantText(it) } else block.venue
    text?.let {
        Text(it, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.height(ScoreCardModel.INFO_DP.dp))
    }
}

@Composable
private fun SectionTitle(text: String) {
    Text(text, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary, modifier = Modifier.padding(top = 12.dp, bottom = 4.dp))
}

@Composable
private fun PeriodTable(block: ScoreBlock) {
    Row(Modifier.horizontalScroll(rememberScrollState())) {
        Column {
            Text("", style = MaterialTheme.typography.labelMedium, modifier = Modifier.height(24.dp))
            Text(block.away.label, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold, modifier = Modifier.height(24.dp).width(64.dp), maxLines = 1)
            Text(block.home.label, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold, modifier = Modifier.height(24.dp).width(64.dp), maxLines = 1)
        }
        for (p in block.periods) {
            Column(Modifier.width(40.dp)) {
                for (t in listOf(p.label, ScoreCardModel.cell(p.away), ScoreCardModel.cell(p.home))) {
                    Text(t, style = MaterialTheme.typography.labelMedium, textAlign = TextAlign.Center, maxLines = 1,
                        modifier = Modifier.fillMaxWidth().height(24.dp))
                }
            }
        }
    }
}

private fun ScoreSport.icon(): ImageVector = when (this) {
    ScoreSport.SOCCER -> Icons.Default.SportsSoccer
    ScoreSport.BASEBALL -> Icons.Default.SportsBaseball
    ScoreSport.BASKETBALL -> Icons.Default.SportsBasketball
    ScoreSport.FOOTBALL -> Icons.Default.SportsFootball
    ScoreSport.HOCKEY -> Icons.Default.SportsHockey
    ScoreSport.RUGBY -> Icons.Default.SportsRugby
    ScoreSport.OTHER -> Icons.Default.SportsScore
}

@Composable
private fun ScoreStatus.label(): String = stringResource(
    when (this) {
        ScoreStatus.SCHEDULED -> R.string.chat_score_status_scheduled
        ScoreStatus.LIVE -> R.string.chat_score_status_live
        ScoreStatus.HALFTIME -> R.string.chat_score_status_halftime
        ScoreStatus.FINAL -> R.string.chat_score_status_final
        ScoreStatus.POSTPONED -> R.string.chat_score_status_postponed
        ScoreStatus.CANCELLED -> R.string.chat_score_status_cancelled
        ScoreStatus.UNKNOWN -> R.string.chat_score_status_unknown
    },
)
