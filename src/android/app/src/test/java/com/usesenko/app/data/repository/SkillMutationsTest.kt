package com.usesenko.app.data.repository

import com.usesenko.app.data.repository.SkillRepository.ImportSource
import com.usesenko.app.data.repository.SkillRepository.Skill
import org.junit.Assert.*
import org.junit.Test

class SkillMutationsTest {
    internal companion object {
        fun skill(id: String = "id") = Skill(id, "Name", "Description", "3.0", ImportSource.URL,
            false, 11, 12, "Body", "https://original.test", 17.0)
        fun content(name: String = "ID", description: String = "New description") =
            "---\nname: $name\ndescription: $description\nversion: 9.0\n---\nNew body"
    }

    private class Harness(initial: List<Skill> = emptyList()) {
        var state = initial
        val events = mutableListOf<String>()
        val sql = mutableListOf<Pair<String, List<Any?>>>()
        val documents = mutableListOf<Skill>()
        var failAt: String? = null
        var afterWrite: (() -> Unit)? = null
        var onSnapshot: (() -> Unit)? = null
        var tick = 100L
        var publications = 0
        val failure = IllegalStateException("fixture")
        private fun event(value: String) { events += value; if (value == failAt) throw failure }
        val mutations = SkillMutations(
            snapshot = { event("read"); onSnapshot?.invoke(); state },
            publish = { event("publish"); publications++; state = it },
            store = SkillMutationSql { statement, args ->
                val kind = when {
                    statement.startsWith("INSERT") -> "insert"
                    statement.startsWith("DELETE FROM session") -> "deleteOverrides"
                    statement.startsWith("DELETE") -> "delete"
                    statement.startsWith("UPDATE skills SET is_enabled") -> "enable"
                    else -> "update"
                }
                event(kind); sql += statement to args.toList()
            },
            writeDocument = { event("write"); documents += it; afterWrite?.invoke() },
            removeDirectory = { event("remove:$it"); afterWrite?.invoke() },
            clock = { event("clock"); tick++ },
            info = { events += it },
        )
        fun add(name: String = "ID") = mutations.add(name, "Description", "Body", "2.0", ImportSource.FILE, null)
    }

    @Test fun anImportWhoseIdBelongsToABundledOrManagedSkillIsRefusedAndWritesNothing() {
        val bundled = skill("skill-creator").copy(importSource = ImportSource.BUNDLED, body = "Bundled body")
        val managed = skill(SkillRepository.SENKO_MANAGED_IDS.first()).copy(importSource = ImportSource.BUNDLED)
        for (source in listOf(ImportSource.FILE, ImportSource.URL, ImportSource.SESSION)) {
            val h = Harness(listOf(bundled, managed))
            assertNull(h.mutations.importContent(content("Skill Creator"), source, "https://made-up.invalid/x"))
            assertNull(h.mutations.importContent(content(managed.id), source, null))
            assertEquals(listOf(bundled, managed), h.state)
            assertTrue(h.sql.isEmpty()); assertTrue(h.documents.isEmpty()); assertEquals(0, h.publications)
            assertTrue(h.mutations.isReserved("skill-creator")); assertTrue(h.mutations.isReserved(managed.id))
        }
        // A managed name is reserved also while that skill is not installed.
        val empty = Harness()
        assertNull(empty.mutations.importContent(content(managed.id), ImportSource.FILE, null))
        assertTrue(empty.state.isEmpty()); assertTrue(empty.sql.isEmpty())
        // The app's own packaged import still replaces its skill, and a user's skill is replaced as before.
        val own = Harness(listOf(bundled, skill()))
        assertNotNull(own.mutations.importContent(content("Skill Creator"), ImportSource.BUNDLED, null))
        assertNotNull(own.mutations.importContent(content(), ImportSource.FILE, null))
        assertFalse(own.mutations.isReserved("id")); assertFalse(own.mutations.isReserved("made-up-new"))
    }

    @Test fun blankSlugsDoNotReadStateAndDuplicatesDoNotWrite() {
        for (name in listOf("", "雪", "---", "  ")) {
            val h = Harness(); assertNull(h.add(name)); assertTrue(h.events.isEmpty())
        }
        val h = Harness(listOf(skill())); assertNull(h.add()); assertEquals(listOf("read"), h.events)
    }

    @Test fun creationPersistsDocumentBeforePublishingWithTwoDefaultTimestamps() {
        val h = Harness(); val result = h.add()!!
        assertEquals(listOf("read", "clock", "clock", "insert", "write", "read", "publish", "Added skill: id"), h.events)
        assertEquals(100L, result.installedAt); assertEquals(101L, result.updatedAt)
        assertTrue(result.isEnabled); assertEquals(0.0, result.useCount, 0.0)
        assertEquals(listOf(result), h.documents); assertEquals(listOf(result), h.state)
        assertEquals(listOf("id", "ID", "Description", "2.0", "file", null, 1, 100L, 101L), h.sql.single().second)
        assertFalse(h.sql.single().first.contains("use_count"))
    }

