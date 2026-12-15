package com.usesenko.app.ui.chat.blocks.agenda

import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.senkoCard
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.provider.CalendarContract
import android.text.format.DateFormat
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.material.icons.filled.Event
import androidx.compose.material.icons.filled.EventBusy
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.filled.OpenInFull
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.chat.LocalShardId
import com.usesenko.app.ui.chat.blocks.CardErrorLine
import com.usesenko.app.ui.chat.blocks.RichBlockRenderer
import com.usesenko.app.ui.components.LocalSenkoPassingNotes
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.components.SenkoPassingNoteState
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.chat.blocks.RichFullScreenDialog
import com.usesenko.app.ui.chat.blocks.rememberRichCardActions
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Date
import java.util.Locale

object AgendaBlockRenderer : RichBlockRenderer {
    override val language = AgendaBlock.LANGUAGE
    override val maxBytes = AgendaBlock.MAX_BYTES
    @Composable override fun Render(body: String): Boolean = AgendaCard(body)
}

/** Opens a saved event in the calendar app. Card-local intent (writes nothing), not a card action. */
internal object AgendaIntents {
    /** Calendar provider row ids are positive integers; anything else cannot be opened. */
    fun eventId(id: String?): Long? = id?.toLongOrNull()?.takeIf { it > 0 }

    fun openEvent(context: Context, id: String?): Boolean {
        val eventId = eventId(id) ?: return false
        val intent = Intent(Intent.ACTION_VIEW, ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, eventId))
        if (context !is Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            context.startActivity(intent)
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: SecurityException) {
            false
        }
    }
}

private class AgendaText(
    val labels: AgendaLabels,
    val formatTime: (Long) -> String,
    val formatDay: (LocalDate) -> String,
    val dayPrefix: (Long) -> String,
)

@Composable
private fun rememberAgendaText(zone: ZoneId): AgendaText {
    val context = LocalContext.current
    val labels = AgendaLabels(
        today = stringResource(R.string.chat_agenda_today),
        tomorrow = stringResource(R.string.chat_agenda_tomorrow),
        calendar = stringResource(R.string.chat_agenda_calendar),
        newEvent = stringResource(R.string.chat_agenda_new_event),
        allDay = stringResource(R.string.chat_agenda_all_day),
    )
    return remember(labels, context, zone) {
        val time = DateFormat.getTimeFormat(context)
        val day = DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM)
        val prefix = DateTimeFormatter.ofPattern("EEE d", Locale.getDefault())
        AgendaText(
            labels,
            formatTime = { ms -> time.format(Date(ms)) },
            formatDay = { d -> day.format(d) },
            dayPrefix = { ms -> prefix.format(Instant.ofEpochMilli(ms).atZone(zone)) },
        )
    }
}

/** Renders an ```agenda block. Returns false (nothing drawn) when the body is not a valid block. */
@Composable
fun AgendaCard(body: String, modifier: Modifier = Modifier): Boolean {
    val zone = remember { ZoneId.systemDefault() }
    val block = remember(body) { AgendaBlock.parse(body, zone) } ?: return false
    val context = LocalContext.current
    val text = rememberAgendaText(zone)
    val noApp = stringResource(R.string.chat_agenda_no_app)
    // The note shows in the host of wherever the tap happened: the chat, or the full-screen agenda's own window.
    val opener: (SenkoPassingNoteState) -> (String?) -> Unit = { notes ->
        { id -> if (!AgendaIntents.openEvent(context, id)) notes.show(noApp, Icons.Default.EventBusy) }
    }
    val open = opener(LocalSenkoPassingNotes.current)
    var fullScreen by remember { mutableStateOf(false) }
    val heading = AgendaFormat.heading(block, LocalDate.now(zone), zone, text.labels, text.formatDay)

    // The card look is senkoCard; Surface stays for its content colour, its touch handling and its semantics.
    Surface(
        modifier.fillMaxWidth().padding(bottom = 8.dp).heightIn(min = AgendaLayout.cardHeightDp(block).dp).senkoCard(),
        color = Color.Transparent,
        contentColor = MaterialTheme.colorScheme.onSurface,
    ) {
        Column(Modifier.fillMaxSize()) {
            AgendaHeader(heading, showOpen = !block.draft && block.events.isNotEmpty()) { fullScreen = true }
            when {
                block.draft -> AgendaDraft(body, block.events.first(), zone, text, open)
                block.events.isEmpty() -> Text(
                    stringResource(R.string.chat_agenda_no_events),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 12.dp).height(AgendaLayout.ROW_DP.dp),
                )
                else -> {
                    val multiDay = AgendaFormat.spansDays(block, zone)
                    block.events.take(AgendaBlock.INLINE_EVENTS).forEach { e ->
                        AgendaRow(e, AgendaFormat.timeText(e, text.labels, text.formatTime, if (multiDay) text.dayPrefix(e.startMs) else null),
                            onOpen = e.id?.takeIf { AgendaIntents.eventId(it) != null }?.let { id -> { open(id) } })
                    }
                    val more = block.events.size - AgendaBlock.INLINE_EVENTS
                    if (more > 0) {
                        Text(
                            stringResource(R.string.chat_agenda_more, more),
                            style = MaterialTheme.typography.labelMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.fillMaxWidth().height(AgendaLayout.MORE_DP.dp)
                                .clickable { fullScreen = true }.padding(horizontal = 12.dp, vertical = 8.dp),
                        )
                    }
                }
            }
        }
    }
    // State lives in this (card) composition, which stays alive while the dialog is up.
    if (fullScreen) {
        RichFullScreenDialog(onDismiss = { fullScreen = false }) {
            val openHere = opener(LocalSenkoPassingNotes.current)
            Row(Modifier.fillMaxWidth().padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(heading, style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f),
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
                SenkoCloseButton({ fullScreen = false }, Modifier.padding(SenkoSpace.s8), description = stringResource(R.string.chat_agenda_close))
            }
            LazyColumn(Modifier.fillMaxSize()) {
                items(block.events) { e ->
                    AgendaRow(e, AgendaFormat.timeText(e, text.labels, text.formatTime, text.dayPrefix(e.startMs)),
                        onOpen = e.id?.takeIf { AgendaIntents.eventId(it) != null }?.let { id -> { openHere(id) } })
                }
            }
        }
    }
    return true
}

