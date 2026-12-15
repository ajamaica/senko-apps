package com.usesenko.app.data.repository

import com.usesenko.app.data.repository.SkillRepository.ImportSource
import com.usesenko.app.data.repository.SkillRepository.Skill
import java.io.File
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SkillInstallationTest {
    @get:Rule val temporary = TemporaryFolder()

    internal companion object {
        fun content(name: String = "skill-creator", body: String = "Packaged body", description: String = "Packaged description") =
            "---\nname: $name\ndescription: $description\nversion: 2.0.0\n---\n$body"
        fun skill(id: String = "skill-creator", version: String = "2.0.0", body: String = "Local body") =
            Skill(id, "Local name", "Local description", version, ImportSource.BUNDLED, false, 11, 12, body, "kept URL", 17.0)
    }

    internal class Harness(initial: List<Skill> = emptyList(), private val directory: File? = null) {
        var state = initial
        var exists = true
        var tick = 100L
        var failAt: String? = null
        var afterWrite: (() -> Unit)? = null
        val events = mutableListOf<String>()
        val writes = mutableListOf<Skill>()
        val sql = mutableListOf<Pair<String, List<Any?>>>()
        var publications = 0
        val failure = IllegalStateException("fixture")
        private fun event(value: String) { events += value; if (failAt == value) throw failure }
        val snapshot: () -> List<Skill> = { event("read"); state }
        val publish: (List<Skill>) -> Unit = { event("publish"); publications++; state = it }
        val clock: () -> Long = { event("clock"); tick++ }
        val info: (String) -> Unit = { events += "info:$it" }
        val write: (Skill) -> Unit = {
            event("write"); writes += it
            directory?.let { root -> SkillDocuments { root }.write(it) }
            afterWrite?.invoke()
        }
        val execute: (String, Array<Any?>) -> Unit = { statement, args ->
            event("sql"); sql += statement to args.toList()
        }
        val mutations = SkillMutations(snapshot, publish, SkillMutationSql(execute), write,
            { event("remove:$it") }, clock, info)
        val installation = SkillInstallation(snapshot, publish, mutations,
            { id -> event("exists:$id"); directory?.let { File(it, "$id/SKILL.md").exists() } ?: exists },
            write, { statement, args -> execute(statement, args.map { it }.toTypedArray()) }, clock, info)
        fun bundled(text: String = content()) = installation.bundled("skill-creator", "2.0.0", text)
    }

    @Test fun freshInstallPersistsTheDeclaredVersionInTheRegistryAndDocument() {
        val h = Harness(directory = temporary.root); h.bundled()
        val installed = h.state.single()
        assertEquals("2.0.0", installed.version); assertEquals(ImportSource.BUNDLED, installed.importSource)
        assertEquals(100L, installed.installedAt); assertEquals(101L, installed.updatedAt)
        assertTrue(installed.isEnabled); assertEquals(0.0, installed.useCount, 0.0)
        assertEquals("2.0.0", h.sql.single().second[3])
        val parsed = SkillDocumentCodec.decode(File(temporary.root, "skill-creator/SKILL.md").readText())!!
        assertEquals("2.0.0", parsed.version); assertEquals("Packaged body", parsed.body)
    }

    @Test fun repeatingAFreshInstallationDoesNotTriggerASecondUpgrade() {
        val h = Harness(directory = temporary.root); h.bundled(); val before = h.state
        h.events.clear(); h.bundled()
        assertEquals(before, h.state); assertEquals(1, h.sql.size); assertEquals(1, h.writes.size)
        assertEquals(listOf("read", "exists:skill-creator"), h.events)
    }

    @Test fun existingSameOrNewerDocumentsDoNotParseOrRewriteThePackagedContent() {
        for (version in listOf("2.0.0", "3.0.0", "9")) {
            val original = skill(version = version); val h = Harness(listOf(original))
            h.bundled("invalid content")
            assertEquals(listOf(original), h.state); assertTrue(h.sql.isEmpty()); assertTrue(h.writes.isEmpty())
            assertEquals(listOf("read", "exists:skill-creator"), h.events)
        }
    }

    @Test fun upgradesKeepStoredFieldsAndWriteSqlBeforeDocumentAndPublication() {
        val original = skill(version = "1.0.0").copy(importSource = ImportSource.URL)
        val h = Harness(listOf(original)); h.bundled()
        assertEquals(original.copy(description = "Packaged description", version = "2.0.0", body = "Packaged body", updatedAt = 100), h.state.single())
        assertEquals(listOf("read", "clock", "sql", "write", "read", "publish",
            "info:Upgraded bundled skill: skill-creator → v2.0.0"), h.events)
        assertEquals("UPDATE skills SET description=?, version=?, updated_at=? WHERE id=?" to
            listOf("Packaged description", "2.0.0", 100L, "skill-creator"), h.sql.single())
    }

    @Test fun upgradesRetainTheExistingStringVersionComparison() {
        val h = Harness(listOf(skill(version = "10.0.0"))); h.bundled()
        assertEquals("2.0.0", h.state.single().version)
    }

    @Test fun upgradeUsesFirstMatchingMetadataAndReplacesAllLatestMatches() {
        val original = skill(version = "1.0.0"); val other = skill("other")
        val h = Harness(listOf(original, original.copy(name = "Second")))
        h.afterWrite = { h.state = listOf(original.copy(useCount = 80.0), other, original.copy(name = "Concurrent")) }
        h.bundled()
        val upgraded = original.copy(description = "Packaged description", version = "2.0.0", body = "Packaged body", updatedAt = 100)
        assertEquals(listOf(upgraded, other, upgraded), h.state)
    }

    @Test fun malformedPackagedContentDoesNotCreateOrUpgradeSkills() {
        for (initial in listOf(emptyList(), listOf(skill(version = "1.0.0")))) {
            val h = Harness(initial); h.bundled("invalid")
            assertEquals(initial, h.state); assertTrue(h.sql.isEmpty()); assertTrue(h.writes.isEmpty())
        }
    }

    @Test fun missingSameVersionDocumentRecoversBodyWithoutResettingMetadata() {
        val original = skill(body = ""); val h = Harness(listOf(original), temporary.root)
        h.bundled()
        assertEquals(original.copy(body = "Packaged body"), h.state.single())
        assertTrue(h.sql.isEmpty()); assertEquals(1, h.publications)
        assertEquals("Packaged body", SkillDocumentCodec.decode(File(temporary.root, "skill-creator/SKILL.md").readText())!!.body)
        assertFalse("clock" in h.events)
    }

    @Test fun coldStartRecoversTheEmptyBodyLeftByRegistryLoadingAMissingBundledDocument() {
        val values = SkillRegistryLoaderTest.row("skill-creator", "bundled").apply {
            put("version", "2.0.0"); put("is_enabled", 0); put("use_count", 42.0)
        }
        val rows = SkillRegistryLoaderTest.Rows(listOf(values), mutableListOf())
        val loaded = SkillRegistryLoader(temporary.root, { rows.cursor },
            { _, _ -> throw AssertionError("unexpected repair/prune") },
            { throw AssertionError("unexpected discovery") }).load()
        assertTrue(rows.closed); assertEquals("", loaded.single().body)
        val h = Harness(loaded, temporary.root); h.bundled()
        assertEquals(loaded.single().copy(body = "Packaged body"), h.state.single())
        assertFalse(h.state.single().isEnabled); assertEquals(42.0, h.state.single().useCount, 0.0)
        assertTrue(h.sql.isEmpty())
        assertTrue(File(temporary.root, "skill-creator/SKILL.md").isFile)
    }

    @Test fun missingNewerDocumentRetainsKnownLocalBodyAndAllMetadata() {
        val original = skill(version = "3.0.0", body = "Newer local body")
        val h = Harness(listOf(original), temporary.root); h.bundled("invalid packaged content")
        assertEquals(listOf(original), h.state); assertEquals(listOf(original), h.writes)
        assertEquals(0, h.publications); assertTrue(h.sql.isEmpty())
        assertEquals("Newer local body", SkillDocumentCodec.decode(File(temporary.root, "skill-creator/SKILL.md").readText())!!.body)
    }

    @Test fun missingNewerDocumentWithNoKnownBodyUsesPackagedFallbackWithoutDowngradingMetadata() {
        val original = skill(version = "3.0.0", body = "")
        val h = Harness(listOf(original), temporary.root); h.bundled()
        assertEquals(original.copy(body = "Packaged body"), h.state.single())
        assertEquals("3.0.0", h.writes.single().version); assertTrue(h.sql.isEmpty())
    }

    @Test fun recoveryDoesNotEraseWhitespaceOnlyLocalContent() {
        val original = skill(body = " \n "); val h = Harness(listOf(original)); h.exists = false
        h.bundled(); assertEquals(listOf(original), h.writes); assertEquals(0, h.publications)
    }

    @Test fun recoveryWithoutKnownOrParseablePackagedBodyDoesNothing() {
        val original = skill(body = ""); val h = Harness(listOf(original)); h.exists = false
        h.bundled("invalid"); assertTrue(h.writes.isEmpty()); assertEquals(listOf(original), h.state)
    }

    @Test fun failedUpgradeSqlOrWriteSuppressesPublication() {
        for (stage in listOf("sql", "write")) {
            val original = skill(version = "1.0.0"); val h = Harness(listOf(original)); h.failAt = stage
            assertSame(h.failure, runCatching { h.bundled() }.exceptionOrNull())
            assertEquals(listOf(original), h.state); assertEquals(0, h.publications); assertEquals(stage, h.events.last())
        }
    }

    @Test fun failedRecoveryDoesNotPublishTheFallbackBody() {
        val original = skill(body = ""); val h = Harness(listOf(original)); h.exists = false; h.failAt = "write"
        assertSame(h.failure, runCatching { h.bundled() }.exceptionOrNull())
        assertEquals(listOf(original), h.state); assertEquals(0, h.publications); assertTrue(h.sql.isEmpty())
    }

    @Test fun assetReadFailuresInvalidContentAndUnmanagedNamesHaveNoEffects() {
        val h = Harness()
        h.installation.managed { throw AssertionError("asset read") }
        h.installation.managed { "invalid" }
        h.installation.managed { content("ordinary") }
        assertTrue(h.events.isEmpty()); assertTrue(h.state.isEmpty())
    }

    @Test fun managedFreshInstallUsesTheSharedMutationPolicy() {
        val h = Harness(); h.installation.managed { content("Typesafe AI") }
        val installed = h.state.single()
        assertEquals("typesafe-ai", installed.id); assertEquals("2.0.0", installed.version)
        assertEquals(ImportSource.BUNDLED, installed.importSource); assertEquals(1, h.sql.size)
    }

    @Test fun managedUnchangedMetadataSkipsImportEvenWhenStoredNameDiffers() {
        val original = skill("typesafe-ai", body = "Packaged body").copy(description = "Packaged description")
        val h = Harness(listOf(original)); h.installation.managed { content("Typesafe AI") }
        assertEquals(listOf("read", "exists:typesafe-ai"), h.events); assertEquals(listOf(original), h.state)
    }

    @Test fun managedUnchangedButMissingDocumentIsRestoredWithoutMetadataWrites() {
        val original = skill("typesafe-ai", body = "Packaged body").copy(description = "Packaged description")
        val h = Harness(listOf(original), temporary.root); h.installation.managed { content("Typesafe AI") }
        assertEquals(listOf(original), h.writes); assertEquals(listOf(original), h.state)
        assertTrue(h.sql.isEmpty()); assertEquals(0, h.publications)
        assertTrue(File(temporary.root, "typesafe-ai/SKILL.md").exists())
    }

    @Test fun managedRefreshPreservesUrlUsageAndEnabledStateButUpdatesTheSource() {
        val original = skill("typesafe-ai").copy(importSource = ImportSource.FILE)
        val h = Harness(listOf(original)); h.installation.managed { content("Typesafe AI") }
        assertEquals(original.copy(name = "Typesafe AI", description = "Packaged description", body = "Packaged body",
            importSource = ImportSource.BUNDLED, updatedAt = 100), h.state.single())
        assertEquals(1, h.sql.size); assertEquals(1, h.writes.size)
    }

    @Test fun managedSqlAndDocumentFailuresPropagateBeyondTheAssetReadBoundary() {
        for (stage in listOf("sql", "write")) {
            val h = Harness(); h.failAt = stage
            assertSame(h.failure, runCatching { h.installation.managed { content("typesafe-ai") } }.exceptionOrNull())
            assertTrue(h.state.isEmpty()); assertEquals(0, h.publications)
        }
    }

    @Test fun removeManagedIgnoresOrdinaryOrAbsentSkills() {
        val h = Harness(listOf(skill("ordinary")))
        h.installation.removeManaged("ordinary"); assertTrue(h.events.isEmpty())
        h.installation.removeManaged("typesafe-ai"); assertEquals(listOf("read"), h.events)
        assertEquals(1, h.state.size)
    }

    @Test fun removeManagedUsesDatabaseThenFilesThenPublication() {
        val h = Harness(listOf(skill("typesafe-ai"), skill("other")))
        h.installation.removeManaged("typesafe-ai")
        assertEquals(listOf("other"), h.state.map { it.id })
        assertEquals(listOf("read", "sql", "sql", "remove:typesafe-ai", "read", "publish", "info:Deleted skill: typesafe-ai"), h.events)
    }
}
