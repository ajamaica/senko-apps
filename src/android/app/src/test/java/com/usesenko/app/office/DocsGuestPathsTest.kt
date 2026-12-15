package com.usesenko.app.office

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

/**
 * senko-docs file arguments stay inside the guest's mounts (iOS Task 3 fix round 2): every guest
 * path is normalized, mapped only through the mounts, and refused when its real location leaves them.
 */
class DocsGuestPathsTest {
    private val base: File = Files.createTempDirectory("docs-guest-paths").toFile().canonicalFile
    private val rootfs = File(base, "rootfs").apply { mkdirs() }
    private val workspace = File(base, "sessions/s1/workspace").apply { mkdirs() }
    private val other = File(base, "sessions/s2/workspace").apply { mkdirs() }
    private val shared = File(base, "global/shared").apply { mkdirs() }
    private val secret = File(base, "app/secret.md").apply { parentFile.mkdirs(); writeText("secret") }

    /** The shell's view: this chat's workspace, the shared folder, else the root filesystem. */
    private val lookup: (String) -> File? = { path ->
        when {
            path == "/var/senko/workspace" || path.startsWith("/var/senko/workspace/") -> File(workspace, path.removePrefix("/var/senko/workspace").removePrefix("/"))
            path == "/var/senko/shared" || path.startsWith("/var/senko/shared/") -> File(shared, path.removePrefix("/var/senko/shared").removePrefix("/"))
            else -> File(rootfs, path.removePrefix("/"))
        }
    }
    private val roots = listOf(workspace, shared, rootfs)
    private val layout = DocsGuestPaths.Layout(lookup, roots)

    private fun host(path: String) = DocsGuestPaths.hostFile(path, layout)


    @org.junit.After fun tearDown() {
        DocsGuestPaths.afterCheck = null
    }

    @Test fun pathsMapThroughTheMounts() {
        assertEquals(File(workspace, "a.md"), host("/var/senko/workspace/a.md"))
        assertEquals(File(workspace, "a.md"), host("/var/senko/workspace//./a.md"))
        assertEquals(File(shared, "b.md"), host("/var/senko/workspace/../shared/b.md"))
        assertEquals(File(rootfs, "etc/passwd"), host("/../../etc/./passwd"))
        assertEquals(File(rootfs, "var/x.md"), host("/var/senko/workspace/../../x.md"))
        assertEquals(rootfs, host("/.."))
    }

    @Test fun relativeAndEmptyPathsAreRefused() {
        assertNull(host("a.md"))
        assertNull(host(""))
        assertNull(host("senko://workspace/a.md"))
    }

    @Test fun dotDotNeverReachesAnotherChat() {
        File(other, "x.md").writeText("other chat")
        val mapped = host("/var/senko/workspace/../../s2/workspace/x.md")
        assertEquals(File(rootfs, "var/s2/workspace/x.md"), mapped)
        assertNull(DocsGuestPaths.readInput(mapped, roots))
    }

    @Test fun aHostPathTypedByTheGuestStaysInTheRootFilesystem() {
        val mapped = host(secret.path)
        assertEquals(File(rootfs, secret.path.removePrefix("/")), mapped)
        assertNull(DocsGuestPaths.readInput(mapped, roots))
    }

    @Test fun aLinkOutOfTheMountsIsRefused() {
        Files.createSymbolicLink(File(workspace, "leak.md").toPath(), secret.toPath())
        assertNull(host("/var/senko/workspace/leak.md"))
        Files.createSymbolicLink(File(workspace, "up").toPath(), secret.parentFile.toPath())
        assertNull(host("/var/senko/workspace/up/secret.md"))
        assertNull("a write through the link is refused too", host("/var/senko/workspace/up/new.md"))
        // A link that stays inside the mounts is fine.
        File(shared, "notes.md").writeText("shared notes")
        Files.createSymbolicLink(File(workspace, "notes.md").toPath(), File(shared, "notes.md").toPath())
        assertEquals("shared notes", DocsGuestPaths.readInput(host("/var/senko/workspace/notes.md"), roots))
    }

    @Test fun inputsAreRegularUtf8FilesOfAtMostOneMebibyte() {
        File(workspace, "ok.md").writeText("Hola ✓")
        assertEquals("Hola ✓", DocsGuestPaths.readInput(host("/var/senko/workspace/ok.md"), roots))
        File(workspace, "max.md").writeBytes(ByteArray(1 shl 20) { 'a'.code.toByte() })
        assertEquals(1 shl 20, DocsGuestPaths.readInput(host("/var/senko/workspace/max.md"), roots)!!.length)
        File(workspace, "big.md").writeBytes(ByteArray((1 shl 20) + 1) { 'a'.code.toByte() })
        assertNull(DocsGuestPaths.readInput(host("/var/senko/workspace/big.md"), roots))
        File(workspace, "bad.md").writeBytes(byteArrayOf(0x48, 0xC3.toByte(), 0x28))
        assertNull(DocsGuestPaths.readInput(host("/var/senko/workspace/bad.md"), roots))
        assertNull(DocsGuestPaths.readInput(host("/var/senko/workspace"), roots))
        assertNull(DocsGuestPaths.readInput(host("/var/senko/workspace/missing.md"), roots))
        assertNull(DocsGuestPaths.readInput(null, roots))
    }
    @Test fun theResolvedFileIsWhatComesBack() {
        File(shared, "notes.md").writeText("shared notes")
        Files.createSymbolicLink(File(workspace, "notes.md").toPath(), File(shared, "notes.md").toPath())
        assertEquals("a link inside the mounts resolves to its target", File(shared, "notes.md"), host("/var/senko/workspace/notes.md"))
    }

