package com.usesenko.app.sandbox

import android.content.ContextWrapper
import com.usesenko.app.agent.SoulFile
import com.usesenko.app.agent.SoulMetadata
import com.usesenko.app.agent.SoulStore
import com.usesenko.app.backup.BackupBlobStore
import com.usesenko.app.backup.BackupCategory
import com.usesenko.app.backup.BackupFileIndexWriter
import com.usesenko.app.backup.BackupFileTreeExporter
import com.usesenko.app.data.repository.MCPRepository
import com.usesenko.app.data.repository.MemoryRepository
import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/**
 * App code that reads or writes its own files inside folders the guest can write must never
 * follow a symbolic link the guest left there. Every case uses real folders and real links, with
 * an "app file" outside the guest's folder standing in for the app's databases and preferences.
 */
class GuestFolderLinkFollowersTest {
    @get:Rule val temporary = TemporaryFolder()

    private class TestContext(private val root: File) : ContextWrapper(null) {
        override fun getFilesDir(): File = File(root, "files").apply { mkdirs() }
        override fun getApplicationContext() = this
    }

    private val context by lazy { TestContext(temporary.root) }
    private val global by lazy { File(context.filesDir, "senko-global") }
    /** Made-up content standing in for an app file the guest must not reach. */
    private val secret by lazy {
        File(context.filesDir, "../shared_prefs/settings.xml").canonicalFile.apply { parentFile.mkdirs(); writeText("<map>made-up</map>") }
    }

    private fun link(at: File, to: File) {
        at.parentFile.mkdirs()
        Files.createSymbolicLink(at.toPath(), to.toPath())
    }

    @Test fun serversJsonLinkIsNeitherReadNorWrittenThrough() {
        secret.writeText("""{"mcpServers":{"leaked":{"url":"https://example.test/made-up"}}}""")
        val file = File(global, "mcp-servers/servers.json")
        link(file, secret)
        val repository = MCPRepository(context)
        assertTrue(repository.servers.value.isEmpty())
        repository.add(MCPRepository.MCPServerConfig("new", url = "https://example.test/new"))
        assertEquals("""{"mcpServers":{"leaked":{"url":"https://example.test/made-up"}}}""", secret.readText())
        assertFalse(Files.isSymbolicLink(file.toPath()))
        assertTrue(file.readText().contains("example.test/new"))
    }

    @Test fun serversJsonDanglingLinkDoesNotCreateItsTarget() {
        val target = File(secret.parentFile, "planted.xml")
        link(File(global, "mcp-servers/servers.json"), target)
        MCPRepository(context).add(MCPRepository.MCPServerConfig("new", url = "https://example.test/new"))
        assertFalse(target.exists())
    }

    @Test fun soulLinkIsNotLoadedAndSavingReplacesTheLinkInsteadOfWritingThroughIt() {
        val file = File(global, "memory/SOUL.md")
        secret.writeText("---\nname: \"Leaked\"\n---\n\nmade-up secret")
        link(file, secret)
        assertNull(SoulStore.load(context))
        // A temporary name the guest could guess, planted as a link, must not be followed either.
        val guessed = File(secret.parentFile, "guessed.xml")
        link(File(global, "memory/SOUL.md.tmp"), guessed)
        SoulStore.save(context, SoulFile(SoulMetadata.DEFAULT, "Saved body"))
        assertEquals("---\nname: \"Leaked\"\n---\n\nmade-up secret", secret.readText())
        assertFalse(guessed.exists())
        assertFalse(Files.isSymbolicLink(file.toPath()))
        assertEquals("Saved body\n", SoulStore.load(context)!!.body)
    }

    @Test fun soulSeedingDoesNotCreateAFileThroughADanglingLink() {
        val target = File(secret.parentFile, "seeded.xml")
        link(File(global, "memory/SOUL.md"), target)
        SoulStore.ensureExists(context)
        assertFalse(target.exists())
        assertEquals(SoulStore.DEFAULT_CONTENT, File(global, "memory/SOUL.md").readText())
    }

