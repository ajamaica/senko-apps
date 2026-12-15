package com.usesenko.app.data.repository

import com.usesenko.app.data.db.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import org.junit.Assert.*
import org.junit.Test

class ProviderConfigStorageTest {
    private fun fixture() = ProviderConfigStorageFixture()
    @Test fun matchingHashUsesDatabaseWithoutParsingOrWritingMirror() = runBlocking {
        val h = fixture(); h.seed(mirror = "not JSON")
        assertEquals("Original", h.storage().load().instances.single().label)
        assertEquals(listOf("readMirror", "count", "instances", "entries", "groups", "loops", "meta"), h.events)
    }
    @Test fun legacyDatabaseWithNoMirrorAndNoStoredHashStillLoads() = runBlocking {
        val h = fixture(); h.seed(mirror = null)
        assertEquals("Original", h.storage().load().instances.single().label); assertFalse(h.events.contains("replace"))
    }
    @Test fun changedValidMirrorStillRepresentsADowngradeEdit() = runBlocking {
        val h = fixture(); h.seed(); h.memory = h.encode(h.config("Downgrade")); h.disk = h.memory
        assertEquals("Downgrade", h.storage().load().instances.single().label)
        assertEquals("Downgrade", h.rows.instances.single().label); assertNull(h.pending())
    }
    @Test fun corruptMirrorFallsBackToExistingDatabase() = runBlocking {
        val h = fixture(); h.seed(); h.memory = "broken"
        assertEquals("Original", h.storage().load().instances.single().label); assertFalse(h.events.contains("replace"))
    }
    @Test fun missingMirrorFallsBackToDatabaseWithAStoredHash() = runBlocking {
        val h = fixture(); h.seed(); h.memory = null
        assertEquals("Original", h.storage().load().instances.single().label)
    }
    @Test fun genuineFreshStoreReturnsEmptyWithoutWriting() = runBlocking {
        val h = fixture(); assertTrue(h.storage().load().instances.isEmpty()); assertFalse(h.events.contains("replace"))
    }
    @Test fun unreadableDatabaseAndUnusableMirrorRefuseAnEmptyConfig() = runBlocking {
        for (stage in listOf("count", "instances", "entries", "groups", "loops", "meta")) {
            val h = fixture(); h.seed(mirror = "invalid"); h.failureAt = stage
            val thrown = runCatching { h.storage().load() }.exceptionOrNull()
            assertTrue(thrown is IllegalStateException); assertTrue(thrown!!.message!!.contains("refusing to load an empty config"))
            assertFalse(h.events.contains("replace"))
        }
    }
    @Test fun databaseReadFailureCanRecoverFromValidMirror() = runBlocking {
        val h = fixture(); h.seed(); h.failureAt = "instances"
        assertEquals("Original", h.storage().load().instances.single().label); assertTrue(h.events.contains("replace"))
    }
    @Test fun failedImportReturnsParsedConfigAndStillMigratesLegacySelection() = runBlocking {
        val h = fixture(); h.memory = h.encode(h.config()); h.lastUsed = "legacy"; h.failureAt = "replace"
        val loaded = h.storage().load(); assertEquals("legacy", loaded.modelEntries.single().id)
        assertEquals("p/model", h.lastUsed); assertTrue(h.rows.instances.isEmpty())
    }
    @Test fun successfulImportCanonicalizesEntryGroupAndLoopIds() = runBlocking {
        val h = fixture(); h.memory = h.encode(h.config()); h.lastUsed = "legacy"
        val loaded = h.storage().load()
        assertEquals("p/model", loaded.modelEntries.single().id)
        assertEquals(listOf("p/model"), loaded.modelGroups.single().memberEntryIds)
        assertEquals(listOf("p/model"), loaded.agentLoopModelEntryIds); assertEquals("p/model", h.lastUsed)
    }
    @Test fun compositeAndUnknownLastUsedIdsAreNotRewritten() = runBlocking {
        for (id in listOf(null, "p/model", "unknown")) {
            val h = fixture(); h.memory = h.encode(h.config()); h.lastUsed = id; h.storage().load()
            assertEquals(id, h.lastUsed); assertFalse(h.events.contains("migrate"))
        }
    }
    @Test fun successfulSaveWritesDatabaseBeforeMirrorAndThenClearsMarker() = runBlocking {
        val h = fixture(); h.seed(); val desired = h.config("New")
        h.storage().save(desired)
        assertEquals(listOf("meta", "readMirror", "replace", "commit", "complete"), h.events)
        assertEquals(h.encode(desired), h.disk); assertNull(h.pending())
    }
    @Test fun failedMirrorCommitCannotRestoreStaleDataAfterRestart() = runBlocking {
        val h = fixture(); h.seed(); h.commit = false; h.storage().save(h.config("New"))
        assertNotNull(h.pending()); h.restart(); h.commit = true
        assertEquals("New", h.storage().load().instances.single().label)
        assertEquals("New", h.rows.instances.single().label); assertNull(h.pending())
    }
    @Test fun failedMirrorCommitAfterDeletingLastProviderCannotResurrectIt() = runBlocking {
        val h = fixture(); h.seed(); h.commit = false; h.storage().save(h.config(empty = true)); h.restart(); h.commit = true
        assertTrue(h.storage().load().instances.isEmpty()); assertTrue(h.rows.instances.isEmpty()); assertNull(h.pending())
    }
    @Test fun interruptionAfterDatabaseCommitRepairsMissingMirror() = runBlocking {
        val h = fixture(); h.afterReplace = { throw IllegalStateException("interrupted") }
        assertNotNull(runCatching { h.storage().save(h.config("New")) }.exceptionOrNull())
        h.restart(); assertEquals("New", h.storage().load().instances.single().label); assertNotNull(h.disk)
    }
    @Test fun repeatedFailedWritesRetainTheOriginalDiskBaseline() = runBlocking {
        val h = fixture(); h.seed(); h.commit = false
        h.storage().save(h.config("First")); h.storage().save(h.config("Second")); h.restart(); h.commit = true
        assertEquals("Second", h.storage().load().instances.single().label)
    }
    @Test fun failedMarkerCleanupFollowedByFailedMirrorWriteRetainsLatestDatabase() = runBlocking {
        val h = fixture(); h.seed(); h.failureAt = "complete"; h.storage().save(h.config("First"))
        h.failureAt = null; h.commit = false; h.storage().save(h.config("Second")); h.restart(); h.commit = true
        assertEquals("Second", h.storage().load().instances.single().label)
    }
    @Test fun inMemoryMirrorMatchDoesNotClearMarkerWithoutDurableAcknowledgement() = runBlocking {
        val h = fixture(); h.seed(); h.commit = false; h.storage().save(h.config("New"))
        assertEquals("New", h.storage().load().instances.single().label); assertNotNull(h.pending())
        h.restart(); h.commit = true; assertEquals("New", h.storage().load().instances.single().label)
    }
    @Test fun changedMirrorAfterInterruptedWriteStillImportsTheDistinctDowngradeEdit() = runBlocking {
        val h = fixture(); h.seed(); h.commit = false; h.storage().save(h.config("New")); h.restart()
        h.memory = h.encode(h.config("Downgrade")); h.disk = h.memory; h.commit = true
        assertEquals("Downgrade", h.storage().load().instances.single().label)
    }
    @Test fun failedRepairReturnsDatabaseAndKeepsRecoveryMarker() = runBlocking {
        val h = fixture(); h.seed(); h.commit = false; h.storage().save(h.config("New")); h.restart()
        h.failureAt = "replace"; assertEquals("New", h.storage().load().instances.single().label); assertNotNull(h.pending())
    }
    @Test fun durableMirrorWithPendingMarkerIsAcknowledgedOnNextLoad() = runBlocking {
        val h = fixture(); h.seed(); h.failureAt = "complete"; h.storage().save(h.config("New")); h.restart()
        assertEquals("New", h.storage().load().instances.single().label); assertNull(h.pending()); assertFalse(h.events.contains("replace"))
    }
    @Test fun databaseWriteFailureLeavesMirrorUntouched() = runBlocking {
        val h = fixture(); h.seed(); val disk = h.disk; h.failureAt = "replace"
        assertSame(h.failure, runCatching { h.storage().save(h.config("New")) }.exceptionOrNull())
        assertEquals(disk, h.disk); assertFalse(h.events.contains("commit"))
    }
    @Test fun malformedPendingMarkerFailsWithoutOverwritingEitherStore() = runBlocking {
        val h = fixture(); h.seed(); h.rows = h.rows.copy(meta = h.rows.meta + ProviderConfigMetaEntity(ProviderConfigStorage.PENDING_MIRROR, "bad"))
        assertNotNull(runCatching { h.storage().load() }.exceptionOrNull()); assertFalse(h.events.contains("replace"))
    }
    @Test fun readCancellationPropagatesRatherThanImportingJson() = runBlocking {
        for (stage in listOf("count", "instances", "entries", "groups", "loops", "meta")) {
            val h = fixture(); h.seed(); h.failureAt = stage; h.failure = CancellationException("stop")
            assertSame(h.failure, runCatching { h.storage().load() }.exceptionOrNull()); assertFalse(h.events.contains("replace"))
        }
    }
    @Test fun importCancellationPropagatesInsteadOfReturningUnsavedConfig() = runBlocking {
        val h = fixture(); h.memory = h.encode(h.config()); h.failureAt = "replace"; h.failure = CancellationException("stop")
        assertSame(h.failure, runCatching { h.storage().load() }.exceptionOrNull()); assertFalse(h.events.contains("lastUsed"))
    }
    @Test fun cancelledMirrorWriteAndMarkerCleanupKeepRecoverableState() = runBlocking {
        for (stage in listOf("commit", "complete")) {
            val h = fixture(); h.seed(); h.failureAt = stage; h.failure = CancellationException("stop")
            assertSame(h.failure, runCatching { h.storage().save(h.config("New")) }.exceptionOrNull())
            assertNotNull(h.pending()); h.restart(); assertEquals("New", h.storage().load().instances.single().label)
        }
    }
    @Test fun emptySavedDatabaseWithUnreadableMirrorRemainsEmpty() = runBlocking {
        val h = fixture(); h.storage().save(h.config(empty = true)); h.memory = "invalid"
        assertTrue(h.storage().load().instances.isEmpty()); assertFalse(h.logs.any { it.contains("REFUSING") })
    }
    @Test fun hashUsesStableUtf8Sha256() {
        assertEquals("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", ProviderConfigStorage.hash(""))
        assertEquals("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", ProviderConfigStorage.hash("abc"))
        assertEquals(64, ProviderConfigStorage.hash("日本語 😃\n").length)
    }
    @Test fun interruptionAfterDatabaseCommitCannotRestoreOldMirror() = runBlocking {
        val h = fixture(); h.seed(); h.afterReplace = { throw IllegalStateException("crash") }
        assertNotNull(runCatching { h.storage().save(h.config("New")) }.exceptionOrNull()); h.restart()
        assertEquals("New", h.storage().load().instances.single().label)
    }
    @Test fun acknowledgedCommitAllowsAnExplicitRestoreOfTheOldMirror() = runBlocking {
        val h = fixture(); h.seed(); val old = h.disk; h.storage().save(h.config("New"))
        h.memory = old; h.disk = old
        assertEquals("Original", h.storage().load().instances.single().label)
    }
    @Test fun emptyDatabaseMetadataFailureDoesNotPretendTheStoreIsFresh() = runBlocking {
        val h = fixture(); h.failureAt = "meta"
        assertTrue(runCatching { h.storage().load() }.exceptionOrNull() is IllegalStateException)
        assertFalse(h.events.contains("replace"))
    }
    @Test fun loadingWaitsUntilAnActiveSaveFinishesItsMirror() = runBlocking {
        val h = fixture(); h.seed(); val store = h.storage(); val gate = CompletableDeferred<Unit>()
        h.afterReplace = { gate.await() }
        val save = async(start = CoroutineStart.UNDISPATCHED) { store.save(h.config("New")) }
        val before = h.events.toList()
        val load = async(start = CoroutineStart.UNDISPATCHED) { store.load() }
        assertEquals(before, h.events); assertFalse(load.isCompleted)
        gate.complete(Unit); save.await(); assertEquals("New", load.await().instances.single().label)
    }
    @Test fun concurrentSavesDoNotInterleaveDatabaseAndMirrorCommits() = runBlocking {
        val h = fixture(); h.seed(); val store = h.storage(); val gate = CompletableDeferred<Unit>()
        h.afterReplace = { gate.await() }
        val first = async(start = CoroutineStart.UNDISPATCHED) { store.save(h.config("First")) }
        val second = async(start = CoroutineStart.UNDISPATCHED) { store.save(h.config("Second")) }
        assertEquals(1, h.events.count { it == "replace" }); gate.complete(Unit); first.await(); second.await()
        assertEquals("Second", h.rows.instances.single().label); assertEquals(h.encode(h.config("Second")), h.disk)
    }
    @Test fun cancellingAMutexWaitDoesNotReadOrWriteStores() = runBlocking {
        val h = fixture(); h.seed(); val store = h.storage(); val gate = CompletableDeferred<Unit>()
        h.afterReplace = { gate.await() }
        val save = async(start = CoroutineStart.UNDISPATCHED) { store.save(h.config("New")) }
        val before = h.events.toList()
        val load = async(start = CoroutineStart.UNDISPATCHED) { store.load() }; load.cancel(); load.join()
        assertEquals(before, h.events); gate.complete(Unit); save.await(); Unit
    }
    @Test fun cancellationAfterDatabaseWriteReleasesAccessForRecovery() = runBlocking {
        val h = fixture(); h.seed(); val store = h.storage(); val gate = CompletableDeferred<Unit>()
        h.afterReplace = { gate.await() }
        val save = async(start = CoroutineStart.UNDISPATCHED) { store.save(h.config("New")) }
        save.cancel(); save.join(); h.restart()
        assertEquals("New", store.load().instances.single().label)
    }

}
