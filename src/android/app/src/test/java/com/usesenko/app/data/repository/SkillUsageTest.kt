package com.usesenko.app.data.repository

import com.usesenko.app.data.repository.SkillRepository.Skill
import org.junit.Assert.*
import org.junit.Test

class SkillUsageTest {
    private fun skill(id: String, count: Double = 0.0, name: String = id) =
        Skill(id = id, name = name, installedAt = 0, updatedAt = 0, useCount = count)

    private class Harness(initial: List<Skill>, private val failAt: String? = null) {
        var state = initial
        val events = mutableListOf<String>()
        var afterIncrement: (() -> Unit)? = null
        var publications = 0
        val failure = IllegalStateException("fixture")
        private fun event(value: String) {
            events += value
            if (value == failAt) throw failure
        }
        val usage = SkillUsage(
            snapshot = { event("read"); state },
            publish = { event("publish"); publications++; state = it },
            store = SkillUsageSql(
                execute = { sql, args ->
                    when (sql) {
                        "UPDATE skills SET use_count = use_count + 1 WHERE id=?" -> {
                            assertEquals(1, args.size)
                            event("increment:${args[0]}")
                            afterIncrement?.invoke()
                        }
                        "UPDATE skills SET use_count=? WHERE id=?" -> {
                            assertEquals(2, args.size)
                            assertTrue(args[0] is Double)
                            event("scale:${args[1]}:${args[0]}")
                        }
                        else -> throw AssertionError(sql)
                    }
                },
                begin = { event("begin") },
                successful = { event("successful") },
                end = { event("end") },
            ),
        )
    }

    @Test fun missingSkillDoesNotWriteOrPublish() {
        val harness = Harness(listOf(skill("other")))
        harness.usage.record("missing")
        assertEquals(listOf("read"), harness.events)
        assertEquals(0, harness.publications)
    }

    @Test fun ordinaryIncrementPreservesMetadataAndReadsStateAfterTheWrite() {
        val original = skill("quoted' id", 8.0, "Kept name").copy(isEnabled = false, description = "Kept")
        val harness = Harness(listOf(original, skill("other", 5.0)))
        harness.usage.record(original.id)
        assertEquals(listOf("read", "increment:quoted' id", "read", "publish"), harness.events)
        assertEquals(original.copy(useCount = 9.0), harness.state[0])
        assertEquals(5.0, harness.state[1].useCount, 0.0)
    }

    @Test fun reachingExactlyOneThousandDoesNotNormalize() {
        val harness = Harness(listOf(skill("id", 999.0)))
        harness.usage.record("id")
        assertEquals(1000.0, harness.state.single().useCount, 0.0)
        assertFalse("begin" in harness.events)
    }

    @Test fun exceedingOneThousandScalesAgainstTheWholeLatestListBeforePublication() {
        val harness = Harness(listOf(skill("id", 1000.0), skill("maximum", 2002.0)))
        harness.usage.record("id")
        assertEquals(listOf("read", "increment:id", "read", "begin",
            "scale:id:50.0", "scale:maximum:100.0", "successful", "end", "publish"), harness.events)
        assertEquals(listOf(50.0, 100.0), harness.state.map { it.useCount })
    }

    @Test fun anUnrelatedHighCountDoesNotTriggerNormalization() {
        val harness = Harness(listOf(skill("id", 1.0), skill("other", 5000.0)))
        harness.usage.record("id")
        assertEquals(listOf(2.0, 5000.0), harness.state.map { it.useCount })
        assertFalse("begin" in harness.events)
    }

    @Test fun updatesBetweenIncrementAndSecondSnapshotRetainTheExistingMergeRules() {
        val original = skill("id", 9.0, "Original")
        val other = skill("other", 1.0)
        val added = skill("added", 2.0)
        val harness = Harness(listOf(original, other))
        harness.afterIncrement = {
            harness.state = listOf(original.copy(name = "Concurrent name", useCount = 70.0),
                other.copy(isEnabled = false), added)
        }
        harness.usage.record("id")
        assertEquals(listOf(original.copy(useCount = 10.0), other.copy(isEnabled = false), added), harness.state)
    }

    @Test fun duplicateIdsUseTheFirstMatchingSkillAndReplaceEveryLatestMatch() {
        val first = skill("id", 3.0, "First")
        val harness = Harness(listOf(first, skill("id", 80.0, "Second")))
        harness.usage.record("id")
        assertEquals(List(2) { first.copy(useCount = 4.0) }, harness.state)
    }

    @Test fun removalDuringIncrementCanPublishAnEmptySnapshotWithoutNormalization() {
        val harness = Harness(listOf(skill("id", 1000.0)))
        harness.afterIncrement = { harness.state = emptyList() }
        harness.usage.record("id")
        assertEquals(emptyList<Skill>(), harness.state)
        assertEquals(listOf("read", "increment:id", "read", "publish"), harness.events)
    }

    @Test fun nonpositiveLatestMaximumSkipsTheNormalizationTransaction() {
        val harness = Harness(listOf(skill("id", 1000.0)))
        harness.afterIncrement = { harness.state = listOf(skill("remaining", -2.0)) }
        harness.usage.record("id")
        assertEquals(-2.0, harness.state.single().useCount, 0.0)
        assertFalse("begin" in harness.events)
    }

