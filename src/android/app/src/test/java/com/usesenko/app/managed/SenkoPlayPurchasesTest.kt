package com.usesenko.app.managed

import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SenkoPlayPurchasesTest {
    private val contract = """{"available":true,"subscriptions":{"plus":"senko.plus"},
        "refills":{"tokens_100k":"senko.refill.small"},
        "refill_credits":{"senko.refill.small":100000,"senko.refill.retired":500000},
        "restore_product_ids":["senko.plus","senko.refill.retired","senko.refill.small"],"future":1}"""

    @Test fun `checkout contract maps offers to store products`() {
        val products = Json { ignoreUnknownKeys = true }.decodeFromString<SenkoGoogleProducts>(contract)
        assertTrue(products.available)
        assertEquals("senko.plus", products.productId("plus", refill = false))
        assertEquals("senko.refill.small", products.productId("tokens_100k", refill = true))
        assertNull(products.productId("plus", refill = true))
        assertEquals(setOf("senko.plus", "senko.refill.small", "senko.refill.retired"), products.ids)
    }

    @Test fun `retired refills still deliver as refills`() {
        val products = Json { ignoreUnknownKeys = true }.decodeFromString<SenkoGoogleProducts>(contract)
        assertTrue(products.isRefill("senko.refill.retired"))
        assertFalse(products.isRefill("senko.plus"))
    }

    @Test fun `only the monthly base plan is sold`() {
        val trial = PlayOffer("free-week", "trial", listOf("P1W", "P1M"))
        val yearly = PlayOffer(null, "yearly", listOf("P1Y"))
        val monthly = PlayOffer(null, "monthly", listOf("P1M"))
        assertEquals(monthly, monthlyBasePlan(listOf(trial, yearly, monthly)))
        assertNull(monthlyBasePlan(listOf(trial, yearly)))
    }

    @Test fun `billing account exposes the refill balance and defaults it`() {
        val json = Json { ignoreUnknownKeys = true }
        val refilled = json.decodeFromString<SenkoBillingAccount>(
            """{"subscription_active":false,"subscription_required":true,"refill_remaining_tokens":100000}""")
        assertEquals(100_000L, refilled.refillRemainingTokens)
        val older = json.decodeFromString<SenkoBillingAccount>("""{"subscription_active":true,"subscription_required":true}""")
        assertEquals(0L, older.refillRemainingTokens)
    }
}
