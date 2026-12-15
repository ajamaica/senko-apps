package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*
import org.junit.Assert.*
import org.junit.Test

class ProviderOrderingTest {
    private data class Record(val id: String, val value: Int)
    private fun order(current: List<Record>, vararg ids: String) = ProviderConfigOrder.reorder(current, ids.toList()) { it.id }
    private fun provider(id: String = "p", enabled: Boolean = true) =
        ProviderInstance(id, id, ProviderType.openAI, ProviderCredential.apiKey, enabled, 0)
    private fun entry(id: String, owner: String = "p", hidden: Boolean = false) =
        ModelEntry(owner, LLMModel(id, id, "Vendor"), uuid = id, isHidden = hidden)

    @Test fun explicitDuplicateIdsChooseLastRecordAndUnmentionedChooseFirst() {
        val a1=Record("a",1);val a2=Record("a",2);val b1=Record("b",1);val b2=Record("b",2)
        val original=listOf(a1,b1,a2,b2)
        assertEquals(listOf(a2,b1),order(original,"unknown","a","a"))
        assertEquals(listOf(b2,a1),order(original,"b"))
        assertEquals(listOf(a1,b1),order(original))
        assertEquals(listOf(a1,b1,a2,b2),original)
    }
    @Test fun unchangedAndEmptyOrdersReturnNullWithoutPublishing() {
        val original=listOf(Record("a",1),Record("b",2))
        assertNull(order(original,"a","b","b","unknown"))
        assertNull(order(original));assertNull(order(emptyList(),"missing"))
    }
    @Test fun changedOrderRetainsRecordIdentityAndDetachesList() {
        val a=Record("a",1);val b=Record("b",2);val original=mutableListOf(a,b)
        val result=order(original,"b")!!
        original.clear();assertSame(b,result[0]);assertSame(a,result[1])
    }
    @Test fun orderingVisitsIdsLinearlyForLargePartialRequests() {
        val records=(0 until 1000).map { Record("r$it",it) };var calls=0
        val actual=ProviderConfigOrder.reorder(records,(999 downTo 500).map { "r$it" }) { calls++;it.id }!!
        assertEquals("r999",actual.first().id);assertEquals("r499",actual.last().id)
        assertTrue("ID reads $calls",calls<=3000)
    }
    @Test fun pinExpansionKeepsDirectOrderThenGroupOrderAndDeduplicates() {
        val a=entry("a");val b=entry("b");val c=entry("c")
        val config=ProviderConfig(instances=mutableListOf(provider()),modelEntries=mutableListOf(a,b,c),
            modelGroups=mutableListOf(ModelGroup("g","G",mutableListOf("b","a","c","b"))),
            agentLoopModelEntryIds=mutableListOf("missing","c","c"),agentLoopGroupIds=mutableListOf("missing","g","g"))
        assertEquals(listOf(c,b,a),ProviderEntrySelection(config).pinned())
    }
    @Test fun pinEligibilityRetainsHiddenAndManagedCrossGroupMembers() {
        val hidden=entry("a",hidden=true);val managed=entry("b","senko-managed")
        val config=ProviderConfig(instances=mutableListOf(provider(),provider("senko-managed")),modelEntries=mutableListOf(hidden,managed),
            modelGroups=mutableListOf(ModelGroup("g","G",mutableListOf("b","a"))),agentLoopGroupIds=mutableListOf("g"))
        assertEquals(listOf(managed,hidden),ProviderEntrySelection(config).pinned())
    }
    @Test fun pinEligibilityRejectsDisabledAndOrphanOwnersButAcceptsAnyEnabledDuplicate() {
        val a=entry("a");val off=entry("off","off");val orphan=entry("orphan","missing")
        val config=ProviderConfig(instances=mutableListOf(provider(enabled=false),provider(),provider("off",false)),
            modelEntries=mutableListOf(a,off,orphan),agentLoopModelEntryIds=mutableListOf("off","orphan","a"))
        assertEquals(listOf(a),ProviderEntrySelection(config).pinned())
    }
    @Test fun pinExpansionUsesFirstDuplicateEntryAndGroupRecords() {
        val a=entry("same","off");val later=entry("same");val b=entry("b");val c=entry("c")
        val config=ProviderConfig(instances=mutableListOf(provider(),provider("off",false)),modelEntries=mutableListOf(a,later,b,c),
            modelGroups=mutableListOf(ModelGroup("g","First",mutableListOf("same","b")),ModelGroup("g","Last",mutableListOf("c"))),
            agentLoopModelEntryIds=mutableListOf("same"),agentLoopGroupIds=mutableListOf("g"))
        assertEquals(listOf(b),ProviderEntrySelection(config).pinned())
    }
    @Test fun emptyPinListsReturnEmptyWithoutReadingCatalogs() {
        val entries=CountedList(listOf(entry("a")));val groups=CountedList(listOf(ModelGroup("g","G")))
        val config=ProviderConfig(modelEntries=entries,modelGroups=groups)
        assertTrue(ProviderEntrySelection(config).pinned().isEmpty());assertEquals(0,entries.reads);assertEquals(0,groups.reads)
    }
    @Test fun expansionVisitsCatalogsOnceDespiteRepeatedPinsAndGroups() {
        val entries=CountedList((0 until 1000).map { entry("e$it") })
        val groups=CountedList((0 until 1000).map { ModelGroup("g$it","G",mutableListOf("e$it","e$it")) })
        val owners=CountedList(listOf(provider()))
        val config=ProviderConfig(instances=owners,modelEntries=entries,modelGroups=groups,
            agentLoopModelEntryIds=(999 downTo 0).map { "e$it" }.toMutableList(),
            agentLoopGroupIds=(999 downTo 0).map { "g$it" }.toMutableList())
        assertEquals(1000,ProviderEntrySelection(config).pinned().size)
        assertEquals(1000,entries.reads);assertEquals(1000,groups.reads);assertEquals(1,owners.reads)
    }
    private class CountedList<T>(private val values:List<T>):AbstractMutableList<T>() {
        var reads=0
        override val size get()=values.size
        override fun get(index:Int):T { reads++;return values[index] }
        override fun add(index:Int,element:T)=error("read only")
        override fun removeAt(index:Int):T=error("read only")
        override fun set(index:Int,element:T):T=error("read only")
    }
}
