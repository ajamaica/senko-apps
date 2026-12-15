package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*
import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.Executors

class ProviderRepositoryOrderingTest {
    private fun fixture(load: Boolean = true): ProviderRepositoryLoadGuardTest.Fixture {
        val h=ProviderRepositoryLoadGuardTest.Fixture(false)
        val providers=mutableListOf("a","b","c").map { ProviderInstance(it,it,ProviderType.openAI,ProviderCredential.apiKey,createdAt=0) }.toMutableList()
        val entries=providers.map { ModelEntry(it.id,LLMModel("m","Model","Vendor"),uuid="${it.id}/m") }.toMutableList()
        val groups=providers.map { ModelGroup("g-${it.id}",it.id,mutableListOf("${it.id}/m")) }.toMutableList()
        h.storage.seed(ProviderConfig(instances=providers,modelEntries=entries,modelGroups=groups,
            agentLoopModelEntryIds=mutableListOf("a/m","b/m"),agentLoopGroupIds=mutableListOf("g-a","g-b")))
        if(load) assertTrue(h.repository.ensureConfigLoaded())
        h.storage.events.clear();h.effects.clear();return h
    }
    private fun pins(r: ProviderRepository, groups: Boolean) = if(groups)r.config.value.agentLoopGroupIds else r.config.value.agentLoopModelEntryIds
    private fun set(r: ProviderRepository,groups:Boolean,ids:List<String>) { if(groups)r.setAgentLoopGroupIds(ids) else r.setAgentLoopEntryIds(ids) }
    private fun add(r: ProviderRepository,groups:Boolean,id:String) { if(groups)r.addAgentLoopGroup(id) else r.addAgentLoopEntry(id) }
    private fun remove(r: ProviderRepository,groups:Boolean,id:String) { if(groups)r.removeAgentLoopGroup(id) else r.removeAgentLoopEntry(id) }
    private fun reorder(r: ProviderRepository,groups:Boolean,ids:List<String>) { if(groups)r.reorderAgentLoopGroups(ids) else r.reorderAgentLoopEntries(ids) }

