package com.usesenko.app.webapp

import java.util.UUID
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** What a start of the saved-web-app screen may name: a store-shaped id under the shortcut action, nothing else. */
class WebAppLaunchTest {
    private val action = WebAppActivity.ACTION_OPEN_WEBAPP

    @Test fun theShortcutActionWithAStoreIdNamesThatId() {
        val id = UUID.randomUUID().toString()
        assertEquals(id, WebAppLaunch.shortcutId(action, id))
    }

    @Test fun anyOtherActionNamesNothing() {
        val id = UUID.randomUUID().toString()
        assertNull(WebAppLaunch.shortcutId(null, id))
        assertNull(WebAppLaunch.shortcutId("android.intent.action.VIEW", id))
        assertNull(WebAppLaunch.shortcutId("com.usesenko.app.action.OPEN_PWA", id))
    }

    @Test fun anIdTheStoreCouldNotHaveMadeNamesNothing() {
        for (made in listOf(
            null, "", " ", "1", "webapp_1", "../../databases/senko.db", "/var/senko/shared/app.html",
            "https://example.invalid/", UUID.randomUUID().toString().uppercase(), " " + UUID.randomUUID(),
            UUID.randomUUID().toString() + "\n", "1-1-1-1-1",
        )) assertNull(made, WebAppLaunch.shortcutId(action, made))
    }

    @Test fun theIntentsOtherExtrasAreNeverRead() {
        // The screen reads one extra; the session, path and title come from the saved record only.
        assertEquals(setOf(WebAppActivity.EXTRA_SHORTCUT_ID), WebAppLaunch.READ_EXTRAS)
    }

    @Test fun theOwningChatOpensThroughTheAppsOwnSessionLink() {
        assertEquals("senko://session/web-app-owner", WebAppLaunch.ownerLink("web-app-owner"))
        assertNull(WebAppLaunch.ownerLink(null))
        assertNull(WebAppLaunch.ownerLink(""))
        // A stored value that is not one path segment would reach another route; it opens Home instead.
        assertNull(WebAppLaunch.ownerLink("a/b"))
        assertNull(WebAppLaunch.ownerLink(".."))
        assertNull(WebAppLaunch.ownerLink("a?b"))
        assertNull(WebAppLaunch.ownerLink("a#b"))
    }
}
