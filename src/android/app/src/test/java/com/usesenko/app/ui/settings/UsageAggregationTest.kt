package com.usesenko.app.ui.settings

import com.usesenko.app.data.db.UsageRecord
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ProviderConfig
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import java.util.Locale
import java.util.TimeZone
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test

class UsageAggregationTest {
    private val lookup = mapOf(
        "gpt" to UsageModelInfo("GPT", "OpenAI"),
        "claude" to UsageModelInfo("Claude", "Anthropic"),
        "gemini" to UsageModelInfo("Gemini", "Google Gemini"),
        "grok" to UsageModelInfo("Grok", "xAI (Grok)"),
    )
    private lateinit var locale: Locale
    private lateinit var zone: TimeZone

    @Before fun pinLocale() {
        locale = Locale.getDefault()
        zone = TimeZone.getDefault()
        Locale.setDefault(Locale.US)
        TimeZone.setDefault(TimeZone.getTimeZone("UTC"))
    }

    @After fun restoreLocale() {
        Locale.setDefault(locale)
        TimeZone.setDefault(zone)
    }

    private fun record(
        modelId: String? = "gpt",
        hasSnapshot: Boolean = true,
        tokens: String = """{"inputTokens":10,"outputTokens":5}""",
        displayName: String? = null,
        providerType: String? = null,
        createdAt: Long = 0,
        sessionId: String = "s1",
    ) = UsageRecord(modelId, displayName, providerType, hasSnapshot, tokens, createdAt, sessionId)

    private fun aggregate(vararg records: UsageRecord) = aggregateUsage(records.toList(), lookup, "Unknown model")

    @Test fun estimatedRowsStayApartFromMeasuredRowsOfTheSameModel() {
        val models = aggregate(record(hasSnapshot = true), record(hasSnapshot = false)).groups.single().models
        assertEquals(setOf(Attribution.MEASURED, Attribution.ESTIMATED), models.map { it.attribution }.toSet())
        assertEquals(listOf(10L, 10L), models.map { it.inputTokens })
    }

    @Test fun firstRowFixesTheBucketsNameAndProvider() {
        val stats = aggregate(
            record(displayName = "First", providerType = "openAI"),
            record(displayName = "Second", providerType = "anthropic"),
        ).groups.single().models.single()
        assertEquals("First", stats.displayName)
        assertEquals("OpenAI", stats.provider)
        assertEquals(20L, stats.inputTokens)
    }

    @Test fun rowWithNoSessionIsCountedUnderTheUnknownModelAndProvider() {
        val group = aggregate(record(modelId = null, hasSnapshot = false)).groups.single()
        val stats = group.models.single()
        assertEquals(UNKNOWN_PROVIDER, group.name)
        assertEquals("Unknown model", stats.displayName)
        assertEquals(Attribution.UNKNOWN_SESSION, stats.attribution)
        assertEquals(10L, stats.inputTokens)
    }

    @Test fun snapshotOfARemovedModelKeepsItsCapturedNames() {
        val group = aggregate(record(modelId = "gone", displayName = "Gone", providerType = "xAI")).groups.single()
        val stats = group.models.single()
        assertEquals(Attribution.MEASURED_REMOVED, stats.attribution)
        assertEquals("Gone", stats.displayName)
        assertEquals(ProviderType.xAI.displayName, group.name)
    }

    @Test fun unresolvedIdWithoutNamesFallsBackToTheIdAndUnknownProvider() {
        val group = aggregate(record(modelId = "gone", hasSnapshot = false)).groups.single()
        assertEquals("gone", group.models.single().displayName)
        assertEquals(UNKNOWN_PROVIDER, group.name)
    }

    @Test fun defaultModelBelongsToSenkoWhateverTheRowSays() {
        assertEquals("Senko", aggregate(record(modelId = "senko-default", providerType = "openAI")).groups.single().name)
    }

    @Test fun readsCurrentAndLegacyCacheKeysAndPrefersCurrent() {
        val legacy = aggregate(
            record(tokens = """{"cacheCreationInputTokens":3,"cacheReadInputTokens":4}"""),
        ).groups.single().models.single()
        assertEquals(3L, legacy.cacheCreationTokens)
        assertEquals(4L, legacy.cacheReadTokens)
        assertEquals(7L, legacy.totalInput)

        val current = aggregate(
            record(tokens = """{"cacheCreationTokens":1,"cacheCreationInputTokens":3,"cacheReadTokens":2,"cacheReadInputTokens":4}"""),
        ).groups.single().models.single()
        assertEquals(1L, current.cacheCreationTokens)
        assertEquals(2L, current.cacheReadTokens)
    }

