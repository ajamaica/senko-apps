package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*
import org.junit.Assert.*
import org.junit.Test

class ProviderEntrySelectionTest {
    private fun provider(id: String = "p", enabled: Boolean = true, time: Long = 0) =
        ProviderInstance(id, id, ProviderType.openAI, ProviderCredential.apiKey, enabled, time)
    private fun entry(id: String, owner: String = "p", hidden: Boolean = false, output: List<String>? = null) =
        ModelEntry(owner, LLMModel(id, id, "Vendor", outputModalities = output), isHidden = hidden, uuid = id)
    private fun group(vararg ids: String, managed: Boolean = false) =
        ModelGroup(if (managed) "senko-managed-g" else "g", "Group", ids.toMutableList())
    private val order = compareBy<ModelEntry> { it.baseModel.displayName }
    private fun selection(entries: List<ModelEntry>, providers: List<ProviderInstance> = listOf(provider())) =
        ProviderEntrySelection(ProviderConfig(instances = providers.toMutableList(), modelEntries = entries.toMutableList()))

    @Test fun providerListsDoNotRequireEnabledOrExistingProvider() {
        val shown = entry("z"); val hidden = entry("a", hidden = true)
        val s = selection(listOf(shown, hidden, entry("other", "q")), emptyList())
        assertEquals(listOf(hidden, shown), s.forProvider("p", false, order))
        assertEquals(listOf(shown), s.forProvider("p", true, order))
    }
    @Test fun globalVisibilityRejectsHiddenDisabledAndOrphanedEntries() {
        val shown = entry("z")
        val s = selection(listOf(shown, entry("a", hidden=true), entry("q", "q"), entry("orphan", "missing")),
            listOf(provider(), provider("q", false)))
        assertEquals(listOf(shown), s.visible(order))
    }
    @Test fun globalVisibilityAcceptsAnyEnabledDuplicateProvider() {
        val e = entry("a")
        assertEquals(listOf(e), selection(listOf(e), listOf(provider(enabled=false),provider())).visible(order))
    }
    @Test fun equalRanksKeepInsertionOrderAndDoNotMutateConfig() {
        val a = entry("a"); val b = entry("b"); val values = mutableListOf(b, a)
        val s = ProviderEntrySelection(ProviderConfig(modelEntries=values, instances=mutableListOf(provider())))
        assertEquals(listOf(b,a), s.visible(Comparator { _, _ -> 0 }))
        assertEquals(listOf(b,a), values)
    }
    @Test fun lastUsedChoosesRankedVisibleDuplicateRatherThanFirstRecord() {
        val low = entry("same").copy(baseModel=LLMModel("z","z","Vendor"))
        val high = low.copy(baseModel=LLMModel("a","a","Vendor"))
        val s = selection(listOf(low,high,high.copy(isHidden=true)))
        assertSame(high, s.lastUsed("same", order))
        assertNull(s.lastUsed("missing", order))
    }
    @Test fun lastUsedRejectsDisabledHiddenAndOrphanedEntries() {
        val s = selection(listOf(entry("hidden",hidden=true),entry("disabled","q"),entry("orphan","missing")),
            listOf(provider(),provider("q",false)))
        for(id in listOf("hidden","disabled","orphan")) assertNull(s.lastUsed(id,order))
    }
    @Test fun newestTextSkipsNewerProvidersWithoutEligibleText() {
        val expected = entry("old-last", "old")
        val s = selection(listOf(entry("old-first","old"),expected,entry("hidden","new",true),entry("image","new",output=listOf("image")),entry("off","off")),
            listOf(provider("old",time=10),provider("new",time=20),provider("off",false,30)))
        assertSame(expected,s.newestText())
    }
    @Test fun newestTextUsesAddOrderAndEffectiveOutputOverrides() {
        val effective = entry("a",output=listOf("audio")).copy(overrides=ModelOverrides(outputModalities=listOf("TEXT_OUTPUT")))
        val notText = entry("last").copy(overrides=ModelOverrides(outputModalities=listOf("image")))
        assertSame(effective,selection(listOf(entry("z"),effective,notText)).newestText())
    }
    @Test fun providerTimestampTiesFavorFirstProviderIncludingMinimumTimestamp() {
        val a = entry("a","a"); val b = entry("b","b")
        assertSame(a,selection(listOf(b,a),listOf(provider("a",time=Long.MIN_VALUE),provider("b",time=Long.MIN_VALUE))).newestText())
    }
    @Test fun newestTextHandlesDuplicateProvidersAndEmptyConfigurations() {
        val a = entry("a"); val b = entry("b","q")
        assertSame(a,selection(listOf(a,b),listOf(provider(time=0),provider("q",time=1),provider(time=2))).newestText())
        assertNull(selection(emptyList()).newestText())
        assertNull(selection(listOf(entry("audio",output=listOf("audio")))).newestText())
    }
    @Test fun settingsRetainsHiddenAndRepeatedMembersInDeclarationOrder() {
        val a=entry("a",hidden=true);val b=entry("b")
        assertEquals(listOf(b,a,b),selection(listOf(a,b)).enabledMembers(group("b","missing","a","b")))
    }
    @Test fun managedBoundaryAppliesInBothDirectionsForSettingsAndRouting() {
        val ordinary=entry("a");val managed=entry("b","senko-managed")
        val s=selection(listOf(ordinary,managed),listOf(provider(),provider("senko-managed")))
        for (isManaged in listOf(false,true)) {
            val g=group("a","b",managed=isManaged);val expected=listOf(if(isManaged)managed else ordinary)
            assertEquals(expected,s.enabledMembers(g));assertEquals(expected,s.availableMembers(g){true})
        }
    }
    @Test fun firstDuplicateEntryControlsMembershipEvenWhenLaterCopyIsUsable() {
        val hidden=entry("same",hidden=true);val later=entry("same")
        val s=selection(listOf(hidden,later))
        assertEquals(listOf(hidden),s.enabledMembers(group("same")))
        assertEquals(emptyList<ModelEntry>(),s.availableMembers(group("same")){fail("hidden member must not probe");true})
    }
    @Test fun routingUsesFirstDuplicateProviderUnlikeSettings() {
        val e=entry("a");val s=selection(listOf(e),listOf(provider(enabled=false),provider()))
        assertEquals(listOf(e),s.enabledMembers(group("a")))
        assertTrue(s.availableMembers(group("a")){fail("disabled first provider must not probe");true}.isEmpty())
    }
    @Test fun routingProbesOnlyEligibleOccurrencesWithoutMemoizingCredentials() {
        val a=entry("a");val q=entry("q","q");val calls=mutableListOf<String>()
        val s=selection(listOf(a,q,entry("hidden",hidden=true),entry("off","off"),entry("orphan","missing"),entry("managed","senko-managed")),
            listOf(provider(),provider("q"),provider("off",false),provider("senko-managed")))
        val actual=s.availableMembers(group("hidden","off","missing","orphan","managed","a","q","a")) {
            calls+=it.id; calls.size!=1
        }
        assertEquals(listOf("p","q","p"),calls);assertEquals(listOf(q,a),actual)
    }
    @Test fun credentialFailuresPropagateWithoutCheckingLaterMembers() {
        val failure=IllegalStateException("credential read");var calls=0
        try { selection(listOf(entry("a"))).availableMembers(group("a","a")){calls++;throw failure};fail("expected failure") }
        catch(e:IllegalStateException){assertSame(failure,e)}
        assertEquals(1,calls)
    }
    @Test fun groupRoutingReadsCatalogLinearlyAsGroupSizeGrows() {
        val entries=CountedList((0 until 1000).map { entry("e$it","p$it") })
        val owners=CountedList((0 until 1000).map { provider("p$it") })
        val s=ProviderEntrySelection(ProviderConfig(modelEntries=entries,instances=owners))
        val g=group(*(999 downTo 0).map { "e$it" }.toTypedArray())
        assertEquals(1000,s.availableMembers(g){true}.size)
        assertTrue("catalog reads ${entries.reads}",entries.reads<=1000)
        assertTrue("provider reads ${owners.reads}",owners.reads<=1000)
    }
    @Test fun newestTextReadsEntriesOnceWhenManyNewerProvidersHaveNoText() {
        val entries=CountedList((0 until 1000).map { entry("e$it","p$it",output=if(it==0)null else listOf("audio")) })
        val owners=(0 until 1000).map { provider("p$it",time=it.toLong()) }.toMutableList()
        assertEquals("e0",ProviderEntrySelection(ProviderConfig(modelEntries=entries,instances=owners)).newestText()?.id)
        assertTrue("catalog reads ${entries.reads}",entries.reads<=1000)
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
