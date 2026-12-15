package com.usesenko.app.ui.chat.blocks.agenda

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.advanceUntilIdle
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import com.usesenko.app.ui.chat.blocks.checklist.StringStore
import java.time.ZoneOffset

/** One persisted string in memory; a new store over the same instance is the app after process death. */
private class MemoryString : StringStore {
    var value: String? = null
    override fun read() = value
    override fun write(value: String) { this.value = value }
}

@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class AgendaCardModelTest {
    private val zone = ZoneOffset.UTC
    private val event = AgendaEvent(null, "Lunch", 1_790_000_000_000L, null, false, "Cafe", null, null)

    @Test fun successMarksAddedKeepsIdAndSendsDisplayedEventArgs() = runTest {
        val model = AgendaAddModel()
        var seen: Pair<String, List<String>>? = null
        model.add(event, zone) { cmd, args -> seen = cmd to args; 0 to """{"id":"42"}""" }
        assertTrue(model.added)
        assertEquals("42", model.addedId)
        assertFalse(model.adding)
        assertEquals("android-calendar" to AgendaBlock.createArgs(event, zone), seen)
    }

    @Test fun outputWithoutIdStillCountsAsAdded() = runTest {
        val model = AgendaAddModel()
        model.add(event, zone) { _, _ -> 0 to "ok" }
        assertTrue(model.added)
        assertNull(model.addedId)
    }

    @Test fun failureStaysDraftAndCanRetry() = runTest {
        val model = AgendaAddModel()
        model.add(event, zone) { _, _ -> null }
        assertFalse(model.added)
        assertFalse(model.adding)
        model.add(event, zone) { _, _ -> 0 to """{"id":7}""" }
        assertTrue(model.added)
        assertEquals("7", model.addedId)
    }

    @Test fun secondTapWhileRunningDoesNotRunAgain() = runTest {
        val model = AgendaAddModel()
        val gate = CompletableDeferred<Unit>()
        var calls = 0
        val run: suspend (String, List<String>) -> Pair<Int, String>? = { _, _ -> calls++; gate.await(); 0 to """{"id":"1"}""" }
        val first = launch { model.add(event, zone, run) }
        advanceUntilIdle()
        assertTrue(model.adding)
        model.add(event, zone, run)
        gate.complete(Unit)
        first.join()
        assertEquals(1, calls)
        assertTrue(model.added)
    }

    @Test fun noRunAfterAdded() = runTest {
        val model = AgendaAddModel(added = true, addedId = "9")
        var calls = 0
        model.add(event, zone) { _, _ -> calls++; 0 to "" }
        assertEquals(0, calls)
        assertEquals("9", model.addedId)
    }

    @Test fun eventIdMustBePositiveNumber() {
        assertEquals(42L, AgendaIntents.eventId("42"))
        assertNull(AgendaIntents.eventId(null))
        assertNull(AgendaIntents.eventId("abc"))
        assertNull(AgendaIntents.eventId("0"))
        assertNull(AgendaIntents.eventId("-3"))
    }
}

@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class AgendaAddModelsTest {
    private val zone = ZoneOffset.UTC
    private val event = AgendaEvent(null, "Lunch", 1_790_000_000_000L, null, false, null, null, null)
    private val backing = MemoryString()
    private val store = JsonAgendaAddedStore(backing)

    @Test fun addedStateSurvivesANewRegistryAndStore() = runTest {
        val registry = AgendaAddModels(this)
        registry.add(AgendaAddModels.key("m1", "A"), "A", event, zone, store) { _, _ -> 0 to """{"id":"5"}""" }.join()
        // Process death: new registry, new store over the same preferences, new message id.
        val reopened = AgendaAddModels(this).model(AgendaAddModels.key("m2", "A"), "A", JsonAgendaAddedStore(backing))
        assertTrue(reopened.added)
        assertEquals("5", reopened.addedId)
    }

    @Test fun failedAddIsNotPersistedAndBodiesAreIndependent() = runTest {
        val registry = AgendaAddModels(this)
        registry.add(AgendaAddModels.key("m1", "A"), "A", event, zone, store) { _, _ -> 0 to "ok" }.join()
        registry.add(AgendaAddModels.key("m1", "B"), "B", event, zone, store) { _, _ -> null }.join()
        val fresh = AgendaAddModels(this)
        val a = fresh.model(AgendaAddModels.key(null, "A"), "A", JsonAgendaAddedStore(backing))
        assertTrue(a.added)
        assertNull(a.addedId)
        assertFalse(fresh.model(AgendaAddModels.key(null, "B"), "B", JsonAgendaAddedStore(backing)).added)
        assertFalse(fresh.model(AgendaAddModels.key(null, "C"), "C", JsonAgendaAddedStore(backing)).added)
    }

    @Test fun addedStoreKeepsAtMostMaxBlocksDroppingTheOldest() {
        for (i in 0..JsonAgendaAddedStore.MAX_BLOCKS) store.setAdded("body $i", "$i")
        assertNull(store.added("body 0"))
        assertEquals(AgendaAddedRecord("1"), store.added("body 1"))
        assertEquals(AgendaAddedRecord("${JsonAgendaAddedStore.MAX_BLOCKS}"), store.added("body ${JsonAgendaAddedStore.MAX_BLOCKS}"))
    }

    @Test fun inFlightAddSurvivesTheCardAndTheSameModelIsReturned() = runTest {
        val registry = AgendaAddModels(this)
        val key = AgendaAddModels.key("m1", "body")
        val gate = CompletableDeferred<Unit>()
        var calls = 0
        val run: suspend (String, List<String>) -> Pair<Int, String>? = { _, _ -> calls++; gate.await(); 0 to """{"id":"5"}""" }
        // The card (caller) starts Add and is then disposed; the registry scope owns the work.
        val card = launch { registry.add(key, "body", event, zone, store, run) }
        advanceUntilIdle()
        card.cancel()
        val recreated = registry.model(key, "body", store)
        assertTrue(recreated.adding)
        assertFalse(recreated.added)
        gate.complete(Unit)
        advanceUntilIdle()
        assertTrue(recreated.added)
        assertEquals("5", recreated.addedId)
        registry.add(key, "body", event, zone, store, run).join()
        assertEquals(1, calls)
    }

    @Test fun keysSeparateMessagesAndBodies() {
        assertTrue(AgendaAddModels.key("m1", "a") != AgendaAddModels.key("m2", "a"))
        assertTrue(AgendaAddModels.key("m1", "a") != AgendaAddModels.key("m1", "b"))
    }

    @Test fun evictsOldestIdleModelBeyondLimit() = runTest {
        val registry = AgendaAddModels(this, max = 2)
        val first = registry.model("a", "a", store)
        registry.model("b", "b", store); registry.model("c", "c", store)
        assertTrue(first !== registry.model("a", "a", store))
    }
}
