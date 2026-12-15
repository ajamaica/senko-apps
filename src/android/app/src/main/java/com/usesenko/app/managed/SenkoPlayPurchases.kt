package com.usesenko.app.managed

import android.app.Activity
import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.android.billingclient.api.BillingClient
import com.android.billingclient.api.BillingClient.BillingResponseCode
import com.android.billingclient.api.BillingClient.ProductType
import com.android.billingclient.api.BillingClientStateListener
import com.android.billingclient.api.BillingFlowParams
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.PendingPurchasesParams
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import com.android.billingclient.api.PurchasesUpdatedListener
import com.android.billingclient.api.QueryProductDetailsParams
import com.android.billingclient.api.QueryPurchasesParams
import com.android.billingclient.api.queryProductDetails
import com.android.billingclient.api.queryPurchasesAsync
import com.usesenko.app.R
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** `GET /v1/billing/products/google`: the checkout contract. The pricing catalog is only a preview. */
@Serializable
data class SenkoGoogleProducts(
    val available: Boolean,
    val subscriptions: Map<String, String> = emptyMap(),
    val refills: Map<String, String> = emptyMap(),
    @SerialName("refill_credits") val refillCredits: Map<String, Int> = emptyMap(),
    @SerialName("restore_product_ids") val restoreProductIds: List<String> = emptyList(),
) {
    val ids: Set<String> get() = subscriptions.values.toSet() + refills.values + restoreProductIds
    fun productId(offer: String, refill: Boolean): String? = if (refill) refills[offer] else subscriptions[offer]
    /** Retired refill SKUs stay in [refillCredits] so old purchases still deliver. */
    fun isRefill(productId: String): Boolean = productId in refillCredits
}

/** The fields of a Play subscription offer that decide whether Senko may sell it. */
internal data class PlayOffer(val offerId: String?, val token: String, val billingPeriods: List<String>)

/** Plans are monthly. Only the base plan qualifies, never a promotional offer or another period. */
internal fun monthlyBasePlan(offers: List<PlayOffer>): PlayOffer? =
    offers.firstOrNull { it.offerId == null && it.billingPeriods.lastOrNull() == "P1M" }

/**
 * Google Play checkout. The Senko server acknowledgement is the delivery boundary:
 * the server acknowledges subscriptions and consumes refills only after it has recorded
 * the grant, so the app never acknowledges or consumes locally. An undelivered purchase
 * stays visible to [recover] until the server accepts it.
 */
class SenkoPlayPurchases private constructor(private val context: Context) : PurchasesUpdatedListener {
    var configuration by mutableStateOf<SenkoGoogleProducts?>(null); private set
    var products by mutableStateOf<Map<String, ProductDetails>>(emptyMap()); private set
    var account by mutableStateOf<SenkoBillingAccount?>(null); private set
    var loading by mutableStateOf(false); private set
    var busy by mutableStateOf(false); private set
    var recovering by mutableStateOf(false); private set
    var awaitingDelivery by mutableStateOf<Set<String>>(emptySet()); private set
    var message by mutableStateOf<String?>(null)

    val processing: Boolean get() = busy || recovering
    val available: Boolean get() = configuration?.available == true

    private val api get() = SenkoApiClient.get(context)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val connection = Mutex()
    private var flow: CompletableDeferred<Pair<BillingResult, List<Purchase>>>? = null
    private val client = BillingClient.newBuilder(context)
        .setListener(this)
        .enablePendingPurchases(PendingPurchasesParams.newBuilder().enableOneTimeProducts().build())
        .enableAutoServiceReconnection()
        .build()

    fun product(offer: String, refill: Boolean): ProductDetails? {
        val details = configuration?.productId(offer, refill)?.let { products[it] } ?: return null
        if (details.productType != if (refill) ProductType.INAPP else ProductType.SUBS) return null
        if (!refill && monthlyOffer(details) == null) return null
        return details
    }

    /** Google Play's localized price, or null until product details load. */
    fun price(offer: String, refill: Boolean): String? = product(offer, refill)?.let { details ->
        if (refill) details.oneTimePurchaseOfferDetails?.formattedPrice
        else monthlyOffer(details)?.let { chosen ->
            details.subscriptionOfferDetails?.firstOrNull { it.offerToken == chosen.token }
                ?.pricingPhases?.pricingPhaseList?.lastOrNull()?.formattedPrice
        }
    }

