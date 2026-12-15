package com.usesenko.app.ui.preview

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * A page the guest wrote (served from a chat's folder) never runs in the default WebView profile, which holds the
 * user's browser cookies: each chat has its own profile, kept for that chat. Where profiles are missing, such a page
 * cannot take the top level to another web origin by itself: that becomes an "Open in browser" prompt. Made-up
 * folders and addresses only.
 */
class PageProfilesTest {
    private val files = File("/data/user/0/made.up/files")

    @Test fun eachChatsPagesHaveTheirOwnProfile() {
        val a = PageProfiles.nameFor(File(files, "senko-sessions/chat-a/workspace/site"), files, sessionId = null)
        val b = PageProfiles.nameFor(File(files, "senko-sessions/chat-b/workspace"), files, sessionId = null)
        assertTrue(a, a.startsWith(PageProfiles.CHAT_PREFIX))
        assertNotEquals(a, b)
        assertEquals(a, PageProfiles.forChat("chat-a"))
        // A shared folder's page opened in a chat belongs to that chat.
        assertEquals(a, PageProfiles.nameFor(File(files, "senko-global/shared/site"), files, sessionId = "chat-a"))
        // Opened outside any chat: one profile for such pages, still never the default.
        assertEquals(PageProfiles.SHARED, PageProfiles.nameFor(File(files, "senko-global/shared/site"), files, sessionId = null))
        // Names Chromium accepts: letters, digits and hyphens only, whatever the chat id holds.
        for (name in listOf(a, b, PageProfiles.forChat("odd id/../é"), PageProfiles.SHARED)) assertTrue(name, Regex("[a-z0-9-]+").matches(name))
        assertTrue(PageProfiles.isOurs(a) && PageProfiles.isOurs(PageProfiles.SHARED))
        assertFalse(PageProfiles.isOurs("Default"))
    }

    @Test fun withoutProfilesAGuestPageCannotTakeTheTopLevelToAnotherSiteByItself() {
        val own = "abc.senko.invalid"
        fun asks(url: String, main: Boolean = true, gesture: Boolean = false, privateProfile: Boolean = false) =
            PreviewNavigation.asksBeforeLeaving(url, own, mainFrame = main, hasGesture = gesture, privateProfile = privateProfile)
        assertTrue(asks("https://bank.made-up.example/account"))
        assertTrue("a tap on a page the guest wrote still asks", asks("https://bank.made-up.example/", gesture = true))
        assertTrue(asks("http://made-up.example/"))
        assertFalse("its own folder", asks("https://abc.senko.invalid/next.html"))
        assertFalse("not the top level", asks("https://made-up.example/pixel.png", main = false))
        assertFalse("in the chat's own profile the user's cookies are not there", asks("https://bank.made-up.example/", privateProfile = true))
        assertFalse(asks("about:blank"))
    }

    @Test fun onlyTheExactOriginIsTheFolders() {
        val own = "abc.senko.invalid"
        fun asks(url: String) = PreviewNavigation.asksBeforeLeaving(url, own, mainFrame = true, hasGesture = false, privateProfile = false)
        // Another port or scheme on the folder's own host is another origin: asked about, never trusted.
        assertTrue(asks("https://abc.senko.invalid:8443/b.html"))
        assertTrue(asks("http://abc.senko.invalid/b.html"))
        assertTrue(asks("https://abc.senko.invalid./b.html"))
        assertFalse(asks("https://abc.senko.invalid/b.html"))
        assertFalse(asks("https://abc.senko.invalid"))
        // The folder serves only its exact origin.
        assertTrue(ChatPageOrigin.isOwnAddress("https", own, -1, own))
        assertFalse(ChatPageOrigin.isOwnAddress("https", own, 8443, own))
        assertFalse(ChatPageOrigin.isOwnAddress("http", own, -1, own))
        assertFalse(ChatPageOrigin.isOwnAddress("https", "$own.", -1, own))
        assertFalse(ChatPageOrigin.isOwnAddress("https", "ABC.senko.invalid", 443, own))
    }

    /**
     * On the device the app's files folder has two spellings (`/data/user/0/<app>/files` is a link to
     * `/data/data/<app>/files`); the Files screen hands over the resolved one. Either spelling of a chat's folder is
     * that chat's.
     */
    @Test fun aChatsFolderIsTheChatsWhicheverWayItsPathIsSpelled() {
        val base = java.nio.file.Files.createTempDirectory("page-profiles").toFile()
        try {
            val real = File(base, "data/made.up/files").apply { mkdirs() }
            File(real, "senko-sessions/chat-a/workspace/site").mkdirs()
            val user = File(base, "user/0").apply { mkdirs() }
            val linked = File(user, "made.up")
            java.nio.file.Files.createSymbolicLink(linked.toPath(), File(base, "data/made.up").toPath())
            val filesDir = File(linked, "files")
            assertEquals(PageProfiles.forChat("chat-a"), PageProfiles.nameFor(File(real, "senko-sessions/chat-a/workspace/site").canonicalFile, filesDir, null))
            assertEquals(PageProfiles.forChat("chat-a"), PageProfiles.nameFor(File(filesDir, "senko-sessions/chat-a/workspace/site"), real, null))
        } finally { base.deleteRecursively() }
    }

    /** Pages outside any chat share one profile, emptied when another folder's page opens in it. */
    @Test fun theSharedProfileIsEmptiedBetweenFolders() {
        val tracker = PageProfiles.SharedFolders()
        assertTrue("the first folder", tracker.needsEmptying("/files/senko-global/shared/a"))
        assertFalse("the same folder again keeps its storage", tracker.needsEmptying("/files/senko-global/shared/a"))
        assertTrue("another folder", tracker.needsEmptying("/files/senko-global/shared/b"))
    }
}
