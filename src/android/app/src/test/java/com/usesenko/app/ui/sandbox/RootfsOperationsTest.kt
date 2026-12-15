package com.usesenko.app.ui.sandbox

import com.usesenko.app.R
import com.usesenko.app.sandbox.RootfsInstallState
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException

@OptIn(ExperimentalCoroutinesApi::class)
class RootfsOperationsTest {
    @get:Rule val folder = TemporaryFolder()

    private val dispatcher = UnconfinedTestDispatcher()
    private val screen = CoroutineScope(Job() + dispatcher)
    private val operations = RootfsOperations(screen, dispatcher)
    private val state get() = operations.state.value

    private class FakeHost : RootfsHost {
        override val installState = MutableStateFlow<RootfsInstallState>(RootfsInstallState.Idle)
        var hasStore: () -> Boolean = { true }
        var sizes = ArrayDeque<suspend () -> Long>()
        var onBoot: suspend () -> Unit = {}
        var onReset: suspend (Boolean) -> File? = { null }
        var onRestore: suspend (File) -> Unit = {}
        var boots = 0
        var resets = 0
        override fun storeHasRootfs() = hasStore()
        override suspend fun size() = sizes.removeFirstOrNull()?.invoke() ?: 100L
        override suspend fun boot() { boots++; onBoot() }
        override suspend fun reset(keepUserData: Boolean): File? { resets++; return onReset(keepUserData) }
        override suspend fun restore(backup: File) = onRestore(backup)
        /** What is on disk: the page's only source for "has a backup". */
        var disk: File? = null
        var backupLooks = 0
        override fun backup(): File? { backupLooks++; return disk?.takeIf(File::exists) }
        override fun text(id: Int, vararg arguments: Any) = (listOf<Any>(id) + arguments).joinToString("|")
    }
    private val host = FakeHost()
    private fun text(id: Int, vararg arguments: Any) = host.text(id, *arguments)

    @Test fun progressStatesMapToTheirSteps() {
        assertEquals(RootfsStep(R.string.rootfs_status_preparing, null, 0f), RootfsInstallState.Preparing.step())
        assertEquals(RootfsStep(R.string.rootfs_status_extracting, 42, .425f), RootfsInstallState.Extracting(.425f).step())
        assertEquals(RootfsStep(R.string.rootfs_status_finalizing, null, 1f), RootfsInstallState.Finalizing.step())
        assertNull(RootfsInstallState.Idle.step())
        assertNull(RootfsInstallState.Installed.step())
        assertNull(RootfsInstallState.Failed("x").step())
    }

    @Test fun unusableFractionsStayInsideTheBar() {
        assertEquals(RootfsStep(R.string.rootfs_status_extracting, 0, 0f), RootfsInstallState.Extracting(Float.NaN).step())
        assertEquals(RootfsStep(R.string.rootfs_status_extracting, 100, 1f), RootfsInstallState.Extracting(7f).step())
        assertEquals(RootfsStep(R.string.rootfs_status_extracting, 0, 0f), RootfsInstallState.Extracting(-1f).step())
    }

    @Test fun oldOutcomesBeforeTheFirstStepAreIgnored() = runBlocking {
        val steps = flowOf(RootfsInstallState.Failed("old"), RootfsInstallState.Installed, RootfsInstallState.Preparing,
            RootfsInstallState.Finalizing, RootfsInstallState.Installed, RootfsInstallState.Preparing).operationSteps().toList()
        assertEquals(listOf(R.string.rootfs_status_preparing, R.string.rootfs_status_finalizing), steps.map { it.status })
    }

    @Test fun aRetryAfterAFailureStillShowsProgress() {
        host.installState.value = RootfsInstallState.Failed("last time")
        val gate = CompletableDeferred<Unit>()
        host.onBoot = { gate.await() }
        operations.install(host)
        assertEquals(text(R.string.rootfs_status_installing), state.statusMessage)
        assertEquals(0f, state.installProgress)
        host.installState.value = RootfsInstallState.Extracting(.5f)
        assertEquals(text(R.string.rootfs_status_extracting, 50), state.statusMessage)
        assertEquals(.5f, state.installProgress)
        gate.complete(Unit)
        assertFalse(state.isProcessing)
        assertNull(state.installProgress)
        assertEquals(text(R.string.rootfs_result_installed), state.resultMessage)
        assertTrue(state.lastOperationSuccess)
    }

