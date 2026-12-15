package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*
import org.junit.Assert.*
import org.junit.Test

class ProviderModelSeedingTest {
    private fun provider(id:String="p",url:String?="https://voice.example")=ProviderInstance(id,id,ProviderType.openAI,ProviderCredential.apiKey,createdAt=0,customBaseURL=url)
    private fun voice(id:String="voice")=LLMModel(id,id,"Vendor",outputModalities=listOf("audio"))
    private fun entry(id:String="old",owner:String="p",model:LLMModel=voice(id))=ModelEntry(owner,model,uuid="$owner/$id")
    private fun config(vararg entries:ModelEntry)=ProviderConfig(instances=mutableListOf(provider()),modelEntries=entries.toMutableList())
    private fun seeding(models:List<LLMModel>?=listOf(voice()))=ProviderModelSeeding(builtIns={emptyList()},voiceModels={models},newId={"new"})

    @Test fun retirementKeepsEveryFormOfUserIntent() {
        val untouched=entry();val custom=entry("custom").copy(isCustom=true);val hidden=entry("hidden").copy(isHidden=true)
        val override=entry("override").copy(overrides=ModelOverrides(displayName="User name"));val edited=entry("edited").copy(userModifiedAt=0)
        val source=config(untouched,custom,hidden,override,edited);val result=seeding(emptyList()).reconcile(source)
        assertEquals(listOf(custom,hidden,override,edited),result.config.modelEntries)
        assertEquals(5,source.modelEntries.size);assertTrue(result.changed)
    }
    @Test fun retirementTargetsIndividualEntriesRatherThanEveryMatchingModelId() {
        val seed=entry("retired");val api=seed.copy(uuid="api",baseModel=seed.baseModel.copy(inputModalities=listOf("text")))
        val custom=seed.copy(uuid="custom",isCustom=true)
        assertEquals(listOf(api,custom),seeding(emptyList()).reconcile(config(seed,api,custom)).config.modelEntries)
    }
    @Test fun nonSeedModalityShapesAndOtherOwnersSurviveRetirement() {
        val paired=entry("paired",model=voice("paired").copy(inputModalities=listOf("text")))
        val both=entry("both",model=voice("both").copy(inputModalities=listOf("audio")))
        val text=entry("text",model=LLMModel("text","Text","Vendor"));val unrelated=entry("old","q")
        assertFalse(seeding(emptyList()).reconcile(config(paired,both,text,unrelated)).changed)
    }
    @Test fun missingTemplateDiffersFromAMatchedEmptyTemplate() {
        val source=config(entry())
        assertSame(source,seeding(null).reconcile(source).config)
        assertTrue(seeding(emptyList()).reconcile(source).config.modelEntries.isEmpty())
    }
    @Test fun missingModelsAppendInTemplateOrderAndNoOpKeepsSource() {
        var ids=0;val a=voice("a");val b=voice("b");val s=ProviderModelSeeding({emptyList()},{listOf(a,b)},{"new-${++ids}"})
        val source=config(entry("a",model=a));val result=s.reconcile(source)
        assertEquals(listOf("a","b"),result.config.modelEntries.map {it.baseModel.id});assertEquals(1,ids)
        assertSame(result.config,s.reconcile(result.config).config);assertEquals(1,ids)
    }
    @Test fun healingPreservesUserMetadataButRestoresTheFullTemplateModel() {
        val authoritative=voice().copy(contextWindow=9000,displayName="Template")
        val edited=entry("voice",model=authoritative.copy(outputModalities=listOf("text"),contextWindow=1)).copy(
            isCustom=true,isHidden=true,overrides=ModelOverrides(displayName="Override"),userModifiedAt=12)
        val result=seeding(listOf(authoritative)).reconcile(config(edited)).config.modelEntries.single()
        assertEquals(edited.copy(baseModel=authoritative),result)
    }
    @Test fun equalModalitiesDoNotReplaceOtherBaseModelFields() {
        val existing=entry("voice",model=voice().copy(displayName="Existing",contextWindow=123))
        val result=seeding().reconcile(config(existing));assertFalse(result.changed);assertSame(existing,result.config.modelEntries.single())
    }
    @Test fun duplicateTemplateModelsPreserveAllocationAndHealingOrder() {
        var count=0;val first=voice();val last=first.copy(inputModalities=listOf("audio"),outputModalities=null)
        val s=ProviderModelSeeding({emptyList()},{listOf(first,last)},{"id-${++count}"})
        val result=s.reconcile(config())
        assertEquals(listOf("id-1","id-2"),result.config.modelEntries.map {it.id})
        assertEquals(listOf(last,last),result.config.modelEntries.map {it.baseModel});assertEquals(2,count)
        assertEquals(2,result.notices.size)
    }
    @Test fun duplicateProviderIdsSeeEarlierReconciliationChanges() {
        val a=provider().copy(label="first");val b=provider().copy(label="second")
        val s=ProviderModelSeeding({emptyList()},{listOf(voice(it.label))},{"id"})
        val source=ProviderConfig(instances=mutableListOf(a,b))
        val result=s.reconcile(source)
        assertEquals(listOf("second"),result.config.modelEntries.map {it.baseModel.id})
        assertEquals(3,result.notices.size)
    }
    @Test fun addKeepsUnrelatedEntriesAndDeduplicatesVoiceAgainstExistingBaseIds() {
        var count=0;val original=entry("voice").copy(isCustom=true);val unrelated=entry("voice","q")
        val s=ProviderModelSeeding({listOf(LLMModel("builtin","Builtin","Vendor"))},{listOf(voice(),voice("new"))},{"id-${++count}"})
        val source=ProviderConfig(modelEntries=mutableListOf(original,unrelated))
        val result=s.add(source,provider(url=null))
        assertEquals(listOf(original,unrelated),result.config.modelEntries.take(2))
        assertEquals(listOf("voice","voice","builtin","new"),result.config.modelEntries.map {it.baseModel.id})
        assertEquals("id-3",result.config.modelEntries.last().id);assertEquals(3,count);assertTrue(source.instances.isEmpty())
    }
    @Test fun oauthAndNonOpenAIProvidersKeepBuiltInsOnCustomHosts() {
        val s=ProviderModelSeeding({listOf(voice("builtin"))},{null},{"id"})
        for(p in listOf(provider().copy(credentialType=ProviderCredential.oauth),provider().copy(providerType=ProviderType.anthropic))) {
            assertEquals("builtin",s.add(ProviderConfig(),p).config.modelEntries.single().baseModel.id)
        }
    }
    @Test fun officialHostParsingSupportsCasePortsSchemeLessAndTrailingDot() {
        val s=ProviderModelSeeding({listOf(voice("builtin"))},{null},{"id"})
        for(url in listOf(null,"https://api.openai.com/v1","HTTP://API.OPENAI.COM:443/v1","chatgpt.com/backend-api","//api.openai.com/v1","https://api.openai.com./v1")) {
            assertEquals(url,1,s.add(ProviderConfig(),provider(url=url)).config.modelEntries.size)
        }
    }
    @Test fun unofficialHostsCannotOptIntoSeedsThroughOtherURLComponents() {
        val s=ProviderModelSeeding({listOf(voice("builtin"))},{null},{"id"})
        for(url in listOf("https://relay.example/api.openai.com","https://relay.example?target=chatgpt.com","https://api.openai.com@relay.example","https://api.openai.com.relay.example","https://notchatgpt.com","ftp://api.openai.com","")) {
            assertTrue(url,s.add(ProviderConfig(),provider(url=url)).config.modelEntries.isEmpty())
        }
    }
    @Test fun addStillAllocatesEveryDuplicateVoiceSeedBeforeFiltering() {
        var ids=0;val s=ProviderModelSeeding({emptyList()},{listOf(voice(),voice(),voice("other"))},{"id-${++ids}"})
        val result=s.add(ProviderConfig(),provider())
        assertEquals(listOf("voice","voice","other"),result.config.modelEntries.map {it.baseModel.id});assertEquals(3,ids)
    }
    @Test fun retirementLeavesGroupAndPinReferencesUntouched() {
        val source=config(entry());source.modelGroups+=ModelGroup("g","Group",mutableListOf("p/old"));source.agentLoopModelEntryIds+="p/old"
        val result=seeding(emptyList()).reconcile(source)
        assertEquals(listOf("p/old"),result.config.modelGroups.single().memberEntryIds)
        assertEquals(listOf("p/old"),result.config.agentLoopModelEntryIds)
    }
}
