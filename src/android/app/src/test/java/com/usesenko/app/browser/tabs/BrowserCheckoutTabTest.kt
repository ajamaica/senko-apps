package com.usesenko.app.browser

import org.junit.Assert.assertEquals
import org.junit.Test

/** Which tab a checkout card's page opens in (src/shared/blocks/README.md, `openInBrowser`). */
class BrowserCheckoutTabTest {
    private val news = 1 to "https://news.example/a"
    private val shop = 2 to "https://Shop.example.com/cart"

    private fun choice(selected: Int?, tabs: List<Pair<Int, String>>, canOpenTab: Boolean = true, host: String = "shop.example.com") =
        BrowserTabPool.checkoutTab(host, selected, tabs, canOpenTab)

    @Test fun checkoutTabChoice() {
        assertEquals(CheckoutTabChoice.Keep(2), choice(2, listOf(news, shop)))
        assertEquals(CheckoutTabChoice.Select(2), choice(1, listOf(news, shop)))
        assertEquals(CheckoutTabChoice.OpenNew, choice(1, listOf(news)))
        assertEquals(CheckoutTabChoice.LoadInSelected, choice(1, listOf(news), canOpenTab = false))
        assertEquals(CheckoutTabChoice.OpenNew, choice(null, emptyList()))
    }

    @Test fun portsAreIgnoredAndHostsMatchWhole() {
        assertEquals(CheckoutTabChoice.Select(2), choice(1, listOf(news, 2 to "https://shop.example.com:8443/pay")))
        for (other in listOf("https://example.com/", "https://shop.example.com.evil.example/", "https://shop.example.com@evil.example/", "about:blank", "")) {
            assertEquals(other, CheckoutTabChoice.OpenNew, choice(1, listOf(news, 2 to other)))
        }
    }
}
