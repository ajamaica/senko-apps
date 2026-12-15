package com.usesenko.app.managed

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Plans and refills compare as whole multiples of the smallest offer instead of token counts. */
class SenkoPlanComparisonTest {
    private val catalog = SenkoPricingCatalog.preview
    private fun plan(id: String) = catalog.plans.first { it.id == id }
    private fun pack(id: String) = catalog.tokenPacks.first { it.id == id }

    @Test fun plansScaleAsMultiplesOfPlus() {
        val plus = plan("plus")
        assertNull(plus.multipleOf(plus))
        assertEquals(6, plan("pro").multipleOf(plus))
        assertEquals(12, plan("max").multipleOf(plus))
        assertTrue(plan("pro").scalesEverything(plus, 6))
    }

    @Test fun refillsScaleAsMultiplesOfSmall() {
        val small = pack("tokens_100k")
        assertEquals(5, pack("tokens_500k").multipleOf(small))
        assertEquals(10, pack("tokens_1m").multipleOf(small))
    }

    @Test fun delivered_amounts_and_uneven_ratios() {
        val small = pack("tokens_100k")
        val delivered = mapOf("tokens_100k" to 100_000, "tokens_500k" to 520_000)
        assertNull("5.2× is not a clean multiple", pack("tokens_500k").multipleOf(small) { delivered[it.id] ?: it.tokens })
        val chatOnly = plan("pro").copy(images = 30)
        assertFalse(chatOnly.scalesEverything(plan("plus"), 6))
    }
}