    @Test fun anInstallThatEndsLeavesNoCollectorWriting() {
        operations.install(host)
        assertEquals(1, host.boots)
        assertEquals(0, host.installState.subscriptionCount.value)
        host.installState.value = RootfsInstallState.Preparing
        assertFalse(state.isProcessing)
        assertNull(state.installProgress)
    }

    @Test fun aSuccessfulInstallRefreshes() {
        host.hasStore = { false }
        operations.refresh(host)
        assertFalse(state.isInstalled)
        host.onBoot = { host.hasStore = { true } }
        operations.install(host)
        assertTrue(state.isInstalled)
        assertEquals(100L, state.rootfsSize)
    }

    @Test fun anOperationInProgressRefusesEveryOther() {
        val gate = CompletableDeferred<Unit>()
        host.onBoot = { gate.await() }
        operations.install(host)
        val running = state
        operations.install(host)
        operations.reset(host, keepUserData = false)
        operations.restore(host)
        assertEquals(running, state)
        assertEquals(1, host.boots)
        assertEquals(0, host.resets)
        gate.complete(Unit)
    }

    @Test fun aFailureShowsTheMessageOrTheErrorType() {
        host.onBoot = { throw IOException("disk full") }
        operations.install(host)
        assertEquals(text(R.string.rootfs_result_install_failed, "disk full"), state.resultMessage)
        assertFalse(state.lastOperationSuccess)
        assertFalse(state.isProcessing)
        host.onBoot = { throw IOException() }
        operations.install(host)
        assertEquals(text(R.string.rootfs_result_install_failed, "IOException"), state.resultMessage)
    }

    @Test fun aNewOperationClearsTheLastResult() {
        operations.install(host)
        assertTrue(state.resultMessage != null)
        val gate = CompletableDeferred<File?>()
        host.onReset = { gate.await() }
        operations.reset(host, keepUserData = false)
        assertNull(state.resultMessage)
        gate.complete(null)
    }

    @Test fun aResetShowsNoDeterminateBar() {
        val gate = CompletableDeferred<File?>()
        host.onReset = { gate.await() }
        operations.reset(host, keepUserData = false)
        assertTrue(state.isProcessing)
        assertEquals(text(R.string.rootfs_status_resetting), state.statusMessage)
        assertNull(state.installProgress)
        gate.complete(null)
        assertEquals(text(R.string.rootfs_result_reset_complete), state.resultMessage)
        assertFalse(state.hasBackup)
    }

    @Test fun leavingTheScreenDoesNotLoseAResetOrItsBackup() {
        val saved = folder.newFolder("backup")
        val gate = CompletableDeferred<File?>()
        host.onReset = { keep -> assertTrue(keep); host.disk = saved; gate.await() }
        operations.reset(host, keepUserData = true)
        assertEquals(text(R.string.rootfs_status_backing_up_resetting), state.statusMessage)
        screen.cancel()
        gate.complete(saved)
        assertTrue(state.hasBackup)
        assertFalse(state.isProcessing)
        assertEquals(text(R.string.rootfs_result_reset_with_backup), state.resultMessage)
    }

    @Test fun theRestoreRowFollowsWhatIsOnDiskNotWhatAResetReturned() {
        // A reset that says it made a backup, with nothing complete on disk: not offered.
        host.onReset = { File(folder.root, "not-there") }
        operations.reset(host, keepUserData = true)
        assertFalse(state.hasBackup)
        assertTrue(state.backupChecked)
        assertEquals(text(R.string.rootfs_result_reset_with_backup), state.resultMessage)
    }

    @Test fun aNewPageFindsTheBackupOnDiskWhenItRefreshes() {
        // A fresh page, or the app after a restart: nothing was reset in this object's lifetime.
        assertFalse(state.hasBackup)
        assertFalse(state.backupChecked)
        host.disk = folder.newFolder("backup").apply { setLastModified(1_700_000_000_000) }
        operations.refresh(host)
        assertTrue(state.hasBackup)
        assertTrue(state.backupChecked)
        // The question names the backup by when it was finished.
        assertEquals(1_700_000_000_000, state.backupSavedAt)
        // …and it can be restored from there.
        var restored: File? = null
        host.onRestore = { restored = it }
        operations.restore(host)
        assertEquals(host.disk, restored)
        assertEquals(text(R.string.rootfs_result_restored), state.resultMessage)
        // Gone from disk: the next refresh takes the row away again.
        host.disk = null
        operations.refresh(host)
        assertFalse(state.hasBackup)
        assertTrue(state.backupChecked)
        assertEquals(0L, state.backupSavedAt)
    }

