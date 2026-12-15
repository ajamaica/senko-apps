package com.usesenko.app.data.repository

import com.usesenko.app.backup.BackupThinkingRuleRecord
import com.usesenko.app.provider.thinking.ThinkingRuleResolver
import kotlinx.coroutines.CancellationException
import org.junit.Assert.*
import org.junit.Before
import org.junit.After
import org.junit.Test

class ProviderThinkingRuleRepositoryTest {
    @Before fun reset() { ThinkingRuleResolver.setAllCustomRules(emptyMap()) }
    @After fun cleanup() { ThinkingRuleResolver.setAllCustomRules(emptyMap()) }
    private fun fixture()=ThinkingRuleStoreFixture().also {it.seed()}
    private fun failure(action:()->Unit):Throwable?=try{action();null}catch(t:Throwable){t}

    @Test fun partialReorderRenumbersOmittedRulesAfterRequestedRules() {
        val h=fixture();h.repository.reorderThinkingRules("p",listOf("c"))
        assertEquals(listOf("c","a","b"),h.ordered().map {it.id})
        assertEquals(listOf(0,1,2),h.ordered().map {it.sortOrder})
        assertEquals(listOf("c","a","b"),ThinkingRuleResolver.customRulesFor("p").map {it.label})
    }
    @Test fun repeatedReorderIdsKeepFirstOccurrenceAndDensePositions() {
        val h=fixture();h.repository.reorderThinkingRules("p",listOf("b","b","ghost","a"))
        assertEquals(listOf("b","a","c"),h.ordered().map {it.id});assertEquals(listOf(0,1,2),h.ordered().map {it.sortOrder})
    }
    @Test fun deletionCannotTouchAnotherProvidersRule() {
        val h=fixture();val foreign=h.rows["foreign"];h.repository.deleteThinkingRule("p","foreign")
        assertEquals(foreign,h.rows["foreign"]);assertEquals(listOf("a","b","c"),h.ordered().map {it.id})
    }
    @Test fun explicitSaveCannotMoveAnotherProvidersRule() {
        val h=fixture();val before=h.rows.toMap()
        assertTrue(failure {h.repository.saveThinkingRule("p",h.rule(),"foreign")} is IllegalArgumentException)
        assertEquals(before,h.rows)
    }
    @Test fun failedDeletePrerequisiteReadDoesNotDeleteAnything() {
        val h=fixture();val before=h.rows.toMap();h.failureAt="read:p"
        assertSame(h.failure,failure {h.repository.deleteThinkingRule("p","a")});assertEquals(before,h.rows)
    }
    @Test fun failedDeleteReplacementDoesNotPerformEarlierStandaloneDelete() {
        val h=fixture();val before=h.rows.toMap();h.failureAt="replace:p"
        assertSame(h.failure,failure {h.repository.deleteThinkingRule("p","a")});assertEquals(before,h.rows)
    }
    @Test fun successfulSavePublishesWrittenRowsWithoutAFallibleReread() {
        val h=fixture();h.afterReplace={h.failureAt="read:p"}
        h.repository.saveThinkingRule("p",h.rule("Edited"),"b")
        assertEquals(listOf("a","Edited","c"),ThinkingRuleResolver.customRulesFor("p").map {it.label})
    }
    @Test fun cancellationIsNotConvertedIntoAnEmptyReadOrSuccessfulWarm() {
        val actions:List<Pair<String,(ThinkingRuleStoreFixture)->Unit>> = listOf(
            "read:p" to {it.repository.thinkingRules("p")},"read:p" to {it.repository.thinkingRuleIds("p")},
            "all" to {it.repository.loadAllThinkingRulesIntoCache()})
        for((at,action) in actions){val h=fixture();h.failureAt=at;h.failure=CancellationException("cancelled")
            assertSame(at,h.failure,failure {action(h)})}
    }
    @Test fun ordinaryReadFailuresKeepRuntimeFallbackButSettingsReportsError() {
        val h=fixture();h.failureAt="read:p"
        assertTrue(h.repository.thinkingRules("p").isEmpty());assertTrue(h.repository.thinkingRuleIds("p").isEmpty())
        assertSame(h.failure,failure {h.repository.thinkingRulesForSettings("p")})
    }
    @Test fun settingsHasStoredIdentityWhileRuntimeRulesRetainExistingShape() {
        val h=fixture()
        assertEquals(listOf("a","b","c"),h.repository.thinkingRulesForSettings("p").map {it.id})
        assertEquals(listOf("","",""),h.repository.thinkingRules("p").map {it.id})
        assertEquals(listOf("a","b","c"),h.repository.thinkingRuleIds("p"))
    }
    @Test fun insertsLeadUpdatesStayAndRulesRemainIndependentOfConfigurationLoading() {
        val h=fixture();val r=h.repository
        assertEquals("new",r.saveThinkingRule("p",h.rule("New"),"new"));r.saveThinkingRule("p",h.rule("Updated"),"b")
        assertEquals(listOf("new","a","b","c"),h.ordered().map {it.id});assertEquals("Updated",h.rows["b"]?.label)
        assertFalse(r.configLoaded.value)
    }
    @Test fun deleteAndProviderCleanupPublishSurvivorsOnlyAfterSuccess() {
        val h=fixture();val r=h.repository;r.loadAllThinkingRulesIntoCache()
        r.deleteThinkingRule("p","b");assertEquals(listOf("a","c"),ThinkingRuleResolver.customRulesFor("p").map {it.label})
        r.removeInstance("p");assertTrue(h.ordered().isEmpty());assertTrue(ThinkingRuleResolver.customRulesFor("p").isEmpty())
        assertEquals("foreign",ThinkingRuleResolver.customRulesFor("q").single().label)
    }
    @Test fun failedProviderCleanupRetainsCachedRules() {
        val h=fixture();val r=h.repository;r.loadAllThinkingRulesIntoCache();h.failureAt="drop:p"
        r.removeInstance("p");assertEquals(3,h.ordered().size);assertEquals(3,ThinkingRuleResolver.customRulesFor("p").size)
    }
    @Test fun backupRestorePreservesExistingIdAndRepeatedIncomingIdPolicy() {
        val h=fixture();val result=h.repository.restoreBackupThinkingRules(listOf(
            BackupThinkingRuleRecord("a","q",label="do not move"),
            BackupThinkingRuleRecord("new","p",sortOrder=8,label="First"),
            BackupThinkingRuleRecord("new","p",sortOrder=9,label="Last",wireFormatJson="{}",echoField="ignored")))
        assertEquals(2 to 1,result);assertEquals("p",h.rows["a"]?.providerInstanceId);assertEquals("Last",h.rows["new"]?.label)
        assertNull(h.rows["new"]?.wireFormatJson);assertNull(h.rows["new"]?.reasoningEchoJson)
        assertEquals(listOf("a","b","c","Last"),ThinkingRuleResolver.customRulesFor("p").map {it.label})
    }
    @Test fun failedCacheWarmRetainsPreviousCache() {
        val h=fixture();h.repository.loadAllThinkingRulesIntoCache();h.rows.clear();h.failureAt="all"
        h.repository.loadAllThinkingRulesIntoCache();assertEquals(3,ThinkingRuleResolver.customRulesFor("p").size)
    }
}
