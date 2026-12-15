package com.usesenko.app.sandbox

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.UUID

/**
 * Device checks for kernel rules of docs/cleanroom/android/sandbox-kernel.md, Fixed after the
 * rewrite, that need the real guest runtime.
 */
@RunWith(AndroidJUnit4::class)
class SandboxKernelFixesInstrumentedTest {
    private val context: Context = InstrumentationRegistry.getInstrumentation().targetContext

    private suspend fun command(session: String, script: String): String {
        val result = ExecutionCoordinator.execute(session, script, timeout = 30_000)
        assertEquals(result.output, 0, result.exitCode)
        return result.output.trim()
    }

    /**
     * The kernel's last reset steps open this preferences file, first to set the fresh-install
     * flag and then for the mirror steps. This context makes one chosen opening fail, and can
     * make the files folder unreachable from then on, which is what rewriting the pointer needs.
     */
    private class MirrorStepsFail(base: Context, private val failOn: Int, private val thenLoseFiles: Boolean = false) : ContextWrapper(base) {
        var openings = 0
        var failures = 0
        /** Called at each opening, before it fails or answers. */
        var atOpening: (Int) -> Unit = {}
        override fun getSharedPreferences(name: String, mode: Int): SharedPreferences {
            if (name == "mirror_settings") atOpening(openings + 1)
            if (name == "mirror_settings" && ++openings == failOn) {
                failures++
                throw IllegalStateException("mirror step failed on purpose")
            }
            return super.getSharedPreferences(name, mode)
        }
        override fun getFilesDir(): File {
            if (thenLoseFiles && failures > 0) throw IllegalStateException("files folder lost on purpose")
            return super.getFilesDir()
        }
    }

    private fun generations() = File(context.filesDir, "senko-runtime").listFiles()!!
        .filter { it.name.startsWith("generation-") }.map { it.name }.toSet()

    private fun backups() = File(context.filesDir, "runtime-backups").list().orEmpty().toSet()

    private fun freshInstallFlag() =
        context.getSharedPreferences("mirror_settings", Context.MODE_PRIVATE).getBoolean("rootfs.freshInstall", false)

    @Test fun aResetThatFailsInItsLastStepsPutsThePreviousRuntimeBack() = runBlocking {
        ExecutionCoordinator.init(context)
        SandboxKernel.boot(context)
        val session = UUID.randomUUID().toString()
        val marker = "/usr/local/reset-failure-${UUID.randomUUID()}"
        try {
            // Outside /root, so only the very same environment still has it.
            command(session, "printf kept > $marker")
            val runtimeBefore = SandboxKernel.runtime
            val activeBefore = RustRuntimeKernel.activeDirectory(context)
            val generationsBefore = generations()

            val failing = MirrorStepsFail(context, failOn = 1)
            val failure = runCatching { SandboxKernel.reset(failing, keepUserData = false) }.exceptionOrNull()

            // The reset got as far as its last steps, after the new runtime had been made current, and failed there.
            assertEquals(1, failing.failures)
            assertEquals("mirror step failed on purpose", failure?.message)
            // The previous runtime is current again, on disk and in memory, and it works.
            assertSame(runtimeBefore, SandboxKernel.runtime)
            assertTrue(SandboxKernel.isBooted)
            assertEquals(activeBefore, RustRuntimeKernel.activeDirectory(context))
            assertEquals("kept", command(session, "cat $marker"))
            assertEquals("alive", command(UUID.randomUUID().toString(), "printf alive"))
            // The half-made environment is gone from disk.
            assertEquals(generationsBefore, generations())

            // And a reset afterwards works as usual.
            SandboxKernel.reset(context, keepUserData = false)
            assertNotEquals(activeBefore, RustRuntimeKernel.activeDirectory(context))
            assertEquals("gone", command(session, "test ! -e $marker && printf gone"))
            assertEquals(setOf(RustRuntimeKernel.activeDirectory(context).name), generations())
        } finally {
            ExecutionCoordinator.stopCurrentCommand()
            SandboxKernel.runtime.checkpoint()
        }
    }