    @Test fun aRefreshOfAnEnvironmentThatIsNotInstalledStillLooksForABackup() {
        host.hasStore = { false }
        host.disk = folder.newFolder("backup")
        operations.refresh(host)
        assertFalse(state.isInstalled)
        assertTrue(state.hasBackup)
    }

    @Test fun restoringWithoutABackupFailsWithoutProcessing() {
        operations.restore(host)
        assertEquals(text(R.string.rootfs_result_no_backup), state.resultMessage)
        assertFalse(state.lastOperationSuccess)
        assertFalse(state.isProcessing)
        assertFalse(state.hasBackup)
    }

    @Test fun aBackupThatVanishedIsNoLongerOffered() {
        val saved = folder.newFolder("backup")
        host.onReset = { host.disk = saved; saved }
        operations.reset(host, keepUserData = true)
        assertTrue(state.hasBackup)
        assertTrue(saved.delete())
        operations.restore(host)
        assertFalse(state.hasBackup)
        assertEquals(text(R.string.rootfs_result_no_backup), state.resultMessage)
    }

    @Test fun theBackupIsKeptAndStillOfferedAfterARestoreWhetherItWorkedOrNot() {
        val saved = folder.newFolder("backup")
        host.onReset = { host.disk = saved; saved }
        operations.reset(host, keepUserData = true)

        host.onRestore = { error("archive failed") }
        operations.restore(host)
        assertEquals(text(R.string.rootfs_result_restore_failed, "archive failed"), state.resultMessage)
        assertTrue(state.hasBackup)

        val gate = CompletableDeferred<Unit>()
        host.onRestore = { assertEquals(saved, it); gate.await() }
        operations.restore(host)
        assertEquals(text(R.string.rootfs_status_restoring), state.statusMessage)
        assertNull(state.installProgress)
        gate.complete(Unit)
        assertEquals(text(R.string.rootfs_result_restored), state.resultMessage)
        // The one backup stays on disk, so the row stays and it can be restored again.
        assertTrue(state.hasBackup)
        assertTrue(saved.isDirectory)
        var again = 0
        host.onRestore = { again++ }
        operations.restore(host)
        assertEquals(1, again)
    }

    @Test fun aResetThatKeepsNothingLeavesAnEarlierBackupOffered() {
        host.disk = folder.newFolder("backup")
        operations.refresh(host)
        host.onReset = { null }
        operations.reset(host, keepUserData = false)
        assertEquals(text(R.string.rootfs_result_reset_complete), state.resultMessage)
        assertTrue(state.hasBackup)
    }

    @Test fun anUnreadablePointerCountsAsNotInstalled() {
        operations.refresh(host)
        assertTrue(state.isInstalled)
        host.hasStore = { error("Invalid runtime generation pointer") }
        operations.refresh(host)
        assertFalse(state.isInstalled)
        assertEquals(0L, state.rootfsSize)
    }

    @Test fun aSizeFailureIsIgnored() {
        host.sizes.addLast { error("unreadable") }
        operations.refresh(host)
        assertTrue(state.isInstalled)
        assertEquals(0L, state.rootfsSize)
    }

    @Test fun anOlderRefreshCannotOverwriteANewerSize() {
        val slow = CompletableDeferred<Long>()
        host.sizes.addLast { slow.await() }
        host.sizes.addLast { 2L }
        operations.refresh(host)
        operations.refresh(host)
        slow.complete(1L)
        assertEquals(2L, state.rootfsSize)
    }

    @Test fun aCancellationFromTheWorkDoesNotLeaveTheScreenBusy() {
        host.onBoot = { throw CancellationException("stopped") }
        operations.install(host)
        assertFalse(state.isProcessing)
        assertNull(state.installProgress)
        operations.install(host)
        assertEquals(2, host.boots)
    }

    @Test fun anInstallOnlyMirrorsWhileItRuns() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        host.onBoot = { gate.await() }
        operations.install(host)
        host.installState.value = RootfsInstallState.Preparing
        host.installState.value = RootfsInstallState.Finalizing
        assertEquals(1f, operations.state.first().installProgress)
        host.installState.value = RootfsInstallState.Installed
        gate.complete(Unit)
        assertEquals(text(R.string.rootfs_result_installed), operations.state.first().resultMessage)
    }
}
