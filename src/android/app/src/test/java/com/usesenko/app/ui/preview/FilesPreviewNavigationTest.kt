package com.usesenko.app.ui.preview

import com.usesenko.app.ui.preview.LocalHtmlPage.Leave
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * The Files screen's HTML preview asks, with the same "Open <host> in browser" prompt as every other preview, before
 * a page leaves for another site where that could carry the user's cookies, and before Google sign-in's Custom Tab;
 * a touch on the page is never enough. In its chat's own profile other sites load in place. Made-up addresses.
 */
class FilesPreviewNavigationTest {
    private val own = "abc.senko.invalid"
    private val signIn = "https://accounts.google.com/o/oauth2/v2/auth?client_id=made-up"

    @Test fun withoutProfilesLeavingAsksEvenAfterATouch() {
        assertEquals(Leave.ASK, LocalHtmlPage.leave("https://bank.made-up.example/", own, mainFrame = true, hasGesture = true, ownProfile = false))
        assertEquals(Leave.ASK, LocalHtmlPage.leave("https://bank.made-up.example/", own, mainFrame = true, hasGesture = false, ownProfile = false))
        assertEquals(Leave.LOAD, LocalHtmlPage.leave("https://$own/next.html", own, mainFrame = true, hasGesture = false, ownProfile = false))
    }

    @Test fun inItsProfileOtherSitesLoadButSignInAsks() {
        assertEquals(Leave.LOAD, LocalHtmlPage.leave("https://made-up.example/", own, mainFrame = true, hasGesture = false, ownProfile = true))
        assertEquals(Leave.ASK, LocalHtmlPage.leave(signIn, own, mainFrame = true, hasGesture = true, ownProfile = true))
        assertEquals(Leave.ASK, LocalHtmlPage.leave(signIn, own, mainFrame = true, hasGesture = false, ownProfile = true))
    }
}
