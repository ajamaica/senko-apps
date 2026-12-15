package com.usesenko.app.data

import com.usesenko.app.data.FileMentionIndex.Scope
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.util.concurrent.CancellationException

class FileMentionScannerTest {
    @get:Rule val temporary = TemporaryFolder()

    private fun file(path: String): File = File(temporary.root, path).apply {
        checkNotNull(parentFile).mkdirs()
        writeText(path)
    }

    private fun root(path: String, scope: Scope = Scope.WORKSPACE) =
        FileMentionScanner.Root(File(temporary.root, path), "/var/senko/$path", scope)

    @Test fun `local scan keeps metadata and skips hidden files and build directories`() {
        val visible = file("workspace/a/readme.md").apply { setLastModified(123456789000L) }
        file("workspace/.hidden")
        file("workspace/.git/config")
        file("workspace/node_modules/pkg/index.js")
        file("workspace/venv/bin/python")
        file("workspace/a/node_modules") // A regular file with this name is visible.
        val entries = FileMentionScanner(100).local(root("workspace"))
        assertEquals(setOf("/var/senko/workspace", "/var/senko/workspace/a",
            "/var/senko/workspace/a/readme.md", "/var/senko/workspace/a/node_modules"), entries.map { it.linuxPath }.toSet())
        val readme = entries.single { it.linuxPath.endsWith("readme.md") }
        assertEquals(visible.lastModified(), readme.modifiedAt)
        assertEquals(Scope.WORKSPACE, readme.scope)
        assertFalse(readme.isDirectory)
        assertNull(readme.mountName)
    }

    @Test fun `one budget spans local roots and mount descendants while mount roots remain selectable`() {
        file("workspace/one")
        file("shared/two")
        file("skills/three")
        file("external/four")
        val scanner = FileMentionScanner(3)
        assertEquals(2, scanner.local(root("workspace")).size)
        assertEquals(listOf("/var/senko/shared"), scanner.local(root("shared", Scope.SHARED)).map { it.linuxPath })
        assertTrue(scanner.local(root("skills", Scope.SKILLS)).isEmpty())
        val mount = FileMentionScanner.Root(File(temporary.root, "external"), "/var/senko/mounts/files", Scope.MOUNT, "files")
        assertEquals(listOf("/var/senko/mounts/files"), scanner.mount(mount, 3).map { it.linuxPath })
        assertEquals("files", scanner.mount(mount, 3).single().mountName)
    }

    @Test fun `mount depth retains Android breadth first convention`() {
        file("external/a/b/c/d/e/file")
        file("external/first")
        val scannerRoot = root("external", Scope.MOUNT)
        val shallow = FileMentionScanner(100).mount(scannerRoot, 0).map { it.linuxPath }
        assertEquals(setOf("/var/senko/external", "/var/senko/external/a", "/var/senko/external/first"), shallow.toSet())
        val paths = FileMentionScanner(100).mount(scannerRoot, 3).map { it.linuxPath }
        assertTrue(paths.contains("/var/senko/external/a/b/c/d"))
        assertFalse(paths.contains("/var/senko/external/a/b/c/d/e"))
        assertTrue(paths.indexOf("/var/senko/external/first") < paths.indexOf("/var/senko/external/a/b"))
    }

    @Test fun `absent roots and zero budgets are handled without traversing`() {
        assertTrue(FileMentionScanner(100).local(root("missing")).isEmpty())
        assertTrue(FileMentionScanner(0).local(root("missing")).isEmpty())
        assertEquals(1, FileMentionScanner(0).mount(root("missing", Scope.MOUNT), 3).size)
        file("workspace/one")
        assertTrue(FileMentionScanner(-1).local(root("workspace")).isEmpty())
    }

    @Test fun `cancellation is checked during large directory traversal`() {
        repeat(20) { file("workspace/$it") }
        var checks = 0
        val scanner = FileMentionScanner(100) {
            if (++checks == 5) throw CancellationException("superseded")
        }
        assertThrows(CancellationException::class.java) { scanner.local(root("workspace")) }
        assertEquals(5, checks)
    }
}