    @Test fun aLateFailureOfAResetThatKeptUserDataLeavesNoBackupNoFolderAndNoFlag() = runBlocking {
        ExecutionCoordinator.init(context)
        SandboxKernel.boot(context)
        val session = UUID.randomUUID().toString()
        val id = UUID.randomUUID().toString()
        try {
            command(session, "printf home > /root/kept-$id; printf system > /usr/local/kept-$id")
            val runtimeBefore = SandboxKernel.runtime
            val activeBefore = RustRuntimeKernel.activeDirectory(context)
            val generationsBefore = generations()
            val backupsBefore = backups()
            val offeredBefore = SandboxKernel.homeBackup(context)
            assertFalse(freshInstallFlag())

            // The second opening is the mirror steps': by then the backup exists, the new runtime
            // is current and the fresh-install flag is set.
            val failing = MirrorStepsFail(context, failOn = 2)
            // At the first opening the archive of this attempt is whole and on disk, and the reset
            // is not done: the archive must not carry the mark yet, or a process that died here
            // would leave a backup on offer from a reset that never happened.
            var archiveAtFirstOpening = false
            var markAtFirstOpening = false
            failing.atOpening = { opening ->
                if (opening == 1) {
                    val made = File(context.filesDir, "runtime-backups").listFiles().orEmpty().filter { it.name !in backupsBefore }
                    archiveAtFirstOpening = made.any { File(it, "root.tar").length() > 0 }
                    markAtFirstOpening = made.any { File(it, "complete").exists() }
                }
            }
            val failure = runCatching { SandboxKernel.reset(failing, keepUserData = true) }.exceptionOrNull()
            assertTrue(archiveAtFirstOpening)
            assertFalse(markAtFirstOpening)
            assertEquals("mirror step failed on purpose", failure?.message)
            // It failed once, on the second opening; the third is the rollback taking the flag back.
            assertEquals(1, failing.failures)
            assertEquals(3, failing.openings)

            // The same environment as before, with both files.
            assertSame(runtimeBefore, SandboxKernel.runtime)
            assertEquals(activeBefore, RustRuntimeKernel.activeDirectory(context))
            assertEquals("home system", command(session, "cat /root/kept-$id; printf ' '; cat /usr/local/kept-$id"))
            // Nothing of the attempt is left: not its generation, not its backup, not the flag.
            assertEquals(generationsBefore, generations())
            assertEquals(backupsBefore, backups())
            assertEquals(offeredBefore, SandboxKernel.homeBackup(context))
            assertFalse(freshInstallFlag())
        } finally {
            runCatching { command(session, "rm -f /root/kept-$id /usr/local/kept-$id") }
            ExecutionCoordinator.stopCurrentCommand()
            SandboxKernel.runtime.checkpoint()
        }
    }

    @Test fun aResetWhoseArchiveFailsLeavesNoPartialBackup() = runBlocking {
        ExecutionCoordinator.init(context)
        SandboxKernel.boot(context)
        val session = UUID.randomUUID().toString()
        val parked = "/usr/local/tar-parked-${UUID.randomUUID()}"
        var tar = ""
        try {
            // Without tar the archive of /root cannot be made: the reset fails in its backup step,
            // after the backup folder was created.
            tar = command(session, "command -v tar")
            assertTrue(tar, tar.startsWith("/"))
            command(session, "mv $tar $parked")
            val runtimeBefore = SandboxKernel.runtime
            val generationsBefore = generations()
            val backupsBefore = backups()

            val failure = runCatching { SandboxKernel.reset(context, keepUserData = true) }.exceptionOrNull()
            assertTrue("$failure", failure?.message.orEmpty().contains("Home archive failed"))

            // The previous runtime is back, and neither the backup folder of this attempt nor its
            // generation is left on disk.
            assertSame(runtimeBefore, SandboxKernel.runtime)
            assertEquals(backupsBefore, backups())
            assertEquals(generationsBefore, generations())
            assertEquals("parked", command(session, "test -e $parked && printf parked"))
        } finally {
            if (tar.isNotEmpty()) runCatching { command(session, "test -e $parked && mv $parked $tar; true") }
            ExecutionCoordinator.stopCurrentCommand()
            SandboxKernel.runtime.checkpoint()
        }
    }