    /** [quiet] loads for background delivery without leaving an error for the purchase sheet. */
    suspend fun load(quiet: Boolean = false) {
        if (loading) return
        loading = true
        try {
            val config = api.googleProducts()
            configuration = config
            products = if (config.available) productDetails(config) else emptyMap()
        } catch (e: CancellationException) { throw e
        } catch (_: Exception) {
            configuration = null
            products = emptyMap()
            if (!quiet) message = context.getString(R.string.purchases_load_failed)
        } finally { loading = false }
        if (api.signedIn) try { account = api.billingAccount() }
        catch (e: CancellationException) { throw e }
        catch (_: Exception) { /* Checkout fetches the account again before purchasing. */ }
    }

    /** Delivers purchases the app never reported: interrupted deliveries, approved pending payments. */
    suspend fun recover() {
        if (recovering || busy || !api.configured || !api.signedIn) return
        recovering = true
        try {
            if (configuration == null) load(quiet = true)
            if (configuration == null) return
            connect()
            // Unconsumed refills are exactly the undelivered ones; acknowledged subscriptions are delivered.
            val pending = owned(ProductType.INAPP) + owned(ProductType.SUBS).filterNot { it.isAcknowledged }
            for (purchase in pending) {
                try { deliver(purchase) }
                catch (e: CancellationException) { throw e }
                catch (_: Exception) { message = context.getString(R.string.purchase_waiting_sync) }
            }
        } catch (e: CancellationException) { throw e
        } catch (_: Exception) { /* Retried on the next foreground. */
        } finally { recovering = false }
    }

    suspend fun purchase(activity: Activity, offer: String, refill: Boolean) {
        val details = product(offer, refill)
        if (busy || recovering || !available || details == null || details.productId in awaitingDelivery) return
        busy = true
        message = null
        try {
            val latest = api.billingAccount().also { account = it }
            val accountId = checkNotNull(latest.accountId) { "Missing billing account." }
            val item = BillingFlowParams.ProductDetailsParams.newBuilder().setProductDetails(details)
            val params = BillingFlowParams.newBuilder().setObfuscatedAccountId(accountId)
            if (!refill) {
                item.setOfferToken(checkNotNull(monthlyOffer(details)).token)
                val current = owned(ProductType.SUBS)
                if (current.any { details.productId in it.products }) {
                    message = context.getString(R.string.purchase_already_subscribed)
                    return
                }
                // Switch plans instead of stacking a second subscription. The server follows
                // linkedPurchaseToken, so the old plan is superseded on the same account.
                current.firstOrNull()?.let { old ->
                    params.setSubscriptionUpdateParams(BillingFlowParams.SubscriptionUpdateParams.newBuilder()
                        .setOldPurchaseToken(old.purchaseToken)
                        .setSubscriptionReplacementMode(BillingFlowParams.SubscriptionUpdateParams.ReplacementMode.WITH_TIME_PRORATION)
                        .build())
                }
            }
            params.setProductDetailsParamsList(listOf(item.build()))
            val waiting = CompletableDeferred<Pair<BillingResult, List<Purchase>>>().also { flow = it }
            val launched = client.launchBillingFlow(activity, params.build())
            val (result, purchases) = if (launched.responseCode == BillingResponseCode.OK) waiting.await() else launched to emptyList()
            when (result.responseCode) {
                BillingResponseCode.OK -> purchases.forEach { completed(it) }
                BillingResponseCode.USER_CANCELED -> Unit
                BillingResponseCode.ITEM_ALREADY_OWNED -> { busy = false; recover() }
                else -> message = context.getString(R.string.purchase_failed)
            }
        } catch (e: CancellationException) { throw e
        } catch (_: Exception) {
            message = context.getString(R.string.purchase_failed)
        } finally {
            flow = null
            busy = false
        }
    }

    /** Restores subscriptions first to anchor the account, then any undelivered refills. */
    suspend fun restore(): SenkoBillingAccount? {
        if (busy || recovering) return null
        busy = true
        message = null
        try {
            if (configuration == null) load()
            checkNotNull(configuration) { "Purchases are unavailable." }
            connect()
            for (purchase in owned(ProductType.SUBS) + owned(ProductType.INAPP)) deliver(purchase)
            val latest = api.billingAccount().also { account = it }
            message = context.getString(when {
                latest.subscriptionActive -> R.string.subscription_restored
                latest.refillRemainingTokens > 0 -> R.string.purchases_synced
                else -> R.string.no_active_subscription
            })
            return latest
        } catch (e: CancellationException) { throw e
        } catch (_: Exception) {
            message = context.getString(R.string.restore_failed)
            return null
        } finally { busy = false }
    }

