package com.usesenko.app.browser

import android.webkit.CookieManager
import android.webkit.WebView
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CookieImportInstrumentedTest {
    @Test fun writesPoliciesAndReportsRejectedCookies() = runBlocking {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val manager = withContext(Dispatchers.Main) {
            val view = WebView(context)
            BrowserUseManager(view).also {
                view.loadDataWithBaseURL("https://senko-cookie-test.invalid/", "<html><body>Cookie test</body></html>", "text/html", "UTF-8", null)
            }
        }
        try {
            withTimeout(10_000) { while (manager.currentURL.value.isEmpty()) delay(50) }
            val good = manager.execute(BrowserActionInput(BrowserAction.SET_COOKIES, cookies = listOf(
                mapOf("name" to "senko_strict", "value" to "one", "sameSite" to "Strict"),
                mapOf("name" to "senko_none", "value" to "two", "same_site" to "none", "secure" to true),
            )))
            assertTrue(good.text, good.success)
            assertTrue(good.text, good.text.contains("Set 2 cookie(s)"))
            val stored = withContext(Dispatchers.Main) { CookieManager.getInstance().getCookie("https://senko-cookie-test.invalid/") }
            assertTrue(stored.contains("senko_strict=one"))
            assertTrue(stored.contains("senko_none=two"))
            val insecure = manager.execute(BrowserActionInput(BrowserAction.SET_COOKIES, cookies = listOf(
                mapOf("name" to "senko_bad", "value" to "three", "sameSite" to "None"),
            )))
            assertFalse(insecure.success)
            assertTrue(insecure.text.contains("requires secure=true"))
            val rejected = manager.execute(BrowserActionInput(BrowserAction.SET_COOKIES, cookies = listOf(
                mapOf("name" to "senko_wrong_domain", "value" to "four", "domain" to "different.invalid", "sameSite" to "Lax"),
            )))
            assertFalse(rejected.success)
            assertTrue(rejected.text.contains("cookie store rejected"))
        } finally { withContext(Dispatchers.Main) { manager.webView.destroy() } }
    }
}