    @Test fun aRevokedFolderStopsOnlyTheShellsThatMountIt() = runBlocking {
        ExecutionCoordinator.init(context)
        SandboxKernel.boot(context)
        val id = UUID.randomUUID().toString().take(8)
        val name = "Rev-$id"
        val host = File(context.filesDir, "revoke-check-$id").apply { mkdirs() }
        File(host, "seen.txt").writeText("x")
        val file = File(context.cacheDir, "revoke-check-$id.json")
        file.writeText(org.json.JSONArray().put(org.json.JSONObject().put("name", name).put("sourceDisplayName", name).put("treeUri", "tree:$id")).toString())
        val realStore = SandboxKernel.mountedFoldersStore
        val realDevices = SandboxKernel.folderDevices.get()
        val revoked = java.util.concurrent.atomic.AtomicBoolean(false)
        val device = object : FolderDevice {
            override fun hostPath(treeUri: String): String? = host.path
            override fun grantedTreeAddresses(): Set<String> = if (revoked.get()) emptySet() else setOf("tree:$id")
            override fun accessSummary(): String = "test device"
        }
        val without = UUID.randomUUID().toString()
        val with = UUID.randomUUID().toString()
        try {
            // One shell starts before the folder is connected, the other after.
            command(without, "export KEEP=without")
            SandboxKernel.mountedFoldersStore = com.usesenko.app.data.MountedFoldersStore(file, { null }, { "" }, { false }, {}, { _, _ -> })
            SandboxKernel.folderDevices.set { device }
            SandboxKernel.applyMountedFoldersSnapshot(context)
            assertEquals("with", command(with, "export KEEP=with; test -f /var/senko/mounts/$name/seen.txt && printf with"))

            // The grant is revoked while the app is away; coming back takes the snapshot again.
            revoked.set(true)
            SandboxKernel.refreshConnectedFolders(context, storeChanged = false)

            assertFalse(SandboxKernel.bindMounts.containsKey("/var/senko/mounts/$name"))
            // The shell without the folder is the same shell as before; the one with it was
            // stopped, and its successor no longer reaches the host folder.
            assertEquals("without", command(without, "printf %s \"\${KEEP:-new}\""))
            assertEquals("new", command(with, "printf %s \"\${KEEP:-new}\""))
            assertEquals("gone", command(with, "test ! -e /var/senko/mounts/$name/seen.txt && printf gone"))
        } finally {
            SandboxKernel.folderDevices.set(realDevices)
            SandboxKernel.mountedFoldersStore = realStore
            SandboxKernel.applyMountedFoldersSnapshot(context)
            file.delete()
            host.deleteRecursively()
            ExecutionCoordinator.stopCurrentCommand()
            SandboxKernel.runtime.checkpoint()
        }
    }

    @Test fun whenThePointerCannotBePutBackTheNewRuntimeStaysCurrentOnDiskAndInMemory() = runBlocking {
        ExecutionCoordinator.init(context)
        SandboxKernel.boot(context)
        val session = UUID.randomUUID().toString()
        val marker = "/usr/local/pointer-failure-${UUID.randomUUID()}"
        try {
            command(session, "printf old > $marker")
            val runtimeBefore = SandboxKernel.runtime
            val activeBefore = RustRuntimeKernel.activeDirectory(context)

            val failing = MirrorStepsFail(context, failOn = 1, thenLoseFiles = true)
            val failure = runCatching { SandboxKernel.reset(failing, keepUserData = false) }.exceptionOrNull()
            // Two failures: the mirror step, and then the rewrite of the pointer during the rollback.
            assertEquals("mirror step failed on purpose", failure?.message)
            assertEquals("files folder lost on purpose", failure!!.suppressed.single().message)

            // Disk names the new runtime, so memory does too, and it works: memory and disk agree.
            val active = RustRuntimeKernel.activeDirectory(context)
            assertNotEquals(activeBefore, active)
            assertNotSame(runtimeBefore, SandboxKernel.runtime)
            assertEquals(active, SandboxKernel.runtime.directory)
            assertTrue(SandboxKernel.isBooted)
            assertEquals("fresh", command(session, "test ! -e $marker && printf fresh"))
            // Its folder was not deleted.
            assertTrue(File(active, "store/rootfs.bin").isFile)
        } finally {
            // Leave one tidy environment behind for the tests that follow.
            runCatching { SandboxKernel.reset(context, keepUserData = false) }
            ExecutionCoordinator.stopCurrentCommand()
            SandboxKernel.runtime.checkpoint()
        }
    }

