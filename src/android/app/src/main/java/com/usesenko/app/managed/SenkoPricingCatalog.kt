package com.usesenko.app.managed

import kotlinx.serialization.Serializable
import androidx.annotation.StringRes
import com.usesenko.app.R
import kotlinx.serialization.SerialName
import kotlinx.serialization.json.Json
import java.text.NumberFormat
import java.util.Currency

@Serializable
data class SenkoPlanOffer(
    val id: String, val name: String,
    @SerialName("price_cents") val priceCents: Int,
    val tokens: Int, val images: Int? = null,
    @SerialName("speech_characters") val speechCharacters: Int? = null,
    val featured: Boolean = false,
) {
    val price: String get() = NumberFormat.getCurrencyInstance().apply { currency = Currency.getInstance("USD") }.format(priceCents / 100.0)
    @get:StringRes val refillName: Int get() = when (id) {
        "tokens_100k" -> R.string.plan_refill_small
        "tokens_500k" -> R.string.plan_refill_medium
        "tokens_1m" -> R.string.plan_refill_large
        else -> R.string.plan_refill_chat
    }
    @get:StringRes val usageDescription: Int get() = when (id) {
        "plus" -> R.string.plan_usage_plus
        "pro" -> R.string.plan_usage_pro
        "max" -> R.string.plan_usage_max
        else -> R.string.plan_usage_other
    }
}

/**
 * How many times [base]'s allowance this offer includes, when that is a whole multiple (2 or more);
 * null for the base itself or an uneven ratio. Plans scale chat, images and voice together, so one
 * number compares them without quoting token counts. [credits] supplies delivered refill amounts.
 */
fun SenkoPlanOffer.multipleOf(base: SenkoPlanOffer, credits: (SenkoPlanOffer) -> Int = { it.tokens }): Int? {
    val baseCredits = credits(base)
    if (base.id == id || baseCredits <= 0) return null
    val ratio = credits(this).toDouble() / baseCredits
    val rounded = Math.round(ratio)
    return if (rounded >= 2 && kotlin.math.abs(ratio - rounded) < 0.05) rounded.toInt() else null
}

/** True when images and voice grow by the same [factor] as chat. */
fun SenkoPlanOffer.scalesEverything(base: SenkoPlanOffer, factor: Int): Boolean {
    val images = images ?: return false
    val speech = speechCharacters ?: return false
    val baseImages = base.images?.takeIf { it > 0 } ?: return false
    val baseSpeech = base.speechCharacters?.takeIf { it > 0 } ?: return false
    return images == baseImages * factor && speech == baseSpeech * factor
}

@Serializable
data class SenkoPricingCatalog(val plans: List<SenkoPlanOffer>, @SerialName("token_packs") val tokenPacks: List<SenkoPlanOffer>) {
    companion object {
        val preview: SenkoPricingCatalog get() = Json { ignoreUnknownKeys = true }.decodeFromString(PREVIEW_JSON)
    // BEGIN GENERATED PRICING PREVIEW
    const val PREVIEW_JSON = """{"currency":"USD","status":"proposal","period":"month","plans":[{"id":"plus","name":"Plus","price_cents":1699,"tokens":750000,"images":10,"speech_characters":10000,"featured":false},{"id":"pro","name":"Pro","price_cents":9699,"tokens":4500000,"images":60,"speech_characters":60000,"featured":true},{"id":"max","name":"Max","price_cents":19699,"tokens":9000000,"images":120,"speech_characters":120000,"featured":false}],"token_packs":[{"id":"tokens_100k","name":"100k tokens","price_cents":199,"tokens":100000},{"id":"tokens_500k","name":"500k tokens","price_cents":699,"tokens":500000},{"id":"tokens_1m","name":"1M tokens","price_cents":1199,"tokens":1000000}]}"""
    // END GENERATED PRICING PREVIEW
    }
}
