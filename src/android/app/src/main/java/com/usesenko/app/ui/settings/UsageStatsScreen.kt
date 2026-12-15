package com.usesenko.app.ui.settings

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ExpandLess
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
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
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.data.db.ChatDao
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ProviderConfig
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.ValueRow
import com.usesenko.app.ui.settings.kit.noSettingsDivider
import com.usesenko.app.data.db.UsageRecord
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.longOrNull
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoMotion
import androidx.compose.animation.expandVertically
import androidx.compose.animation.shrinkVertically
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoSpace

/** Grouping label for rows with no provider; never persisted, and rendered localized. */
internal const val UNKNOWN_PROVIDER = "Unknown"

/** Stands in for a null model id. The NUL keeps it apart from every real id. */
private const val UNKNOWN_MODEL_KEY = "\u0000unknown-model"

/** Providers shown first, in this order; legacy names stay for old `LLMModel.provider` strings. */
private val PROVIDER_RANK = listOf("OpenAI", "Anthropic", "Google Gemini", "Google", "Antigravity")

/** How far a row's model attribution can be trusted. Never collapse two of these. */
internal enum class Attribution { MEASURED, ESTIMATED, UNKNOWN_SESSION, MEASURED_REMOVED }

/** Display facts for a model id, from the live catalog or provider config. */
internal data class UsageModelInfo(val displayName: String, val provider: String)

internal class ModelStats(
    val displayName: String,
    val provider: String,
    val attribution: Attribution,
) {
    var inputTokens = 0L
    var outputTokens = 0L
    var cacheCreationTokens = 0L
    var cacheReadTokens = 0L
    val distinctDays = HashSet<String>()
    val distinctSessions = HashSet<String>()
    val totalInput: Long get() = inputTokens + cacheReadTokens + cacheCreationTokens
}

internal data class ProviderGroup(val name: String, val models: List<ModelStats>)

internal data class GrandTotal(
    val totalInput: Long = 0,
    val outputTokens: Long = 0,
    val cacheReadTokens: Long = 0,
    val cacheCreationTokens: Long = 0,
) {
    val cacheHitRate: Double?
        get() = if (totalInput > 0 && cacheReadTokens > 0) cacheReadTokens.toDouble() / totalInput * 100 else null
}

internal data class UsageSummary(val total: GrandTotal, val groups: List<ProviderGroup>)

internal fun providerDisplayName(rawValue: String): String =
    ProviderType.entries.firstOrNull { it.name == rawValue }?.displayName ?: rawValue

/** How far the model named by one usage row can be trusted; the first rule that applies wins. */
internal fun classifyAttribution(modelId: String?, hasSnapshot: Boolean, resolvesInConfig: Boolean): Attribution = when {
    // An empty id names no model any more than a missing one does.
    modelId.isNullOrEmpty() -> Attribution.UNKNOWN_SESSION
    !hasSnapshot -> Attribution.ESTIMATED
    !resolvesInConfig -> Attribution.MEASURED_REMOVED
    else -> Attribution.MEASURED
}

/** Built-in catalog plus the user's model entries; the catalog wins when both name an id. */
internal fun usageModelLookup(config: ProviderConfig?): Map<String, UsageModelInfo> {
    val lookup = HashMap<String, UsageModelInfo>()
    for (model in LLMModel.allModels) {
        lookup.getOrPut(model.id) { UsageModelInfo(model.displayName, model.provider) }
    }
    for (entry in config?.modelEntries.orEmpty()) {
        val model = entry.model
        lookup.getOrPut(model.id) {
            val type = config?.instances?.firstOrNull { it.id == entry.providerInstanceId }?.providerType
            UsageModelInfo(model.displayName, type?.displayName ?: model.provider)
        }
    }
    return lookup
}

private class TokenCounts(val input: Long, val output: Long, val cacheCreation: Long, val cacheRead: Long)

/** Null when the row can't be read. The key names are a wire format, legacy cache keys included. */
private fun parseTokenCounts(raw: String): TokenCounts? {
    val json = try {
        Json.parseToJsonElement(raw) as? JsonObject
    } catch (_: SerializationException) {
        null
    } ?: return null
    fun count(key: String): Long? = (json[key] as? JsonPrimitive)?.let { it.longOrNull ?: it.doubleOrNull?.toLong() }
    return TokenCounts(
        input = count("inputTokens") ?: 0,
        output = count("outputTokens") ?: 0,
        cacheCreation = count("cacheCreationTokens") ?: count("cacheCreationInputTokens") ?: 0,
        cacheRead = count("cacheReadTokens") ?: count("cacheReadInputTokens") ?: 0,
    )
}

/**
 * Buckets records by model and attribution, so an estimated row never merges into a
 * measured one, then groups the buckets by provider. Rows with no tokens still count
 * toward days and sessions. Parses every row, so call off the main thread.
 */
