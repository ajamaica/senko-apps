package com.usesenko.app.publish

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.assertNull
import org.junit.Test

class PublishConsentCoordinatorTest {
    private fun request(key: String = "deploy\nchat\n/var/senko/workspace/trip\n") = PublishConsentRequest(
        PublishConsentRequest.Kind.PUBLISH, "Trip", "/var/senko/workspace/trip", null, 5, 112, false, key,
    )

    private suspend fun PublishConsentCoordinator.shown(): PublishConsentRequest =
        withTimeout(5_000) { pending.first { it != null }!! }

    @Test fun nobodyThereIsNeedsUserAtOnceAndShowsNothing() = runBlocking {
        val coordinator = PublishConsentCoordinator(canShow = { false })
        assertEquals(PublishConsentAnswer.NEEDS_USER, withTimeout(1_000) { coordinator.ask(request()) })
        assertNull(coordinator.pending.value)
    }

    @Test fun aTapAnswersAndClearsTheSheet() = runBlocking {
        val coordinator = PublishConsentCoordinator(canShow = { true })
        for ((accepted, answer) in listOf(true to PublishConsentAnswer.ACCEPTED, false to PublishConsentAnswer.CANCELLED)) {
            val asking = async(Dispatchers.Default) { coordinator.ask(request()) }
            coordinator.respond(coordinator.shown().id, accepted)
            assertEquals(answer, withTimeout(5_000) { asking.await() })
            assertNull(coordinator.pending.value)
        }
    }

    @Test fun aSheetThatGoesAwayIsCancel() = runBlocking {
        val coordinator = PublishConsentCoordinator(canShow = { true })
        val asking = async(Dispatchers.Default) { coordinator.ask(request()) }
        coordinator.shown()
        coordinator.dismissShown()
        assertEquals(PublishConsentAnswer.CANCELLED, withTimeout(5_000) { asking.await() })
        assertNull(coordinator.pending.value)
    }

    @Test fun aSheetNobodyAnswersIsNeedsUserNotAHang() = runBlocking {
        val coordinator = PublishConsentCoordinator(canShow = { true }, timeoutMs = 50)
        assertEquals(PublishConsentAnswer.NEEDS_USER, withTimeout(5_000) { coordinator.ask(request()) })
        assertNull(coordinator.pending.value)
    }

    @Test fun toolsThatCanTapAreToldWhileAndOnlyWhileASheetWaits() = runBlocking {
        val coordinator = PublishConsentCoordinator(canShow = { true })
        assertFalse(PublishSheetPending.active)
        val first = async(Dispatchers.Default) { coordinator.ask(request("a")) }
        val shown = coordinator.shown()
        assertTrue(PublishSheetPending.active)
        // A second question queued behind the first keeps the tools off between the two sheets.
        val second = async(Dispatchers.Default) { coordinator.ask(request("b")) }
        Thread.sleep(100)
        coordinator.respond(shown.id, true)
        first.await()
        assertTrue(PublishSheetPending.active)
        val next = withTimeout(5_000) { coordinator.pending.first { it?.key == "b" }!! }
        coordinator.dismissShown()
        assertEquals(PublishConsentAnswer.CANCELLED, withTimeout(5_000) { second.await() })
        assertEquals("b", next.key)
        assertFalse(PublishSheetPending.active)

        // Nobody there: no sheet, so nothing to protect.
        PublishConsentCoordinator(canShow = { false }).ask(request())
        assertFalse(PublishSheetPending.active)
    }

    @Test fun twoAsksForOneFolderShareOneSheetAndOneAnswer() = runBlocking {
        val coordinator = PublishConsentCoordinator(canShow = { true })
        val first = async(Dispatchers.Default) { coordinator.ask(request()) }
        val shown = coordinator.shown()
        val second = async(Dispatchers.Default) { coordinator.ask(request()) }
        Thread.sleep(100)
        assertEquals(shown.id, coordinator.pending.value!!.id)
        coordinator.respond(shown.id, true)
        assertEquals(listOf(PublishConsentAnswer.ACCEPTED, PublishConsentAnswer.ACCEPTED), withTimeout(5_000) { listOf(first.await(), second.await()) })
        assertNull(coordinator.pending.value)
    }

    @Test fun differentQuestionsTakeTurnsAndALateTapCannotAnswerTheNextOne() = runBlocking {
        val coordinator = PublishConsentCoordinator(canShow = { true })
        val first = async(Dispatchers.Default) { coordinator.ask(request("a")) }
        val firstShown = coordinator.shown()
        val second = async(Dispatchers.Default) { coordinator.ask(request("b")) }
        Thread.sleep(100)
        assertEquals("a", coordinator.pending.value!!.key)
        coordinator.respond(firstShown.id, false)
        assertEquals(PublishConsentAnswer.CANCELLED, withTimeout(5_000) { first.await() })

        // Nothing is on screen for a moment: the first sheet goes before the second comes.
        Thread.sleep(150)
        assertNull(coordinator.pending.value)
        val secondShown = withTimeout(5_000) { coordinator.pending.first { it?.key == "b" }!! }
        coordinator.respond(firstShown.id, true)
        Thread.sleep(50)
        assertEquals(secondShown.id, coordinator.pending.value!!.id)
        coordinator.respond(secondShown.id, true)
        assertEquals(PublishConsentAnswer.ACCEPTED, withTimeout(5_000) { second.await() })
    }

    @Test fun aStoppedCommandTakesItsSheetDown() = runBlocking {
        val coordinator = PublishConsentCoordinator(canShow = { true })
        val asking = async(Dispatchers.Default) { coordinator.ask(request()) }
        coordinator.shown()
        asking.cancelAndJoin()
        assertNull(coordinator.pending.value)
        // And the next ask for the same folder gets a sheet of its own.
        val again = async(Dispatchers.Default) { coordinator.ask(request()) }
        coordinator.respond(coordinator.shown().id, true)
        assertEquals(PublishConsentAnswer.ACCEPTED, withTimeout(5_000) { again.await() })
    }
}
