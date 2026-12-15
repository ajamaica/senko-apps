package com.usesenko.app.ui.preview

import com.usesenko.app.ui.browser.BrowserExternalSchemeHandler.Origin
import com.usesenko.app.ui.preview.PreviewNavigation.Decision
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Where a navigation in a preview goes. A page, guest-written or any web page, may not reach the
 * app's own deep links or another app without the user's tap; a page a `senko-open` record opened
 * is the agent's throughout.
 */
class PreviewNavigationTest {
    private val nonWeb = listOf("senko", "intent", "android-app", "tel", "mailto", "market", "made-up-app", "data", "blob")

    @Test fun webAddressesLoadInThePreview() {
        for (scheme in listOf("http", "https", "about", "HTTPS", null)) for (gesture in listOf(true, false)) for (record in listOf(true, false)) {
            assertEquals("$scheme", Decision.Load, PreviewNavigation.decide(scheme, gesture, record))
        }
    }

    @Test fun localFilesAreNeverNavigatedTo() {
        for (scheme in listOf("file", "content")) for (gesture in listOf(true, false)) {
            assertEquals(scheme, Decision.Block, PreviewNavigation.decide(scheme, gesture, fromRecord = false))
        }
    }

    @Test fun withoutATapNoOtherSchemeLeavesThePreview() {
        for (scheme in nonWeb) for (record in listOf(true, false)) {
            assertEquals(scheme, Decision.Block, PreviewNavigation.decide(scheme, hasGesture = false, fromRecord = record))
        }
    }

    @Test fun aTapInAnOrdinaryPreviewOpensTheLinkAsTheUsers() {
        for (scheme in nonWeb) assertEquals(scheme, Decision.External(Origin.USER_INITIATED), PreviewNavigation.decide(scheme, true, false))
    }

    @Test fun aPageARecordOpenedIsTheAgentsEvenAfterATap() {
        for (scheme in listOf("senko", "tel", "mailto", "made-up-app")) {
            assertEquals(scheme, Decision.External(Origin.AGENT_BACKGROUND), PreviewNavigation.decide(scheme, true, true))
        }
        // An encoded intent can name any app's activity: not from a record's page.
        for (scheme in listOf("intent", "android-app")) assertEquals(scheme, Decision.Block, PreviewNavigation.decide(scheme, true, true))
    }

    /** A page from a chat's folder is guest-written whoever opened it: a later tap on it is not the user's. */
    @Test fun aPageFromAChatFolderIsTheAgentsEvenWhenTheUserOpenedIt() {
        assertEquals(Decision.External(Origin.AGENT_BACKGROUND), PreviewNavigation.decide("senko", true, fromRecord = false, folderPage = true))
        assertEquals(Decision.Block, PreviewNavigation.decide("intent", true, fromRecord = false, folderPage = true))
        assertEquals(Decision.Load, PreviewNavigation.decide("https", true, fromRecord = false, folderPage = true))
        assertEquals(Decision.External(Origin.USER_INITIATED), PreviewNavigation.decide("senko", true, fromRecord = false, folderPage = false))
    }

    /** A tap that is refused says so, as the handler does for other app schemes; an untapped navigation stays quiet. */
    @Test fun aRefusedTapIsToldNotSilentlyIgnored() {
        assertEquals("intent", PreviewNavigation.blockedNotice("intent", hasGesture = true, PreviewNavigation.decide("intent", true, false, folderPage = true)))
        assertEquals("android-app", PreviewNavigation.blockedNotice("ANDROID-APP", hasGesture = true, PreviewNavigation.decide("android-app", true, true)))
        assertEquals("file", PreviewNavigation.blockedNotice("file", hasGesture = true, PreviewNavigation.decide("file", true, false)))
        assertNull(PreviewNavigation.blockedNotice("intent", hasGesture = false, PreviewNavigation.decide("intent", false, true)))
        assertNull(PreviewNavigation.blockedNotice("https", hasGesture = true, PreviewNavigation.decide("https", true, true)))
        assertNull(PreviewNavigation.blockedNotice("senko", hasGesture = true, PreviewNavigation.decide("senko", true, true)))
    }
}
