package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*
import kotlinx.coroutines.CancellationException
import org.junit.Assert.*
import org.junit.Test

class ProviderConfigStateTest {
    private class Harness {
        val lock = Any()
        var loaded = false
        var value = ProviderConfig()
        var disk = ProviderConfig(instances = mutableListOf(ProviderInstance("p", "Persisted", ProviderType.openAI, ProviderCredential.apiKey)))
        var readFailure: Exception? = null
        var saveFailure: Exception? = null
        var warmFailure: Exception? = null
        var afterRead: (() -> Unit)? = null
        val events = mutableListOf<String>()
        val state = ProviderConfigState(lock, { loaded }, { events += "loaded"; loaded = true }, { value },
            { events += "publish"; value = it }, { events += "read"; readFailure?.let { throw it }; disk.also { afterRead?.invoke() } },
            { events += "save"; saveFailure?.let { throw it }; disk = it; it },
            { events += "warm"; warmFailure?.let { throw it } }, { events += "complete" },
            info = { events += "info" }, error = { _, _ -> events += "error" })
    }
    @Test fun failedLoadLeavesStateUnloadedAndReturnsFalse() {
        val h = Harness(); h.readFailure = IllegalStateException("locked")
        assertFalse(h.state.ensure()); assertFalse(h.loaded); assertTrue(h.value.instances.isEmpty())
        assertEquals(listOf("read", "error"), h.events)
    }
    @Test fun failedLoadCanBeRetriedWithoutCachingPlaceholder() {
        val h = Harness(); h.readFailure = IllegalStateException("locked"); assertFalse(h.state.ensure())
        h.readFailure = null; assertTrue(h.state.ensure()); assertEquals("Persisted", h.value.instances.single().label)
        assertEquals(listOf("read", "error", "read", "publish", "loaded", "warm", "complete"), h.events)
    }
    @Test fun loadedEnsureDoesNotReadOrWarmAgain() {
        val h = Harness(); assertTrue(h.state.ensure()); h.events.clear(); assertTrue(h.state.ensure()); assertTrue(h.events.isEmpty())
    }
    @Test fun saveRejectsUnloadedWorkingCopyWithoutReadingOrPersistingIt() {
        val h = Harness(); val phantom = ProviderConfig(); assertFalse(h.state.save(phantom))
        assertEquals(listOf("error"), h.events); assertEquals("Persisted", h.disk.instances.single().label)
    }
    @Test fun loadedEmptyConfigurationCanBeSaved() {
        val h = Harness(); h.state.ensure(); assertTrue(h.state.save(ProviderConfig()))
        assertTrue(h.disk.instances.isEmpty()); assertTrue(h.value.instances.isEmpty()); assertTrue(h.loaded)
    }
    @Test fun successfulSavePublishesPersistedStateWithNewRevision() {
        val h = Harness(); h.state.ensure(); val intended = h.state.workingCopy(); val revision = intended.revision
        h.events.clear(); assertTrue(h.state.save(intended)); assertNotEquals(revision, h.value.revision)
        assertEquals(listOf("save", "publish"), h.events)
    }
    @Test fun failedPersistenceStillPublishesIntentWithoutAlteringDisk() {
        val h = Harness(); h.state.ensure(); h.saveFailure = IllegalStateException("full")
        assertTrue(h.state.save(ProviderConfig())); assertTrue(h.value.instances.isEmpty()); assertFalse(h.disk.instances.isEmpty())
    }
    @Test fun saveOwnsNestedGroupListsAndTopLevelLists() {
        val h = Harness(); h.state.ensure(); val intended = ProviderConfig(modelGroups = mutableListOf(ModelGroup(id="g",name="G",memberEntryIds=mutableListOf("a"))))
        h.state.save(intended); intended.modelGroups.single().memberEntryIds.clear(); intended.modelGroups.single().name = "Changed"
        intended.modelGroups.clear(); assertEquals(listOf("a"), h.value.modelGroups.single().memberEntryIds); assertEquals("G", h.value.modelGroups.single().name)
    }
    @Test fun workingCopyOwnsNestedListsWithoutChangingRevision() {
        val h = Harness(); h.state.ensure(); h.value.modelGroups += ModelGroup(id="g",name="G",memberEntryIds=mutableListOf("a"))
        val copy = h.state.workingCopy(); copy.modelGroups.single().memberEntryIds.clear(); copy.instances.clear()
        assertEquals(h.value.revision, copy.revision); assertFalse(h.value.instances.isEmpty()); assertEquals(listOf("a"), h.value.modelGroups.single().memberEntryIds)
    }
    @Test fun initialLoadAdoptsBeforeCompletingAndRunningFollowup() {
        val h = Harness(); h.state.initialize { h.events += "followup" }
        assertEquals(listOf("read", "publish", "loaded", "info", "complete", "followup"), h.events)
    }
    @Test fun failedInitialAttemptCompletesAndCanRetryInFollowup() {
        val h = Harness(); h.readFailure = IllegalStateException("locked")
        h.state.initialize { h.events += "followup"; h.readFailure = null; h.state.ensure() }
        assertTrue(h.loaded); assertTrue(h.events.indexOf("complete") < h.events.indexOf("followup"))
    }
    @Test fun delayedInitialTaskDoesNotReloadOrOverwriteAnAlreadyLoadedMutation() {
        val h = Harness(); h.state.ensure(); h.state.save(ProviderConfig()); h.events.clear()
        h.state.initialize { h.events += "followup" }
        assertTrue(h.value.instances.isEmpty()); assertEquals(listOf("complete", "followup"), h.events)
    }
    @Test fun cancellationPropagatesFromEnsureWithoutMarkingLoaded() {
        val h = Harness(); val cancel = CancellationException("stop"); h.readFailure = cancel
        assertSame(cancel, runCatching { h.state.ensure() }.exceptionOrNull()); assertFalse(h.loaded)
    }
    @Test fun initialCancellationCompletesLatchButSkipsFollowup() {
        val h = Harness(); val cancel = CancellationException("stop"); h.readFailure = cancel
        assertSame(cancel, runCatching { h.state.initialize { h.events += "followup" } }.exceptionOrNull())
        assertEquals(listOf("read", "complete"), h.events); assertFalse(h.loaded)
    }
    @Test fun saveCancellationDoesNotPublishUnsavedIntent() {
        val h = Harness(); h.state.ensure(); h.events.clear(); val cancel = CancellationException("stop"); h.saveFailure = cancel
        assertSame(cancel, runCatching { h.state.save(ProviderConfig()) }.exceptionOrNull())
        assertEquals(listOf("save"), h.events); assertFalse(h.value.instances.isEmpty())
    }
    @Test fun warmingFailureStillCompletesLoadedNotification() {
        val h = Harness(); val failure = IllegalStateException("warm"); h.warmFailure = failure
        assertSame(failure, runCatching { h.state.ensure() }.exceptionOrNull()); assertTrue(h.loaded); assertEquals("complete",h.events.last())
    }
    @Test fun preferenceTouchKeepsUnloadedStateAndOnlyChangesRevision() {
        val h = Harness(); val previous = h.value.revision; h.state.touch()
        assertFalse(h.loaded); assertNotEquals(previous, h.value.revision); assertEquals(listOf("publish"),h.events)
    }
    @Test fun concurrentEnsureAndInitializeReadAndAdoptOnce() {
        val h = Harness(); val entered = java.util.concurrent.CountDownLatch(1); val release = java.util.concurrent.CountDownLatch(1)
        h.afterRead = { entered.countDown(); check(release.await(5, java.util.concurrent.TimeUnit.SECONDS)) }
        val pool = java.util.concurrent.Executors.newFixedThreadPool(2)
        try {
            val first = pool.submit { h.state.initialize {} }; assertTrue(entered.await(5, java.util.concurrent.TimeUnit.SECONDS))
            val second = pool.submit<Boolean> { h.state.ensure() }; release.countDown()
            first.get(5, java.util.concurrent.TimeUnit.SECONDS); assertTrue(second.get(5, java.util.concurrent.TimeUnit.SECONDS))
            assertEquals(1,h.events.count { it == "read" }); assertEquals(1,h.events.count { it == "loaded" })
        } finally { release.countDown(); pool.shutdownNow() }
    }
}
