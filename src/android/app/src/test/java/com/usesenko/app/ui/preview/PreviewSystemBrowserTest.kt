package com.usesenko.app.ui.preview

import com.usesenko.app.ui.preview.PreviewNavigation.SystemBrowser
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * A preview hands Google sign-in to the system browser (a Custom Tab, with the user's real session). From a page a
 * guest's record opened or the guest wrote, that happens only on the user's own tap: a script or redirect gets the
 * "Open <host> in browser" prompt instead. Made-up addresses only.
 */
class PreviewSystemBrowserTest {
    private val signIn = "https://accounts.google.com/o/oauth2/v2/auth?client_id=made-up&redirect_uri=https://made-up.example/cb"

    @Test fun aGuestsPageReachesTheSystemBrowserOnlyOnATap() {
        assertEquals(SystemBrowser.ASK, PreviewNavigation.systemBrowser(signIn, guestPage = true, hasGesture = false))
        assertEquals(SystemBrowser.OPEN, PreviewNavigation.systemBrowser(signIn, guestPage = true, hasGesture = true))
        // A page the user opened keeps the shortcut.
        assertEquals(SystemBrowser.OPEN, PreviewNavigation.systemBrowser(signIn, guestPage = false, hasGesture = false))
        // Anything else is not the system browser's.
        assertEquals(SystemBrowser.NO, PreviewNavigation.systemBrowser("https://made-up.example/", guestPage = true, hasGesture = false))
    }
}

/** The "Open <host> in browser" prompt opens the address it showed, and a fresh one only after the user could read it. */
class PreviewPromptTapTest {
    @org.junit.Test fun aTapOpensOnlyTheAddressShownOnceItHasBeenReadable() {
        val shown = "https://made-up.example/"
        assertEquals(shown, PreviewNavigation.promptTap(shown, current = shown, shownAt = 1_000, now = 1_600))
        // The page swapped the address under the finger: nothing opens.
        assertEquals(null, PreviewNavigation.promptTap(shown, current = "https://accounts.google.com/o/oauth2/v2/auth", shownAt = 1_000, now = 1_600))
        // Shown too briefly to have been read.
        assertEquals(null, PreviewNavigation.promptTap(shown, current = shown, shownAt = 1_000, now = 1_200))
    }
}
