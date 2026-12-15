package com.usesenko.app.providers

import java.io.File
import java.io.FileNotFoundException
import java.nio.file.Files
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SenkoDocumentsProviderPathTest {
    @get:Rule val temp = TemporaryFolder()
    private lateinit var root: File
    private lateinit var shared: File

    @Before fun setUp() {
        root = temp.newFolder("senko-global").canonicalFile
        shared = File(root, "shared").apply { mkdirs() }
    }

    private fun resolve(id: String) = SenkoDocumentsProvider.resolveDocumentFile(root, id)

    @Test fun rootAndChildrenResolve() {
        assertEquals(root, resolve("root"))
        assertEquals(File(shared, "a.txt"), resolve("shared/a.txt"))
    }

    @Test fun refusesAnythingOutsideTheTopLevelFolders() {
        File(root, "secrets").mkdirs()
        listOf(
            "secrets/key", "shared/../secrets/key", "../outside", "",
            "shared/allowed/../private.txt", "shared/allowed/..", "shared/./a", "shared//a", "shared/",
            "shared/.hidden", "shared/logs/app.log",
        ).forEach { id ->
            assertThrows(id, FileNotFoundException::class.java) { resolve(id) }
        }
    }

    @Test fun refusesSymlinksThatLeaveTheRoot() {
        val secret = temp.newFile("secret.txt")
        Files.createSymbolicLink(File(shared, "link").toPath(), secret.toPath())
        assertThrows(FileNotFoundException::class.java) { resolve("shared/link") }
    }

    @Test fun refusesLinksIntoReadOnlyFolders() {
        val memory = File(root, "memory").apply { mkdirs() }
        Files.createSymbolicLink(File(shared, "memory").toPath(), memory.toPath())
        assertThrows(FileNotFoundException::class.java) { resolve("shared/memory/notes.md") }
    }

    @Test fun refusesLinksInsideTheSameFolder() {
        val target = File(shared, "private.txt").apply { createNewFile() }
        File(shared, "allowed").mkdirs()
        Files.createSymbolicLink(File(shared, "allowed/link").toPath(), target.toPath())
        Files.createSymbolicLink(File(shared, "again").toPath(), shared.toPath())
        assertThrows(FileNotFoundException::class.java) { resolve("shared/allowed/link") }
        assertThrows(FileNotFoundException::class.java) { resolve("shared/again") }
    }

    @Test fun folderGrantsCoverOnlyRealDescendants() {
        fun isChild(parent: String, child: String) = SenkoDocumentsProvider.isDescendant(root, parent, child)
        assertTrue(isChild("root", "shared"))
        assertTrue(isChild("shared/allowed", "shared/allowed/a.txt"))
        assertFalse(isChild("shared/allowed", "shared/allowed/../private.txt"))
        assertFalse(isChild("shared/allowed", "shared/allowed2/a.txt"))
        assertFalse(isChild("shared/allowed", "shared/allowed"))
    }

    @Test fun uniqueFileKeepsExistingFiles() {
        assertEquals("a.txt", SenkoDocumentsProvider.uniqueFile(shared, "a.txt").name)
        File(shared, "a.txt").createNewFile()
        assertEquals("a (1).txt", SenkoDocumentsProvider.uniqueFile(shared, "a.txt").name)
        File(shared, "a (1).txt").createNewFile()
        assertEquals("a (2).txt", SenkoDocumentsProvider.uniqueFile(shared, "a.txt").name)
        File(shared, "notes").createNewFile()
        assertEquals("notes (1)", SenkoDocumentsProvider.uniqueFile(shared, "notes").name)
    }

    @Test fun displayNamesCannotMovePathsOrBeEmpty() {
        assertEquals("a_b", SenkoDocumentsProvider.safeDisplayName("a/b"))
        assertEquals("_", SenkoDocumentsProvider.safeDisplayName(".."))
        listOf("", " ", ".", ".env", "logs").forEach { name ->
            assertThrows(name, FileNotFoundException::class.java) { SenkoDocumentsProvider.safeDisplayName(name) }
        }
    }
}
