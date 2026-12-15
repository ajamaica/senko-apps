package com.usesenko.app.ui.chat

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.BarChart
import androidx.compose.material.icons.outlined.Book
import androidx.compose.material.icons.outlined.Brush
import androidx.compose.material.icons.outlined.Calculate
import androidx.compose.material.icons.outlined.CalendarMonth
import androidx.compose.material.icons.outlined.Code
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Favorite
import androidx.compose.material.icons.outlined.Forum
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.outlined.Map
import androidx.compose.material.icons.outlined.Palette
import androidx.compose.material.icons.outlined.Payments
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.Translate
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.data.db.ChatSessionEntity
import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.ui.theme.LocalSenkoPalette
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoType
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.text.DateFormatSymbols
import java.util.Calendar
import java.util.UUID
import com.usesenko.app.ui.direction.withContentDirection
import com.usesenko.app.ui.theme.SenkoIconSize

/** Chooses an existing conversation or emits the new-conversation destination marker. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MoveToSessionSheet(
    currentSessionId: String,
    chatRepository: ChatRepository,
    onDismiss: () -> Unit,
    onSelect: (String) -> Unit,
) {
    // Keyed too: two-pane mode reuses this composable, and the old chat's rows must not stay tappable.
    var loaded by remember(currentSessionId) { mutableStateOf<List<ChatSessionEntity>?>(null) }
    LaunchedEffect(currentSessionId) {
        loaded = withContext(Dispatchers.IO) { otherChats(chatRepository.dao.listSessions(), currentSessionId) }
    }
    val colors = MaterialTheme.colorScheme
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.surfaceVariant,
    ) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(top = 8.dp, bottom = 16.dp)) {
            Text(
                stringResource(R.string.move_to_sheet_title),
                modifier = Modifier.padding(bottom = 8.dp),
                style = MaterialTheme.typography.titleMedium,
                color = colors.onSurfaceVariant,
            )
            DestinationLine(
                title = stringResource(R.string.new_chat),
                icon = Icons.Outlined.Add,
                tint = colors.primary,
                modifier = Modifier.clip(RoundedCornerShape(SenkoRadius.lg)).background(colors.background),
                onClick = { onSelect("__new__${UUID.randomUUID()}") },
            )
            Spacer(Modifier.height(8.dp))
            loaded?.let { chats ->
                if (chats.isEmpty()) NoDestinations() else DestinationList(chats, onSelect)
            }
        }
    }
}

/** Every chat but the running one, whose id may still be the draft id it was promoted from. */
internal fun otherChats(chats: List<ChatSessionEntity>, currentSessionId: String): List<ChatSessionEntity> {
    val running = ChatViewModelStore.resolvePersistedId(currentSessionId)
    return chats.filterNot { it.id == running }
}

@Composable
private fun NoDestinations() {
    Text(
        stringResource(R.string.move_to_sheet_empty),
        modifier = Modifier.padding(vertical = 16.dp),
        style = MaterialTheme.typography.bodyMedium,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
}

@Composable
private fun DestinationList(chats: List<ChatSessionEntity>, onSelect: (String) -> Unit) {
    val context = LocalContext.current
    val shape = RoundedCornerShape(SenkoRadius.lg)
    LazyColumn(Modifier.fillMaxWidth().clip(shape).background(MaterialTheme.colorScheme.background)) {
        items(chats, key = { it.id }) { chat ->
            val (icon, tone) = destinationAppearance(chat.category)
            DestinationLine(
                title = chat.title ?: stringResource(R.string.move_to_sheet_untitled),
                subtitle = destinationAge(context, chat.updatedAt),
                icon = icon,
                tint = tone.color(),
                onClick = { onSelect(chat.id) },
            )
        }
    }
}

@Composable
private fun DestinationLine(
    title: String,
    icon: ImageVector,
    tint: Color,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    onClick: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val line = modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 12.dp)
    Row(line, horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(40.dp).background(tint.copy(alpha = 0.18f), CircleShape), contentAlignment = Alignment.Center) {
            Icon(icon, contentDescription = null, modifier = Modifier.size(SenkoIconSize.control), tint = tint)
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                title,
                // A chat title aligns by its own text.
                modifier = Modifier.fillMaxWidth(),
                style = SenkoType.emphasis(SenkoType.body).withContentDirection(),
                color = colors.onBackground,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (subtitle != null) Text(subtitle, style = SenkoType.caption, color = colors.outline, maxLines = 1)
        }
    }
}

