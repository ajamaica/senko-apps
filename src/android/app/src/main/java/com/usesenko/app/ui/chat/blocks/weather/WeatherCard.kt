package com.usesenko.app.ui.chat.blocks.weather

import com.usesenko.app.ui.theme.ChatColors
import android.text.format.DateFormat
import androidx.annotation.StringRes
import androidx.compose.foundation.Canvas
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
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AcUnit
import androidx.compose.material.icons.filled.Air
import androidx.compose.material.icons.filled.Cloud
import androidx.compose.material.icons.filled.Dehaze
import androidx.compose.material.icons.filled.FlashOn
import androidx.compose.material.icons.filled.Grain
import androidx.compose.material.icons.filled.NightsStay
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Umbrella
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material.icons.filled.WaterDrop
import androidx.compose.material.icons.filled.WbCloudy
import androidx.compose.material.icons.filled.WbSunny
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
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.LocalSenkoPalette
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.chat.blocks.CardErrorLine
import com.usesenko.app.ui.chat.blocks.RichBlockRenderer
import com.usesenko.app.ui.chat.blocks.RichCard
import com.usesenko.app.ui.chat.blocks.RichCardActions
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.chat.blocks.RichFullScreenDialog
import com.usesenko.app.ui.chat.blocks.chart.RichChart
import com.usesenko.app.ui.chat.blocks.rememberRichCardActions
import com.usesenko.app.weather.WeatherBlock
import com.usesenko.app.weather.WeatherCondition
import kotlinx.coroutines.launch
import java.time.LocalDate
import java.time.ZoneId
import java.util.Locale
import com.usesenko.app.ui.direction.inReadingDirection
import com.usesenko.app.ui.theme.SenkoIconSize

object WeatherBlockRenderer : RichBlockRenderer {
    override val language = "weather"
    override val maxBytes = WeatherBlock.MAX_BYTES
    @Composable override fun Render(body: String): Boolean = WeatherCard(body)
}

/** Display context read once per card: locale units, clock style. */
private data class WeatherDisplay(val units: WeatherUnits, val locale: Locale, val zone: ZoneId, val is24h: Boolean)

@Composable
private fun rememberWeatherDisplay(): WeatherDisplay {
    val context = LocalContext.current
    return remember {
        val locale = Locale.getDefault()
        WeatherDisplay(WeatherUnits.forLocale(locale), locale, ZoneId.systemDefault(), DateFormat.is24HourFormat(context))
    }
}

/**
 * Renders a ```weather block (contract: src/shared/blocks/weather/README.md). Returns false while the
 * body is not a valid block, so the caller falls back to the plain code block.
 */
@Composable
fun WeatherCard(code: String, modifier: Modifier = Modifier): Boolean {
    val block = remember(code) { WeatherBlock.parse(code) } ?: return false
    val actions = rememberRichCardActions(WeatherBlockRenderer.language)
    val display = rememberWeatherDisplay()
    var fullScreen by remember { mutableStateOf(false) }
    RichCard(
        openLabel = stringResource(R.string.chat_weather_open),
        bodyHeight = WeatherCardLayout.bodyHeightDp(block).dp,
        onOpen = { fullScreen = true },
        modifier = modifier,
        footer = {
            Box(Modifier.weight(1f)) { CardErrorLine(actions.lastError) }
            RefreshAction(block, actions)
        },
    ) {
        Surface(Modifier.matchParentSize(), color = ChatColors.secondaryBg) {
            WeatherHeader(block, display, showStrip = true)
        }
    }
    if (fullScreen) WeatherFullScreen(block, display, actions) { fullScreen = false }
    return true
}

