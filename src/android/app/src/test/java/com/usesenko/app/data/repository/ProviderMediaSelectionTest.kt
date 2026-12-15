package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*
import org.junit.Assert.*
import org.junit.Test

internal object MediaSelectionFixtures {
    val online="${SystemVoiceIds.BUILTIN_PROVIDER_ID}/${SystemVoiceIds.SYSTEM_ASR_ONLINE}"
    val offline="${SystemVoiceIds.BUILTIN_PROVIDER_ID}/${SystemVoiceIds.SYSTEM_ASR_OFFLINE}"
    val tts="${SystemVoiceIds.BUILTIN_PROVIDER_ID}/${SystemVoiceIds.SYSTEM_TTS}"
    fun provider(id:String="p",enabled:Boolean=true)=ProviderInstance(id,id,ProviderType.openAI,ProviderCredential.apiKey,enabled,0)
    fun entry(id:String,owner:String="p",hidden:Boolean=false,input:List<String>?=listOf("audio","image"),output:List<String>?=listOf("audio"))=
        ModelEntry(owner,LLMModel(id,id,"Vendor",inputModalities=input,outputModalities=output),uuid="$owner/$id",isHidden=hidden)
    fun config(entries:List<ModelEntry> = listOf(entry("a"),entry("b"),entry("c")),
        members:List<String> = entries.map {it.id},providers:List<ProviderInstance> = listOf(provider()),strategy:RoutingStrategy=RoutingStrategy.fallback)=
        ProviderConfig(instances=providers.toMutableList(),modelEntries=entries.toMutableList(),
            modelGroups=mutableListOf(ModelGroup("g","Group",members.toMutableList(),strategy)),
            voiceInputGroupId="g",voiceOutputGroupId="g",visionGroupId="g")
}