    @Test fun creationAppendsToTheLatestSnapshotEvenIfTheIdAppearedDuringPersistence() {
        val h = Harness(); h.afterWrite = { h.state = listOf(skill(), skill("other")) }
        val created = h.add()!!
        assertEquals(listOf(skill(), skill("other"), created), h.state)
    }

    @Test fun missingUpdatesHaveNoSideEffects() {
        val h = Harness(); assertFalse(h.mutations.update("id", null, null, null)); assertEquals(listOf("read"), h.events)
    }

    @Test fun updateKeepsUnspecifiedFieldsAndAllowsExplicitEmptyStrings() {
        val original = skill(); val h = Harness(listOf(original))
        assertTrue(h.mutations.update("id", "", null, ""))
        assertEquals(original.copy(name = "", body = "", updatedAt = 100), h.state.single())
        assertEquals(listOf("read", "clock", "update", "write", "read", "publish"), h.events)
        assertEquals("UPDATE skills SET name=?, description=?, version=?, updated_at=? WHERE id=?", h.sql.single().first)
        assertEquals(listOf("", "Description", "3.0", 100L, "id"), h.sql.single().second)
    }

    @Test fun updateReplacesAllLatestMatchesUsingTheFirstOriginalMatch() {
        val first = skill(); val h = Harness(listOf(first, first.copy(name = "Duplicate")))
        val other = skill("other")
        h.afterWrite = { h.state = listOf(first.copy(name = "Concurrent"), other, first.copy(useCount = 90.0)) }
        h.mutations.update("id", "Edited", null, null)
        val changed = first.copy(name = "Edited", updatedAt = 100)
        assertEquals(listOf(changed, other, changed), h.state)
    }

    @Test fun anUpdateRemovedDuringPersistenceIsNotReinserted() {
        val h = Harness(listOf(skill())); h.afterWrite = { h.state = emptyList() }
        assertTrue(h.mutations.update("id", "Edited", null, null)); assertTrue(h.state.isEmpty())
    }

    @Test fun contentReplacementPreservesUsageEnabledInstallTimeAndAbsentSourceUrl() {
        val original = skill(); val h = Harness(listOf(original))
        val replacement = h.mutations.importContent(content(), ImportSource.SESSION, null)!!
        assertEquals(original.copy(name = "ID", description = "New description", version = "9.0",
            body = "New body", importSource = ImportSource.SESSION, updatedAt = 100), replacement)
        assertEquals(listOf("read", "read", "clock", "update", "write", "read", "publish"), h.events)
        assertEquals("UPDATE skills SET name=?, description=?, version=?, import_source=?, source_url=?, updated_at=? WHERE id=?", h.sql.single().first)
        assertEquals(listOf("ID", "New description", "9.0", "session", "https://original.test", 100L, "id"), h.sql.single().second)
    }

    @Test fun explicitEmptySourceUrlReplacesThePreviousUrl() {
        val h = Harness(listOf(skill()))
        assertEquals("", h.mutations.importContent(content(), ImportSource.FILE, "")!!.sourceURL)
    }

    @Test fun importOfNewContentUsesCreationDefaultsAndParsedVersion() {
        val h = Harness(); val result = h.mutations.importContent(content(), ImportSource.BUNDLED, "url")!!
        assertEquals("9.0", result.version); assertEquals(ImportSource.BUNDLED, result.importSource)
        assertEquals("url", result.sourceURL); assertEquals(100L, result.installedAt)
        assertTrue(result.isEnabled); assertEquals(0.0, result.useCount, 0.0)
        assertEquals(listOf("read", "read", "clock", "clock", "insert", "write", "read", "publish", "Added skill: id"), h.events)
    }

    @Test fun invalidContentAndUnusableNamesDoNotWrite() {
        for (text in listOf("not a document", content("雪"))) {
            val h = Harness(); assertNull(h.mutations.importContent(text, ImportSource.FILE, null)); assertTrue(h.events.isEmpty())
        }
    }

    @Test fun importsKeepTheSeparateExistenceAndSelectionSnapshots() {
        val h = Harness(listOf(skill())); var reads = 0
        h.onSnapshot = { if (++reads == 2) h.state = emptyList() }
        assertThrows(NoSuchElementException::class.java) { h.mutations.importContent(content(), ImportSource.FILE, null) }
        assertTrue(h.sql.isEmpty()); assertEquals(0, h.publications)
    }

