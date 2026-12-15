package com.usesenko.app.ui.settings

import com.usesenko.app.data.model.ModelGroup
import com.usesenko.app.data.model.RoutingStrategy
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.data.repository.ProviderRepositoryLoadGuardTest
import org.junit.Assert.*
import org.junit.Test

class ModelGroupSettingsTest {
    @Test fun editsReadLatestAndOrderKeepsConcurrentMembers() {
        var current: ModelGroup? = ModelGroup(id = "g", name = "remote", memberEntryIds = mutableListOf("a", "b", "new"), strategy = RoutingStrategy.loadBalance)
        var writes = 0
        assertTrue(editModelGroup("g", ModelGroupEdit.Order(listOf("b", "gone", "b", "a")), { current }, { current = it; writes++ }))
        assertEquals(listOf("b", "a", "new"), current?.memberEntryIds)
        assertEquals("remote", current?.name)
        assertEquals(RoutingStrategy.loadBalance, current?.strategy)
        assertEquals(1, writes)
        editModelGroup("g", ModelGroupEdit.Remove(setOf("a")), { current }, { current = it })
        assertEquals(listOf("b", "new"), current?.memberEntryIds)
    }
    @Test fun missingAndManagedNeverWrite() {
        for (group in listOf(null, ModelGroup(id = "senko-managed-test", name = "managed"))) {
            assertFalse(editModelGroup(group?.id ?: "missing", ModelGroupEdit.Name("new"), { group }, { fail("guard must reject") }))
        }
    }
    @Test fun contextLegacyAndUnlimitedRoundTripAndNoThinkingClamp() {
        assertEquals(3, GroupContext.index(350_000))
        assertEquals("350K", GroupContext.label(350_000, "Unlimited"))
        assertEquals(6, GroupContext.index(null))
        assertEquals(Int.MAX_VALUE, GroupContext.value(5.6f))
        assertEquals(32_000, GroupContext.value(-4f))
        assertEquals(Int.MAX_VALUE, GroupContext.value(99f))
        assertEquals("1M", GroupContext.label(1_000_000, "Unlimited"))
        assertEquals("1500K", GroupContext.label(1_500_000, "Unlimited"))
        var current: ModelGroup? = ModelGroup(id = "g", name = "g", contextLimitTokens = 350_000)
        fun edit(event: ModelGroupEdit) { editModelGroup("g", event, { current }, { current = it }) }
        edit(ModelGroupEdit.ContextEnabled(false))
        assertNull(current?.contextLimitTokens)
        assertEquals(350_000, current?.lastContextLimitTokens)
        edit(ModelGroupEdit.ContextEnabled(true))
        assertEquals(350_000, current?.contextLimitTokens)
        edit(ModelGroupEdit.ContextValue(Int.MAX_VALUE))
        edit(ModelGroupEdit.ContextEnabled(false))
        edit(ModelGroupEdit.ContextEnabled(true))
        assertEquals(Int.MAX_VALUE, current?.contextLimitTokens)
        edit(ModelGroupEdit.Thinking(ThinkingLevel.ULTRA))
        edit(ModelGroupEdit.Remove(setOf("stale")))
        assertEquals(ThinkingLevel.ULTRA, current?.defaultThinkingLevel)
        assertEquals(ThinkingLevel.entries.filter { it != ThinkingLevel.OFF }, thinkingChoiceRows(ThinkingLevel.ULTRA))
    }
    @Test fun firstContextEnableUpdatesBothNativeContextFields() {
        var group: ModelGroup? = ModelGroup(id = "g", name = "g")
        assertTrue(editModelGroup("g", ModelGroupEdit.ContextEnabled(true), { group }, { group = it }))
        assertEquals(128_000, group?.contextLimitTokens)
        assertEquals(128_000, group?.lastContextLimitTokens)
    }

