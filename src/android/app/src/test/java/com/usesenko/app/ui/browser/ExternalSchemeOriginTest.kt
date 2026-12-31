package com.usesenko.app.ui.browser

import com.usesenko.app.browser.BrowserUseManager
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
    fun `only the origin decides for the same scheme`() {
        assertEquals(Route.VIEW_INTENT, byUser("androidamap"))
        assertEquals(Route.BLOCK, byAgent("androidamap"))
    }

    @Test
    fun `everyday handlers open from either origin`() {
        val everyday = listOf("tel", "mailto", "sms", "geo", "market", "weixin")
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
}