@Composable
private fun RefreshAction(block: WeatherBlock, actions: RichCardActions, onSent: () -> Unit = {}) {
    val scope = rememberCoroutineScope()
    val label = stringResource(R.string.chat_weather_refresh)
    Row(
        Modifier.height(28.dp)
            .clickable(enabled = !actions.busy, onClickLabel = label) {
                scope.launch { if (actions.send(block.refreshPrompt)) onSent() }
            }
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

private fun conditionIcon(c: WeatherCondition, isDay: Boolean): ImageVector = when (c) {
    WeatherCondition.CLEAR, WeatherCondition.MOSTLY_CLEAR -> if (isDay) Icons.Filled.WbSunny else Icons.Filled.NightsStay
    WeatherCondition.PARTLY_CLOUDY -> if (isDay) Icons.Filled.WbCloudy else Icons.Filled.NightsStay
    WeatherCondition.CLOUDY, WeatherCondition.UNKNOWN -> Icons.Filled.Cloud
    WeatherCondition.FOG -> Icons.Filled.Dehaze
    WeatherCondition.DRIZZLE -> Icons.Filled.WaterDrop
    WeatherCondition.RAIN, WeatherCondition.HEAVY_RAIN -> Icons.Filled.Umbrella
    WeatherCondition.SLEET, WeatherCondition.HAIL -> Icons.Filled.Grain
    WeatherCondition.SNOW -> Icons.Filled.AcUnit
    WeatherCondition.THUNDERSTORM -> Icons.Filled.FlashOn
    WeatherCondition.WINDY -> Icons.Filled.Air
}

@StringRes
private fun conditionLabel(c: WeatherCondition): Int = when (c) {
    WeatherCondition.CLEAR -> R.string.chat_weather_cond_clear
    WeatherCondition.MOSTLY_CLEAR -> R.string.chat_weather_cond_mostly_clear
    WeatherCondition.PARTLY_CLOUDY -> R.string.chat_weather_cond_partly_cloudy
    WeatherCondition.CLOUDY -> R.string.chat_weather_cond_cloudy
    WeatherCondition.FOG -> R.string.chat_weather_cond_fog
    WeatherCondition.DRIZZLE -> R.string.chat_weather_cond_drizzle
    WeatherCondition.RAIN -> R.string.chat_weather_cond_rain
    WeatherCondition.HEAVY_RAIN -> R.string.chat_weather_cond_heavy_rain
    WeatherCondition.SLEET -> R.string.chat_weather_cond_sleet
    WeatherCondition.SNOW -> R.string.chat_weather_cond_snow
    WeatherCondition.HAIL -> R.string.chat_weather_cond_hail
    WeatherCondition.THUNDERSTORM -> R.string.chat_weather_cond_thunderstorm
    WeatherCondition.WINDY -> R.string.chat_weather_cond_windy
    WeatherCondition.UNKNOWN -> R.string.chat_weather_cond_unknown
}

@Composable
private fun locationTitle(block: WeatherBlock): String =
    block.location?.name ?: stringResource(R.string.chat_weather_my_location)

@Composable
private fun WeatherHeader(block: WeatherBlock, d: WeatherDisplay, showStrip: Boolean) {
    val t = d.units.temp
    val condition = block.current?.condition ?: block.daily.firstOrNull()?.condition ?: WeatherCondition.UNKNOWN
    val details = buildList {
        block.current?.feelsC?.let { add(stringResource(R.string.chat_weather_feels_like, WeatherFormat.temp(it, t, d.locale))) }
        block.daily.firstOrNull()?.let {
            add(stringResource(R.string.chat_weather_high_low, WeatherFormat.temp(it.highC, t, d.locale), WeatherFormat.temp(it.lowC, t, d.locale)))
        }
    }.joinToString(" · ")
    Column(Modifier.fillMaxWidth().padding(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(conditionIcon(condition, block.current?.isDay ?: true), contentDescription = null, modifier = Modifier.size(SenkoIconSize.display))
            block.current?.let {
                Text(WeatherFormat.temp(it.tempC, t, d.locale), style = SenkoType.display,
                    modifier = Modifier.padding(start = 10.dp))
            }
            Column(Modifier.padding(start = 12.dp).weight(1f)) {
                Text(locationTitle(block), style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(stringResource(conditionLabel(condition)), style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
                if (details.isNotEmpty()) {
                    Text(details, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
        if (showStrip && block.hourly.isNotEmpty()) {
            Row(Modifier.fillMaxWidth()) {
                WeatherCardLayout.inlineHours(block).forEach { h ->
                    Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(WeatherFormat.hour(h.time, d.zone, d.locale, d.is24h), style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
                        Icon(conditionIcon(h.condition, WeatherCardLayout.isDay(h.time, block)), contentDescription = null,
                            modifier = Modifier.padding(vertical = 4.dp).size(SenkoIconSize.control))
                        Text(WeatherFormat.temp(h.tempC, t, d.locale), style = MaterialTheme.typography.labelMedium, maxLines = 1)
                    }
                }
            }
        }
    }
}

@Composable
private fun WeatherFullScreen(block: WeatherBlock, d: WeatherDisplay, actions: RichCardActions, onDismiss: () -> Unit) {
    val tempTitle = stringResource(R.string.chat_weather_temperature)
    val precipTitle = stringResource(R.string.chat_weather_precip)
    val tempSpec = remember(block, d.units.temp) { WeatherCharts.temperature(block, d.units.temp, tempTitle) }
    val precipSpec = remember(block) { WeatherCharts.precipitation(block, precipTitle) }
    RichFullScreenDialog(onDismiss = onDismiss) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            SenkoCloseButton(onDismiss, Modifier.padding(SenkoSpace.s8), description = stringResource(R.string.chat_weather_close))
            Text(locationTitle(block), style = MaterialTheme.typography.titleMedium, maxLines = 1,
                overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
            RefreshAction(block, actions, onSent = onDismiss)
            Spacer(Modifier.width(8.dp))
        }
        Column(
            Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            WeatherHeader(block, d, showStrip = false)
            block.alerts.forEach { a ->
                val color = when (a.severity) {
                    "extreme", "severe" -> MaterialTheme.colorScheme.error
                    else -> LocalSenkoPalette.current.warning
                }
                Row(
                    Modifier.fillMaxWidth().background(color.copy(alpha = 0.12f), RoundedCornerShape(SenkoRadius.md)).padding(10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(Icons.Filled.Warning, contentDescription = null, tint = color, modifier = Modifier.size(SenkoIconSize.control))
                    Text(a.summary, color = color, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(start = 8.dp))
                }
            }
            tempSpec?.let { RichChart(it, interactive = true, modifier = Modifier.fillMaxWidth().height(220.dp)) }
            precipSpec?.let { RichChart(it, interactive = true, modifier = Modifier.fillMaxWidth().height(160.dp)) }
            if (block.daily.isNotEmpty()) DailyList(block, d)
            DetailTiles(block, d)
            CardErrorLine(actions.lastError)
        }
    }
}

@Composable
private fun DailyList(block: WeatherBlock, d: WeatherDisplay) {
    val span = WeatherCardLayout.span(block.daily)
    val today = LocalDate.now(d.zone)
    val todayLabel = stringResource(R.string.chat_weather_today)
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(stringResource(R.string.chat_weather_10_day), style = MaterialTheme.typography.titleMedium)
        block.daily.forEach { day ->
            val (s, e) = span?.let { WeatherCardLayout.rangeFractions(day.lowC, day.highC, it) } ?: (0f to 1f)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(WeatherFormat.day(day.date, today, d.locale, todayLabel), modifier = Modifier.width(56.dp), maxLines = 1)
                Icon(conditionIcon(day.condition, true), contentDescription = null, modifier = Modifier.size(SenkoIconSize.control))
                Text(day.precipChance?.takeIf { it >= 0.1 }?.let { WeatherFormat.percent(it, d.locale) } ?: "",
                    style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.width(44.dp).padding(start = 6.dp))
                Text(WeatherFormat.temp(day.lowC, d.units.temp, d.locale), color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.width(40.dp))
                RangeBar(s, e, Modifier.weight(1f).padding(horizontal = 6.dp))
                Text(WeatherFormat.temp(day.highC, d.units.temp, d.locale), modifier = Modifier.width(40.dp).padding(start = 6.dp))
            }
        }
    }
}

@Composable
private fun RangeBar(start: Float, end: Float, modifier: Modifier) {
    val track = MaterialTheme.colorScheme.surfaceVariant
    val fill = MaterialTheme.colorScheme.primary
    // Low to high in reading order, like the labels beside it.
    Canvas(modifier.height(6.dp)) {
        val r = CornerRadius(size.height / 2, size.height / 2)
        drawRoundRect(track, cornerRadius = r)
        val x0 = size.width * start
        val w = maxOf(size.height, size.width * (end - start))
        inReadingDirection { drawRoundRect(fill, topLeft = Offset(x0, 0f), size = Size(w, size.height), cornerRadius = r) }
    }
}

@Composable
private fun DetailTiles(block: WeatherBlock, d: WeatherDisplay) {
    val tiles = buildList {
        block.current?.let { c ->
            c.windKmh?.let { w ->
                add(stringResource(R.string.chat_weather_wind) to
                    WeatherFormat.wind(w, d.units.speed, d.locale) + (c.windDeg?.let { " " + WeatherFormat.compass(it) } ?: ""))
            }
            c.uv?.let { add(stringResource(R.string.chat_weather_uv) to it.toString()) }
            c.humidity?.let { add(stringResource(R.string.chat_weather_humidity) to WeatherFormat.percent(it, d.locale)) }
        }
        block.daily.firstOrNull()?.let { day ->
            day.sunrise?.let { add(stringResource(R.string.chat_weather_sunrise) to WeatherFormat.clock(it, d.zone, d.locale, d.is24h)) }
            day.sunset?.let { add(stringResource(R.string.chat_weather_sunset) to WeatherFormat.clock(it, d.zone, d.locale, d.is24h)) }
        }
    }
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        tiles.chunked(2).forEach { row ->
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                row.forEach { (title, value) ->
                    Column(
                        Modifier.weight(1f).background(MaterialTheme.colorScheme.surfaceVariant, RoundedCornerShape(SenkoRadius.md)).padding(12.dp),
                    ) {
                        Text(title, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        Text(value, style = MaterialTheme.typography.titleMedium)
                    }
                }
                if (row.size == 1) Spacer(Modifier.weight(1f))
            }
        }
    }
}