    @Test fun partialProviderAndGroupOrdersPersistAndLeaveOldPublicationIntact() {
        val h=fixture();val r=h.repository;val previous=r.config.value
        r.reorderInstances(listOf("c","missing","c"));r.reorderModelGroups(listOf("g-b","g-a"))
        assertEquals(listOf("c","a","b"),r.config.value.instances.map { it.id })
        assertEquals(listOf("g-b","g-a","g-c"),r.config.value.modelGroups.map { it.id })
        assertEquals(listOf("a","b","c"),previous.instances.map { it.id })
        assertEquals(listOf("g-a","g-b","g-c"),previous.modelGroups.map { it.id })
        assertEquals(listOf("c","a","b"),h.storage.rows.instances.map { it.id })
        assertEquals(2,h.storage.events.count { it=="replace" })
    }
    @Test fun unchangedProviderAndGroupOrdersSkipPersistenceAndPublication() {
        val h=fixture();val r=h.repository;val before=r.config.value
        r.reorderInstances(listOf("a","b","c","unknown"));r.reorderModelGroups(emptyList())
        assertSame(before,r.config.value);assertFalse(h.storage.events.contains("replace"))
    }
    @Test fun coldReorderLoadsBeforeApplyingPartialOrder() {
        val h=fixture(false);h.repository.reorderInstances(listOf("c"))
        assertEquals(listOf("c","a","b"),h.storage.rows.instances.map { it.id })
    }
    @Test fun explicitPinSetsDeduplicateDetachInputAndAlwaysPublish() {
        for(groups in listOf(false,true)) {
            val h=fixture();val r=h.repository;val input=mutableListOf("z","a","z")
            set(r,groups,input);input.clear();assertEquals(listOf("z","a"),pins(r,groups))
            val first=r.config.value;set(r,groups,listOf("z","a"))
            assertNotSame(first,r.config.value);assertEquals(2,h.storage.events.count { it=="replace" })
            assertEquals(2,if(groups)r.config.value.agentLoopModelEntryIds.size else r.config.value.agentLoopGroupIds.size)
        }
    }
    @Test fun pinAddRemoveNoOpsDoNotPersistAndAcceptedEditsPreserveOrder() {
        for(groups in listOf(false,true)) {
            val h=fixture();val r=h.repository;val original=pins(r,groups).toList();val before=r.config.value
            add(r,groups,original.first());remove(r,groups,"missing")
            assertSame(before,r.config.value);assertTrue(h.storage.events.isEmpty())
            add(r,groups,"tail");remove(r,groups,original.first())
            assertEquals(listOf(original.last(),"tail"),pins(r,groups));assertEquals(2,h.storage.events.count { it=="replace" })
        }
    }
    @Test fun stalePinReordersAreRejectedButRepeatedIdsAreAcceptedAndDeduplicated() {
        for(groups in listOf(false,true)) {
            val h=fixture();val r=h.repository;val original=pins(r,groups).toList();val before=r.config.value
            reorder(r,groups,listOf(original.first()));reorder(r,groups,original+"missing")
            assertSame(before,r.config.value);assertTrue(h.storage.events.isEmpty())
            reorder(r,groups,listOf(original.last(),original.last(),original.first()))
            assertEquals(original.reversed(),pins(r,groups));assertEquals(1,h.storage.events.count { it=="replace" })
        }
    }
    @Test fun emptyPinReorderPublishesButEmptyProviderAndGroupOrdersDoNot() {
        val h=fixture();val r=h.repository
        set(r,false,emptyList());val before=r.config.value;reorder(r,false,emptyList())
        assertNotSame(before,r.config.value)
        for(id in listOf("a","b","c"))r.removeInstance(id)
        val empty=r.config.value;h.storage.events.clear()
        r.reorderInstances(listOf("ghost"));r.reorderModelGroups(emptyList())
        assertSame(empty,r.config.value);assertFalse(h.storage.events.contains("replace"))
    }
    @Test fun failedSaveStillPublishesIntendedOrderWithoutChangingPriorSnapshot() {
        val h=fixture();val r=h.repository;val old=r.config.value;h.storage.failureAt="replace"
        r.reorderInstances(listOf("c"));add(r,false,"tail")
        assertEquals(listOf("c","a","b"),r.config.value.instances.map { it.id })
        assertEquals(listOf("a","b","c"),old.instances.map { it.id })
        assertEquals(listOf("a","b","c"),h.storage.rows.instances.map { it.id })
        assertEquals(listOf("a/m","b/m","tail"),r.config.value.agentLoopModelEntryIds)
    }
    @Test fun failedLoadGuardsAllOrderingAndPinEdits() {
        val actions:List<(ProviderRepository)->Unit> = listOf(
            {it.reorderInstances(listOf("a"))},{it.reorderModelGroups(listOf("g-a"))},
            {set(it,false,listOf("x"))},{set(it,true,listOf("x"))},{add(it,false,"x")},{add(it,true,"x")},
            {remove(it,false,"a/m")},{remove(it,true,"g-a")},{reorder(it,false,emptyList())},{reorder(it,true,emptyList())})
        for(action in actions){val h=fixture(false);h.storage.memory="invalid";h.storage.failureAt="count"
            val before=h.storage.rows;action(h.repository);assertEquals(before,h.storage.rows);assertFalse(h.repository.configLoaded.value)
            assertFalse(h.storage.events.contains("replace"));assertTrue(h.effects.isEmpty())}
    }
    @Test fun pinResolutionReflectsPublishedOrderAndProviderEnableChanges() {
        val h=fixture();val r=h.repository
        r.setAgentLoopEntryIds(listOf("b/m"));r.setAgentLoopGroupIds(listOf("g-c","g-a","g-b"))
        assertEquals(listOf("b/m","c/m","a/m"),r.resolvedAgentLoopEntries().map { it.id })
        r.updateInstance(r.instance("c")!!.copy(isEnabled=false))
        assertEquals(listOf("b/m","a/m"),r.resolvedAgentLoopEntries().map { it.id })
        r.reorderAgentLoopGroups(listOf("g-a","g-b","g-c"));r.setAgentLoopEntryIds(emptyList())
        assertEquals(listOf("a/m","b/m"),r.resolvedAgentLoopEntries().map { it.id })
    }
    @Test fun concurrentPinAddsKeepEveryAcceptedEdit() {
        val h=fixture();val r=h.repository;val start=CountDownLatch(1);val pool=Executors.newFixedThreadPool(4)
        try {
            val work=(0 until 24).map { n->pool.submit { check(start.await(5,TimeUnit.SECONDS));r.addAgentLoopEntry("new-$n") } }
            start.countDown();work.forEach { it.get(10,TimeUnit.SECONDS) }
            assertEquals(26,r.config.value.agentLoopModelEntryIds.size)
            assertEquals((0 until 24).map { "new-$it" }.toSet(),r.config.value.agentLoopModelEntryIds.drop(2).toSet())
            assertEquals(24,h.storage.events.count { it=="replace" })
        } finally {pool.shutdownNow()}
    }
}
