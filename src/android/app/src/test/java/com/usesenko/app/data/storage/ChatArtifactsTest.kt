package com.usesenko.app.data.storage

import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class ChatArtifactsTest {
    @get:Rule val temporary = TemporaryFolder()
    private val filesDir: File get() = temporary.root

    private fun write(path: String, bytes: Int = 4) {
        File(filesDir, "senko-sessions/$path").apply { parentFile?.mkdirs(); writeBytes(ByteArray(bytes)) }
    }

    @Test fun listsTopLevelItemsOfUserFoldersOnly() {
        write("s1/workspace/trip/index.html", 10)
        write("s1/workspace/trip/app.js", 5)
        write("s1/workspace/Report.pdf", 7)
        write("s1/workspace/.hidden")
        write("s1/attachments/a.png")
        write("s1/offloads/tools/out.txt")
        write("s1/browser/state.json")
        File(filesDir, "senko-sessions/s1/workspace/empty").mkdirs()

        val items = ChatArtifacts.list(filesDir, "s1", "Trip")
        assertEquals(listOf("workspace/Report.pdf", "workspace/trip", "attachments/a.png"), items.map { it.relativePath })
        val trip = items.single { it.name == "trip" }
        assertTrue(trip.isDirectory)
        assertEquals(2, trip.fileCount)
        assertEquals(15L, trip.size)
        assertEquals("s1/workspace/trip", trip.id)
        assertTrue(ChatArtifacts.list(filesDir, "missing", "").isEmpty())
    }

    @Test fun keepMovesItemsIntoATitledFolderWithoutOverwriting() {
        write("s1/workspace/trip/index.html")
        write("s1/workspace/a.png")
        write("s1/attachments/a.png")
        val items = ChatArtifacts.list(filesDir, "s1", "Trip: plans/ideas")
        val existing = File(filesDir, "senko-global/shared/Kept from chats/Trip  plans ideas").apply { mkdirs() }

        val moves = ChatArtifacts.keep(filesDir, items)
        val folder = File(filesDir, "senko-global/shared/Kept from chats/Trip  plans ideas 2")
        assertEquals(3, moves.size)
        assertEquals(setOf("a.png", "a 2.png", "trip"), folder.list()!!.toSet())
        assertTrue(File(folder, "trip/index.html").isFile)
        assertFalse(File(filesDir, "senko-sessions/s1/workspace/trip").exists())
        assertTrue(existing.list()!!.isEmpty())
    }

    @Test fun keepNothingCreatesNothing() {
        assertTrue(ChatArtifacts.keep(filesDir, emptyList()).isEmpty())
        assertFalse(ChatArtifacts.sharedDir(filesDir).exists())
    }

    @Test fun folderTitle() {
        assertEquals("Chat", ChatArtifacts.folderTitle(""))
        assertEquals("hidden", ChatArtifacts.folderTitle(" ..hidden "))
        assertEquals("a b c d", ChatArtifacts.folderTitle("a/b:c\\d"))
        assertEquals(80, ChatArtifacts.folderTitle("x".repeat(200)).length)
    }
}