    override fun onPurchasesUpdated(result: BillingResult, purchases: List<Purchase>?) {
        val waiting = flow
        if (waiting != null && !waiting.isCompleted) {
            waiting.complete(result to purchases.orEmpty())
            return
        }
        // Approved pending payments and renewals arriving outside a checkout.
        if (result.responseCode != BillingResponseCode.OK) return
        scope.launch {
            for (purchase in purchases.orEmpty()) {
                try { deliver(purchase) }
                catch (e: CancellationException) { throw e }
                catch (_: Exception) { message = context.getString(R.string.purchase_waiting_sync) }
            }
        }
    }

    private suspend fun completed(purchase: Purchase) {
        if (purchase.purchaseState == Purchase.PurchaseState.PENDING) {
            message = context.getString(R.string.purchase_pending)
            return
        }
        try {
            if (deliver(purchase)) message = context.getString(R.string.purchase_ready)
        } catch (e: CancellationException) { throw e
        } catch (_: Exception) {
            message = context.getString(R.string.purchase_waiting_verification)
        }
    }

    /** Returns true once the server has recorded the purchase. */
    private suspend fun deliver(purchase: Purchase): Boolean {
        if (purchase.purchaseState != Purchase.PurchaseState.PURCHASED) return false
        if (configuration == null) load(quiet = true)
        val config = checkNotNull(configuration) { "Purchases are unavailable." }
        val productId = purchase.products.firstOrNull { it in config.ids } ?: return false
        awaitingDelivery = awaitingDelivery + productId
        account = api.restorePurchase(purchase.purchaseToken, productId.takeIf { config.isRefill(it) })
        awaitingDelivery = awaitingDelivery - productId
        return true
    }

    private fun monthlyOffer(details: ProductDetails): PlayOffer? = monthlyBasePlan(
        details.subscriptionOfferDetails.orEmpty().map { offer ->
            PlayOffer(offer.offerId, offer.offerToken, offer.pricingPhases.pricingPhaseList.map { it.billingPeriod })
        })

    private suspend fun productDetails(config: SenkoGoogleProducts): Map<String, ProductDetails> {
        connect()
        suspend fun query(ids: Collection<String>, type: String): List<ProductDetails> {
            if (ids.isEmpty()) return emptyList()
            val result = client.queryProductDetails(QueryProductDetailsParams.newBuilder()
                .setProductList(ids.distinct().map {
                    QueryProductDetailsParams.Product.newBuilder().setProductId(it).setProductType(type).build()
                }).build())
            check(result.billingResult.responseCode == BillingResponseCode.OK) { "Could not load products." }
            return result.productDetailsList.orEmpty()
        }
        return (query(config.subscriptions.values, ProductType.SUBS) + query(config.refills.values, ProductType.INAPP))
            .associateBy { it.productId }
    }

    private suspend fun owned(type: String): List<Purchase> {
        val result = client.queryPurchasesAsync(QueryPurchasesParams.newBuilder().setProductType(type).build())
        check(result.billingResult.responseCode == BillingResponseCode.OK) { "Could not check purchases." }
        return result.purchasesList
    }

    private suspend fun connect() = connection.withLock {
        if (client.isReady) return@withLock
        val ready = CompletableDeferred<BillingResult>()
        client.startConnection(object : BillingClientStateListener {
            override fun onBillingSetupFinished(result: BillingResult) { ready.complete(result) }
            override fun onBillingServiceDisconnected() {
                ready.complete(BillingResult.newBuilder().setResponseCode(BillingResponseCode.SERVICE_DISCONNECTED).build())
            }
        })
        val result = withTimeout(30_000) { ready.await() }
        check(result.responseCode == BillingResponseCode.OK) { "Google Play is unavailable." }
    }

    companion object {
        @Volatile private var instance: SenkoPlayPurchases? = null
        fun get(context: Context): SenkoPlayPurchases = instance ?: synchronized(this) {
            instance ?: SenkoPlayPurchases(context.applicationContext).also { instance = it }
        }
    }
}
