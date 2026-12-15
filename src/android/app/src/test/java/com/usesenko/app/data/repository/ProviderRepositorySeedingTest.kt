package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*
import org.junit.Assert.*
import org.junit.Test

class ProviderRepositorySeedingTest {
    private val template=VoiceProviderTemplate.all.first {it.id=="elevenlabs"}
    private val instance=ProviderInstance("p","Voice",ProviderType.openAI,ProviderCredential.apiKey,createdAt=0,customBaseURL=template.baseURL)
    private val retired=ModelEntry("p",LLMModel("retired","Retired","Vendor",outputModalities=listOf("audio")),uuid="p/retired")
    internal fun fixture(extra:List<ModelEntry> = emptyList()):ProviderRepositoryLoadGuardTest.Fixture =
        ProviderRepositoryLoadGuardTest.Fixture(false).also {h->h.storage.seed(ProviderConfig(instances=mutableListOf(instance),
            modelEntries=(template.mockModels.map {ModelEntry("p",it,uuid="p/${it.id}")}+extra).toMutableList()))}
    private fun kept(entry:ModelEntry) {val h=fixture(listOf(entry));h.repository.ensureVoiceTemplateModels();assertTrue(h.repository.config.value.modelEntries.any {it.baseModel.id=="retired"})}
    @Test fun launchKeepsCustomRetiredShape() {kept(retired.copy(isCustom=true))}
    @Test fun launchKeepsHiddenRetiredShape() {kept(retired.copy(isHidden=true))}
    @Test fun launchKeepsOverriddenRetiredShape() {kept(retired.copy(overrides=ModelOverrides(displayName="User")))}
    @Test fun launchKeepsExplicitlyEditedRetiredShape() {kept(retired.copy(userModifiedAt=0))}
    @Test fun launchDoesNotDeleteAPISiblingWithSameModelId() {
        val api=retired.copy(uuid="p/retired-api",baseModel=retired.baseModel.copy(inputModalities=listOf("text")))
        val h=fixture(listOf(retired,api));h.repository.ensureVoiceTemplateModels()
        val remaining=h.repository.config.value.modelEntries.filter {it.baseModel.id=="retired"}
        assertEquals(1,remaining.size);assertEquals(listOf("text"),remaining.single().baseModel.inputModalities)
    }
    @Test fun lookalikeHostDoesNotGetOpenAISeeds() {
        val h=fixture();h.repository.addInstance(instance.copy(id="relay",customBaseURL="https://api.openai.com.relay.example"))
        assertTrue(h.repository.config.value.modelEntries.none {it.providerInstanceId=="relay"})
    }
    @Test fun URLPathMentioningOfficialHostDoesNotGetOpenAISeeds() {
        val h=fixture();h.repository.addInstance(instance.copy(id="relay",customBaseURL="https://relay.example/api.openai.com"))
        assertTrue(h.repository.config.value.modelEntries.none {it.providerInstanceId=="relay"})
    }
    @Test fun untouchedRetiredSeedIsRemovedAndSecondPassDoesNotPublish() {
        val h=fixture(listOf(retired));val r=h.repository;r.ensureVoiceTemplateModels()
        assertTrue(r.config.value.modelEntries.none {it.baseModel.id=="retired"})
        val after=r.config.value;h.storage.events.clear();r.ensureVoiceTemplateModels()
        assertSame(after,r.config.value);assertFalse(h.storage.events.contains("replace"))
    }
    @Test fun officialAndOAuthAddsPersistBuiltInsAndVoiceVendorAddsOnlyVoiceSeeds() {
        val h=fixture();val r=h.repository
        r.addInstance(instance.copy(id="official",customBaseURL="https://api.openai.com/v1"))
        r.addInstance(instance.copy(id="oauth",credentialType=ProviderCredential.oauth,customBaseURL="https://relay.example"))
        r.addInstance(instance.copy(id="voice"))
        for(id in listOf("official","oauth"))assertEquals(ProviderType.openAI.builtInModels.map {it.id},r.config.value.modelEntries.filter {it.providerInstanceId==id}.map {it.baseModel.id})
        assertEquals(template.mockModels.map {it.id},r.config.value.modelEntries.filter {it.providerInstanceId=="voice"}.map {it.baseModel.id})
    }
    @Test fun failedLoadPreventsSeedingAndTemplateMutations() {
        val h=fixture(listOf(retired));h.storage.memory="invalid";h.storage.failureAt="count";val before=h.storage.rows
        h.repository.addInstance(instance.copy(id="new"));h.repository.ensureVoiceTemplateModels()
        assertEquals(before,h.storage.rows);assertFalse(h.storage.events.contains("replace"))
    }
    @Test fun modalityHealingKeepsOverridesAndPersistsTemplateBaseModel() {
        val model=template.mockModels.first();val existing=ModelEntry("p",model.copy(outputModalities=listOf("text")),
            uuid="p/${model.id}",overrides=ModelOverrides(displayName="Mine"),isHidden=true,userModifiedAt=1)
        val h=fixture();h.storage.seed(ProviderConfig(instances=mutableListOf(instance),modelEntries=mutableListOf(existing)))
        h.repository.ensureVoiceTemplateModels();val healed=h.repository.config.value.modelEntries.first {it.baseModel.id==model.id}
        assertEquals(model,healed.baseModel);assertEquals(existing.overrides,healed.overrides);assertTrue(healed.isHidden);assertEquals(1L,healed.userModifiedAt)
    }
}