    @Test fun ieeeNonfiniteCountsKeepTheirExistingScalingBehavior() {
        val nan = Harness(listOf(skill("id", Double.NaN)))
        nan.usage.record("id")
        assertTrue(nan.state.single().useCount.isNaN())
        assertFalse("begin" in nan.events)

        val infinity = Harness(listOf(skill("id", Double.POSITIVE_INFINITY), skill("other", 1.0)))
        infinity.usage.record("id")
        assertTrue(infinity.state[0].useCount.isNaN())
        assertEquals(0.0, infinity.state[1].useCount, 0.0)
        assertTrue("begin" in infinity.events)

        val nanPeak = Harness(listOf(skill("id", 1000.0), skill("other", Double.NaN)))
        nanPeak.usage.record("id")
        assertTrue(nanPeak.state.all { it.useCount.isNaN() })
        assertTrue("begin" in nanPeak.events)
    }

    @Test fun failedIncrementStopsBeforeTheSecondReadAndPublication() {
        val original = listOf(skill("id", 1000.0))
        val harness = Harness(original, failAt = "increment:id")
        assertSame(harness.failure, runCatching { harness.usage.record("id") }.exceptionOrNull())
        assertEquals(listOf("read", "increment:id"), harness.events)
        assertEquals(original, harness.state)
        assertEquals(0, harness.publications)
    }

    @Test fun failedTransactionBeginDoesNotEndAnUnstartedTransaction() {
        val harness = Harness(listOf(skill("id", 1000.0)), failAt = "begin")
        assertSame(harness.failure, runCatching { harness.usage.record("id") }.exceptionOrNull())
        assertEquals(listOf("read", "increment:id", "read", "begin"), harness.events)
        assertEquals(0, harness.publications)
    }

    @Test fun failedScaledWriteEndsTheTransactionWithoutMarkingSuccessOrPublishing() {
        val harness = Harness(listOf(skill("id", 1000.0), skill("other", 0.0)), failAt = "scale:id:100.0")
        assertSame(harness.failure, runCatching { harness.usage.record("id") }.exceptionOrNull())
        assertEquals(listOf("read", "increment:id", "read", "begin", "scale:id:100.0", "end"), harness.events)
        assertEquals(0, harness.publications)
    }

    @Test fun failedSuccessMarkerStillEndsTheTransactionAndDoesNotPublish() {
        val harness = Harness(listOf(skill("id", 1000.0)), failAt = "successful")
        assertSame(harness.failure, runCatching { harness.usage.record("id") }.exceptionOrNull())
        assertEquals(listOf("read", "increment:id", "read", "begin", "scale:id:100.0", "successful", "end"), harness.events)
        assertEquals(0, harness.publications)
    }

    @Test fun failedTransactionEndDoesNotPublish() {
        val harness = Harness(listOf(skill("id", 1000.0)), failAt = "end")
        assertSame(harness.failure, runCatching { harness.usage.record("id") }.exceptionOrNull())
        assertEquals(0, harness.publications)
        assertEquals(1000.0, harness.state.single().useCount, 0.0)
    }

    @Test fun transactionEndFailureRetainsItsExistingPrecedenceOverAWriteFailure() {
        val write = IllegalStateException("write")
        val end = IllegalStateException("end")
        val store = SkillUsageSql({ _, _ -> throw write }, {}, {}, { throw end })
        assertSame(end, runCatching { store.replaceCounts(listOf("id" to 1.0)) }.exceptionOrNull())
    }

    @Test fun exactRootDocumentsResolveKnownIdsIncludingUnicode() {
        for (id in listOf("id", "雪 技能", "a..b", "a%2Fb")) {
            assertEquals(id, SkillUsage.idFromPath("/var/senko/skills/$id/SKILL.md") { it == id })
        }
        assertNull(SkillUsage.idFromPath("/var/senko/skills/unknown/SKILL.md") { false })
    }

    @Test fun nestedSkillDocumentsNeverCountAsAParentSkillInvocation() {
        val harness = Harness(listOf(skill("id")))
        for (path in listOf("/var/senko/skills/id/scripts/SKILL.md", "/var/senko/skills/id/a/b/SKILL.md",
            "/var/senko/skills/id//SKILL.md")) {
            SkillUsage.idFromPath(path) { it == "id" }?.let(harness.usage::record)
        }
        assertEquals(emptyList<String>(), harness.events)
        assertEquals(0.0, harness.state.single().useCount, 0.0)
        SkillUsage.idFromPath("/var/senko/skills/id/SKILL.md") { it == "id" }?.let(harness.usage::record)
        assertEquals(1.0, harness.state.single().useCount, 0.0)
    }

    @Test fun malformedOrNonDocumentPathsDoNotInspectKnownSkills() {
        for (path in listOf("", "id/SKILL.md", "/var/senko/skills-old/id/SKILL.md",
            "/var/senko/skills//SKILL.md", "/var/senko/skills/id/skill.md",
            "/var/senko/skills/id/SKILL.md/", "/var/senko/skills/id/SKILL.md\n",
            "/var/senko/skills/id/scripts/SKILL.md", "/var/senko/skills/id/file.txt")) {
            assertNull(path, SkillUsage.idFromPath(path) { throw AssertionError("invalid path lookup") })
        }
    }
}
