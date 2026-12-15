package com.usesenko.app.ui.preview

import android.webkit.WebView
import androidx.test.platform.app.InstrumentationRegistry
import androidx.webkit.ProfileStore
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * For profile tests: a page that really runs in a WebView of the profile (so Chromium loads the profile and its
 * storage), keeping a cookie and a `localStorage` item for a made-up https origin. No request leaves the device:
 * the page is given as data with that origin as its base.
 */
internal object ProfilePageSupport {
    const val ORIGIN = "https://profile-page-stub.invalid/"
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()

    fun <T> onMain(block: () -> T): T {
        var result: Result<T>? = null
        instrumentation.runOnMainSync { result = runCatching(block) }
        return result!!.getOrThrow()
    }

    fun js(view: WebView, script: String): String {
        val done = CountDownLatch(1)
        var value = ""
        onMain { view.evaluateJavascript(script) { value = it; done.countDown() } }
        check(done.await(10, TimeUnit.SECONDS)) { "JavaScript callback" }
        return value
    }

    fun waitUntil(what: String, timeoutMs: Long = 15_000, condition: () -> Boolean) {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (!condition()) {
            check(System.currentTimeMillis() < deadline) { "timed out: $what" }
            Thread.sleep(200)
        }
    }

    /** Loads a page in [view] (already on its profile) that stores `k=v` in localStorage; waits until it is there. */
    fun keepData(view: WebView) {
        onMain { view.settings.javaScriptEnabled = true; view.settings.domStorageEnabled = true
            view.loadDataWithBaseURL(ORIGIN, "<script>localStorage.setItem('k','v')</script>", "text/html", "utf-8", null) }
        waitUntil("the page stored its item") { js(view, "localStorage.getItem('k')") == "\"v\"" }
    }

    /** Whether a page of [ORIGIN] in [view] finds the item (after loading a fresh page there). */
    fun findsData(view: WebView): Boolean {
        onMain { view.settings.javaScriptEnabled = true; view.settings.domStorageEnabled = true
            view.loadDataWithBaseURL(ORIGIN, "<title>fresh</title>", "text/html", "utf-8", null) }
        waitUntil("the fresh page loaded") { js(view, "document.title") == "\"fresh\"" }
        return js(view, "localStorage.getItem('k')") == "\"v\""
    }

    fun cookie(name: String): String = onMain { ProfileStore.getInstance().getProfile(name)!!.cookieManager.getCookie(ORIGIN).orEmpty() }

    fun setCookie(name: String) = onMain {
        val cookies = ProfileStore.getInstance().getProfile(name)!!.cookieManager
        cookies.setCookie(ORIGIN, "made_up_page=1; Max-Age=600"); cookies.flush()
    }

    /** The origins holding web storage in profile [name]. */
    fun storageOrigins(name: String): Set<String> {
        val done = CountDownLatch(1)
        var origins = emptySet<String>()
        onMain { ProfileStore.getInstance().getProfile(name)!!.webStorage.getOrigins { map -> origins = map.keys.map { it.toString() }.toSet(); done.countDown() } }
        check(done.await(10, TimeUnit.SECONDS)) { "storage origins" }
        return origins
    }
}