    /** I1: a link swapped in after the check is never followed: the opened file is checked again. */
    @Test fun aLinkSwappedInAfterTheCheckIsNotRead() {
        val dir = File(workspace, "dir").apply { mkdirs() }
        File(dir, "x.md").writeText("inside")
        val outside = File(base, "app/x.md").apply { writeText("secret") }
        val checked = host("/var/senko/workspace/dir/x.md")
        assertEquals(File(dir, "x.md"), checked)
        DocsGuestPaths.afterCheck = {
            dir.renameTo(File(workspace, "dir.bak"))
            Files.createSymbolicLink(dir.toPath(), outside.parentFile.toPath())
        }
        assertNull(DocsGuestPaths.readInput(checked, roots))
        // And the opener's own name for the descriptor is believed over the path.
        DocsGuestPaths.afterCheck = null
        val lying = { f: File -> DocsGuestPaths.Opened(java.io.FileInputStream(f), outside) }
        assertNull(DocsGuestPaths.readInput(File(workspace, "dir.bak/x.md"), roots, lying))
    }

    /** I2: a locked (read-only) mount is refused for writes, by its name and once resolved. */
    @Test fun aLockedMountIsRefusedForWrites() {
        val mount = File(base, "external/Photos").apply { mkdirs() }
        File(mount, "a.md").writeText("readable")
        val mounts: (String) -> File? = { path ->
            if (path == "/var/senko/mounts/Photos" || path.startsWith("/var/senko/mounts/Photos/")) {
                File(mount, path.removePrefix("/var/senko/mounts/Photos").removePrefix("/"))
            } else lookup(path)
        }
        val locked = DocsGuestPaths.Layout(mounts, roots + mount, listOf(mount)) { it.startsWith("/var/senko/mounts/Photos") }
        for (out in listOf("/var/senko/mounts/Photos/x.pdf", "/var/senko/workspace/../mounts/Photos/x.pdf")) {
            val refused = runCatching { DocsGuestPaths.outputFile(out, locked) }.exceptionOrNull()
            assertTrue(out, refused is com.usesenko.app.office.core.DocsCommand.Refused)
            assertTrue(refused!!.message!!.startsWith("locked: "))
        }
        // A workspace link into the mount is caught once resolved.
        Files.createSymbolicLink(File(workspace, "photos").toPath(), mount.toPath())
        assertTrue(runCatching { DocsGuestPaths.outputFile("/var/senko/workspace/photos/x.pdf", locked) }.exceptionOrNull()
            is com.usesenko.app.office.core.DocsCommand.Refused)
        // Reading from it is fine, and writing elsewhere too.
        assertEquals("readable", DocsGuestPaths.readInput(DocsGuestPaths.hostFile("/var/senko/mounts/Photos/a.md", locked), locked.roots))
        assertEquals(File(workspace, "x.pdf"), DocsGuestPaths.outputFile("/var/senko/workspace/x.pdf", locked))
    }
    /** Review N6: only the folder of an --out path is resolved; a link at the final name is kept as a name. */
    @Test fun anOutputLinkIsAName() {
        File(workspace, "target.md").writeText("target")
        Files.createSymbolicLink(File(workspace, "link.md").toPath(), File(workspace, "target.md").toPath())
        assertEquals(File(workspace, "link.md"), DocsGuestPaths.outputFile("/var/senko/workspace/link.md", layout))
        // A link out of the mounts at the final name is just a name too: the write replaces it.
        Files.createSymbolicLink(File(workspace, "away.md").toPath(), secret.toPath())
        assertEquals(File(workspace, "away.md"), DocsGuestPaths.outputFile("/var/senko/workspace/away.md", layout))
        // The folder still has to resolve inside the mounts.
        Files.createSymbolicLink(File(workspace, "up").toPath(), secret.parentFile.toPath())
        assertNull(DocsGuestPaths.outputFile("/var/senko/workspace/up/x.md", layout))
        assertNull(DocsGuestPaths.outputFile("/", layout))
        assertNull(DocsGuestPaths.outputFile("x.md", layout))
    }
}
