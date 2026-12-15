package com.usesenko.app.ui.preview

import android.webkit.CookieManager
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.webkit.ProfileStore
import androidx.webkit.WebViewCompat
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * On a real WebView: a guest record's web page opens in a private profile that has none of the default profile's
 * cookies (the in-app browser's), keeps its own out of the default one, and is emptied when its preview closes. No page is
 * loaded and no request leaves the device: cookies are set and read directly for a made-up host.
 */
@RunWith(AndroidJUnit4::class)
class RecordProfileIsolationTest {
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val address = "https://record-stub.invalid/"

    private fun <T> onMain(block: () -> T): T {
        var result: Result<T>? = null
        instrumentation.runOnMainSync { result = runCatching(block) }
        return result!!.getOrThrow()
    }

    @Test fun aCookieOfTheDefaultProfileIsAbsentFromARecordsPrivateProfile() {
        ProfileTestSupport.requireProfiles("RecordProfileIsolationTest")
        val shared = onMain { CookieManager.getInstance() }
        onMain { shared.setCookie(address, "made_up_default=1; Max-Age=600"); shared.flush() }
        try {
            val holder = onMain { WebViewHolder(instrumentation.targetContext, address, fromRecord = true, isolated = true) }
            val name = onMain { WebViewCompat.getProfile(holder.webView).name }
            assertTrue(name, name.startsWith(RecordProfiles.PREFIX))
            val own = onMain { ProfileStore.getInstance().getProfile(name)!!.cookieManager }
            assertFalse("the default profile's cookie is not sent", onMain { own.getCookie(address).orEmpty() }.contains("made_up_default"))
            onMain { own.setCookie(address, "made_up_private=1; Max-Age=600"); own.flush() }
            assertTrue(onMain { own.getCookie(address).orEmpty() }.contains("made_up_private"))
            assertFalse("the private profile's cookie stays out of the default one", onMain { shared.getCookie(address).orEmpty() }.contains("made_up_private"))
            assertTrue(onMain { holder.isPrivate })
            // Autofill (saved logins) is not offered on a guest's page.
            assertTrue(onMain { holder.webView.importantForAutofill == android.view.View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS })

            onMain { holder.destroy() }
            // Its slot is emptied when the preview closes (Chromium keeps a loaded profile until the process ends).
            ProfilePageSupport.waitUntil("the private profile's cookie is gone") { !onMain { own.getCookie(address).orEmpty() }.contains("made_up_private") }
        } finally {
            onMain { shared.setCookie(address, "made_up_default=; Max-Age=0"); shared.flush() }
        }
    }

    @Test fun aProfileThatCannotBeSetFailsClosed() {
        ProfileTestSupport.requireProfiles("RecordProfileIsolationTest")
        val holder = onMain {
            WebViewHolder(instrumentation.targetContext, address, fromRecord = true, isolated = true,
                setProfile = { _, _ -> throw IllegalStateException("made-up failure") })
        }
        try {
            assertTrue("the preview says it could not open the page privately", onMain { holder.blocked })
            // Nothing is loaded in the default profile instead: the WebView was never given the address.
            assertTrue(onMain { holder.webView.url == null || holder.webView.url == "about:blank" })
        } finally {
            onMain { holder.destroy() }
        }
    }

    /**
     * Two record pages one after the other never share a profile (service workers and CacheStorage cannot be cleared
     * in place), and the second finds nothing of the first; the first is emptied when its preview closes.
     */
    @Test fun aSecondRecordPageGetsAFreshProfile() {
        ProfileTestSupport.requireProfiles("RecordProfileIsolationTest")
        val first = onMain { WebViewHolder(instrumentation.targetContext, address, fromRecord = true, isolated = true) }
        val firstName = onMain { WebViewCompat.getProfile(first.webView).name }
        ProfilePageSupport.keepData(first.webView)
        ProfilePageSupport.setCookie(firstName)
        onMain { first.destroy() }
        ProfilePageSupport.waitUntil("the first page's cookie is gone") { !ProfilePageSupport.cookie(firstName).contains("made_up_page") }
        val second = onMain { WebViewHolder(instrumentation.targetContext, address, fromRecord = true, isolated = true) }
        try {
            val secondName = onMain { WebViewCompat.getProfile(second.webView).name }
            assertTrue(secondName.startsWith(RecordProfiles.PREFIX))
            assertNotEquals("never the last page's profile", firstName, secondName)
            assertFalse("nothing of the first page", ProfilePageSupport.findsData(second.webView))
            assertEquals("", ProfilePageSupport.cookie(secondName))
        } finally {
            onMain { second.destroy() }
        }
    }

    @Test fun aPageTheUserOpensKeepsTheDefaultProfile() {
        ProfileTestSupport.requireProfiles("RecordProfileIsolationTest")
        val holder = onMain { WebViewHolder(instrumentation.targetContext, address, fromRecord = false) }
        try {
            assertTrue(onMain { WebViewCompat.getProfile(holder.webView).name } == androidx.webkit.Profile.DEFAULT_PROFILE_NAME)
            assertFalse(onMain { holder.isPrivate })
        } finally {
            onMain { holder.destroy() }
        }
    }
}