    @Test fun theFirstGroupOfAnEmptyConfigurationBecomesTheNewChatDefault() {
        val h = ProviderRepositoryLoadGuardTest.Fixture(false).also { it.storage.seed(it.storage.config(empty = true)) }
        h.repository.ensureConfigLoaded()
        val first = createModelGroup(h.repository, "First")
        assertEquals(first.id, h.repository.defaultPrimaryGroupId)
        val second = createModelGroup(h.repository, "Second")
        assertEquals(first.id, h.repository.defaultPrimaryGroupId)
        assertEquals(listOf(first.id, second.id), h.repository.config.value.modelGroups.map { it.id })
    }

    @Test fun aNewGroupBesideAnotherLeavesTheDefaultAlone() {
        val h = ProviderRepositoryLoadGuardTest.Fixture(false).also {
            it.storage.seed(it.storage.config().copy(defaultPrimaryGroupId = null))
        }
        h.repository.ensureConfigLoaded()
        createModelGroup(h.repository, "Another")
        assertNull(h.repository.defaultPrimaryGroupId)
    }

    @Test fun aDragIsShownAsItMovesAndWrittenOnceOnRelease() {
        val order = DragOrder()
        val saved = listOf("a", "b", "c")
        order.move(saved, "a", "b")
        order.move(saved, "a", "c")
        assertEquals(listOf("b", "c", "a"), order.shown(saved))
        assertEquals(listOf("b", "c", "a"), order.release())
        assertEquals(saved, order.shown(saved))
        assertNull(order.release())
    }

    @Test fun aRowLetGoWhereItBeganWritesNothing() {
        val order = DragOrder()
        val saved = listOf("a", "b", "c")
        order.move(saved, "a", "b")
        order.move(saved, "a", "b")
        assertEquals(saved, order.shown(saved))
        assertNull(order.release())
    }

    @Test fun aRowThatIsGoneMovesNothing() {
        val order = DragOrder()
        order.move(listOf("a", "b"), "a", "gone")
        assertEquals(listOf("a", "b"), order.shown(listOf("a", "b")))
        assertNull(order.release())
    }

    @Test fun theContextSliderShowsEachStopItPassesAndWritesOnceWhenLetGo() {
        val slider = ContextSliderDrag()
        val writes = mutableListOf<Int>()
        assertEquals(3, slider.shownIndex(saved = 3))
        for (raw in listOf(3.4f, 4.2f, 4.9f, 5.1f)) slider.drag(raw)
        assertEquals(5, slider.shownIndex(saved = 3))
        assertTrue("nothing is written while the thumb is held", writes.isEmpty())
        slider.finish(savedIndex = 3) { writes += it }
        assertEquals(listOf(1_000_000), writes)
        assertEquals(3, slider.shownIndex(saved = 3))
    }

    @Test fun theContextSliderLetGoOnTheSavedStopWritesNothing() {
        val slider = ContextSliderDrag()
        val writes = mutableListOf<Int>()
        slider.drag(4.1f)
        slider.drag(2.8f)
        slider.finish(savedIndex = 3) { writes += it }
        assertTrue(writes.isEmpty())
    }

    @Test fun anActionThatLeavesThePageRunsOnceHoweverOftenItIsTapped() {
        val once = OnceAction()
        var runs = 0
        repeat(3) { once.run { runs++ } }
        assertEquals(1, runs)
    }

    @Test fun aDragEndedWhileThePageIsNotStartedIsDiscarded() {
        val order = DragOrder()
        val saved = listOf("a", "b", "c")
        val writes = mutableListOf<List<String>>()
        order.move(saved, "a", "c")
        order.releaseTo(pageStarted = false) { writes += it }
        assertTrue(writes.isEmpty())
        assertEquals("the list shows the stored order again", saved, order.shown(saved))
        order.move(saved, "a", "c")
        order.releaseTo(pageStarted = true) { writes += it }
        assertEquals(listOf(listOf("b", "c", "a")), writes)
    }
}
