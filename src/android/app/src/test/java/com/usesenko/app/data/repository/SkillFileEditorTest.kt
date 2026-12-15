package com.usesenko.app.data.repository

import com.usesenko.app.data.repository.SkillRepository.Skill
import com.usesenko.app.data.repository.SkillRepository.ImportSource
import java.io.File
import java.nio.file.Files
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SkillFileEditorTest {
    @get:Rule val temporary = TemporaryFolder()
    internal companion object {
        fun skill(id: String = "id", source: ImportSource = ImportSource.FILE) =
            Skill(id, "Stored", "Stored description", "1.0", source, false, 11, 12, "Stored body", "url", 17.0)
        fun content(name: String = "Changed") = "---\nname: $name\ndescription: Changed description\nversion: 9.0\n---\nChanged body"
        fun document(root: File, id: String = "id", content: String = content()): File =
            File(root, "$id/SKILL.md").apply { parentFile!!.mkdirs(); writeText(content) }
        fun link(file: File, target: File) { file.parentFile!!.mkdirs(); Files.createSymbolicLink(file.toPath(), target.toPath()) }
    }

    private inner class Harness(initial: List<Skill> = listOf(skill()), val root: File = File(temporary.root, "skills")) {
        var state = initial
        val events = mutableListOf<String>()
        val sql = mutableListOf<Pair<String, List<Any?>>>()
        var afterPersist: (() -> Unit)? = null
        var onDirectory: (() -> Unit)? = null
        var failSql = false
        var failPublish = false
        var publications = 0
        val error = IllegalStateException("fixture")
        private val snapshot: () -> List<Skill> = { events += "read"; state }
        private val publish: (List<Skill>) -> Unit = {
            events += "publish"; if (failPublish) throw error
            state = it; publications++
        }
        private val store = SkillMutationSql { statement, args ->
            events += "sql"; if (failSql) throw error
            sql += statement to args.toList(); afterPersist?.invoke()
        }
        private val documents = SkillDocuments { root }
        private val mutations = SkillMutations(snapshot, publish, store, documents::write,
            { events += "remove:$it"; documents.remove(it) }, { 100L }, { events += it })
        val editor = SkillFileEditor(
            directory = { onDirectory?.invoke(); root },
            snapshot = snapshot, publish = publish,
            persistMetadata = { store.update(it, includeSource = false) },
            remove = mutations::delete,
            clock = { events += "clock"; 100L }, info = { events += it },
        )
    }

    @Test fun rescanReadsTheDocumentAndPersistsMetadataBeforePublishing() {
        val original = skill(source = ImportSource.URL); val h = Harness(listOf(original))
        val file = document(h.root); val text = file.readText()
        val result = h.editor.rescan("id")!!
        assertEquals(original.copy(name = "Changed", description = "Changed description", version = "9.0", body = "Changed body", updatedAt = 100), result)
        assertEquals(listOf(result), h.state); assertEquals(text, file.readText())
        assertEquals(listOf("read", "clock", "sql", "read", "publish"), h.events)
        assertEquals("UPDATE skills SET name=?, description=?, version=?, updated_at=? WHERE id=?" to
            listOf("Changed", "Changed description", "9.0", 100L, "id"), h.sql.single())
    }

    @Test fun rescanUsesFirstMatchingMetadataAndReplacesEveryLatestMatch() {
        val first = skill(); val h = Harness(listOf(first, first.copy(name = "Second")))
        document(h.root); val other = skill("other")
        h.afterPersist = { h.state = listOf(first.copy(useCount = 90.0), other, first.copy(name = "Concurrent")) }
        val result = h.editor.rescan("id")!!
        assertEquals(listOf(result, other, result), h.state); assertEquals(first.useCount, result.useCount, 0.0)
    }

    @Test fun rescanDoesNotReinsertAnIdRemovedDuringPersistence() {
        val h = Harness(); document(h.root); h.afterPersist = { h.state = emptyList() }
        assertNotNull(h.editor.rescan("id")); assertTrue(h.state.isEmpty())
    }

    @Test fun unknownRescanDoesNotTouchTheFilesystem() {
        val h = Harness(emptyList()); h.onDirectory = { throw AssertionError("unexpected filesystem access") }
        assertNull(h.editor.rescan("id")); assertEquals(listOf("read"), h.events)
    }

    @Test fun missingOrdinaryDocumentDeletesMetadataOverridesAndRemainingDirectory() {
        val h = Harness(); val sibling = File(h.root, "id/file").apply { parentFile!!.mkdirs(); writeText("old") }
        assertNull(h.editor.rescan("id")); assertTrue(h.state.isEmpty()); assertFalse(sibling.exists())
        assertEquals(listOf("DELETE FROM skills WHERE id=?" to listOf("id"),
            "DELETE FROM session_skill_overrides WHERE skill_id=?" to listOf("id")), h.sql)
        assertEquals(listOf("read", "sql", "sql", "remove:id", "read", "publish", "Deleted skill: id",
            "Rescan found no SKILL.md — removed orphan skill: id"), h.events)
    }

    @Test fun missingBundledDocumentIsKeptForInstallationRecovery() {
        val original = skill(source = ImportSource.BUNDLED); val h = Harness(listOf(original))
        assertNull(h.editor.rescan("id")); assertEquals(listOf(original), h.state); assertTrue(h.sql.isEmpty())
    }

    @Test fun malformedDocumentDoesNotDeleteOrPublish() {
        val h = Harness(); document(h.root, content = "not frontmatter")
        assertNull(h.editor.rescan("id")); assertEquals(listOf(skill()), h.state); assertTrue(h.sql.isEmpty())
    }

    @Test fun rescanReadAndSqlFailuresPropagateWithoutPublication() {
        val h = Harness(); File(h.root, "id/SKILL.md").mkdirs()
        assertThrows(java.io.IOException::class.java) { h.editor.rescan("id") }
        assertEquals(0, h.publications); assertTrue(h.sql.isEmpty())
        File(h.root, "id/SKILL.md").delete(); document(h.root); h.failSql = true
        assertSame(h.error, runCatching { h.editor.rescan("id") }.exceptionOrNull())
        assertEquals(listOf(skill()), h.state); assertEquals(0, h.publications)
    }

    @Test fun missingDocumentDeletionFailureDoesNotReportSuccessfulPruning() {
        val h = Harness(); h.failSql = true
        assertSame(h.error, runCatching { h.editor.rescan("id") }.exceptionOrNull())
        assertEquals(listOf("read", "sql"), h.events); assertEquals(listOf(skill()), h.state)
    }

    @Test fun nestedFilesCanBeReadAndWrittenWithoutMetadataChanges() {
        val h = Harness(); assertTrue(h.editor.write("id", "scripts/雪.txt", "snow\n雪"))
        assertEquals("snow\n雪", h.editor.read("id", "scripts/雪.txt")); assertTrue(h.events.isEmpty())
        assertEquals("snow\n雪", File(h.root, "id/scripts/雪.txt").readText())
    }

    @Test fun readsReturnNullForMissingFilesAndDirectories() {
        val h = Harness(); File(h.root, "id/folder").mkdirs()
        assertNull(h.editor.read("id", "folder")); assertNull(h.editor.read("id", "missing"))
        assertTrue(h.events.isEmpty())
    }

    @Test fun writingAnUnknownSkillStillCreatesTheFileWithoutRegisteringIt() {
        val h = Harness(emptyList()); assertTrue(h.editor.write("unknown", "SKILL.md", content()))
        assertTrue(File(h.root, "unknown/SKILL.md").isFile); assertTrue(h.state.isEmpty()); assertTrue(h.sql.isEmpty())
    }

    @Test fun rootDocumentWritesRescanAfterSaving() {
        val h = Harness(); assertTrue(h.editor.write("id", "SKILL.md", content()))
        assertEquals("Changed", h.state.single().name); assertEquals(1, h.sql.size)
    }

    @Test fun malformedRootDocumentWritesSucceedWithoutChangingMetadata() {
        val h = Harness(); assertTrue(h.editor.write("id", "SKILL.md", "invalid"))
        assertEquals("invalid", h.editor.read("id", "SKILL.md")); assertEquals(listOf(skill()), h.state)
    }

    @Test fun nestedAndDotPrefixedDocumentPathsDoNotTriggerRescans() {
        val h = Harness()
        assertTrue(h.editor.write("id", "scripts/SKILL.md", content()))
        assertTrue(h.editor.write("id", "./SKILL.md", content()))
        assertTrue(h.events.isEmpty()); assertEquals(listOf(skill()), h.state)
    }

    @Test fun lowercaseRootNameRetainsCaseInsensitiveRescanTrigger() {
        val h = Harness(listOf(skill(source = ImportSource.BUNDLED)))
        assertTrue(h.editor.write("id", "skill.md", content()))
        assertTrue("read" in h.events)
        // Whether the uppercase path exists depends on the host filesystem's case sensitivity.
        if (File(h.root, "id/SKILL.md").exists()) assertEquals("Changed", h.state.single().name)
        else assertTrue(h.sql.isEmpty())
    }

    @Test fun aFailedRescanReturnsFalseAfterTheFileWasWritten() {
        val h = Harness(); h.failSql = true
        assertFalse(h.editor.write("id", "SKILL.md", content()))
        assertEquals(content(), File(h.root, "id/SKILL.md").readText())
        assertEquals(listOf(skill()), h.state); assertEquals(0, h.publications)
    }

    @Test fun writingOverADirectoryReturnsFalse() {
        val h = Harness(); File(h.root, "id/folder").mkdirs()
        assertFalse(h.editor.write("id", "folder", "text")); assertTrue(h.events.isEmpty())
    }

    @Test fun rejectedPathsCannotCreateParentsOrMutateState() {
        val h = Harness()
        for (path in listOf("", ".", "../external", "a..b", "nested/../../external", "/absolute")) {
            assertNull(h.editor.read("id", path)); assertFalse(h.editor.write("id", path, "bad"))
        }
        assertFalse(h.root.exists()); assertTrue(h.events.isEmpty())
    }

    @Test fun invalidSkillIdsCannotReadWriteOrRescanOutsideTheirDirectory() {
        val external = temporary.newFolder("external"); File(external, "SKILL.md").writeText(content("External"))
        val h = Harness(listOf(skill("../external")))
        for (id in listOf("", ".", "..", "../external", "nested/id", "/absolute")) {
            assertNull(h.editor.read(id, "SKILL.md")); assertFalse(h.editor.write(id, "SKILL.md", "bad"))
            assertNull(h.editor.rescan(id))
        }
        assertEquals(content("External"), File(external, "SKILL.md").readText()); assertTrue(h.sql.isEmpty())
    }

    @Test fun externalFileLinksCannotBeReadOrOverwritten() {
        val h = Harness(); val external = temporary.newFile("external").apply { writeText("private") }
        link(File(h.root, "id/link"), external)
        assertNull(h.editor.read("id", "link")); assertFalse(h.editor.write("id", "link", "bad"))
        assertEquals("private", external.readText()); assertTrue(h.events.isEmpty())
    }

    @Test fun externalDirectoryLinksCannotCreateOutsideParentsOrFiles() {
        val h = Harness(); val external = temporary.newFolder("external")
        File(external, "private").writeText("private"); link(File(h.root, "id/link"), external)
        assertNull(h.editor.read("id", "link/private"))
        assertFalse(h.editor.write("id", "link/new/secret", "bad")); assertFalse(File(external, "new").exists())
    }

    @Test fun externalLinkWritesLeaveTargetsUntouched() {
        val h = Harness(); val external = temporary.newFile("external").apply { writeText("keep") }
        link(File(h.root, "id/link"), external)
        assertFalse(h.editor.write("id", "link", "bad")); assertEquals("keep", external.readText())
    }

    @Test fun externalDirectoryLinkWritesDoNotCreateParents() {
        val h = Harness(); val external = temporary.newFolder("external")
        link(File(h.root, "id/link"), external)
        assertFalse(h.editor.write("id", "link/new/file", "bad")); assertFalse(File(external, "new").exists())
    }

    @Test fun aSkillDirectoryLinkOutsideTheRegistryIsRejected() {
        val h = Harness(); val external = temporary.newFolder("external")
        File(external, "SKILL.md").writeText(content("External")); link(File(h.root, "id"), external)
        assertNull(h.editor.read("id", "SKILL.md")); assertFalse(h.editor.write("id", "SKILL.md", "bad"))
        assertNull(h.editor.rescan("id")); assertTrue(h.sql.isEmpty()); assertEquals(listOf(skill()), h.state)
    }

    @Test fun rescanCannotImportMetadataThroughAnExternalDocumentLink() {
        val h = Harness(); val external = temporary.newFile("external").apply { writeText(content("External")) }
        link(File(h.root, "id/SKILL.md"), external)
        assertNull(h.editor.rescan("id")); assertTrue(h.sql.isEmpty()); assertEquals(listOf(skill()), h.state)
    }

    @Test fun internalFileAndDirectoryAliasesRemainUsable() {
        val h = Harness(); val dir = File(h.root, "id").apply { mkdirs() }
        val actual = File(dir, "actual").apply { writeText("old") }; link(File(dir, "alias"), actual)
        assertEquals("old", h.editor.read("id", "alias")); assertTrue(h.editor.write("id", "alias", "new"))
        assertEquals("new", actual.readText())
        link(File(h.root, "other-id"), dir)
        assertEquals("new", h.editor.read("other-id", "actual"))
    }

    @Test fun documentLinksIntoOtherSkillsAreRejected() {
        val h = Harness(); val target = document(h.root, "other")
        link(File(h.root, "id/SKILL.md"), target)
        assertNull(h.editor.read("id", "SKILL.md")); assertFalse(h.editor.write("id", "SKILL.md", "bad"))
        assertNull(h.editor.rescan("id")); assertEquals(content(), target.readText())
    }

    @Test fun destinationIsRecheckedAfterCreatingParents() {
        val h = Harness(); val external = temporary.newFolder("external"); var calls = 0
        h.onDirectory = {
            if (++calls == 2) {
                val nested = File(h.root, "id/nested"); assertTrue(nested.delete()); link(nested, external)
            }
        }
        assertFalse(h.editor.write("id", "nested/file", "bad")); assertFalse(File(external, "file").exists())
    }

    @Test fun symlinkLoopsAreRejectedWithoutLeakingIoExceptions() {
        val h = Harness(); val loop = File(h.root, "id/loop"); link(loop, loop)
        assertNull(h.editor.read("id", "loop")); assertFalse(h.editor.write("id", "loop", "bad"))
    }
}
