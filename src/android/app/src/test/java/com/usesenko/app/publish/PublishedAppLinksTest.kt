package com.usesenko.app.publish

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class PublishedAppLinksTest {
    @get:Rule val temporary = TemporaryFolder()

    @Test fun recordsSurviveAReloadAndAreKeptPerChat() {
        val file = File(temporary.root, "published-apps.json")
        val links = PublishedAppLinks(file)
        links.set("app-1", "chat-1", "/var/senko/workspace/trip")
        links.set("app-2", "chat-1", "/var/senko/workspace/shop/")
        links.set("app-3", "chat-2", "/var/senko/workspace/trip")

        val reloaded = PublishedAppLinks(file)
        assertEquals("app-1", reloaded.appId("chat-1", "/var/senko/workspace/./trip"))
        assertEquals("app-2", reloaded.appId("chat-1", "/var/senko/workspace/shop"))
        assertEquals("app-3", reloaded.appId("chat-2", "/var/senko/workspace/trip"))
        assertNull(reloaded.appId("chat-3", "/var/senko/workspace/trip"))
        assertEquals("/var/senko/workspace/shop", reloaded.folder("app-2", "chat-1"))
        assertNull(reloaded.folder("app-3", "chat-1"))
    }

    @Test fun aFolderHasOneAppAndForgetRemovesEveryRecordOfIt() {
        val links = PublishedAppLinks(null)
        links.set("app-1", "chat-1", "/var/senko/workspace/trip")
        links.set("app-2", "chat-1", "/var/senko/workspace/trip")
        assertEquals(mapOf("/var/senko/workspace/trip" to "app-2"), links.all("chat-1"))

        links.set("app-2", "chat-2", "/var/senko/workspace/copy")
        links.forget("app-2")
        assertEquals(emptyMap<String, String>(), links.all("chat-1"))
        assertEquals(emptyMap<String, String>(), links.all("chat-2"))
    }

    @Test fun aRecordForAChatThatIsGoneDoesNotGetInTheWay() {
        val links = PublishedAppLinks(null)
        links.set("app-1", "deleted-chat", "/var/senko/workspace/trip")
        assertNull(links.appId("new-chat", "/var/senko/workspace/trip"))
        links.set("app-2", "new-chat", "/var/senko/workspace/trip")
        assertEquals("app-1", links.appId("deleted-chat", "/var/senko/workspace/trip"))
        assertEquals("app-2", links.appId("new-chat", "/var/senko/workspace/trip"))
    }

    @Test fun aDamagedFileReadsAsNoRecords() {
        val file = File(temporary.root, "published-apps.json").apply { writeText("{half") }
        val links = PublishedAppLinks(file)
        assertNull(links.appId("chat-1", "/var/senko/workspace/trip"))
        links.set("app-1", "chat-1", "/var/senko/workspace/trip")
        assertEquals("app-1", PublishedAppLinks(file).appId("chat-1", "/var/senko/workspace/trip"))
    }
}
