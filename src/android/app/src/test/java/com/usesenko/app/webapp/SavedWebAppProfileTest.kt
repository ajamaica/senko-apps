package com.usesenko.app.webapp

import com.usesenko.app.ui.preview.PageProfiles
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * A saved web app (opened from Home) runs the guest's JavaScript in a WebView profile of its own, keyed by the app,
 * never the default one; and opening one no longer switches cookies off for the whole process (the in-app browser's
 * included). Made-up ids only.
 */
class SavedWebAppProfileTest {
    @Test fun eachSavedAppHasItsOwnProfile() {
        val a = PageProfiles.forApp("made-up-app-a")
        assertTrue(a, a.startsWith(PageProfiles.APP_PREFIX))
        assertNotEquals(a, PageProfiles.forApp("made-up-app-b"))
        assertTrue(PageProfiles.isOurs(a))
        assertTrue(Regex("[a-z0-9-]+").matches(a))
    }

    @Test fun openingASavedAppDoesNotTouchTheBrowsersCookieAcceptance() {
        val source = File("src/main/java/com/usesenko/app/webapp/SavedWebAppActivity.kt").readText()
        // setAcceptCookie is process-wide on the default profile: it switched the in-app browser's cookies off.
        assertFalse(source.contains("setAcceptCookie("))
        assertTrue(source.contains("SavedWebAppProfiles.apply("))
    }

    @Test fun inItsOwnProfileASavedAppMayPostAndRedirectElsewhere() {
        // Its own profile holds none of the user's cookies: a form post or redirect to another site goes through.
        assertFalse(SavedWebAppProfiles.refusesLeaving(mainFrame = true, toOwnAddress = false, ownProfile = true))
        // In the default profile (no profiles) it is refused, and the user is told.
        assertTrue(SavedWebAppProfiles.refusesLeaving(mainFrame = true, toOwnAddress = false, ownProfile = false))
        assertFalse(SavedWebAppProfiles.refusesLeaving(mainFrame = true, toOwnAddress = true, ownProfile = false))
        assertFalse(SavedWebAppProfiles.refusesLeaving(mainFrame = false, toOwnAddress = false, ownProfile = false))
    }
}
