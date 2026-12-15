package com.usesenko.app.publish

import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * A published app is a page the guest wrote, hosted elsewhere: opened in the app (from Home) it gets no third-party
 * cookies, so what it loads from other sites carries none of the user's. Read from the source: the preview is opened
 * with third-party cookies off.
 */
class PublishedAppCookiesTest {
    @Test fun aPublishedAppOpensWithoutThirdPartyCookies() {
        val source = File("src/main/java/com/usesenko/app/publish/PublishedAppsHome.kt").readText()
        val opens = source.lines().filter { "UrlPreviewSheet(" in it }
        assertTrue(opens.isNotEmpty())
        for (line in opens) assertTrue(line.trim(), "thirdPartyCookies = false" in line)
    }

    @Test fun aPublishedAppOpenedFromAChatIsKnownByItsHost() {
        val folder = java.nio.file.Files.createTempDirectory("published-links").toFile()
        try {
            val links = PublishedAppLinks(java.io.File(folder, "links.json"))
            links.set("made-up-app", "chat-a", "/var/senko/workspace/site", "https://made-up-app.stub.invalid/")
            assertTrue(links.isPublishedApp("https://made-up-app.stub.invalid/index.html"))
            assertTrue(links.isPublishedApp("https://MADE-UP-APP.stub.invalid/"))
            org.junit.Assert.assertFalse(links.isPublishedApp("https://other.stub.invalid/"))
            org.junit.Assert.assertFalse(links.isPublishedApp("not an address"))
            // The card's address is normalised first: a trailing dot, case and the default port do not hide the app.
            assertTrue(links.isPublishedApp("https://Made-Up-App.stub.invalid.:443/index.html"))
            org.junit.Assert.assertFalse(links.isPublishedApp("https://made-up-app.stub.invalid:8443/"))
        } finally { folder.deleteRecursively() }
    }

    @Test fun aChatPreviewOfAPublishedAppOpensWithoutThirdPartyCookies() {
        val source = File("src/main/java/com/usesenko/app/ui/chat/ChatScreenOverlays.kt").readText()
        assertTrue(source.contains("thirdPartyCookies = !PublishedApps.isPublishedApp("))
    }
}