@Composable
private fun AgendaHeader(heading: String, showOpen: Boolean, onOpen: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().height(AgendaLayout.HEADER_DP.dp).padding(start = 12.dp, end = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Default.Event, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.size(SenkoIconSize.control))
        Spacer(Modifier.width(6.dp))
        Text(heading, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold,
            maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        if (showOpen) {
            SenkoIconButton(Icons.Default.OpenInFull, stringResource(R.string.chat_agenda_open), onOpen, selected = null, tone = SenkoIconTone.Muted)
        }
    }
}

@Composable
private fun eventColor(hex: String?): Color =
    // style: exception (Markdown and code: the event's own calendar colour, rich-card data)
    hex?.let { runCatching { Color(android.graphics.Color.parseColor(it)) }.getOrNull() } ?: MaterialTheme.colorScheme.primary

/** One event row. [onOpen] null → not tappable (no id to open). */
@Composable
private fun AgendaRow(event: AgendaEvent, time: String, onOpen: (() -> Unit)?) {
    val openLabel = stringResource(R.string.chat_agenda_open_in_calendar)
    Row(
        Modifier.fillMaxWidth().height(AgendaLayout.ROW_DP.dp)
            .then(if (onOpen != null) Modifier.clickable(onClickLabel = openLabel, onClick = onOpen) else Modifier)
            .padding(horizontal = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.width(4.dp).height(32.dp).clip(CircleShape).background(eventColor(event.color)))
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(event.title, style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(listOfNotNull(time, event.location).joinToString(" · "), style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/** Draft: the displayed fields become the `create` arguments ("what you see is what gets saved"). */
@Composable
private fun AgendaDraft(body: String, event: AgendaEvent, zone: ZoneId, text: AgendaText, open: (String?) -> Unit) {
    val actions = rememberRichCardActions(AgendaBlock.LANGUAGE)
    // Process-level model and scope: an in-flight or finished create survives the card being disposed.
    val key = AgendaAddModels.key(LocalShardId.current?.messageId, body)
    val context = LocalContext.current
    val store = remember { JsonAgendaAddedStore.get(context) }
    val model = remember(key) { AgendaAddRegistry.shared.model(key, body, store) }
    Column(Modifier.padding(horizontal = 12.dp)) {
        Column(Modifier.fillMaxWidth().height(AgendaLayout.DRAFT_INFO_DP.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(event.title, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(AgendaFormat.timeText(event, text.labels, text.formatTime, text.dayPrefix(event.startMs)),
                style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            val place = listOfNotNull(event.location, event.calendar).joinToString(" · ")
            if (place.isNotEmpty()) {
                Text(place, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        Row(Modifier.fillMaxWidth().heightIn(min = AgendaLayout.DRAFT_BUTTON_DP.dp), verticalAlignment = Alignment.CenterVertically) {
            when {
                model.added -> {
                    Text(stringResource(R.string.chat_agenda_added), style = MaterialTheme.typography.labelLarge,
                        color = MaterialTheme.colorScheme.primary, modifier = Modifier.weight(1f))
                    if (AgendaIntents.eventId(model.addedId) != null) {
                        SenkoActionButton(stringResource(R.string.chat_agenda_open_in_calendar), Icons.AutoMirrored.Filled.OpenInNew,
                            { open(model.addedId) }, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
                    }
                }
                actions.needsEnable -> SenkoActionButton(stringResource(R.string.chat_card_enable_actions), Icons.Default.Bolt,
                    actions::enable, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
                else -> SenkoActionButton(
                    stringResource(R.string.chat_agenda_add), Icons.Default.Add,
                    { AgendaAddRegistry.shared.add(key, body, event, zone, store, actions::run) },
                    size = SenkoActionSize.Compact, loading = model.adding,
                )
            }
        }
        Box(Modifier.fillMaxWidth().height(AgendaLayout.STATUS_DP.dp)) { CardErrorLine(actions.lastError) }
    }
}