    @Test fun memoryLinksNeverReachThePromptAndWritesReplaceThem() {
        val memory = File(global, "memory").apply { mkdirs() }
        link(File(memory, "GLOBAL.md"), secret)
        val today = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US).format(java.util.Date())
        link(File(memory, "$today.md"), secret)
        val repository = MemoryRepository(memory)
        assertNull(repository.loadGlobalMemoryFragment())
        assertNull(repository.loadRecentDailyMemoryFragment())
        assertFalse(repository.getMemory("", "all").contains("made-up"))
        assertEquals("", repository.readFile("GLOBAL.md"))
        repository.writeMemory("a made-up note")
        repository.saveFile("GLOBAL.md", "user text")
        assertEquals("<map>made-up</map>", secret.readText())
        assertTrue(File(memory, "$today.md").readText().contains("a made-up note"))
        assertEquals("user text", File(memory, "GLOBAL.md").readText())
    }

    @Test fun anOversizedFileIsNeverRewrittenFromEmpty() {
        // Over the read limit, a file reads as not read, not as missing: an update built from
        // an empty read would drop everything in it.
        fun oversized(file: File) = file.apply {
            parentFile.mkdirs()
            java.io.RandomAccessFile(this, "rw").use { it.setLength(GuestFolderFiles.READ_LIMIT + 1) }
        }
        val memory = File(global, "memory").apply { mkdirs() }
        val today = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US).format(java.util.Date())
        val daily = oversized(File(memory, "$today.md"))
        val result = MemoryRepository(memory).writeMemory("a made-up note")
        assertTrue(result, result.startsWith("Error"))
        assertEquals(GuestFolderFiles.READ_LIMIT + 1, daily.length())
        val servers = oversized(File(global, "mcp-servers/servers.json"))
        val repository = MCPRepository(context)
        assertTrue(repository.servers.value.isEmpty())
        // The form hears about it: add and update answer false (mcp_save_failed), import finds nothing.
        assertFalse(repository.add(MCPRepository.MCPServerConfig("new", url = "https://example.test/new")))
        assertTrue(repository.importJSON("""{"mcpServers":{"x":{"url":"https://example.test/x"}}}""").isEmpty())
        assertFalse(repository.delete("x"))
        assertEquals(GuestFolderFiles.READ_LIMIT + 1, servers.length())
        // The settings editor shows an error instead of an empty file, and saving over it is refused.
        val global = oversized(File(memory, "GLOBAL.md"))
        val memories = MemoryRepository(memory)
        assertEquals("", memories.readFile("GLOBAL.md"))
        assertThrows(java.io.IOException::class.java) { memories.readFileForEdit("GLOBAL.md") }
        assertThrows(java.io.IOException::class.java) { memories.saveFile("GLOBAL.md", "replacement") }
        assertEquals(GuestFolderFiles.READ_LIMIT + 1, global.length())
        memories.saveFile("notes.md", "fine")
        assertEquals("fine", memories.readFileForEdit("notes.md"))
    }

    @Test fun memoryRestoreReplacesALinkAtTheNameAndRefusesALinkedFolder() {
        val memory = File(global, "memory").apply { mkdirs() }
        link(File(memory, "GLOBAL.md"), secret)
        assertTrue(com.usesenko.app.backup.BackupImporter.restoreMemoryFile(memory, "GLOBAL.md", "restored".toByteArray()))
        assertEquals("restored", File(memory, "GLOBAL.md").readText())
        assertFalse(Files.isSymbolicLink(File(memory, "GLOBAL.md").toPath()))
        link(File(memory, "linked"), secret.parentFile)
        assertFalse(com.usesenko.app.backup.BackupImporter.restoreMemoryFile(memory, "linked/settings.xml", "bad".toByteArray()))
        assertFalse(com.usesenko.app.backup.BackupImporter.restoreMemoryFile(memory, "../escape.md", "bad".toByteArray()))
        assertTrue(com.usesenko.app.backup.BackupImporter.restoreMemoryFile(memory, "notes/day.md", "kept".toByteArray()))
        assertEquals("<map>made-up</map>", secret.readText())
        assertFalse(File(global, "escape.md").exists())
    }

    @Test fun backupTreesLeaveOutFileAndFolderLinks() {
        val shared = File(global, "shared").apply { mkdirs() }
        File(shared, "kept.txt").writeText("kept")
        link(File(shared, "file-link"), secret)
        link(File(shared, "folder-link"), secret.parentFile)
        val staging = File(temporary.root, "staging").apply { mkdirs() }
        val index = File(staging, "files.index.jsonl")
        val trees = BackupFileIndexWriter(index).use { writer ->
            BackupFileTreeExporter(BackupBlobStore(staging, null), writer).also { trees ->
                val result = trees.export(shared, "shared", BackupCategory.SHARED_FILES)
                assertEquals(1, result.filesIncluded)
            }
        }
        val written = index.readText()
        assertTrue(written.contains("shared/kept.txt"))
        assertFalse(written.contains("file-link") || written.contains("folder-link") || written.contains("settings.xml"))
        assertEquals(2, trees.linksSkipped)
    }
}