internal fun aggregateUsage(
    records: List<UsageRecord>,
    lookup: Map<String, UsageModelInfo>,
    unknownModelLabel: String,
): UsageSummary {
    val dayFormat = SimpleDateFormat("yyyy-MM-dd", Locale.US)
    val buckets = LinkedHashMap<Pair<String, Attribution>, ModelStats>()
    for (record in records) {
        val tokens = parseTokenCounts(record.tokenUsage) ?: continue
        val modelKey = record.modelId ?: UNKNOWN_MODEL_KEY
        val known = lookup[modelKey]
        val attribution = classifyAttribution(record.modelId, record.hasSnapshot, known != null)
        val stats = buckets.getOrPut(modelKey to attribution) {
            val displayName = record.modelDisplayName?.takeIf { it.isNotBlank() }
                ?: known?.displayName
                ?: if (modelKey == UNKNOWN_MODEL_KEY) unknownModelLabel else modelKey
            val provider = if (modelKey == "senko-default") "Senko" else record.providerType?.takeIf { it.isNotBlank() }
                ?.let(::providerDisplayName)
                ?: known?.provider
                ?: UNKNOWN_PROVIDER
            ModelStats(displayName, provider, attribution)
        }
        stats.inputTokens += tokens.input
        stats.outputTokens += tokens.output
        stats.cacheCreationTokens += tokens.cacheCreation
        stats.cacheReadTokens += tokens.cacheRead
        stats.distinctDays += dayFormat.format(Date(record.createdAt))
        stats.distinctSessions += record.sessionId
    }

    val groups = buckets.values
        .groupBy { it.provider }
        .map { (provider, models) -> ProviderGroup(provider, models.sortedByDescending { it.totalInput }) }
        .sortedBy { group ->
            when (val rank = PROVIDER_RANK.indexOf(group.name)) {
                -1 -> if (group.name == UNKNOWN_PROVIDER) PROVIDER_RANK.size + 1 else PROVIDER_RANK.size
                else -> rank
            }
        }
    val all = buckets.values
    return UsageSummary(
        total = GrandTotal(
            totalInput = all.sumOf { it.totalInput },
            outputTokens = all.sumOf { it.outputTokens },
            cacheReadTokens = all.sumOf { it.cacheReadTokens },
            cacheCreationTokens = all.sumOf { it.cacheCreationTokens },
        ),
        groups = groups,
    )
}

@Composable
fun UsageStatsScreen(chatDao: ChatDao, providerConfig: ProviderConfig? = null, onBack: () -> Unit) {
    var grandTotal by remember { mutableStateOf(GrandTotal()) }
    var providerGroups by remember { mutableStateOf(emptyList<ProviderGroup>()) }
    var isLoaded by remember { mutableStateOf(false) }
    var showBreakdown by remember { mutableStateOf(false) }
    val unknownModelLabel = stringResource(R.string.usage_unknown_model)

    LaunchedEffect(Unit) {
        val records = chatDao.allUsageRecords()
        val lookup = usageModelLookup(providerConfig)
        val summary = withContext(Dispatchers.Default) { aggregateUsage(records, lookup, unknownModelLabel) }
        grandTotal = summary.total
        providerGroups = summary.groups
        isLoaded = true
    }

    SettingsPage(title = stringResource(R.string.usage_title), onBack = onBack) {
        when {
            !isLoaded -> Box(Modifier.fillMaxWidth().padding(SenkoSpace.s32), contentAlignment = Alignment.Center) {
                SenkoSpinner()
            }
            providerGroups.isEmpty() -> SettingsGroup {
                SenkoSectionEmpty(
                    title = stringResource(R.string.usage_no_usage),
                    message = stringResource(R.string.usage_no_usage_footer),
                )
            }
            else -> {
                TotalsGroup(grandTotal, showBreakdown, onToggleBreakdown = { showBreakdown = !showBreakdown })
                for (group in providerGroups) {
                    SettingsGroup(
                        header = if (group.name == UNKNOWN_PROVIDER) stringResource(R.string.usage_provider_unknown) else group.name,
                    ) {
                        group.models.forEach { ModelRow(it) }
                    }
                }
            }
        }
    }
}

/** Recorded tokens, with an optional breakdown of input, output and cache. */
@Composable
private fun TotalsGroup(total: GrandTotal, showBreakdown: Boolean, onToggleBreakdown: () -> Unit) {
    SettingsGroup(footer = stringResource(R.string.usage_recorded_footer)) {
        ValueRow(
            title = stringResource(R.string.usage_recorded_tokens),
            value = formatCount(total.totalInput + total.outputTokens),
        )
        ValueRow(
            title = stringResource(R.string.usage_token_breakdown),
            value = stringResource(if (showBreakdown) R.string.hide else R.string.show),
            onClick = onToggleBreakdown,
        )
        if (showBreakdown) {
            val rows = listOfNotNull(
                stringResource(R.string.usage_label_total_input) to formatCount(total.totalInput),
                stringResource(R.string.usage_label_output) to formatCount(total.outputTokens),
                if (total.cacheReadTokens > 0) stringResource(R.string.usage_label_cache_read) to formatCount(total.cacheReadTokens) else null,
                if (total.cacheCreationTokens > 0) stringResource(R.string.usage_label_cache_creation) to formatCount(total.cacheCreationTokens) else null,
                total.cacheHitRate?.let { stringResource(R.string.usage_label_cache_hit_rate) to String.format("%.1f%%", it) },
            )
            rows.forEach { (label, value) ->
                ValueRow(title = label, value = value, valueColor = MaterialTheme.colorScheme.onSurface)
            }
        }
    }
}