/** A chat category's glyph and tint family, each old hue moved to the nearest Style colour. */
private enum class DestinationTone { Ember, Olive, Green, Brown, Red, Amber, Neutral }

@Composable
@ReadOnlyComposable
private fun DestinationTone.color(): Color = when (this) {
    DestinationTone.Ember -> MaterialTheme.colorScheme.primary
    DestinationTone.Olive -> MaterialTheme.colorScheme.secondary
    DestinationTone.Green -> LocalSenkoPalette.current.success
    DestinationTone.Brown -> MaterialTheme.colorScheme.tertiary
    DestinationTone.Red -> MaterialTheme.colorScheme.error
    DestinationTone.Amber -> LocalSenkoPalette.current.warning
    DestinationTone.Neutral -> MaterialTheme.colorScheme.onSurfaceVariant
}

private fun destinationAppearance(category: String?): Pair<ImageVector, DestinationTone> = when (category?.lowercase()) {
    "code" -> Icons.Outlined.Code to DestinationTone.Ember
    "writing" -> Icons.Outlined.Description to DestinationTone.Olive
    "research" -> Icons.Outlined.Language to DestinationTone.Green
    "analysis" -> Icons.Outlined.BarChart to DestinationTone.Brown
    "creative" -> Icons.Outlined.Brush to DestinationTone.Red
    "chat" -> Icons.Outlined.Forum to DestinationTone.Green
    "math" -> Icons.Outlined.Calculate to DestinationTone.Brown
    "translation" -> Icons.Outlined.Translate to DestinationTone.Olive
    "health" -> Icons.Outlined.Favorite to DestinationTone.Red
    "finance" -> Icons.Outlined.Payments to DestinationTone.Green
    "travel" -> Icons.Outlined.Map to DestinationTone.Ember
    "education" -> Icons.Outlined.Book to DestinationTone.Olive
    "design" -> Icons.Outlined.Palette to DestinationTone.Red
    "productivity" -> Icons.Outlined.CalendarMonth to DestinationTone.Amber
    "support" -> Icons.Outlined.Settings to DestinationTone.Amber
    "other" -> Icons.Outlined.GridView to DestinationTone.Neutral
    else -> Icons.Outlined.Forum to DestinationTone.Neutral
}

internal fun destinationAge(context: Context, timestamp: Long, now: Long = System.currentTimeMillis()): String =
    when (val age = destinationAgeOf(timestamp, now)) {
        DestinationAge.JustNow -> context.getString(R.string.time_just_now)
        is DestinationAge.Minutes -> context.getString(R.string.time_minutes_ago, age.count)
        is DestinationAge.Hours -> context.getString(R.string.time_hours_ago, age.count)
        DestinationAge.Yesterday -> context.getString(R.string.time_yesterday)
        is DestinationAge.Dated -> age.text
    }

/** How long ago a chat moved, before any of it is turned into translated text. */
internal sealed interface DestinationAge {
    data object JustNow : DestinationAge
    data class Minutes(val count: Long) : DestinationAge
    data class Hours(val count: Long) : DestinationAge
    data object Yesterday : DestinationAge
    data class Dated(val text: String) : DestinationAge
}

internal fun destinationAgeOf(timestamp: Long, now: Long): DestinationAge {
    val elapsed = now - timestamp
    if (elapsed < 60_000) return DestinationAge.JustNow
    if (elapsed < 3_600_000) return DestinationAge.Minutes(elapsed / 60_000)
    if (elapsed < 86_400_000) return DestinationAge.Hours(elapsed / 3_600_000)
    val date = Calendar.getInstance().apply { timeInMillis = timestamp }
    val yesterday = Calendar.getInstance().apply { timeInMillis = now; add(Calendar.DAY_OF_YEAR, -1) }
    if (date.get(Calendar.YEAR) == yesterday.get(Calendar.YEAR) && date.get(Calendar.DAY_OF_YEAR) == yesterday.get(Calendar.DAY_OF_YEAR)) {
        return DestinationAge.Yesterday
    }
    if (elapsed < 7 * 86_400_000L) {
        return DestinationAge.Dated(DateFormatSymbols.getInstance().weekdays[date.get(Calendar.DAY_OF_WEEK)])
    }
    return DestinationAge.Dated("${date.get(Calendar.MONTH) + 1}/${date.get(Calendar.DAY_OF_MONTH)}")
}
