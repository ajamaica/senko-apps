package com.usesenko.app.managed

import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.components.SenkoActionArrangement
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoProgressBar
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.theme.SenkoSpace
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerialName
import com.usesenko.app.ui.theme.SenkoIconSize

@Serializable
data class SenkoBillingAccount(
    @SerialName("account_id") val accountId: String? = null,
    @SerialName("entitlement_source") val entitlementSource: String? = null,
    @SerialName("access_active") val accessActive: Boolean? = null,
    @SerialName("subscription_active") val subscriptionActive: Boolean,
    @SerialName("subscription_required") val subscriptionRequired: Boolean,
    @SerialName("plan_id") val planId: String? = null,
    @SerialName("refill_remaining_tokens") val refillRemainingTokens: Long = 0,
    val windows: SenkoUsageWindows? = null,
) {
    fun planTitle(context: android.content.Context): String = planTitle(context::getString)

    internal fun planTitle(resolveString: (Int) -> String): String =
        if (subscriptionActive || (entitlementSource == "development" && accessActive == true)) {
            planId?.replace('_', ' ')?.replaceFirstChar { it.uppercase() }
                ?: resolveString(com.usesenko.app.R.string.plan_subscription)
        } else if (subscriptionRequired) {
            resolveString(com.usesenko.app.R.string.plan_no_active_subscription)
        } else {
            resolveString(com.usesenko.app.R.string.plan_access)
        }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun SenkoSettingsPlanCard() {
    val context = LocalContext.current
    val api = remember { SenkoApiClient.get(context) }
    val purchases = remember { SenkoPlayPurchases.get(context) }
    val scope = rememberCoroutineScope()
    var account by remember { mutableStateOf<SenkoBillingAccount?>(null) }
    var loading by remember { mutableStateOf(true) }
    var restoring by remember { mutableStateOf(false) }
    var loadError by remember { mutableStateOf<String?>(null) }
    var message by remember { mutableStateOf<String?>(null) }
    var showPlans by remember { mutableStateOf(false) }
    var showTokenPacks by remember { mutableStateOf(false) }
    suspend fun refresh() {
        loading = true
        try { account = api.billingAccount(); loadError = null }
        catch (e: kotlinx.coroutines.CancellationException) { throw e }
        catch (_: Exception) { account = null; loadError = context.getString(com.usesenko.app.R.string.plan_details_unavailable) }
        finally { loading = false }
    }
    LaunchedEffect(Unit) {
        while (true) {
            refresh()
            kotlinx.coroutines.delay(60_000)
        }
    }
    val colors = MaterialTheme.colorScheme
    Box(Modifier.widthIn(max = 680.dp).fillMaxWidth().padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s12).senkoCard(large = true)) {
        Box {
            com.usesenko.app.ui.theme.SenkoLinework(Modifier.matchParentSize())
            Column(Modifier.padding(SenkoSpace.s18), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
                Row(verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                        Text(stringResource(com.usesenko.app.R.string.your_plan), style = MaterialTheme.typography.labelMedium, color = colors.primary)
                        Text(account?.planTitle(context) ?: if (loading) stringResource(com.usesenko.app.R.string.checking_plan) else "Senko", style = MaterialTheme.typography.headlineSmall, color = colors.onSurface)
                        Text(if (account?.subscriptionActive == true) stringResource(com.usesenko.app.R.string.subscription_restored_devices) else stringResource(com.usesenko.app.R.string.plan_features),
                            style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                    }
                    Icon(painterResource(com.usesenko.app.R.drawable.senko_mark), null, Modifier.size(SenkoIconSize.display), tint = colors.primary)
                }
                if (account?.accessActive == true) account?.windows?.let { SenkoUsageBars(it) }
                SenkoActionButton(
                    if (account?.subscriptionActive == true) stringResource(com.usesenko.app.R.string.view_plans) else stringResource(com.usesenko.app.R.string.find_your_plan),
                    Icons.AutoMirrored.Outlined.ArrowForward, { showPlans = true }, arrangement = SenkoActionArrangement.Forward,
                )
                FlowRow(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                    SenkoActionButton(stringResource(com.usesenko.app.R.string.top_up), Icons.Outlined.Add, { showTokenPacks = true }, kind = SenkoActionKind.Secondary)
                    SenkoActionButton(
                        if (restoring) stringResource(com.usesenko.app.R.string.restoring) else stringResource(com.usesenko.app.R.string.restore_purchases),
                        Icons.Outlined.Refresh, onClick = {
                        scope.launch {
                            restoring = true
                            try {
                                // Restore only grants access after Senko verifies the current store entitlement.
                                val restored = withTimeout(90_000) { purchases.restore() }
                                if (restored != null) { account = restored; loadError = null } else refresh()
                                message = purchases.message.also { purchases.message = null }
                            } catch (_: kotlinx.coroutines.TimeoutCancellationException) {
                                message = context.getString(com.usesenko.app.R.string.restore_timed_out)
                            } finally { restoring = false }
                        }
                    }, kind = SenkoActionKind.Secondary, enabled = !restoring && !loading && !purchases.processing, loading = restoring)
                    if (loadError != null) SenkoActionButton(stringResource(com.usesenko.app.R.string.retry), Icons.Outlined.Refresh, { scope.launch { refresh() } },
                        kind = SenkoActionKind.Secondary, enabled = !loading && !restoring)
                }
                loadError?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant) }
            }
        }
    }
    if (showPlans) SenkoSubscriptionSheet(onDismiss = { showPlans = false })
    if (showTokenPacks) SenkoSubscriptionSheet(tokenPacks = true, onDismiss = { showTokenPacks = false })
    message?.let { text ->
        SenkoDialog(title = stringResource(com.usesenko.app.R.string.restore_purchases), text = text,
            actions = listOf(SenkoDialogAction(stringResource(com.usesenko.app.R.string.ok), Icons.Outlined.Check, SenkoActionKind.Primary) { message = null }),
            onDismiss = { message = null })
    }
}


@Composable
private fun SenkoUsageBars(windows: SenkoUsageWindows) {
    val colors = MaterialTheme.colorScheme
    Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s16)) {
        Text(stringResource(com.usesenko.app.R.string.chat_usage), style = MaterialTheme.typography.titleSmall)
        listOf(stringResource(com.usesenko.app.R.string.five_hour_limit) to windows.fiveHour, stringResource(com.usesenko.app.R.string.weekly_limit) to windows.weekly).forEach { (title, window) ->
            val percent = window.usedPercent.coerceIn(0.0, 100.0)
            val reset = window.resetsAt?.let {
                runCatching { java.time.OffsetDateTime.parse(it).toInstant() }.getOrNull()
            }
            Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s6)) {
                Row {
                    Text(title, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
                    Text(stringResource(com.usesenko.app.R.string.percent_used, kotlin.math.round(percent).toInt()), style = MaterialTheme.typography.bodyMedium)
                }
                SenkoProgressBar(progress = { (percent / 100).toFloat() })
                val resetText = when {
                    reset == null -> stringResource(com.usesenko.app.R.string.starts_next_request)
                    reset.isBefore(java.time.Instant.now()) -> stringResource(com.usesenko.app.R.string.ready_to_refresh)
                    else -> stringResource(com.usesenko.app.R.string.resets_at, java.text.DateFormat.getDateTimeInstance(java.text.DateFormat.MEDIUM, java.text.DateFormat.SHORT)
                        .format(java.util.Date.from(reset))
                    )
                }
                Text(resetText, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
            }
        }
    }
}