/**
 * One model's usage; tap to expand per-model detail.
 *
 * [T-token-attribution-snapshot] Only the two states a user can act on get a
 * caveat line. ESTIMATED deliberately shows nothing: it is the most common
 * state and repeating the sentence under nearly every row was noise. Estimated
 * rows still stay in their own bucket, so the numbers remain honest.
 */
@Composable
private fun ModelRow(model: ModelStats) {
    var expanded by remember { mutableStateOf(false) }
    val caveat: String? = when (model.attribution) {
        Attribution.MEASURED, Attribution.ESTIMATED -> null
        Attribution.UNKNOWN_SESSION -> stringResource(R.string.usage_attr_unknown_session)
        Attribution.MEASURED_REMOVED -> stringResource(R.string.usage_attr_removed)
    }
    val summary = stringResource(R.string.usage_tokens_summary, formatCount(model.totalInput + model.outputTokens))

    SettingsItem(
        title = model.displayName,
        userContent = true,
        subtitle = listOfNotNull(summary, caveat).joinToString("\n"),
        onClick = { expanded = !expanded },
        onClickLabel = stringResource(if (expanded) R.string.hide else R.string.show),
        trailing = {
            Icon(
                if (expanded) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f),
            )
        },
    )
    // The detail continues the row above, so no divider between them.
    val reduceMotion = LocalReduceMotion.current
    AnimatedVisibility(
        visible = expanded, modifier = Modifier.noSettingsDivider(),
        enter = SenkoMotion.enter(reduceMotion, SenkoMotion.EMPHASIZED) { expandVertically(SenkoMotion.tween(SenkoMotion.EMPHASIZED)) },
        exit = SenkoMotion.exit(reduceMotion, SenkoMotion.EMPHASIZED) { shrinkVertically(SenkoMotion.tween(SenkoMotion.EMPHASIZED)) },
    ) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(start = 32.dp, end = 16.dp, bottom = 12.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            val days = model.distinctDays.size
            val sessions = model.distinctSessions.size
            val used = model.inputTokens + model.outputTokens
            DetailLine(stringResource(R.string.usage_detail_input), formatCount(model.inputTokens))
            DetailLine(stringResource(R.string.usage_detail_output), formatCount(model.outputTokens))
            if (model.cacheReadTokens > 0) DetailLine(stringResource(R.string.usage_label_cache_read), formatCount(model.cacheReadTokens))
            if (model.cacheCreationTokens > 0) DetailLine(stringResource(R.string.usage_label_cache_creation), formatCount(model.cacheCreationTokens))
            if (model.totalInput > 0 && model.cacheReadTokens > 0) {
                val rate = model.cacheReadTokens.toDouble() / model.totalInput * 100
                DetailLine(stringResource(R.string.usage_label_cache_hit_rate), String.format("%.1f%%", rate))
            }
            if (days > 0) DetailLine(stringResource(R.string.usage_detail_daily_avg), formatCount(used / days))
            if (sessions > 0) DetailLine(stringResource(R.string.usage_detail_session_avg), formatCount(used / sessions))
            DetailLine(stringResource(R.string.usage_detail_sessions), formatPlainCount(sessions.toLong()))
            DetailLine(stringResource(R.string.usage_detail_active_days), formatPlainCount(days.toLong()))
        }
    }
}

@Composable
private fun DetailLine(label: String, value: String) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        Text(label, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(value, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurface)
    }
}

/** Compact token count: 950, 2k, 1.5k, 1.2M. Tenths are rounded before choosing the unit. */
internal fun formatCount(n: Long): String {
    val tenthsOfThousand = (n + 50) / 100
    return when {
        n >= 1_000_000 || tenthsOfThousand >= 10_000 -> String.format("%.1fM", n / 1_000_000.0)
        n < 1_000 -> formatPlainCount(n)
        // A value that rounds to a whole thousand is written as one, as 2,000 is: 1,950 is "2k", not "2.0k".
        tenthsOfThousand % 10 == 0L -> String.format("%dk", tenthsOfThousand / 10)
        else -> String.format("%.1fk", tenthsOfThousand / 10.0)
    }
}

/** A whole number with the default locale's digits, like the decimals of [formatCount]. */
internal fun formatPlainCount(n: Long): String = String.format("%d", n)
