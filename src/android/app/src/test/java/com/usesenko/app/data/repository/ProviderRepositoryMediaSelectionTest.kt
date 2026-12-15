package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*
import org.junit.Assert.*
import org.junit.Test

class ProviderRepositoryMediaSelectionTest {
    private val f=MediaSelectionFixtures
    internal fun fixture(config:ProviderConfig=f.config()):ProviderRepositoryLoadGuardTest.Fixture =
        ProviderRepositoryLoadGuardTest.Fixture(false).also {it.storage.seed(config)}
    @Test fun minimumSeedDoesNotCrashInputFailover() {
        val r=fixture(f.config(strategy=RoutingStrategy.loadBalance)).repository
        assertEquals(listOf("p/c","p/a","p/b"),r.resolveVoiceInputCandidates(Int.MIN_VALUE).map {it.second.id})
    }
    @Test fun minimumSeedDoesNotCrashVisionFailover() {
        val r=fixture(f.config(strategy=RoutingStrategy.loadBalance)).repository
        assertEquals(listOf("p/c","p/a","p/b"),r.resolveVisionCandidates(Int.MIN_VALUE).map {it.second.id})
    }
    private fun managedConfig(following:List<String>)=f.config(
        entries=listOf(f.entry("managed","senko-managed"),f.entry("ordinary")),
        members=listOf("senko-managed/managed")+following,providers=listOf(f.provider("senko-managed"),f.provider()))
    @Test fun outputBadgeSkipsManagedMemberJustLikeRuntime() {
        val r=fixture(managedConfig(listOf("p/ordinary"))).repository
        assertEquals("p/ordinary",r.resolveVoiceOutputChoice().entry?.second?.id)
        assertEquals("p/ordinary",r.activeVoiceGroupMemberId(true))
    }
    @Test fun outputBadgeCanFallBackToSystemAfterManagedMember() {
        val r=fixture(managedConfig(listOf(f.tts))).repository
        assertTrue(r.resolveVoiceOutputChoice().isSystem);assertEquals(f.tts,r.activeVoiceGroupMemberId(true))
    }
    @Test fun outputBadgeIsEmptyWhenOnlyManagedMembersExist() {
        val r=fixture(managedConfig(emptyList())).repository
        assertTrue(r.resolveVoiceOutputChoice().isSystem);assertNull(r.activeVoiceGroupMemberId(true))
        assertEquals("senko-managed/managed",r.activeVoiceGroupMemberId(false))
    }
    @Test fun preferencesAndGroupDefaultsKeepSystemInputPreferenceShape() {
        val r=fixture(f.config(members=listOf(f.offline,"p/a"))).repository
        assertEquals(true,r.resolveVoiceInputChoice().systemPreferOffline)
        r.voiceInputOverrideEntryId=f.online;assertEquals(false,r.resolveVoiceInputChoice().systemPreferOffline)
        r.voiceInputOverrideEntryId="p/a";assertNull(r.resolveVoiceInputChoice().systemPreferOffline);assertFalse(r.resolveVoiceInputChoice().isSystem)
        assertEquals(f.offline,r.activeVoiceGroupMemberId(false))
        r.voiceInputOverrideEntryId=null;r.voiceInputGroupId=null
        assertNull(r.resolveVoiceInputChoice().systemPreferOffline);assertTrue(r.resolveVoiceInputChoice().isSystem)
    }
    @Test fun outputOverrideAndPublishedCapabilityEditsAreObserved() {
        val r=fixture().repository;r.voiceOutputOverrideEntryId="p/c"
        assertEquals("p/c",r.resolveVoiceOutputEntry()?.second?.id)
        val old=r.config.value.modelEntries.first {it.id=="p/c"}
        r.updateEntry(old.copy(overrides=ModelOverrides(outputModalities=listOf("text"))))
        assertEquals("p/a",r.resolveVoiceOutputEntry()?.second?.id)
        r.voiceOutputOverrideEntryId=f.tts;assertTrue(r.resolveVoiceOutputChoice().isSystemEngine)
    }
    @Test fun failedConfigurationLoadUsesReadOnlyFallbacks() {
        val h=fixture();h.storage.memory="invalid";h.storage.failureAt="count";val before=h.storage.rows;val r=h.repository
        assertTrue(r.resolveVoiceInputChoice().isSystem);assertTrue(r.resolveVoiceOutputChoice().isSystem)
        assertTrue(r.resolveVoiceInputCandidates().isEmpty());assertTrue(r.resolveVisionCandidates().isEmpty());assertNull(r.activeVoiceGroupMemberId(true))
        assertFalse(r.configLoaded.value);assertEquals(before,h.storage.rows);assertFalse(h.storage.events.contains("replace"))
    }
}