    @Test fun malformedRowsAreSkippedEntirely() {
        val summary = aggregate(
            record(tokens = "not json", sessionId = "bad"),
            record(tokens = "[1,2]", sessionId = "bad"),
            record(sessionId = "good"),
        )
        val stats = summary.groups.single().models.single()
        assertEquals(10L, summary.total.totalInput)
        assertEquals(setOf("good"), stats.distinctSessions)
    }

    @Test fun zeroTokenRowsStillCountTowardDaysAndSessions() {
        val day = 86_400_000L
        val stats = aggregate(
            record(createdAt = 0, sessionId = "a"),
            record(tokens = "{}", createdAt = day, sessionId = "b"),
            record(tokens = "{}", createdAt = day + 1, sessionId = "b"),
        ).groups.single().models.single()
        assertEquals(setOf("1970-01-01", "1970-01-02"), stats.distinctDays)
        assertEquals(setOf("a", "b"), stats.distinctSessions)
    }

    @Test fun ranksKnownProvidersThenOthersInFirstSeenOrderAndUnknownLast() {
        val groups = aggregate(
            record(modelId = null, hasSnapshot = false),
            record(modelId = "grok"),
            record(modelId = "other", providerType = "openRouter"),
            record(modelId = "gemini"),
            record(modelId = "claude"),
            record(modelId = "gpt"),
        ).groups
        assertEquals(
            listOf("OpenAI", "Anthropic", "Google Gemini", "xAI (Grok)", ProviderType.openRouter.displayName, UNKNOWN_PROVIDER),
            groups.map { it.name },
        )
    }

    @Test fun modelsInAGroupSortByTotalInputDescending() {
        val models = aggregate(
            record(modelId = "small", providerType = "openAI", tokens = """{"inputTokens":1}"""),
            record(modelId = "big", providerType = "openAI", tokens = """{"inputTokens":1,"cacheReadTokens":100}"""),
        ).groups.single().models
        assertEquals(listOf("big", "small"), models.map { it.displayName })
    }

    @Test fun totalsSumEveryBucket() {
        val total = aggregate(
            record(tokens = """{"inputTokens":60,"outputTokens":1,"cacheReadTokens":30,"cacheCreationTokens":10}"""),
            record(modelId = "claude", tokens = """{"outputTokens":2}"""),
        ).total
        assertEquals(100L, total.totalInput)
        assertEquals(3L, total.outputTokens)
        assertEquals(30L, total.cacheReadTokens)
        assertEquals(10L, total.cacheCreationTokens)
        assertEquals(30.0, total.cacheHitRate!!, 0.0001)
    }

    @Test fun cacheHitRateIsAbsentWithoutInputOrReads() {
        assertNull(GrandTotal().cacheHitRate)
        assertNull(GrandTotal(totalInput = 10).cacheHitRate)
        assertNull(GrandTotal(cacheReadTokens = 10).cacheHitRate)
    }

    @Test fun lookupPrefersTheCatalogAndNamesCustomModelsByInstanceType() {
        val builtIn = LLMModel.allModels.first()
        val instance = ProviderInstance(id = "i1", label = "Router", providerType = ProviderType.openRouter, credentialType = ProviderCredential.apiKey)
        val config = ProviderConfig(
            instances = mutableListOf(instance),
            modelEntries = mutableListOf(
                ModelEntry("i1", builtIn.copy(displayName = "Renamed")),
                ModelEntry("i1", LLMModel(id = "custom", displayName = "Custom", provider = "raw")),
                ModelEntry("missing", LLMModel(id = "orphan", displayName = "Orphan", provider = "raw")),
            ),
        )
        val merged = usageModelLookup(config)
        assertEquals(builtIn.displayName, merged.getValue(builtIn.id).displayName)
        assertEquals(UsageModelInfo("Custom", ProviderType.openRouter.displayName), merged["custom"])
        assertEquals(UsageModelInfo("Orphan", "raw"), merged["orphan"])
    }

    @Test fun formatCountBelowOneThousandIsPlain() {
        assertEquals("0", formatCount(0))
        assertEquals("999", formatCount(999))
    }

    @Test fun formatCountDropsTheDecimalOnlyForWholeThousands() {
        assertEquals("1k", formatCount(1_000))
        assertEquals("2k", formatCount(2_000))
        assertEquals("1.5k", formatCount(1_500))
        assertEquals("1.2k", formatCount(1_234))
    }

    @Test fun formatCountUsesOneDecimalForMillions() {
        assertEquals("1.0M", formatCount(1_000_000))
        assertEquals("2.5M", formatCount(2_500_000))
    }

    @Test fun formatCountRollsOverInsteadOfShowingAThousandK() {
        assertEquals("999.9k", formatCount(999_949))
        assertEquals("1.0M", formatCount(999_950))
        assertEquals("1.0M", formatCount(999_999))
    }
}
