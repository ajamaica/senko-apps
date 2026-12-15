package com.usesenko.app.ui.preview

import android.net.Uri
import android.webkit.CookieManager
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.webkit.Profile
import androidx.webkit.ProfileStore
import androidx.webkit.WebViewCompat
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * On a real WebView: a page the guest wrote in a chat's folder runs in that chat's own profile, never the default one
 * (the user's browser cookies); two chats get two profiles; deleting the chat removes its profile. Nothing is loaded
 * and no request leaves the device: made-up chats, pages and a made-up host.
 */
@RunWith(AndroidJUnit4::class)
class ChatPageProfileTest {
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val context get() = instrumentation.targetContext
    private val address = "https://chat-page-stub.invalid/"
    private val chats = listOf("made-up-chat-a", "made-up-chat-b", "made-up-chat-c")

    private fun <T> onMain(block: () -> T): T {
        var result: Result<T>? = null
        instrumentation.runOnMainSync { result = runCatching(block) }
        return result!!.getOrThrow()
    }

    private fun page(chat: String): String {
        val file = File(context.filesDir, "senko-sessions/$chat/workspace/page.html").apply { parentFile!!.mkdirs(); writeText("<p>made-up</p>") }
        return Uri.fromFile(file).toString()
    }

    private fun profileOf(holder: WebViewHolder): String = onMain { WebViewCompat.getProfile(holder.webView).name }

    @After fun clean() {
        chats.forEach { File(context.filesDir, "senko-sessions/$it").deleteRecursively() }
        onMain { chats.forEach { runCatching { ProfileStore.getInstance().deleteProfile(PageProfiles.forChat(it)) } } }
    }

    @Test fun aCookieOfTheDefaultProfileIsAbsentFromAChatsPageProfile() {
        ProfileTestSupport.requireProfiles("ChatPageProfileTest")
        val shared = onMain { CookieManager.getInstance() }
        onMain { shared.setCookie(address, "made_up_default=1; Max-Age=600"); shared.flush() }
        try {
            val holder = onMain { WebViewHolder(context, page("made-up-chat-a"), "made-up-chat-a", fromRecord = false) }
            val name = profileOf(holder)
            assertEquals(PageProfiles.forChat("made-up-chat-a"), name)
            assertNotEquals(Profile.DEFAULT_PROFILE_NAME, name)
            val own = onMain { ProfileStore.getInstance().getProfile(name)!!.cookieManager }
            assertFalse(onMain { own.getCookie(address).orEmpty() }.contains("made_up_default"))
            assertFalse("third-party cookies are off for a guest's page", onMain { own.acceptThirdPartyCookies(holder.webView) })
            onMain { holder.destroy() }
            // Kept for the chat: a web app's own storage survives between previews.
            assertTrue(onMain { name in ProfileStore.getInstance().allProfileNames })
        } finally {
            onMain { shared.setCookie(address, "made_up_default=; Max-Age=0"); shared.flush() }
        }
    }

    @Test fun theFileBrowsersPreviewUsesTheChatsProfile() {
        ProfileTestSupport.requireProfiles("ChatPageProfileTest")
        val file = File(Uri.parse(page("made-up-chat-a")).path!!)
        val view = onMain { android.webkit.WebView(context).also { LocalHtmlPage.load(it, file, notes = com.usesenko.app.ui.components.SenkoPassingNoteState()) } }
        try {
            assertEquals(PageProfiles.forChat("made-up-chat-a"), onMain { WebViewCompat.getProfile(view).name })
            val own = onMain { WebViewCompat.getProfile(view).cookieManager }
            assertFalse(onMain { own.acceptThirdPartyCookies(view) })
        } finally {
            onMain { view.destroy() }
        }
    }

    @Test fun aSavedWebAppRunsInItsOwnProfile() {
        ProfileTestSupport.requireProfiles("ChatPageProfileTest")
        val view = onMain { android.webkit.WebView(context).also { assertTrue(com.usesenko.app.webapp.SavedWebAppProfiles.apply(it, "made-up-app")) } }
        try {
            assertEquals(PageProfiles.forApp("made-up-app"), onMain { WebViewCompat.getProfile(view).name })
            assertFalse(onMain { WebViewCompat.getProfile(view).cookieManager.acceptThirdPartyCookies(view) })
            // The in-app browser's cookies are not switched off by it.
            assertTrue(onMain { CookieManager.getInstance().acceptCookie() })
        } finally {
            onMain { view.destroy() }
        }
    }

    /**
     * Erasing the browser's data empties the pages' profiles but leaves them usable: in the same process a chat page,
     * a Files preview and a saved app all open again, in their own profiles, with nothing of before.
     */
    @Test fun erasingBrowserDataLeavesPagesUsable() {
        ProfileTestSupport.requireProfiles("ChatPageProfileTest")
        val first = onMain { WebViewHolder(context, page("made-up-chat-a"), "made-up-chat-a", fromRecord = false) }
        val name = profileOf(first)
        ProfilePageSupport.keepData(first.webView)
        ProfilePageSupport.setCookie(name)
        val app = onMain { android.webkit.WebView(context).also { assertTrue(com.usesenko.app.webapp.SavedWebAppProfiles.apply(it, "made-up-app")) } }
        onMain { first.destroy(); app.destroy() }
        onMain { PageProfiles.deleteAll() }
        ProfilePageSupport.waitUntil("the chat profile's cookie is gone") { !ProfilePageSupport.cookie(name).contains("made_up_page") }
        val again = onMain { WebViewHolder(context, page("made-up-chat-a"), "made-up-chat-a", fromRecord = false) }
        val files = onMain { android.webkit.WebView(context).also { LocalHtmlPage.load(it, File(Uri.parse(page("made-up-chat-a")).path!!), notes = com.usesenko.app.ui.components.SenkoPassingNoteState()) } }
        val appAgain = onMain { android.webkit.WebView(context) }
        try {
            assertFalse("a chat page opens again", onMain { again.blocked })
            assertEquals(name, profileOf(again))
            assertFalse("nothing of before", ProfilePageSupport.findsData(again.webView))
            assertEquals("a Files preview opens again", name, onMain { WebViewCompat.getProfile(files).name })
            assertTrue("a saved app opens again", onMain { com.usesenko.app.webapp.SavedWebAppProfiles.apply(appAgain, "made-up-app") })
        } finally {
            onMain { again.destroy(); files.destroy(); appAgain.destroy() }
        }
    }

    @Test fun twoChatsGetDifferentProfiles() {
        ProfileTestSupport.requireProfiles("ChatPageProfileTest")
        val a = onMain { WebViewHolder(context, page("made-up-chat-a"), null, fromRecord = true) }
        val b = onMain { WebViewHolder(context, page("made-up-chat-b"), null, fromRecord = true) }
        try {
            assertNotEquals(profileOf(a), profileOf(b))
            assertNotEquals(Profile.DEFAULT_PROFILE_NAME, profileOf(a))
            assertNotEquals(Profile.DEFAULT_PROFILE_NAME, profileOf(b))
        } finally {
            onMain { a.destroy(); b.destroy() }
        }
    }

    /**
     * A chat's profile that a page really ran in (so Chromium has it loaded and will not delete it in this process):
     * deleting the chat empties it now, cookie and storage, and it is never used again; it is deleted at the next start
     * (the list is checked by `ProfileBookTest`).
     */
    @Test fun deletingAChatRemovesItsProfile() {
        ProfileTestSupport.requireProfiles("ChatPageProfileTest")
        val holder = onMain { WebViewHolder(context, page("made-up-chat-c"), "made-up-chat-c", fromRecord = false) }
        val name = profileOf(holder)
        ProfilePageSupport.keepData(holder.webView)
        ProfilePageSupport.setCookie(name)
        assertTrue(ProfilePageSupport.cookie(name).contains("made_up_page"))
        onMain { holder.destroy() }
        onMain { PageProfiles.onChatDeleted("made-up-chat-c") }
        val gone = onMain { name !in ProfileStore.getInstance().allProfileNames }
        if (!gone) {
            // Still loaded in this process: emptied in place. Checked as a page would read it (localStorage is not
            // among WebStorage.getOrigins' quota origins, so that list cannot show it).
            ProfilePageSupport.waitUntil("the deleted chat's cookie is gone") { !ProfilePageSupport.cookie(name).contains("made_up_page") }
            val probe = onMain { android.webkit.WebView(context).also { WebViewCompat.setProfile(it, name) } }
            try {
                assertFalse("the deleted chat's localStorage is gone", ProfilePageSupport.findsData(probe))
            } finally {
                onMain { probe.destroy() }
            }
        }
        assertEquals("never used again", null, onMain { PageProfiles.ensure(name) })
        val again = onMain { WebViewHolder(context, page("made-up-chat-c"), "made-up-chat-c", fromRecord = false) }
        try {
            assertTrue("a preview for the deleted chat loads nothing", onMain { again.blocked })
        } finally {
            onMain { again.destroy() }
        }
    }
}
