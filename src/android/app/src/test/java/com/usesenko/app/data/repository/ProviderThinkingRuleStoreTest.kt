package com.usesenko.app.data.repository

import com.usesenko.app.backup.BackupThinkingRuleRecord
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Test

class ProviderThinkingRuleStoreTest {
    private fun fixture()=ThinkingRuleStoreFixture().also {it.seed()}
    private suspend fun failure(action:suspend ()->Unit):Throwable?=try {action();null}catch(t:Throwable){t}

    @Test fun generatedIdentityAndInsertPositionArePersisted() = runBlocking {
        val h=fixture();assertEquals("generated",h.store.save("p",h.rule(),null))
        assertEquals(listOf("generated","a","b","c"),h.ordered().map {it.id})
        assertEquals(listOf("Edited","a","b","c"),h.cache["p"]!!.map {it.label})
    }
    @Test fun concurrentSavesCannotReadTheSamePreEditSnapshot() = runBlocking {
        val h=fixture();val gate=CompletableDeferred<Unit>();h.onRead={gate.await()}
        val first=async(start=CoroutineStart.UNDISPATCHED){h.store.save("p",h.rule("First"),"first")}
        val second=async(start=CoroutineStart.UNDISPATCHED){h.store.save("p",h.rule("Second"),"second")}
        assertEquals(listOf("read:p"),h.events.toList());gate.complete(Unit);first.await();second.await()
        assertEquals(listOf("second","first","a","b","c"),h.ordered().map {it.id})
        assertEquals(listOf("Second","First","a","b","c"),h.cache["p"]!!.map {it.label})
    }
    @Test fun editWaitsForWarmAndThenPublishesTheNewerSnapshot() = runBlocking {
        val h=fixture();val gate=CompletableDeferred<Unit>();h.onAll={gate.await()}
        val warm=async(start=CoroutineStart.UNDISPATCHED){h.store.warm()}
        val edit=async(start=CoroutineStart.UNDISPATCHED){h.store.save("p",h.rule("Edited"),"a")}
        assertEquals(listOf("all"),h.events.toList());gate.complete(Unit);warm.await();edit.await()
        assertEquals("Edited",h.cache["p"]!!.first().label);assertEquals("foreign",h.cache["q"]!!.single().label)
    }
    @Test fun warmWaitsForAWriteAndItsCachePublication() = runBlocking {
        val h=fixture();val gate=CompletableDeferred<Unit>();h.afterReplace={gate.await()}
        val edit=async(start=CoroutineStart.UNDISPATCHED){h.store.save("p",h.rule("Edited"),"a")}
        val warm=async(start=CoroutineStart.UNDISPATCHED){h.store.warm()}
        assertEquals(listOf("read:p","replace:p"),h.events.toList());gate.complete(Unit);edit.await();warm.await()
        assertEquals(listOf("read:p","replace:p","publish:p","all","publishAll"),h.events.toList())
        assertEquals("Edited",h.cache["p"]!!.first().label)
    }
    @Test fun providerRemovalSharesTheMutationLockAndCannotLeaveAStaleCache() = runBlocking {
        val h=fixture();val gate=CompletableDeferred<Unit>();h.onRead={gate.await()}
        val edit=async(start=CoroutineStart.UNDISPATCHED){h.store.save("p",h.rule(),"a")}
        val remove=async(start=CoroutineStart.UNDISPATCHED){h.store.removeProvider("p")}
        assertEquals(listOf("read:p"),h.events.toList());gate.complete(Unit);edit.await();remove.await()
        assertTrue(h.ordered().isEmpty());assertTrue(h.cache["p"]!!.isEmpty());assertTrue(h.rows.containsKey("foreign"))
    }
    @Test fun restoreAndEditorWritesAreSerializedThroughCacheWarm() = runBlocking {
        val h=fixture();val gate=CompletableDeferred<Unit>();h.onAll={gate.await()}
        val restore=async(start=CoroutineStart.UNDISPATCHED){h.store.restore(listOf(BackupThinkingRuleRecord("restored","p",sortOrder=8,label="Restored")))}
        val edit=async(start=CoroutineStart.UNDISPATCHED){h.store.save("p",h.rule("Edited"),"a")}
        assertEquals(listOf("all"),h.events.toList());gate.complete(Unit);assertEquals(1 to 0,restore.await());edit.await()
        assertEquals(listOf("a","b","c","restored"),h.ordered().map {it.id})
        assertEquals(listOf("Edited","b","c","Restored"),h.cache["p"]!!.map {it.label})
    }
    @Test fun settingsReadWaitsForAnInProgressWrite() = runBlocking {
        val h=fixture();val gate=CompletableDeferred<Unit>();h.afterReplace={gate.await()}
        val edit=async(start=CoroutineStart.UNDISPATCHED){h.store.save("p",h.rule("Edited"),"a")}
        val read=async(start=CoroutineStart.UNDISPATCHED){h.store.settings("p")}
        assertEquals(1,h.events.count {it=="read:p"});gate.complete(Unit);edit.await()
        assertEquals("Edited",read.await().first().label)
    }
    @Test fun cancellationWhileWaitingPerformsNoReadAndDoesNotPoisonTheLock() = runBlocking {
        val h=fixture();val gate=CompletableDeferred<Unit>();h.onRead={gate.await()}
        val edit=async(start=CoroutineStart.UNDISPATCHED){h.store.save("p",h.rule(),"a")}
        val read=async(start=CoroutineStart.UNDISPATCHED){h.store.rules("p")};read.cancel();read.join()
        assertEquals(listOf("read:p"),h.events.toList());gate.complete(Unit);edit.await()
        assertEquals(3,h.store.settings("p").size)
    }
    @Test fun cancelledDatabaseWritePropagatesAndDoesNotPublish() = runBlocking {
        val h=fixture();h.store.warm();val before=h.cache.toMap();val rows=h.rows.toMap()
        h.failureAt="replace:p";h.failure=CancellationException("cancelled")
        assertSame(h.failure,failure {h.store.save("p",h.rule(),"a")})
        assertEquals(before,h.cache);assertEquals(rows,h.rows)
        h.failureAt=null;h.store.save("p",h.rule(),"a");assertEquals("Edited",h.cache["p"]!!.first().label)
    }
    @Test fun ordinaryFailedReplacementKeepsExistingRowsAndCache() = runBlocking {
        val h=fixture();h.store.warm();val before=h.cache.toMap();val rows=h.rows.toMap();h.failureAt="replace:p"
        assertSame(h.failure,failure {h.store.reorder("p",listOf("c"))});assertEquals(before,h.cache);assertEquals(rows,h.rows)
    }
    @Test fun cancelledWarmDropAndRestoreDoNotReportSuccess() = runBlocking {
        val actions:List<Pair<String,suspend (ThinkingRuleStoreFixture)->Unit>> = listOf(
            "all" to {it.store.warm()},"drop:p" to {it.store.removeProvider("p")},
            "upsert:new" to {it.store.restore(listOf(BackupThinkingRuleRecord("new","p")))})
        for((at,action) in actions){val h=fixture();h.failureAt=at;h.failure=CancellationException("cancelled")
            assertSame(at,h.failure,failure {action(h)});assertTrue(h.cache.isEmpty())}
    }
    @Test fun failedGlobalOwnershipReadRejectsInsertBeforeWriting() = runBlocking {
        val h=fixture();val before=h.rows.toMap();h.failureAt="all"
        assertSame(h.failure,failure {h.store.save("p",h.rule(),"new")});assertEquals(before,h.rows)
    }
    @Test fun emptyRestoreDoesNotReadOrPublish() = runBlocking {
        val h=fixture();assertEquals(0 to 0,h.store.restore(emptyList()));assertTrue(h.events.isEmpty())
    }
    @Test fun restoreRetainsSequentialFailureSemanticsAndReleasesTheLock() = runBlocking {
        val h=fixture();h.failureAt="upsert:second"
        assertSame(h.failure,failure {h.store.restore(listOf(BackupThinkingRuleRecord("first","p"),BackupThinkingRuleRecord("second","p")))})
        assertTrue(h.rows.containsKey("first"));assertFalse(h.rows.containsKey("second"))
        h.failureAt=null;h.store.warm();assertTrue(h.cache["p"]!!.size==4)
    }
}
