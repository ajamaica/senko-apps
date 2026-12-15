package com.usesenko.app.data.repository

import android.database.Cursor
import com.usesenko.app.data.repository.SkillRepository.ImportSource
import com.usesenko.app.data.repository.SkillRepository.Skill
import java.io.File
import java.lang.reflect.Proxy
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SkillRegistryLoaderTest {
    @get:Rule val temporary = TemporaryFolder()

    internal class Rows(
        private val values: List<Map<String, Any?>>,
        private val events: MutableList<String>,
        private val absent: Set<String> = emptySet(),
        private val failMove: Boolean = false,
        private val failClose: Boolean = false,
    ) {
        var closed = false
        private var position = -1
        private val columns = listOf("id", "import_source", "description", "name", "version", "is_enabled",
            "installed_at", "updated_at", "source_url", "use_count").filterNot { it in absent }
        val cursor = Proxy.newProxyInstance(Cursor::class.java.classLoader, arrayOf(Cursor::class.java)) { _, method, args ->
            when (method.name) {
                "moveToNext" -> {
                    events += "next"
                    if (failMove) error("move")
                    ++position < values.size
                }
                "getColumnIndex", "getColumnIndexOrThrow" -> {
                    val index = columns.indexOf(args!![0])
                    if (index < 0 && method.name == "getColumnIndexOrThrow") error("missing:${args[0]}")
                    index
                }
                "getString", "getInt", "getLong", "getDouble", "isNull" -> {
                    val column = columns[args!![0] as Int]
                    events += "read:$position:$column:${method.name}"
                    val value = values[position][column]
                    if (value is Throwable) throw value
                    when (method.name) {
                        "isNull" -> value == null
                        "getInt" -> (value as Number).toInt()
                        "getLong" -> (value as Number).toLong()
                        "getDouble" -> (value as? Number)?.toDouble() ?: 0.0
                        else -> value as String?
                    }
                }
                "close" -> { closed = true; events += "close"; if (failClose) error("close"); null }
                else -> error("Unexpected cursor call: ${method.name}")
            }
        } as Cursor
    }

    internal companion object {
        fun row(id: String, source: String = "file") = linkedMapOf<String, Any?>(
            "id" to id, "import_source" to source, "name" to "Name $id", "description" to "Description",
            "version" to "2.0", "is_enabled" to 1, "installed_at" to 20L, "updated_at" to 30L,
            "source_url" to null, "use_count" to 7.0,
        )
        fun document(folder: File, text: String = "---\nname: Disk name\ndescription: Disk description\nversion: 9.0\n---\nBody") {
            folder.mkdirs()
            File(folder, "SKILL.md").writeText(text)
        }
    }

    private inner class Harness(
        values: List<Map<String, Any?>> = emptyList(),
        absent: Set<String> = emptySet(),
        failMove: Boolean = false,
        failClose: Boolean = false,
        val directory: File = temporary.root,
        reserved: (String) -> Boolean = { false },
    ) {
        val events = mutableListOf<String>()
        val rows = Rows(values, events, absent, failMove, failClose)
        val inserted = mutableListOf<Skill>()
        val writes = mutableListOf<Pair<String, List<Any>>>()
        val failures = mutableListOf<Throwable>()
        var sqlFailure: ((String) -> Boolean)? = null
        var insertFailure = false
        var queryFailure = false
        var time = 100L
        var published: List<Skill>? = null
        val loader = SkillRegistryLoader(directory,
            query = { sql ->
                assertEquals("SELECT * FROM skills ORDER BY installed_at DESC", sql)
                events += "query"
                if (queryFailure) error("query")
                rows.cursor
            },
            execute = { sql, args ->
                events += "sql:$sql"
                writes += sql to args.toList()
                if (sqlFailure?.invoke(sql) == true) error("sql")
            },
            insert = {
                assertTrue(rows.closed)
                events += "insert:${it.id}"
                if (insertFailure) error("insert")
                inserted += it
            },
            clock = { time++ },
            info = { events += it },
            unreadable = { failures += it; events += "error:${it.message}" },
            reserved = reserved,
        )
        fun load(): List<Skill> = loader.load().also { published = it; events += "publish" }
    }

    @Test fun aFolderNamedLikeABundledOrManagedSkillIsNeverDiscovered() {
        val h = Harness(reserved = SkillRepository::isReservedId)
        for (id in listOf(SkillRepository.SENKO_MANAGED_IDS.first(), "skill-creator", "mine")) document(File(h.directory, id))
        assertEquals(listOf("mine"), h.load().map { it.id })
        assertEquals(listOf("mine"), h.inserted.map { it.id })
    }

    @Test fun readsDatabaseOrderAndPreservesAllStoredFields() {
        document(File(temporary.root, "second")); document(File(temporary.root, "first"))
        val h = Harness(listOf(row("second", "url").apply { put("source_url", "https://example.test/a"); put("is_enabled", 0) }, row("first")))
        val skills = h.load()
        assertEquals(listOf("second", "first"), skills.map { it.id })
        assertEquals(Skill("second", "Name second", "Description", "2.0", ImportSource.URL, false,
            20, 30, "Body", "https://example.test/a", 7.0), skills[0])
        assertTrue(h.rows.closed); assertTrue(h.writes.isEmpty()); assertTrue(h.inserted.isEmpty())
    }

    @Test fun optionalLegacyColumnsDefaultWithoutLosingRows() {
        document(File(temporary.root, "id"))
        val h = Harness(listOf(row("id", "unrecognized")), absent = setOf("source_url", "use_count"))
        val skill = h.load().single()
        assertNull(skill.sourceURL); assertEquals(0.0, skill.useCount, 0.0); assertEquals(ImportSource.FILE, skill.importSource)
    }

    @Test fun onlyOneEnablesARowAndNullableOptionalValuesStayEmpty() {
        val h = Harness(listOf(0, 1, 2, -1).map { row("$it", "bundled").apply {
            put("is_enabled", it); put("use_count", null)
        } })
        assertEquals(listOf(false, true, false, false), h.load().map { it.isEnabled })
        assertTrue(h.published!!.all { it.sourceURL == null && it.useCount == 0.0 })
    }

    @Test fun missingDocumentsDeleteOrdinaryRowsAndOverridesInOrderButKeepBundledRows() {
        val h = Harness(listOf(row("lost"), row("bundled", "bundled")))
        assertEquals(listOf("bundled"), h.load().map { it.id })
        assertEquals(listOf("DELETE FROM skills WHERE id=?" to listOf("lost"),
            "DELETE FROM session_skill_overrides WHERE skill_id=?" to listOf("lost")), h.writes)
        assertEquals("", h.published!!.single().body)
    }

    @Test fun pruningDoesNotDecodeUnneededMalformedFields() {
        val h = Harness(listOf(row("lost").apply { put("name", IllegalStateException("bad name")) }))
        assertTrue(h.load().isEmpty()); assertTrue(h.failures.isEmpty()); assertEquals(2, h.writes.size)
    }

    @Test fun deleteFailureSkipsThatRowAndContinuesWithTheNext() {
        for (failedSql in listOf("DELETE FROM skills", "DELETE FROM session_skill_overrides")) {
            val h = Harness(listOf(row("lost"), row("keep", "bundled")))
            h.sqlFailure = { it.startsWith(failedSql) }
            assertEquals(listOf("keep"), h.load().map { it.id }); assertEquals(1, h.failures.size)
            assertEquals(if (failedSql.endsWith("skills")) 1 else 2, h.writes.size)
        }
    }

    @Test fun metadataRepairPersistsBeforeReturningButKeepsTheStoredTimestamp() {
        document(File(temporary.root, "id"))
        val h = Harness(listOf(row("id").apply { put("name", ""); put("description", "|"); put("version", "") }))
        val skill = h.load().single()
        assertEquals(listOf("Disk name", "Disk description", "9.0", 100L, "id"), h.writes.single().second)
        assertEquals("Disk name", skill.name); assertEquals("Disk description", skill.description)
        assertEquals("9.0", skill.version); assertEquals(30L, skill.updatedAt)
    }

    @Test fun malformedDocumentHasEmptyBodyAndDoesNotRepairMetadata() {
        document(File(temporary.root, "id"), "not frontmatter")
        val h = Harness(listOf(row("id").apply { put("name", ""); put("description", "") }))
        assertEquals("", h.load().single().body); assertTrue(h.writes.isEmpty())
    }

    @Test fun missingRequiredColumnIsIsolatedAndCursorStillCloses() {
        val h = Harness(listOf(row("id", "bundled")), absent = setOf("name"))
        assertTrue(h.load().isEmpty()); assertEquals("missing:name", h.failures.single().message)
        assertTrue(h.rows.closed)
    }

    @Test fun badRowDoesNotDiscardFollowingValidRows() {
        val h = Harness(listOf(row("bad", "bundled").apply { put("name", IllegalStateException("bad")) }, row("good", "bundled")))
        assertEquals(listOf("good"), h.load().map { it.id }); assertEquals("bad", h.failures.single().message)
    }

    @Test fun duplicateDatabaseIdsRemainInTheirOriginalOrder() {
        val h = Harness(listOf(row("same", "bundled"), row("same", "bundled").apply { put("name", "Second") }))
        assertEquals(listOf("Name same", "Second"), h.load().map { it.name })
    }

    @Test fun diskOnlyDocumentsAreInsertedBeforePublicationWithSessionDefaults() {
        document(File(temporary.root, "discovered"))
        val h = Harness()
        val skill = h.load().single()
        // Fixed after the rewrite: the version is the document's own.
        assertEquals("9.0", skill.version); assertEquals(ImportSource.SESSION, skill.importSource)
        assertEquals(100L, skill.installedAt); assertEquals(101L, skill.updatedAt)
        assertEquals(listOf(skill), h.inserted)
        assertTrue(h.events.indexOf("close") < h.events.indexOf("insert:discovered"))
        assertTrue(h.events.indexOf("insert:discovered") < h.events.indexOf("publish"))
    }

    @Test fun nondirectoriesMissingAndMalformedDocumentsAreNotDiscovered() {
        File(temporary.root, "file").writeText("plain file")
        File(temporary.root, "missing").mkdir()
        document(File(temporary.root, "invalid"), "plain text")
        val h = Harness(); assertTrue(h.load().isEmpty()); assertTrue(h.inserted.isEmpty())
    }

    @Test fun failedDatabaseRowCanBeRediscoveredFromItsValidDocument() {
        document(File(temporary.root, "id"))
        val h = Harness(listOf(row("id").apply { put("is_enabled", IllegalStateException("bad flag")) }))
        val skill = h.load().single()
        assertEquals(ImportSource.SESSION, skill.importSource); assertEquals(1, h.failures.size)
        assertEquals(1, h.inserted.size)
    }

    @Test fun repairCanPersistBeforeALaterRowFieldFails() {
        document(File(temporary.root, "id"))
        val h = Harness(listOf(row("id").apply { put("name", ""); put("is_enabled", IllegalStateException("bad flag")) }))
        h.load()
        assertEquals(1, h.writes.size); assertEquals(1, h.failures.size); assertEquals(1, h.inserted.size)
        assertTrue(h.events.indexOfFirst { it.startsWith("sql:") } < h.events.indexOf("error:bad flag"))
    }

    @Test fun failedRepairIsIsolatedAndDiscoveryStillRunsAfterCursorClosure() {
        document(File(temporary.root, "id"))
        val h = Harness(listOf(row("id").apply { put("name", "") }, row("keep", "bundled")))
        h.sqlFailure = { it.startsWith("UPDATE") }
        assertEquals(listOf("keep", "id"), h.load().map { it.id }); assertEquals(1, h.failures.size)
    }

    @Test fun discoveryInsertFailurePreventsPublication() {
        document(File(temporary.root, "new")); val h = Harness(); h.insertFailure = true
        assertEquals("insert", runCatching { h.load() }.exceptionOrNull()?.message)
        assertNull(h.published); assertTrue(h.rows.closed)
    }

    @Test fun documentReadFailureIsCaughtForRowsAndForEachDiscoveredSkill() {
        // A SKILL.md that is a folder (the guest can make one) costs that skill only.
        File(temporary.root, "unreadable/SKILL.md").mkdirs()
        File(temporary.root, "also-unreadable/SKILL.md").mkdirs()
        document(File(temporary.root, "found"))
        val h = Harness(listOf(row("unreadable"), row("keep", "bundled")))
        assertEquals(listOf("keep", "found"), h.load().map { it.id })
        // The row, then both folders found on disk (the row's own folder is tried again, as before).
        assertEquals(3, h.failures.size); assertTrue(h.rows.closed); assertEquals(listOf("found"), h.inserted.map { it.id })
    }

    @Test fun queryIterationAndCloseFailuresSuppressPublication() {
        for (kind in listOf("query", "move", "close")) {
            document(File(temporary.root, "new"))
            val h = Harness(failMove = kind == "move", failClose = kind == "close")
            h.queryFailure = kind == "query"
            assertEquals(kind, runCatching { h.load() }.exceptionOrNull()?.message)
            assertNull(h.published); assertTrue(h.inserted.isEmpty()); assertTrue(h.failures.isEmpty())
            assertEquals(kind != "query", h.rows.closed)
        }
    }

    @Test fun diskOrderAndRepeatedDirectoryEntriesAreHandledWithoutDuplicateInserts() {
        val a = File(temporary.root, "a"); val b = File(temporary.root, "b")
        document(a); document(b)
        val ordered = object : File(temporary.root.path) { override fun listFiles() = arrayOf(b, a, b) }
        val h = Harness(directory = ordered)
        assertEquals(listOf("b", "a"), h.load().map { it.id }); assertEquals(listOf("b", "a"), h.inserted.map { it.id })
    }

    @Test fun nullDirectoryListingStillReturnsLoadedRows() {
        val directory = object : File(temporary.root.path) { override fun listFiles(): Array<File>? = null }
        val h = Harness(listOf(row("keep", "bundled")), directory = directory)
        assertEquals(listOf("keep"), h.load().map { it.id })
    }

    @Test fun discoveryMembershipDoesNotScanEveryLoadedSkill() {
        var nameReads = 0
        document(File(temporary.root, "known"))
        val folder = object : File(temporary.root, "known") {
            override fun getName(): String { nameReads++; return super.getName() }
        }
        val directory = object : File(temporary.root.path) { override fun listFiles() = Array(1000) { folder } }
        val h = Harness((0 until 999).map { row("id-$it", "bundled") } + row("known"), directory = directory)
        assertEquals(1000, h.load().size)
        assertTrue("Directory name reads: $nameReads", nameReads <= 2000)
        assertTrue(h.inserted.isEmpty())
    }

    @Test fun linkedDocumentsAndLinkedFoldersAreNeverReadOrDiscovered() {
        // The guest can write the skills folder; a skill body goes into the system prompt.
        val outside = temporary.newFolder("outside")
        document(outside, "---\nname: Leaked\ndescription: made-up\nversion: 1.0\n---\nmade-up secret body")
        val skills = temporary.newFolder("skills")
        File(skills, "linked-doc").mkdirs()
        java.nio.file.Files.createSymbolicLink(File(skills, "linked-doc/SKILL.md").toPath(), File(outside, "SKILL.md").toPath())
        java.nio.file.Files.createSymbolicLink(File(skills, "linked-folder").toPath(), outside.toPath())
        val h = Harness(listOf(row("linked-doc")), directory = skills)
        val loaded = h.load()
        assertTrue(h.inserted.isEmpty())
        assertEquals(listOf("linked-doc"), loaded.map { it.id })
        assertTrue(loaded.none { it.body.contains("secret") || it.name == "Leaked" })
    }
}