class ProviderMediaSelectionTest {
    private val f=MediaSelectionFixtures
    @Test fun voiceOverrideLeadsAndStaleOverrideFallsThroughToGroup() {
        val s=ProviderMediaSelection(f.config())
        assertEquals("p/c",s.voice(false,"p/c").memberId)
        assertEquals("p/a",s.voice(false,"missing").memberId)
        assertEquals("p/a",s.voice(true,"missing").memberId)
    }
    @Test fun systemOverridesUsePrefixCompatibilityWithoutCatalogEntries() {
        val s=ProviderMediaSelection(ProviderConfig())
        for(id in listOf(f.online,f.offline,f.tts,SystemVoiceIds.BUILTIN_PROVIDER_ID+"-legacy")) {
            assertEquals(id,s.voice(false,id).memberId);assertNull(s.voice(false,id).entry)
            assertEquals(id,s.voice(true,id).memberId);assertTrue(s.inputCandidates(id,1).isEmpty())
        }
    }
    @Test fun voiceChoiceStopsAtSystemMemberButInputCandidatesContinuePastIt() {
        val s=ProviderMediaSelection(f.config(members=listOf(f.offline,"p/a","p/b")))
        assertEquals(f.offline,s.voice(false).memberId);assertNull(s.voice(false).entry)
        assertEquals(listOf("p/a","p/b"),s.inputCandidates(null,0).map {it.second.id})
    }
    @Test fun missingGroupUsesOverrideOrDefaultAndNeverInventsAnActiveMember() {
        val c=f.config().copy(voiceInputGroupId="missing",voiceOutputGroupId=null,visionGroupId="missing")
        val s=ProviderMediaSelection(c)
        assertNull(s.voice(false).memberId);assertNull(s.voice(true).entry)
        assertEquals("p/b",s.voice(false,"p/b").entry?.second?.id)
        assertEquals(listOf("p/b"),s.inputCandidates("p/b",0).map {it.second.id});assertTrue(s.visionCandidates(0).isEmpty())
    }
    @Test fun eligibilityUsesEffectiveModalitiesAndKeepsHiddenUncredentialedModels() {
        val hidden=f.entry("hidden",hidden=true,input=null,output=null).copy(
            overrides=ModelOverrides(inputModalities=listOf("AUDIO_INPUT","IMAGE_INPUT"),outputModalities=listOf("AUDIO_OUTPUT")))
        val s=ProviderMediaSelection(f.config(entries=listOf(hidden)))
        assertSame(hidden,s.voice(false).entry?.second);assertSame(hidden,s.voice(true).entry?.second)
        assertSame(hidden,s.visionCandidates(0).single().second)
    }
    @Test fun disabledOrOrphanedProvidersAreSkipped() {
        val off=f.entry("off","off");val orphan=f.entry("orphan","missing");val good=f.entry("good")
        val s=ProviderMediaSelection(f.config(listOf(off,orphan,good),providers=listOf(f.provider("off",false),f.provider())))
        assertEquals(good.id,s.voice(false).memberId);assertEquals(good.id,s.voice(true).memberId)
        assertEquals(listOf(good.id),s.visionCandidates(0).map {it.second.id})
    }
    @Test fun duplicateEntryProviderAndGroupIdsUseFirstRecords() {
        val first=f.entry("same",input=null,output=null);val later=f.entry("same")
        val c=f.config(entries=listOf(first,later,f.entry("good")))
        c.modelGroups.add(0,ModelGroup("g","First",mutableListOf(first.id)))
        val s=ProviderMediaSelection(c);assertNull(s.voice(false).memberId);assertTrue(s.inputCandidates(null,0).isEmpty())
        val duplicate=f.config().also {it.instances.add(0,f.provider(enabled=false))}
        assertNull(ProviderMediaSelection(duplicate).voice(true).memberId)
    }
    @Test fun managedProviderIsEligibleForInputAndVisionButNeverOutput() {
        val managed=f.entry("voice","senko-managed");val ordinary=f.entry("ordinary")
        val s=ProviderMediaSelection(f.config(listOf(managed,ordinary),providers=listOf(f.provider("senko-managed"),f.provider())))
        assertEquals(managed.id,s.voice(false).memberId);assertEquals(managed.id,s.visionCandidates(0).first().second.id)
        assertEquals(ordinary.id,s.voice(true,managed.id).memberId)
    }
    @Test fun outputRequiresAudioOutputRatherThanAudioInput() {
        val input=f.entry("input",output=listOf("text"));val output=f.entry("output",input=listOf("text"))
        val s=ProviderMediaSelection(f.config(listOf(input,output)))
        assertEquals(input.id,s.voice(false).memberId);assertEquals(output.id,s.voice(true).memberId)
    }
    @Test fun visionDoesNotTreatSystemPrefixAsAVirtualEntry() {
        val virtual=f.entry("vision",SystemVoiceIds.BUILTIN_PROVIDER_ID)
        val c=f.config(entries=listOf(virtual),members=listOf(f.online,virtual.id),providers=listOf(f.provider(SystemVoiceIds.BUILTIN_PROVIDER_ID)))
        val s=ProviderMediaSelection(c)
        assertEquals(listOf(virtual.id),s.visionCandidates(0).map {it.second.id});assertTrue(s.inputCandidates(null,0).isEmpty())
    }
    @Test fun rotationPreservesDuplicateWeightsBeforeDeduplication() {
        val s=ProviderMediaSelection(f.config(members=listOf("p/a","p/a","p/b"),strategy=RoutingStrategy.loadBalance))
        assertEquals(listOf("p/b","p/a"),s.inputCandidates(null,2).map {it.second.id})
        assertEquals(listOf("p/b","p/a"),s.visionCandidates(2).map {it.second.id})
        assertEquals(listOf("p/a","p/b"),s.inputCandidates("p/a",2).map {it.second.id})
    }
    @Test fun minimumIntegerRotationUsesNonnegativeMagnitude() {
        val s=ProviderMediaSelection(f.config(strategy=RoutingStrategy.loadBalance))
        assertEquals(listOf("p/c","p/a","p/b"),s.inputCandidates(null,Int.MIN_VALUE).map {it.second.id})
        assertEquals(listOf("p/c","p/a","p/b"),s.visionCandidates(Int.MIN_VALUE).map {it.second.id})
    }
    @Test fun negativeAndPositiveSeedsKeepExistingMagnitudeConvention() {
        val s=ProviderMediaSelection(f.config(strategy=RoutingStrategy.loadBalance))
        assertEquals(s.visionCandidates(1),s.visionCandidates(-1))
        assertEquals(listOf("p/b","p/c","p/a"),s.visionCandidates(Int.MAX_VALUE).map {it.second.id})
    }
    @Test fun fallbackStrategyNeverRotatesAndEmptyOrSingleGroupsAreSafe() {
        val s=ProviderMediaSelection(f.config());assertEquals(listOf("p/a","p/b","p/c"),s.inputCandidates(null,Int.MIN_VALUE).map {it.second.id})
        assertTrue(ProviderMediaSelection(f.config(emptyList(),strategy=RoutingStrategy.loadBalance)).visionCandidates(Int.MIN_VALUE).isEmpty())
        assertEquals(1,ProviderMediaSelection(f.config(listOf(f.entry("a")),strategy=RoutingStrategy.loadBalance)).visionCandidates(Int.MIN_VALUE).size)
    }
    @Test fun explicitSystemChoiceDoesNotBuildUnneededIndexes() {
        val entries=CountedList(listOf(f.entry("a")));val owners=CountedList(listOf(f.provider()))
        val c=f.config().copy(modelEntries=entries,instances=owners)
        assertNull(ProviderMediaSelection(c).voice(false,f.online).entry)
        assertTrue(ProviderMediaSelection(c).inputCandidates(f.offline,0).isEmpty())
        assertEquals(0,entries.reads);assertEquals(0,owners.reads)
    }
    @Test fun candidateLookupReadsCatalogsOnceForManyMembers() {
        val entries=CountedList((0 until 1000).map {f.entry("e$it","p$it")})
        val owners=CountedList((0 until 1000).map {f.provider("p$it")})
        val c=f.config(entries=entries,providers=owners).copy(modelEntries=entries,instances=owners)
        entries.reads=0;owners.reads=0
        assertEquals(1000,ProviderMediaSelection(c).inputCandidates(null,0).size)
        assertEquals(1000,entries.reads);assertEquals(1000,owners.reads)
    }
    private class CountedList<T>(private val values:List<T>):AbstractMutableList<T>() {
        var reads=0
        override val size get()=values.size
        override fun get(index:Int):T {reads++;return values[index]}
        override fun add(index:Int,element:T)=error("read only")
        override fun removeAt(index:Int):T=error("read only")
        override fun set(index:Int,element:T):T=error("read only")
    }
}
