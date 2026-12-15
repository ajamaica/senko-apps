package com.usesenko.app.ui.sandbox

import java.io.File
import java.nio.file.Files
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class FileTransferTest {
    @get:Rule val temp = TemporaryFolder()

    @Test fun copiesNestedDirectoryWithoutRemovingSource() {
        val source = temp.newFolder("source")
        File(source, "nested").mkdir()
        File(source, "nested/note.txt").writeText("hello")
        val destination = temp.newFolder("destination")
        FileTransfer.transfer(source, destination, false)
        assertEquals("hello", File(destination, "source/nested/note.txt").readText())
        assertTrue(File(source, "nested/note.txt").exists())
        assertEquals(listOf("source"), destination.list()!!.toList())
    }

    @Test fun movesFile() {
        val source = temp.newFile("note.txt").apply { writeText("hello") }
        val destination = temp.newFolder("destination")
        FileTransfer.transfer(source, destination, true)
        assertFalse(source.exists())
        assertEquals("hello", File(destination, "note.txt").readText())
    }

    @Test fun collisionPreservesBothFiles() {
        val source = temp.newFile("note.txt").apply { writeText("original") }
        val destination = temp.newFolder("destination")
        File(destination, "note.txt").writeText("existing")
        for (move in listOf(false, true)) {
            assertThrows(IllegalArgumentException::class.java) { FileTransfer.transfer(source, destination, move) }
            assertEquals("original", source.readText())
            assertEquals("existing", File(destination, "note.txt").readText())
        }
    }

    @Test fun rejectsSelfAndDescendantDestinations() {
        val source = temp.newFolder("source")
        val child = File(source, "child").apply { mkdir() }
        for (destination in listOf(source, child)) {
            for (move in listOf(false, true)) {
                assertThrows(IllegalArgumentException::class.java) { FileTransfer.transfer(source, destination, move) }
            }
        }
        assertTrue(child.isDirectory)
    }

    @Test fun copiesLinksWithoutFollowingThem() {
        val source = temp.newFolder("source")
        val external = temp.newFolder("external")
        File(external, "private.txt").writeText("keep")
        File(source, "inner").mkdir()
        File(source, "inner/own.txt").writeText("own")
        Files.createSymbolicLink(File(source, "link").toPath(), java.nio.file.Paths.get("inner"))
        val destination = temp.newFolder("destination")
        FileTransfer.transfer(source, destination, false)
        assertTrue(Files.isSymbolicLink(File(destination, "source/link").toPath()))
        // A link to a folder outside (absolute) is no longer copied at all: see linksThatClimb….
        Files.createSymbolicLink(File(source, "external").toPath(), external.toPath())
        assertThrows(IllegalArgumentException::class.java) { FileTransfer.transfer(source, temp.newFolder("again"), false) }
        assertEquals("keep", File(external, "private.txt").readText())
    }

    @Test fun rejectsDestinationThroughSymlinkIntoSource() {
        val source = temp.newFolder("source")
        val alias = File(temp.root, "alias")
        Files.createSymbolicLink(alias.toPath(), source.toPath())
        assertThrows(IllegalArgumentException::class.java) { FileTransfer.transfer(source, alias, false) }
    }

    @Test fun linksThatClimbOrAreAbsoluteAreNeverMovedOrCopiedUp() {
        // A link that is fine where the guest made it, `a/b/c/l -> ../../../X`, would point out of
        // the guest's folder once the user moved `c` up.
        val workspace = temp.newFolder("workspace")
        val outside = File(temp.root, "X").apply { writeText("made-up app data") }
        val deep = File(workspace, "a/b/c").apply { mkdirs() }
        Files.createSymbolicLink(File(deep, "l").toPath(), java.nio.file.Paths.get("../../../X"))
        val destination = temp.newFolder("destination")
        for (move in listOf(false, true)) {
            assertThrows(IllegalArgumentException::class.java) { FileTransfer.transfer(deep, destination, move) }
            assertTrue(Files.isSymbolicLink(File(deep, "l").toPath()))
            assertEquals(listOf<String>(), destination.list()!!.toList())
        }
        val absolute = File(workspace, "abs").also { Files.createSymbolicLink(it.toPath(), outside.toPath()) }
        assertThrows(IllegalArgumentException::class.java) { FileTransfer.transfer(absolute, destination, true) }
        assertTrue(Files.isSymbolicLink(absolute.toPath()))
        // Links that only go down are moved as they are.
        val plain = File(workspace, "plain").apply { mkdirs(); File(this, "file").writeText("own") }
        Files.createSymbolicLink(File(plain, "down").toPath(), java.nio.file.Paths.get("file"))
        FileTransfer.transfer(plain, destination, true)
        assertEquals("file", Files.readSymbolicLink(File(destination, "plain/down").toPath()).toString())
        assertEquals("made-up app data", outside.readText())
    }
}
