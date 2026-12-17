package com.usesenko.app.managed

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.res.painterResource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.role
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import com.usesenko.app.ui.components.SenkoActionArrangement
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.components.SenkoMark
import com.usesenko.app.ui.components.SenkoProgressBar
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.theme.LocalSenkoPalette
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.asSharedFlow

object SenkoAllowanceNotice {
    private val mutableEvents = MutableSharedFlow<Unit>(extraBufferCapacity = 1)
    val events = mutableEvents.asSharedFlow()
    fun shouldPresent(status: Int, code: String) = status in setOf(402, 429) && code in setOf("quota_exceeded", "media_quota_exceeded", "subscription_required")
    fun report(status: Int, code: String) {
        if (shouldPresent(status, code)) {
            mutableEvents.tryEmit(Unit)
        }
    }
}

/**
 * Home uses one compact plan link. Dismissing either size hides the invitation for good.
 */
@Composable
fun SenkoSubscriptionCard(onOpenAI: () -> Unit, compact: Boolean = false) {
    val context = LocalContext.current
    val prefs = remember { context.getSharedPreferences("senko-subscriptions", 0) }
    var dismissed by remember { mutableStateOf(prefs.getBoolean("banner-dismissed-v1", false)) }
    var showPlans by rememberSaveable { mutableStateOf(false) }
    val colors = MaterialTheme.colorScheme
    if (!dismissed) Column {
        Box(Modifier.fillMaxWidth().senkoCard(large = true, fill = LocalSenkoPalette.current.promo)) {
            com.usesenko.app.ui.theme.SenkoLinework(Modifier.matchParentSize())
            if (compact) {
                Row(Modifier.fillMaxWidth().padding(end = SenkoControl.hitArea + SenkoSpace.s8)
                    .clickable(role = androidx.compose.ui.semantics.Role.Button) { showPlans = true }
                    .padding(SenkoSpace.s16), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s10)) {
                    SenkoMark(size = SenkoIconSize.large)
                    Text(stringResource(com.usesenko.app.R.string.find_your_plan), Modifier.weight(1f, fill = false),
                        style = SenkoType.emphasis(SenkoType.body), color = colors.onSurface)
                    Icon(Icons.AutoMirrored.Outlined.ArrowForward, null, Modifier.size(SenkoIconSize.control), tint = colors.primary)
                }
            } else Column(
                Modifier.fillMaxWidth().padding(SenkoSpace.s20).padding(top = SenkoSpace.s10),
                verticalArrangement = Arrangement.spacedBy(SenkoSpace.s18),
            ) {
                Column(Modifier.fillMaxWidth().clickable(role = androidx.compose.ui.semantics.Role.Button) { showPlans = true },
                    verticalArrangement = Arrangement.spacedBy(SenkoSpace.s18)) {
                    // Room for the ✕ at the card's top end, so it never covers the mark.
                    Row(Modifier.fillMaxWidth().padding(end = SenkoControl.hitArea), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s20)) {
                        Text(stringResource(com.usesenko.app.R.string.sub_banner_title), Modifier.weight(1f),
                            style = SenkoType.display, color = colors.onSurface)
                        Icon(painterResource(com.usesenko.app.R.drawable.senko_mark), null,
                            // style: exception (Brand marks and mascot: the Senko mark tilted in the subscription banner, its drawn size)
                            Modifier.size(58.dp).rotate(-12f), tint = colors.primary.copy(alpha = 0.8f))
                    }
                    Text(stringResource(com.usesenko.app.R.string.sub_banner_body), style = MaterialTheme.typography.bodyMedium,
                        color = colors.onSurfaceVariant)
                }
                SenkoActionButton(stringResource(com.usesenko.app.R.string.find_your_plan), Icons.AutoMirrored.Outlined.ArrowForward,
                    { showPlans = true }, arrangement = SenkoActionArrangement.Forward)
            }
            SenkoCloseButton(
                onClick = { prefs.edit().putBoolean("banner-dismissed-v1", true).apply(); dismissed = true },
                description = stringResource(com.usesenko.app.R.string.dismiss_subscription),
                modifier = Modifier.align(if (compact) Alignment.CenterEnd else Alignment.TopEnd).padding(SenkoSpace.s4))
        }
        if (!compact) SenkoActionButton(stringResource(com.usesenko.app.R.string.connect_openai), Icons.Outlined.Key, onOpenAI,
            kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, modifier = Modifier.align(Alignment.CenterHorizontally))
    }
    if (showPlans) SenkoSubscriptionSheet(onDismiss = { showPlans = false })

}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun SenkoSubscriptionSheet(allowanceReached: Boolean = false, tokenPacks: Boolean = false, onDismiss: () -> Unit) {
    var catalog by remember { mutableStateOf(SenkoPricingCatalog.preview) }
    var selectedID by rememberSaveable { mutableStateOf(if (tokenPacks) "tokens_100k" else "plus") }
    var hasChosen by rememberSaveable { mutableStateOf(false) }
    var showingDetails by rememberSaveable { mutableStateOf(false) }
    val context = LocalContext.current
    val purchases = remember { SenkoPlayPurchases.get(context) }
    val scope = rememberCoroutineScope()
    val uriHandler = androidx.compose.ui.platform.LocalUriHandler.current
    LaunchedEffect(Unit) { purchases.load() }
    LaunchedEffect(Unit) {
        try {
            val updated = SenkoApiClient.get(context).pricingCatalog()
            if (updated.plans.size == 3 && updated.tokenPacks.isNotEmpty()) catalog = updated
        } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (_: Exception) { /* Offline proposal. */ }
    }
    val offers = if (tokenPacks) catalog.tokenPacks else catalog.plans
    LaunchedEffect(offers) {
        if (!hasChosen || offers.none { it.id == selectedID }) selectedID = offers.firstOrNull { it.featured }?.id ?: offers.firstOrNull()?.id.orEmpty()
    }
    val columns = if (tokenPacks || androidx.compose.ui.platform.LocalConfiguration.current.fontScale > 1.5f) 1 else 3
    val selection = offers.firstOrNull { it.id == selectedID }
    // Store prices and delivered amounts replace the editable preview once checkout is configured.
    fun price(offer: SenkoPlanOffer) = purchases.price(offer.id, tokenPacks) ?: if (purchases.available) "—" else offer.price
    fun credits(offer: SenkoPlanOffer) = purchases.configuration?.let { config ->
        config.refills[offer.id]?.let { config.refillCredits[it] }
    } ?: offer.tokens
    val product = purchases.product(selectedID, tokenPacks)
    val colors = MaterialTheme.colorScheme
    val configuration = androidx.compose.ui.platform.LocalConfiguration.current
    // A pinned footer would cover the plan choices at large font sizes or on short screens
    // (cover displays, landscape), so it scrolls with the content there.
    val inlineFooter = configuration.fontScale > 1.3f || configuration.screenHeightDp < 700
    val base = offers.minByOrNull { credits(it) }
    fun multiple(offer: SenkoPlanOffer) = base?.let { offer.multipleOf(it) { o -> credits(o) } }
    @Composable fun comparison(offer: SenkoPlanOffer): String? = multiple(offer)?.let { factor ->
        stringResource(com.usesenko.app.R.string.plan_multiple, factor, if (tokenPacks) stringResource(base!!.refillName) else base!!.name)
    }
    @Composable fun planSummary(offer: SenkoPlanOffer): String = multiple(offer)?.let { factor ->
        if (offer.scalesEverything(base!!, factor)) stringResource(com.usesenko.app.R.string.plan_summary_all, factor, base.name)
        else stringResource(com.usesenko.app.R.string.plan_summary_chat, factor, base.name)
    } ?: stringResource(offer.usageDescription)
    @Composable fun refillSummary(offer: SenkoPlanOffer): String = comparison(offer) ?: stringResource(com.usesenko.app.R.string.refill_extra_chat)
    val footer: @Composable (androidx.compose.ui.unit.Dp) -> Unit = { side ->
            Column(Modifier.padding(horizontal = side, vertical = SenkoSpace.s16), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
                selection?.let { offer ->
                    Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8), verticalAlignment = Alignment.CenterVertically) {
                        Text(if (tokenPacks) stringResource(offer.refillName) else offer.name, Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
                        Text(price(offer) + if (tokenPacks) " " + stringResource(com.usesenko.app.R.string.once) else " " + stringResource(com.usesenko.app.R.string.per_month), style = MaterialTheme.typography.titleSmall)
                    }
                }
                if (tokenPacks) selection?.let { offer ->
                    Text(refillSummary(offer), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                }
                Text(stringResource(when {
                    !purchases.available -> com.usesenko.app.R.string.prices_preview
                    tokenPacks -> com.usesenko.app.R.string.purchase_terms_refill
                    else -> com.usesenko.app.R.string.purchase_terms_subscription
                }), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
                purchases.message?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant) }
                if (purchases.available) {
                    SenkoActionButton(
                        stringResource(when {
                            purchases.processing -> com.usesenko.app.R.string.purchase_processing
                            tokenPacks -> com.usesenko.app.R.string.purchase_buy_refill
                            else -> com.usesenko.app.R.string.purchase_subscribe
                        }),
                        Icons.Outlined.CreditCard,
                        {
                            context.findActivity()?.let { activity -> scope.launch { purchases.purchase(activity, selectedID, tokenPacks) } }
                        },
                        enabled = !purchases.processing && !purchases.loading && product != null && product.productId !in purchases.awaitingDelivery,
                        loading = purchases.processing || purchases.loading, fillWidth = true, modifier = Modifier.fillMaxWidth(),
                    )
                } else {
                    SenkoActionButton(stringResource(com.usesenko.app.R.string.done), Icons.Outlined.Check, onDismiss,
                        fillWidth = true, modifier = Modifier.fillMaxWidth())
                }
                // Restore and the legal links: small secondary actions in one wrapping row, in their old order.
                FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s4, Alignment.CenterHorizontally)) {
                    SenkoActionButton(stringResource(com.usesenko.app.R.string.restore_purchases), Icons.Outlined.Restore, { scope.launch { purchases.restore() } },
                        kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = !purchases.processing)
                    if (product == null) SenkoActionButton(stringResource(com.usesenko.app.R.string.retry), Icons.Outlined.Refresh, { scope.launch { purchases.load() } },
                        kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = !purchases.loading)
                    SenkoActionButton(stringResource(com.usesenko.app.R.string.purchase_terms_link), Icons.Outlined.Description, { uriHandler.openUri("https://senko.computer/terms") },
                        kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
                    SenkoActionButton(stringResource(com.usesenko.app.R.string.purchase_privacy_link), Icons.Outlined.PrivacyTip, { uriHandler.openUri("https://senko.computer/policy") },
                        kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
                }
            }
    }
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        // Inset the sheet surface itself, including its corners and drag handle.
        // Material handles the navigation-bar inset inside the sheet separately.
        modifier = Modifier.windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal)),
        containerColor = colors.background) {
        Column(Modifier.widthIn(max = 520.dp).fillMaxWidth().align(Alignment.CenterHorizontally)) {
            Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()).padding(horizontal = SenkoSpace.s24).padding(bottom = SenkoSpace.s24),
                verticalArrangement = Arrangement.spacedBy(SenkoSpace.s20)) {
                Surface(modifier = Modifier.fillMaxWidth(), shape = RoundedCornerShape(SenkoRadius.xl), color = LocalSenkoPalette.current.promo) {
                    Box {
                        com.usesenko.app.ui.theme.SenkoLinework(Modifier.matchParentSize())
                        Column(Modifier.padding(SenkoSpace.s18), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
                                Icon(painterResource(com.usesenko.app.R.drawable.senko_mark), null, Modifier.size(SenkoIconSize.large), tint = colors.primary)
                                Text(if (tokenPacks) stringResource(com.usesenko.app.R.string.top_up) else stringResource(com.usesenko.app.R.string.senko_plans), style = SenkoType.display, color = colors.onSurface)
                            }
                            Text(if (tokenPacks) stringResource(com.usesenko.app.R.string.one_time_chat_boost)
                                else if (allowanceReached) stringResource(com.usesenko.app.R.string.allowance_reached)
                                else stringResource(com.usesenko.app.R.string.plan_features), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                        }
                    }
                }
                if (!tokenPacks) offers.firstOrNull { it.featured }?.let { offer ->
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                        Icon(Icons.Outlined.CheckCircle, null, Modifier.size(SenkoIconSize.control), tint = colors.primary)
                        Text(stringResource(com.usesenko.app.R.string.recommended_offer, offer.name), style = MaterialTheme.typography.bodyMedium, color = colors.primary)
                    }
                }
                Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                    offers.chunked(columns).forEach { row ->
                        Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                            row.forEach { offer ->
                                val selected = selectedID == offer.id
                                Surface(onClick = { hasChosen = true; selectedID = offer.id }, shape = RoundedCornerShape(SenkoRadius.lg),
                                    modifier = Modifier.weight(1f).semantics { this.selected = selected; role = androidx.compose.ui.semantics.Role.RadioButton },
                                    color = if (selected) LocalSenkoPalette.current.promo else colors.surfaceContainer,
                                    border = BorderStroke(if (selected) SenkoBorder.strong else SenkoBorder.regular, if (selected) colors.primary else colors.outlineVariant)) {
                                    if (tokenPacks) {
                                        Column(Modifier.padding(SenkoSpace.s18), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
                                            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
                                                Icon(if (selected) Icons.Outlined.CheckCircle else Icons.Outlined.RadioButtonUnchecked, null, Modifier.size(SenkoIconSize.large), tint = if (selected) colors.primary else colors.onSurfaceVariant)
                                                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
                                                    Text(stringResource(offer.refillName), style = MaterialTheme.typography.titleMedium)
                                                    Text(refillSummary(offer), style = MaterialTheme.typography.bodyMedium, color = colors.primary)
                                                }
                                                Text(price(offer), style = MaterialTheme.typography.titleMedium)
                                            }
                                            val maximum = (offers.maxOfOrNull { it.tokens } ?: 1).coerceAtLeast(1)
                                            val fraction = (offer.tokens.toFloat() / maximum.toFloat()).coerceIn(0f, 1f)
                                            // How much this pack holds against the largest: a picture of the size, not progress.
                                            Box(Modifier.padding(top = SenkoSpace.s4).clearAndSetSemantics { }) {
                                                SenkoProgressBar(progress = { fraction })
                                            }
                                        }
                                    } else {
                                        Column(Modifier.padding(horizontal = SenkoSpace.s6, vertical = SenkoSpace.s18), horizontalAlignment = Alignment.CenterHorizontally,
                                            verticalArrangement = Arrangement.spacedBy(SenkoSpace.s10)) {
                                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
                                                Icon(if (selected) Icons.Outlined.CheckCircle else Icons.Outlined.RadioButtonUnchecked, null, Modifier.size(SenkoIconSize.inline), tint = if (selected) colors.primary else colors.onSurfaceVariant)
                                                Text(offer.name, style = MaterialTheme.typography.labelLarge)
                                            }
                                            Text(price(offer), style = MaterialTheme.typography.titleMedium, maxLines = 1)
                                            val compare = comparison(offer)
                                            Text(compare ?: stringResource(com.usesenko.app.R.string.plan_everyday_use),
                                                style = MaterialTheme.typography.labelMedium, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                                                color = if (compare == null) colors.onSurfaceVariant else colors.primary)
                                        }
                                    }
                                }
                            }
                            repeat(columns - row.size) { Spacer(Modifier.weight(1f)) }
                        }
                    }
                }
                if (!tokenPacks) selection?.let { offer ->
                    Surface(shape = RoundedCornerShape(SenkoRadius.lg), color = colors.surfaceContainer) {
                        Column(Modifier.fillMaxWidth().padding(SenkoSpace.s18), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
                            PlanAllowance(Icons.Outlined.ChatBubbleOutline, planSummary(offer))
                            if (offer.images != null && offer.speechCharacters != null) {
                                PlanAllowance(Icons.Outlined.Image, stringResource(com.usesenko.app.R.string.create_edit_images))
                                PlanAllowance(Icons.Outlined.GraphicEq, stringResource(com.usesenko.app.R.string.natural_voice_conversations))
                            }
                        }
                    }
                }
                if (tokenPacks) Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                    PlanAllowance(Icons.Outlined.ChatBubbleOutline, stringResource(com.usesenko.app.R.string.top_up_scope))
                    Text(stringResource(com.usesenko.app.R.string.top_up_usage_explanation), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
                }
                // The details expand smoothly; the disclosure's chevron shows which way it goes.
                val reduceMotion = com.usesenko.app.ui.theme.LocalReduceMotion.current
                val detailsMotion = if (reduceMotion) 0 else com.usesenko.app.ui.theme.SenkoMotion.EMPHASIZED
                SenkoActionButton(stringResource(com.usesenko.app.R.string.how_allowances_work),
                    if (showingDetails) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore, { showingDetails = !showingDetails },
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, arrangement = SenkoActionArrangement.Forward)
                // Exact refill amounts stay available here for people who want them.
                val refillAmounts = offers.map { stringResource(com.usesenko.app.R.string.refill_amount, stringResource(it.refillName),
                    java.text.NumberFormat.getIntegerInstance().format(credits(it))) }.joinToString(", ")
                androidx.compose.animation.AnimatedVisibility(showingDetails,
                    enter = androidx.compose.animation.expandVertically(com.usesenko.app.ui.theme.SenkoMotion.tween(detailsMotion)) +
                        androidx.compose.animation.fadeIn(com.usesenko.app.ui.theme.SenkoMotion.tween(detailsMotion)),
                    exit = androidx.compose.animation.shrinkVertically(com.usesenko.app.ui.theme.SenkoMotion.tween(detailsMotion * 3 / 4)) +
                        androidx.compose.animation.fadeOut(com.usesenko.app.ui.theme.SenkoMotion.tween(detailsMotion * 3 / 4))) {
                    Text(if (tokenPacks) stringResource(com.usesenko.app.R.string.refill_details) + " " + refillAmounts + "."
                        else stringResource(com.usesenko.app.R.string.allowance_details),
                        style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
                }
                if (inlineFooter) {
                    HorizontalDivider(color = colors.outlineVariant)
                    footer(0.dp)
                }
            }
            if (!inlineFooter) {
                HorizontalDivider(color = colors.outlineVariant)
                footer(24.dp)
            }
        }
    }
}

@Composable
private fun PlanAllowance(icon: androidx.compose.ui.graphics.vector.ImageVector, text: String) {
    Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s10), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(text, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

private tailrec fun android.content.Context.findActivity(): android.app.Activity? = when (this) {
    is android.app.Activity -> this
    is android.content.ContextWrapper -> baseContext.findActivity()
    else -> null
}