    @Test fun aDisconnectedFolderLeavesNoEmptyMountPointInTheGuest() = runBlocking {
        ExecutionCoordinator.init(context)
        SandboxKernel.boot(context)
        val session = UUID.randomUUID().toString()
        val id = UUID.randomUUID().toString().take(8)
        val empty = "/var/senko/mounts/Gone-$id"
        val used = "/var/senko/mounts/Used-$id"
        // The runtime refuses one host folder at two mount points, so each has its own.
        val host = File(context.filesDir, "mount-point-check-$id")
        val emptyHost = File(host, "gone").apply { mkdirs() }
        val usedHost = File(host, "used").apply { mkdirs() }
        try {
            // Two connected folders, as far as the kernel's table goes. Any file access with them
            // makes the runtime create their mount points inside the guest.
            SandboxKernel.addBindMount(empty, emptyHost.path)
            SandboxKernel.addBindMount(used, usedHost.path)
            SandboxKernel.withSessionFiles(context, null, writing = true) { files -> files.stat(empty); files.stat(used) }
            // A chat's shell does not mount them (the store does not list them), so it sees the
            // guest's own folders, and can leave a file of its own in one.
            assertEquals("both", command(session, "test -d $empty && test -d $used && printf both"))
            command(session, "printf mine > $used/own.txt")

            // The store has neither folder: the next snapshot disconnects both.
            SandboxKernel.applyMountedFoldersSnapshot(context)
            assertFalse(SandboxKernel.bindMounts.containsKey(empty))
            assertFalse(SandboxKernel.bindMounts.containsKey(used))

            // The empty mount point goes; the one holding the guest's own file stays, file included.
            var seen = ""
            val deadline = System.currentTimeMillis() + 20_000
            while (System.currentTimeMillis() < deadline) {
                seen = command(UUID.randomUUID().toString(), "ls /var/senko/mounts | grep -- '-$id' | tr '\\n' ' '")
                if (seen == "Used-$id") break
                Thread.sleep(250)
            }
            assertEquals("Used-$id", seen)
            assertEquals("mine", command(session, "cat $used/own.txt"))
        } finally {
            SandboxKernel.removeBindMount(empty)
            SandboxKernel.removeBindMount(used)
            runCatching { command(session, "rm -rf $used $empty") }
            host.deleteRecursively()
            ExecutionCoordinator.stopCurrentCommand()
            SandboxKernel.runtime.checkpoint()
        }
    }

    @Test fun theCleanUpLeavesALiveMountPointAndAFolderWithFilesAlone() = runBlocking {
        ExecutionCoordinator.init(context)
        SandboxKernel.boot(context)
        val session = UUID.randomUUID().toString()
        val id = UUID.randomUUID().toString().take(8)
        val live = "/var/senko/mounts/Live-$id"
        val gone = "/var/senko/mounts/Gone-$id"
        val host = File(context.filesDir, "mount-point-live-$id")
        val liveHost = File(host, "live").apply { mkdirs() }
        val goneHost = File(host, "gone").apply { mkdirs() }
        try {
            SandboxKernel.addBindMount(live, liveHost.path)
            SandboxKernel.addBindMount(gone, goneHost.path)
            SandboxKernel.withSessionFiles(context, null, writing = true) { files -> files.stat(live); files.stat(gone) }
            assertEquals("both", command(session, "test -d $live && test -d $gone && printf both"))
            // One folder is disconnected; the other is still in the kernel's table, so still in use.
            SandboxKernel.removeBindMount(gone)

            SandboxKernel.removeStaleMountPoints()

            assertEquals("Live-$id", command(UUID.randomUUID().toString(), "ls /var/senko/mounts | grep -- '-$id' | tr -d '\\n'"))
            // And the folder that is still connected still works through its mount.
            File(liveHost, "from-host.txt").writeText("host")
            val read = SandboxKernel.withSessionFiles(context, null) { files -> files.path("$live/from-host.txt").readText() }
            assertEquals("host", read)
        } finally {
            SandboxKernel.removeBindMount(live)
            SandboxKernel.removeBindMount(gone)
            SandboxKernel.removeStaleMountPoints()
            host.deleteRecursively()
            ExecutionCoordinator.stopCurrentCommand()
            SandboxKernel.runtime.checkpoint()
        }
    }

    @Test fun theCleanUpDoesNothingWhenTheMountsFolderIsALink() = runBlocking {
        ExecutionCoordinator.init(context)
        SandboxKernel.boot(context)
        val session = UUID.randomUUID().toString()
        val id = UUID.randomUUID().toString().take(8)
        val elsewhere = "/root/elsewhere-$id"
        try {
            // The guest replaced the mounts folder with a link to a folder of its own, which holds
            // an empty folder. Following the link would remove that folder.
            command(session, "mkdir -p $elsewhere/Mine && mv /var/senko/mounts /var/senko/mounts-real-$id && ln -s $elsewhere /var/senko/mounts")
            assertEquals("link", command(session, "test -L /var/senko/mounts && printf link"))

            SandboxKernel.removeStaleMountPoints()

            assertEquals("kept", command(UUID.randomUUID().toString(), "test -d $elsewhere/Mine && printf kept"))
        } finally {
            runCatching {
                command(session, "if [ -L /var/senko/mounts ]; then rm /var/senko/mounts; mv /var/senko/mounts-real-$id /var/senko/mounts; fi; rm -rf $elsewhere")
            }
            ExecutionCoordinator.stopCurrentCommand()
            SandboxKernel.runtime.checkpoint()
        }
    }
}
