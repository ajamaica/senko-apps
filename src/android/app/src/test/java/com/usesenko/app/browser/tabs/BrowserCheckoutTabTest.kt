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

    private val shopUrl = "https://shop.example.com/checkout"
    private val newsUrl = "https://news.example/a"

    /** The choice for the shop with one open, selected tab whose addresses are these. */
    private fun choiceFor(live: String?, requested: String?, current: String) =
        choice(1, listOf(1 to BrowserTabPool.tabAddress(live, requested, current)))

    @Test fun aTabLoadingItsFirstPageIsOnThePageItAskedFor() {
        assertEquals(CheckoutTabChoice.Keep(1), choiceFor(live = null, requested = shopUrl, current = ""))
        assertEquals(CheckoutTabChoice.Keep(1), choiceFor(live = "", requested = shopUrl, current = ""))
        assertEquals(CheckoutTabChoice.Keep(1), choiceFor(live = shopUrl, requested = shopUrl, current = ""))
    }

    @Test fun aTabLoadingAnotherSiteIsOnThatSite() {
        assertEquals(CheckoutTabChoice.OpenNew, choiceFor(live = newsUrl, requested = newsUrl, current = shopUrl))
        assertEquals(CheckoutTabChoice.Keep(1), choiceFor(live = shopUrl, requested = shopUrl, current = newsUrl))
    }

    /** What was last asked for is out of date once a link or a redirect moved the tab on. */
    @Test fun anIdleTabIsOnThePageItShows() {
        assertEquals(CheckoutTabChoice.Keep(1), choiceFor(live = shopUrl, requested = newsUrl, current = shopUrl))
        assertEquals(CheckoutTabChoice.OpenNew, choiceFor(live = newsUrl, requested = shopUrl, current = newsUrl))
        assertEquals("the last finished page, when nothing else is known", CheckoutTabChoice.Keep(1), choiceFor(live = null, requested = null, current = shopUrl))
    }

    @Test fun portsAreIgnoredAndHostsMatchWhole() {
        assertEquals(CheckoutTabChoice.Select(2), choice(1, listOf(news, 2 to "https://shop.example.com:8443/pay")))
        for (other in listOf("https://example.com/", "https://shop.example.com.evil.example/", "https://shop.example.com@evil.example/", "about:blank", "")) {
            assertEquals(other, CheckoutTabChoice.OpenNew, choice(1, listOf(news, 2 to other)))
        }
    }
}
