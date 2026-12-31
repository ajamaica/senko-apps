package com.usesenko.app.ui.browser

import com.usesenko.app.browser.BrowserUseManager
import com.usesenko.app.ui.browser.BrowserExternalSchemeHandler.Fallback
import com.usesenko.app.ui.browser.BrowserExternalSchemeHandler.Origin
import com.usesenko.app.ui.browser.BrowserExternalSchemeHandler.Route
import org.junit.Assert.assertEquals
import org.junit.Test

/** Which app links leave the browser: a user's tap may open any installed app, while a page the agent drives in
 * the background is held to a short list of everyday handlers, so it cannot bounce the user into a shopping or map app.
 */
class ExternalSchemeOriginTest {

    private val appSchemes = listOf(
        "androidamap", "alipays", "taobao", "imeituan", "ctrip", "qqmusic", "orpheus", "dianping", "snssdk141", "weibo",
    )

    private fun byUser(scheme: String?) = BrowserExternalSchemeHandler.route(scheme, Origin.USER_INITIATED)
    private fun byAgent(scheme: String?) = BrowserExternalSchemeHandler.route(scheme, Origin.AGENT_BACKGROUND)

    private fun assertRoutes(expected: Route, schemes: List<String?>, route: (String?) -> Route) =
        schemes.forEach { assertEquals("scheme $it", expected, route(it)) }

    @Test
    fun `a user tap hands any app scheme to the system`() {
        assertRoutes(Route.VIEW_INTENT, appSchemes + "someapplaunchedtomorrow", ::byUser)
    }

    @Test
    fun `the agent may not open third-party apps`() {
        assertRoutes(Route.BLOCK, appSchemes + "toutiao", ::byAgent)
    }

    @Test
    fun `WeChat is a wallet, so only the person's tap opens it`() {
        assertEquals(Route.VIEW_INTENT, byUser("weixin"))
        assertEquals(Route.BLOCK, byAgent("weixin"))
        // What intent://…#Intent;scheme=weixin;end resolves to, on a web page.
        assertEquals(false, BrowserExternalSchemeHandler.mayStart("weixin", Origin.AGENT_BACKGROUND, fromWebPage = true))
        assertEquals(true, BrowserExternalSchemeHandler.mayStart("weixin", Origin.USER_INITIATED, fromWebPage = true))
    }

    @Test
    fun `only the origin decides for the same scheme`() {
        assertEquals(Route.VIEW_INTENT, byUser("androidamap"))
        assertEquals(Route.BLOCK, byAgent("androidamap"))
    }

    @Test
    fun `everyday handlers open from either origin`() {
        val everyday = listOf("tel", "mailto", "sms", "geo", "market")
        assertRoutes(Route.VIEW_INTENT, everyday, ::byUser)
        assertRoutes(Route.VIEW_INTENT, everyday, ::byAgent)
    }

    @Test
    fun `web schemes and a missing scheme stay in the web view`() {
        val web = listOf("http", "https", "about", "file", null)
        assertRoutes(Route.LOAD_IN_WEBVIEW, web, ::byUser)
        assertRoutes(Route.LOAD_IN_WEBVIEW, web, ::byAgent)
    }

    @Test
    fun `intent links are parsed first`() {
        val intents = listOf("intent", "android-app")
        assertRoutes(Route.PARSE_URI, intents, ::byUser)
        assertRoutes(Route.PARSE_URI, intents, ::byAgent)
    }

    @Test
    fun `letter case changes nothing`() {
        assertEquals(Route.LOAD_IN_WEBVIEW, byUser("HTTPS"))
        assertEquals(Route.PARSE_URI, byUser("Intent"))
        assertEquals(Route.VIEW_INTENT, byAgent("TEL"))
        assertEquals(Route.BLOCK, byAgent("AndroidAmap"))
    }

    @Test
    fun `a browser link is the user's only with a gesture while the agent is idle`() {
        assertEquals(Origin.USER_INITIATED, BrowserUseManager.externalOrigin(hasGesture = true, agentDriving = false))
        assertEquals(Origin.AGENT_BACKGROUND, BrowserUseManager.externalOrigin(hasGesture = true, agentDriving = true))
        assertEquals(Origin.AGENT_BACKGROUND, BrowserUseManager.externalOrigin(hasGesture = false, agentDriving = false))
        assertEquals(Origin.AGENT_BACKGROUND, BrowserUseManager.externalOrigin(hasGesture = false, agentDriving = true))
    }

    @Test
    fun `a custom user agent names Google Pay once`() {
        assertEquals("Mozilla/5.0 GOOGLE_PAY_SUPPORTED", BrowserUseManager.walletUserAgent("Mozilla/5.0"))
        assertEquals("Mozilla/5.0 GOOGLE_PAY_SUPPORTED", BrowserUseManager.walletUserAgent("Mozilla/5.0 GOOGLE_PAY_SUPPORTED"))
    }

    private fun pageMayStart(scheme: String?, origin: Origin) =
        BrowserExternalSchemeHandler.mayStart(scheme, origin, fromWebPage = true)

    @Test
    fun `an agent-driven page cannot wrap a wallet in an intent link`() {
        assertEquals(false, pageMayStart("alipays", Origin.AGENT_BACKGROUND))
        assertEquals("an intent with no data scheme", false, pageMayStart(null, Origin.AGENT_BACKGROUND))
        assertEquals("a web link wrapped in an intent", false, pageMayStart("https", Origin.AGENT_BACKGROUND))
    }

    @Test
    fun `an agent-driven page keeps the everyday handlers in an intent link`() {
        listOf("tel", "TEL", "mailto").forEach { assertEquals(it, true, pageMayStart(it, Origin.AGENT_BACKGROUND)) }
    }

    private fun fallback(scheme: String?, origin: Origin = Origin.AGENT_BACKGROUND, fromWebPage: Boolean = true) =
        BrowserExternalSchemeHandler.fallbackRoute(scheme, origin, fromWebPage)

    @Test
    fun `an agent-driven page cannot reach a wallet through the fallback`() {
        listOf("alipays", "weixin", "intent", "file", null).forEach { assertEquals("fallback $it", Fallback.REFUSE, fallback(it)) }
        assertEquals(Fallback.LAUNCH, fallback("tel"))
    }

    /** An app link can take an https address to a wallet, so without a tap it is only ever a web page. */
    @Test
    fun `a web fallback without a tap stays in the tab`() {
        listOf("http", "https", "HTTPS").forEach { assertEquals("fallback $it", Fallback.LOAD_IN_PAGE, fallback(it)) }
    }

    @Test
    fun `a tapped link's fallback is launched as before`() {
        listOf("http", "https", "alipays", "tel", null).forEach {
            assertEquals("fallback $it", Fallback.LAUNCH, fallback(it, Origin.USER_INITIATED))
        }
    }

    @Test
    fun `the person's own tap starts any of them`() {
        listOf("alipays", "tel", null).forEach {
            assertEquals("intent $it", true, pageMayStart(it, Origin.USER_INITIATED))
        }
    }

    @Test
    fun `the app's own links are not held to a page's rule`() {
        assertEquals(true, BrowserExternalSchemeHandler.mayStart("alipays", Origin.AGENT_BACKGROUND, fromWebPage = false))
        listOf("https", "alipays").forEach { assertEquals(Fallback.LAUNCH, fallback(it, fromWebPage = false)) }
    }
}
