package com.usesenko.app.ui.chat.blocks.clock

import androidx.compose.ui.graphics.Color
import com.usesenko.app.ui.components.senkoCard
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.chat.blocks.RichBlockRenderer
import com.usesenko.app.ui.theme.SenkoIconSize
import kotlinx.coroutines.delay
import java.time.Instant
import java.time.ZoneId

object ClockBlockRenderer : RichBlockRenderer {
    override val language = ClockBlock.LANGUAGE
    override val maxBytes = ClockBlock.MAX_BYTES
    @Composable override fun Render(body: String): Boolean = ClockCard(body)
}

/** ```clock card: live time here and/or in other zones. No actions. Returns false when [body] is not a valid block. */
@Composable
fun ClockCard(body: String, modifier: Modifier = Modifier): Boolean {
    val block = remember(body) { ClockBlock.parse(body) } ?: return false
    var now by remember { mutableStateOf(Instant.now()) }
    // Ticks only while composed (on screen); minute precision is enough, but wake on the second boundary.
    LaunchedEffect(Unit) {
        while (true) {
            now = Instant.now()
            delay(1000 - now.toEpochMilli() % 1000)
        }
    }
    val device = ZoneId.systemDefault()
    val here = stringResource(R.string.chat_clock_here)
    val yesterday = stringResource(R.string.chat_clock_yesterday)
    val tomorrow = stringResource(R.string.chat_clock_tomorrow)

    // The card look is senkoCard; Surface stays for its content colour, its touch handling and its semantics.
    Surface(
        modifier.fillMaxWidth().padding(bottom = 8.dp).height(ClockCardModel.cardHeightDp(block).dp).senkoCard(),
        color = Color.Transparent,
        contentColor = MaterialTheme.colorScheme.onSurface,
    ) {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 6.dp)) {
            block.title?.let { title ->
                Row(Modifier.height(ClockCardModel.TITLE_DP.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Default.Schedule, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.size(SenkoIconSize.control))
                    Spacer(Modifier.width(6.dp))
                    Text(title, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
            for (place in block.places) {
                val zone = place.zone(device)
                val delta = ClockCardModel.dayDelta(zone, device, now)
                val detail = listOfNotNull(
                    when { delta < 0 -> yesterday; delta > 0 -> tomorrow; else -> null },
                    ClockCardModel.offsetText(ClockCardModel.offsetMinutes(zone, device, now)),
                ).joinToString(" · ")
                Row(
                    Modifier.fillMaxWidth().height(ClockCardModel.ROW_DP.dp).semantics(mergeDescendants = true) {},
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(place.displayLabel ?: here, style = MaterialTheme.typography.bodyMedium,
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                        if (detail.isNotEmpty()) {
                            Text(detail, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 1)
                        }
                    }
                    Text(
                        ClockCardModel.timeText(zone, now),
                        style = MaterialTheme.typography.titleLarge.copy(fontFamily = FontFamily.Monospace),
                        fontWeight = FontWeight.SemiBold, maxLines = 1,
                    )
                }
            }
        }
    }
    return true
}
