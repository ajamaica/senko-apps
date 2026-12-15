package com.usesenko.app.ui.chat.blocks.trip

import com.usesenko.app.ui.theme.ChatColors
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
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Notes
import androidx.compose.material.icons.filled.Directions
import androidx.compose.material.icons.filled.DirectionsBus
import androidx.compose.material.icons.filled.DirectionsCar
import androidx.compose.material.icons.filled.Event
import androidx.compose.material.icons.filled.Flight
import androidx.compose.material.icons.filled.Hotel
import androidx.compose.material.icons.filled.Hiking
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.filled.Luggage
import androidx.compose.material.icons.filled.Restaurant
import androidx.compose.material.icons.filled.Train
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
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.chat.blocks.CardErrorLine
import com.usesenko.app.ui.chat.blocks.RichBlockRenderer
import com.usesenko.app.ui.chat.blocks.RichCard
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.chat.blocks.RichFullScreenDialog
import com.usesenko.app.ui.chat.blocks.rememberRichCardActions
import kotlinx.coroutines.launch
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import com.usesenko.app.ui.theme.SenkoIconSize

object TripBlockRenderer : RichBlockRenderer {
    override val language = TripBlock.LANGUAGE
    override val maxBytes = TripBlock.MAX_BYTES
    @Composable override fun Render(body: String): Boolean = TripCard(body)
}

private val DATE = DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM)

private fun dateRange(block: TripBlock): String {
    val first = block.days.first().date
    val last = block.days.last().date
    return if (first == last) DATE.format(first) else "${DATE.format(first)} – ${DATE.format(last)}"
}

/** ```trip card: date range, counts and the shown day's first plans; full screen with every day. */
@Composable
fun TripCard(body: String, modifier: Modifier = Modifier): Boolean {
    val block = remember(body) { TripBlock.parse(body) } ?: return false
    val actions = rememberRichCardActions(TripBlockRenderer.language)
    val scope = rememberCoroutineScope()
    var fullScreen by remember { mutableStateOf(false) }
    val heading = block.title ?: stringResource(R.string.chat_trip_title)
    val shown = block.days[TripCardModel.shownDay(block.days.map { it.date }, LocalDate.now())]

    RichCard(
        openLabel = stringResource(R.string.chat_trip_open),
        bodyHeight = TripCardModel.bodyHeightDp(block).dp,
        onOpen = { fullScreen = true },
        modifier = modifier,
        footer = {
            Text(stringResource(R.string.chat_trip_see_all), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary)
        },
    ) {
        Surface(color = ChatColors.secondaryBg, modifier = Modifier.matchParentSize()) {
            Column(Modifier.padding(horizontal = 12.dp, vertical = 6.dp)) {
                Row(Modifier.height(TripCardModel.HEADER_DP.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Default.Luggage, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(SenkoIconSize.large))
                    Spacer(Modifier.width(8.dp))
                    Column {
                        Text(heading, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(
                            dateRange(block) + " · " + stringResource(R.string.chat_trip_counts, block.days.size, block.itemCount),
                            style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                Text(listOfNotNull(DATE.format(shown.date), shown.label).joinToString(" · "), style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.primary, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.height(TripCardModel.DAY_DP.dp))
                shown.items.take(TripCardModel.rows(block)).forEach { item ->
                    Row(Modifier.fillMaxWidth().height(TripCardModel.ROW_DP.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text(item.time ?: "", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.width(44.dp), maxLines = 1)
                        Icon(item.kind.icon(), contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(SenkoIconSize.inline))
                        Spacer(Modifier.width(6.dp))
                        Text(item.title, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
    }
    if (fullScreen) {
        RichFullScreenDialog(onDismiss = { fullScreen = false }) {
            Row(Modifier.fillMaxWidth().padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(heading, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(dateRange(block), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                SenkoCloseButton({ fullScreen = false }, Modifier.padding(SenkoSpace.s8), description = stringResource(R.string.chat_trip_close))
            }
            Box(Modifier.padding(horizontal = 16.dp)) { CardErrorLine(actions.lastError) }
            LazyColumn(Modifier.weight(1f).fillMaxWidth(), contentPadding = PaddingValues(16.dp)) {
                for (day in block.days) {
                    item {
                        Text(listOfNotNull(DATE.format(day.date), day.label).joinToString(" · "), style = MaterialTheme.typography.titleSmall,
                            color = MaterialTheme.colorScheme.primary, modifier = Modifier.padding(top = 12.dp, bottom = 4.dp))
                    }
                    items(day.items.size) { i ->
                        val item = day.items[i]
                        Row(Modifier.fillMaxWidth().padding(vertical = 6.dp)) {
                            Icon(item.kind.icon(), contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.padding(top = SenkoSpace.s2).size(SenkoIconSize.control))
                            Spacer(Modifier.width(10.dp))
                            Column(Modifier.weight(1f)) {
                                item.timeRange?.let { Text(it, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                                Text(item.title, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
                                item.detail?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
                                item.address?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                                if (item.mapsUrl != null || item.url != null) {
                                    Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                                        item.mapsUrl?.let { url ->
                                            SenkoActionButton(stringResource(R.string.chat_contact_directions), Icons.Default.Directions,
                                                { fullScreen = false; scope.launch { actions.open(url) } },
                                                kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
                                        }
                                        item.url?.let { url ->
                                            SenkoActionButton(stringResource(R.string.chat_trip_link), Icons.Default.Language,
                                                { fullScreen = false; scope.launch { actions.open(url) } },
                                                kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    return true
}

private fun TripKind.icon(): ImageVector = when (this) {
    TripKind.FLIGHT -> Icons.Default.Flight
    TripKind.TRAIN -> Icons.Default.Train
    TripKind.BUS -> Icons.Default.DirectionsBus
    TripKind.CAR -> Icons.Default.DirectionsCar
    TripKind.HOTEL -> Icons.Default.Hotel
    TripKind.FOOD -> Icons.Default.Restaurant
    TripKind.ACTIVITY -> Icons.Default.Hiking
    TripKind.EVENT -> Icons.Default.Event
    TripKind.NOTE -> Icons.AutoMirrored.Filled.Notes
}
