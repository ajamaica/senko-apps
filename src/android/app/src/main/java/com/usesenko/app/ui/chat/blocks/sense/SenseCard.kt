package com.usesenko.app.ui.chat.blocks.sense

import com.usesenko.app.ui.components.senkoCard
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.chat.blocks.CardErrorLine
import com.usesenko.app.ui.chat.blocks.RichBlockRenderer
import com.usesenko.app.ui.chat.blocks.RichCard
import com.usesenko.app.ui.chat.blocks.RichCardActions
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.chat.blocks.RichFullScreenDialog
import com.usesenko.app.ui.chat.blocks.rememberRichCardActions
import kotlinx.coroutines.launch
import java.text.DateFormat
import java.util.Date
import java.util.Locale

object SenseBlockRenderer : RichBlockRenderer {
    override val language = "sense"
    override val maxBytes = SenseBlock.MAX_BYTES
    @Composable override fun Render(body: String): Boolean = SenseCard(body)
}

private fun SenseReading.titleRes(): Int = when (this) {
    SenseReading.ACTIVITY -> R.string.chat_sense_activity
    SenseReading.MOTION -> R.string.chat_sense_motion
    SenseReading.ORIENTATION -> R.string.chat_sense_orientation
    SenseReading.HEADING -> R.string.chat_sense_heading
    SenseReading.ALTITUDE -> R.string.chat_sense_altitude
    SenseReading.PRESSURE -> R.string.chat_sense_pressure
    SenseReading.LIGHT -> R.string.chat_sense_light
    SenseReading.PROXIMITY -> R.string.chat_sense_proximity
}

private fun enumRes(value: String): Int? = when (value) {
    "stationary" -> R.string.chat_sense_stationary
    "walking" -> R.string.chat_sense_walking
    "running" -> R.string.chat_sense_running
    "cycling" -> R.string.chat_sense_cycling
    "automotive" -> R.string.chat_sense_automotive
    "still" -> R.string.chat_sense_still
    "moving" -> R.string.chat_sense_moving
    "vigorous" -> R.string.chat_sense_vigorous
    "face_up" -> R.string.chat_sense_face_up
    "face_down" -> R.string.chat_sense_face_down
    "portrait" -> R.string.chat_sense_upright
    "portrait_upside_down" -> R.string.chat_sense_upside_down
    "landscape_left", "landscape_right" -> R.string.chat_sense_landscape
    "near" -> R.string.chat_sense_covered
    "far" -> R.string.chat_sense_uncovered
    else -> null
}

/** Display text of one reading; "–" when absent. */
@Composable
private fun readingText(block: SenseBlock, reading: SenseReading, locale: Locale): String {
    val enumValue = when (reading) {
        SenseReading.ACTIVITY -> block.activity
        SenseReading.MOTION -> block.motion
        SenseReading.ORIENTATION -> block.orientation
        SenseReading.PROXIMITY -> block.proximity
        else -> null
    }
    if (enumValue != null) return enumRes(enumValue)?.let { stringResource(it) } ?: enumValue
    return when (reading) {
        SenseReading.HEADING -> block.headingDeg?.let { SenseFormat.heading(it, locale) }
        SenseReading.ALTITUDE -> block.altitudeM?.let { SenseFormat.altitude(it, locale) }
        SenseReading.PRESSURE -> block.pressureHpa?.let { SenseFormat.pressure(it, locale) }
        SenseReading.LIGHT -> block.lightLux?.let { SenseFormat.light(it, locale) }
        else -> null
    } ?: "–"
}

@Composable
private fun asOfText(block: SenseBlock, locale: Locale): String {
    val time = remember(block.timeMs, locale) {
        DateFormat.getTimeInstance(DateFormat.SHORT, locale).format(Date(block.timeMs))
    }
    return stringResource(R.string.chat_sense_as_of, time)
}

/**
 * Renders a ```sense block: up to four reading tiles, the snapshot time and "Refresh" (sendPrompt).
 * Tap opens every reading. Returns false when [code] is not a valid block.
 */
@Composable
fun SenseCard(code: String, modifier: Modifier = Modifier): Boolean {
    val block = remember(code) { SenseBlock.parse(code) } ?: return false
    var fullScreen by remember { mutableStateOf(false) }
    val actions = rememberRichCardActions(SenseBlockRenderer.language)
    val locale = remember { Locale.getDefault() }
    RichCard(
        openLabel = stringResource(R.string.chat_sense_open),
        bodyHeight = SenseCardLayout.BODY_HEIGHT_DP.dp,
        onOpen = { fullScreen = true },
        modifier = modifier,
        footer = {
            val error = actions.lastError
            Box(Modifier.weight(1f)) {
                if (error != null) CardErrorLine(error)
                else Text(
                    asOfText(block, locale),
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            RefreshAction(actions)
        },
    ) {
        Column(
            Modifier.matchParentSize()
                .senkoCard()
                .padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(
                stringResource(R.string.chat_sense_title),
                style = MaterialTheme.typography.labelLarge,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                modifier = Modifier.height(20.dp),
            )
            Row(Modifier.fillMaxWidth().height(56.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for (reading in SenseCardLayout.tiles(block)) SenseTile(block, reading, locale, Modifier.weight(1f))
            }
        }
    }
    if (fullScreen) SenseFullScreen(block, locale, onDismiss = { fullScreen = false })
    return true
}

/** Sends the refresh prompt. The footer row's own click target takes the tap, so the card does not open. */
@Composable
private fun RefreshAction(actions: RichCardActions) {
    val scope = rememberCoroutineScope()
    val label = stringResource(R.string.chat_weather_refresh)
    Row(
        Modifier.height(28.dp)
            .clickable(enabled = !actions.busy, onClickLabel = label) { scope.launch { actions.send(SenseBlock.REFRESH_PROMPT) } }
            .padding(horizontal = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (actions.busy) {
            SenkoSpinner(size = SenkoControl.Spinner.small)
        } else {
            Icon(Icons.Filled.Refresh, contentDescription = null, modifier = Modifier.size(SenkoIconSize.inline),
                tint = MaterialTheme.colorScheme.primary)
            Text(label, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.padding(start = 4.dp))
        }
    }
}

@Composable
private fun SenseTile(block: SenseBlock, reading: SenseReading, locale: Locale, modifier: Modifier) {
    Column(modifier, verticalArrangement = Arrangement.Center) {
        Text(
            stringResource(reading.titleRes()),
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Text(
            readingText(block, reading, locale),
            style = MaterialTheme.typography.titleMedium,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun SenseFullScreen(block: SenseBlock, locale: Locale, onDismiss: () -> Unit) {
    RichFullScreenDialog(onDismiss) {
        Row(Modifier.fillMaxWidth().padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(stringResource(R.string.chat_sense_title), style = MaterialTheme.typography.titleLarge)
                Text(
                    asOfText(block, locale),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            SenkoCloseButton(onDismiss, Modifier.padding(SenkoSpace.s8), description = stringResource(R.string.chat_sense_close))
        }
        LazyColumn(
            Modifier.fillMaxWidth().weight(1f),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            items(block.readings, key = { it.key }) { reading ->
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text(stringResource(reading.titleRes()), style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
                        Text(readingText(block, reading, locale), style = MaterialTheme.typography.titleMedium)
                    }
                    HorizontalDivider()
                }
            }
        }
    }
}