    @Test fun deleteWritesBothTablesBeforeFilesAndFiltersTheLatestSnapshot() {
        val h = Harness(listOf(skill())); h.afterWrite = { h.state = listOf(skill(), skill("other"), skill()) }
        h.mutations.delete("id")
        assertEquals(listOf("delete", "deleteOverrides", "remove:id", "read", "publish", "Deleted skill: id"), h.events)
        assertEquals(listOf(skill("other")), h.state)
        assertEquals(listOf("DELETE FROM skills WHERE id=?" to listOf("id"),
            "DELETE FROM session_skill_overrides WHERE skill_id=?" to listOf("id")), h.sql)
    }

    @Test fun deletingAnUnknownIdStillCleansPersistedRowsAndDirectory() {
        val h = Harness(); h.mutations.delete("unknown")
        assertEquals(2, h.sql.size); assertTrue("remove:unknown" in h.events); assertEquals(1, h.publications)
    }

    @Test fun enablingUsesTheLatestSnapshotAndPersistsEvenUnknownIds() {
        for (initial in listOf(emptyList(), listOf(skill(), skill(), skill("other")))) {
            val h = Harness(initial); h.mutations.setEnabled("id", true)
            assertEquals(listOf("enable", "read", "publish"), h.events)
            assertEquals(initial.map { if (it.id == "id") it.copy(isEnabled = true) else it }, h.state)
            assertEquals("UPDATE skills SET is_enabled=? WHERE id=?" to listOf(1, "id"), h.sql.single())
        }
    }

    @Test fun disablingBindsZero() {
        val h = Harness(listOf(skill().copy(isEnabled = true))); h.mutations.setEnabled("id", false)
        assertFalse(h.state.single().isEnabled); assertEquals(listOf(0, "id"), h.sql.single().second)
    }

    @Test fun creationAndReplacementFailuresNeverPublish() {
        for (action in listOf("add", "update", "import")) {
            for (failure in listOf(if (action == "add") "insert" else "update", "write")) {
                val initial = if (action == "add") emptyList() else listOf(skill())
                val h = Harness(initial); h.failAt = failure
                val result = runCatching {
                    when (action) {
                        "add" -> h.add()
                        "update" -> h.mutations.update("id", "New", null, null)
                        else -> h.mutations.importContent(content(), ImportSource.FILE, null)
                    }
                }
                assertSame(h.failure, result.exceptionOrNull()); assertEquals(0, h.publications)
                assertEquals(initial, h.state)
                // A failed write is followed only by the undo of the registry row (see the test below).
                if (failure != "write") { assertEquals(failure, h.events.last()); assertEquals(0, h.sql.size) }
            }
        }
    }

    @Test fun aDocumentThatFailsToWriteUndoesItsRegistryRow() {
        // A new skill: the row that was inserted is deleted again.
        val added = Harness(); added.failAt = "write"
        assertSame(added.failure, runCatching { added.add() }.exceptionOrNull())
        assertTrue(added.sql.first().first.trim().startsWith("INSERT"))
        assertEquals(listOf("id"), added.sql.first { it.first.startsWith("DELETE FROM skills ") }.second)
        // A replaced skill: its row is written back as it was.
        for (action in listOf("update", "import")) {
            val h = Harness(listOf(skill())); h.failAt = "write"
            assertSame(h.failure, runCatching {
                if (action == "update") h.mutations.update("id", "New", null, null) else h.mutations.importContent(content(), ImportSource.FILE, null)
            }.exceptionOrNull())
            val (statement, values) = h.sql.last()
            assertTrue(statement, statement.startsWith("UPDATE skills SET"))
            assertTrue("$values", values.containsAll(listOf("Name", "Description", "3.0", 12L, "id")))
            if (action == "import") assertTrue("$values", values.containsAll(listOf("url", "https://original.test")))
            assertEquals(listOf(skill()), h.state); assertEquals(0, h.publications)
        }
    }

    @Test fun deletionFailuresStopAtTheFailingStageAndDoNotPublish() {
        for (failure in listOf("delete", "deleteOverrides", "remove:id")) {
            val h = Harness(listOf(skill())); h.failAt = failure
            assertSame(h.failure, runCatching { h.mutations.delete("id") }.exceptionOrNull())
            assertEquals(listOf(skill()), h.state); assertEquals(0, h.publications); assertEquals(failure, h.events.last())
        }
    }

    @Test fun failedEnableDoesNotReadOrPublishState() {
        val h = Harness(); h.failAt = "enable"
        assertSame(h.failure, runCatching { h.mutations.setEnabled("id", true) }.exceptionOrNull())
        assertEquals(listOf("enable"), h.events)
    }

    @Test fun idsKeepAsciiRunsAndNormalizeSeparatorsAfterUnicodeLowercasing() {
        for ((name, id) in listOf(" A__B..9 " to "a-b-9", "İ" to "i", "雪" to "", "Straße" to "stra-e",
            "a雪b" to "a-b", "---abc---" to "abc", "A\nB" to "a-b")) {
            assertEquals(name, id, SkillMutations.idForName(name))
        }
    }
}
