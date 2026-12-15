package com.usesenko.app.data.repository

import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

class SkillArchiveFilesTest {
    @get:Rule val temporary = TemporaryFolder()
    private val staging by lazy { temporary.newFolder("staging") }
    /** The app-private folder an import works in, outside the skills folder the sandbox can write to. */
    private val imports by lazy { temporary.newFolder("imports") }
    private val files by lazy { SkillArchiveFiles(staging = { staging }, workspaces = { imports }) }
    private val unplanned: (String) -> File? = { throw AssertionError("a destination was planned") }
    private fun archive(vararg entries: Pair<String, String>): ByteArrayInputStream {
        val bytes = ByteArrayOutputStream()
        ZipOutputStream(bytes).use { zip ->
            for ((name, data) in entries) {
                zip.putNextEntry(ZipEntry(name))
                zip.write(data.toByteArray())
                zip.closeEntry()
            }
        }
        return ByteArrayInputStream(bytes.toByteArray())
    }
    private fun write(root: File, path: String, value: String = path): File =
        File(root, path).apply { parentFile!!.mkdirs(); writeText(value) }
    private fun read(zip: File) = SkillArchiveReader.read(zip.inputStream()).map { it.name to it.data.toString(Charsets.UTF_8) }
    private fun import(input: ByteArrayInputStream, root: File): String? =
        files.importArchive(input, { root }) { content -> write(root, "SKILL.md", content); "imported" }

    @Test fun theFilesAreInPlaceWhenTheDocumentIsImportedAndTheDocumentComesLast() {
        val root = File(temporary.newFolder(), "skill")
        val result = files.importArchive(archive("SKILL.md" to "source", "scripts/run" to "run"), { root }) { content ->
            // Everything else has been validated, staged and moved before the registry is touched.
            assertEquals("run", File(root, "scripts/run").readText())
            assertFalse(File(root, "SKILL.md").exists())
            write(root, "SKILL.md", "normalized:$content")
            "result"
        }
        assertEquals("result", result)
        assertEquals("normalized:source", File(root, "SKILL.md").readText())
        assertEquals("run", File(root, "scripts/run").readText())
        assertTrue("nothing is left in the staging folder", staging.list()!!.isEmpty())
    }

    @Test fun aRefusedOrFailedImportLeavesTheSkillExactlyAsItWas() {
        // An existing skill with a document, a file the archive would replace, and a file where it needs a folder.
        fun existing(): File = temporary.newFolder().also { root ->
            write(root, "SKILL.md", "old document"); write(root, "first", "old first"); write(root, "collision", "existing file")
        }
        fun assertUntouched(root: File) {
            assertEquals("old document", File(root, "SKILL.md").readText())
            assertEquals("old first", File(root, "first").readText())
            assertEquals("existing file", File(root, "collision").readText())
            assertEquals(setOf("SKILL.md", "first", "collision"), root.list()!!.toSet())
            assertTrue(staging.list()!!.isEmpty())
        }
        // A file where a folder is needed: refused by the plan, before the registry is asked for anything.
        existing().let { root ->
            assertNull(files.importArchive<String>(archive("SKILL.md" to "new", "first" to "new first", "collision/child" to "fails", "last" to "new"), { root }) {
                throw AssertionError("the registry was touched")
            })
            assertUntouched(root)
        }
        // A folder where a file is needed.
        existing().let { root ->
            File(root, "collision").delete(); write(root, "collision/inner", "x"); File(root, "collision/inner").delete()
            assertNull(files.importArchive<String>(archive("SKILL.md" to "new", "first" to "new first", "collision" to "fails"), { root }) {
                throw AssertionError("the registry was touched")
            })
            assertEquals("old first", File(root, "first").readText())
        }
        // The registry refuses the document after the files were moved: every file is put back.
        existing().let { root ->
            assertNull(files.importArchive<String>(archive("SKILL.md" to "new", "first" to "new first", "added/deep" to "new"), { root }) { null })
            assertUntouched(root)
        }
        // The registry fails: the same, and the failure is passed on.
        existing().let { root ->
            val failure = IllegalStateException("made-up failure")
            assertSame(failure, runCatching {
                files.importArchive<String>(archive("SKILL.md" to "new", "first" to "new first", "added/deep" to "new"), { root }) { throw failure }
            }.exceptionOrNull())
            assertUntouched(root)
        }
        // A new skill whose document is refused leaves no folder at all.
        File(temporary.newFolder(), "new-skill").let { root ->
            assertNull(files.importArchive<String>(archive("SKILL.md" to "new", "a/b" to "x"), { root }) { null })
            assertFalse(root.exists())
        }
    }

    /** What a process death looks like to the import: not an exception it may handle. */
    private class SimulatedCrash(point: String) : Error("made-up crash at $point")

    /** A skills folder with one skill `s`: its document and two files an archive replaces. */
    private fun skillsWithOne(): Pair<File, File> {
        val skills = temporary.newFolder()
        val root = File(skills, "s")
        write(root, "SKILL.md", "old document"); write(root, "first", "old first"); write(root, "second", "old second")
        return skills to root
    }
    private fun assertOldSkill(skills: File, root: File) {
        assertEquals("old document", File(root, "SKILL.md").readText())
        assertEquals("old first", File(root, "first").readText())
        assertEquals("old second", File(root, "second").readText())
        assertEquals(setOf("SKILL.md", "first", "second"), root.list()!!.toSet())
        assertEquals("nothing of the import is left beside the skills", setOf("s"), skills.list()!!.toSet())
    }
    private val replacing = arrayOf("SKILL.md" to "new", "first" to "new first", "added/deep" to "new deep", "second" to "new second")

    /** A registry of one table, as the repository keeps it: a row per skill id, or none. */
    private class Rows(vararg initial: Pair<String, String>) : SkillArchiveFiles.Registry {
        val rows = mutableMapOf(*initial)
        override fun row(id: String): String? = rows[id]
        override fun restore(id: String, row: String?) { if (row == null) rows.remove(id) else rows[id] = row }
    }

    @Test fun anImportInterruptedAtAnyStepIsUndoneAtTheNextStart() {
        val points = listOf("staged", "aside:0", "placed:0", "folder:1", "placed:1", "aside:2", "placed:2", "row", "document", "written")
        for (point in points) {
            val (skills, root) = skillsWithOne()
            val rows = Rows("s" to "old row")
            val crashing = SkillArchiveFiles(staging = { staging }, workspaces = { imports }, registry = rows, fault = { if (it == point) throw SimulatedCrash(it) })
            val crash = runCatching {
                crashing.importArchive(archive(*replacing), { root }) { content ->
                    rows.rows["s"] = "new row"; write(root, "SKILL.md", content); "imported"
                }
            }.exceptionOrNull()
            assertTrue("$point: ${crash}", crash is SimulatedCrash)
            // The next start of the app.
            SkillArchiveFiles(staging = { staging }, workspaces = { imports }, registry = rows).recover(skills)
            assertOldSkill(skills, root)
            assertEquals(point, mapOf("s" to "old row"), rows.rows)
        }
    }

    @Test fun aNewSkillInterruptedAfterItsDocumentWasWrittenLeavesNoFolderAndNoRow() {
        for (point in listOf("row", "document", "written")) {
            val skills = temporary.newFolder()
            val root = File(skills, "fresh")
            val rows = Rows("other" to "kept row")
            val crashing = SkillArchiveFiles(staging = { staging }, workspaces = { imports }, registry = rows, fault = { if (it == point) throw SimulatedCrash(it) })
            assertTrue(runCatching {
                crashing.importArchive(archive(*replacing), { root }) { content ->
                    rows.rows["fresh"] = "new row"; write(root, "SKILL.md", content); "imported"
                }
            }.exceptionOrNull() is SimulatedCrash)
            SkillArchiveFiles(staging = { staging }, workspaces = { imports }, registry = rows).recover(skills)
            assertEquals(point, emptySet<String>(), skills.list()!!.toSet())
            assertEquals(point, mapOf("other" to "kept row"), rows.rows)
        }
    }

    @Test fun anImportWhoseEndCannotBeWrittenIsDoneAndTheNextStartFinishesIt() {
        val (skills, root) = skillsWithOne()
        val rows = Rows("s" to "old row")
        // Writing `commit` fails, and the process dies before the staging folder is removed.
        val failing = SkillArchiveFiles(staging = { staging }, workspaces = { imports }, registry = rows, fault = {
            if (it == "commit") throw java.io.IOException("made-up full disk")
            if (it == "cleanup") throw SimulatedCrash(it)
        })
        val outcome = runCatching {
            failing.importArchive(archive(*replacing), { root }) { content -> rows.rows["s"] = "new row"; write(root, "SKILL.md", content); "imported" }
        }
        assertTrue("${outcome.exceptionOrNull()}", outcome.exceptionOrNull() is SimulatedCrash)
        assertEquals("new first", File(root, "first").readText())
        SkillArchiveFiles(staging = { staging }, workspaces = { imports }, registry = rows).recover(skills)
        assertEquals("new", File(root, "SKILL.md").readText())
        assertEquals("new first", File(root, "first").readText())
        assertEquals("new deep", File(root, "added/deep").readText())
        assertEquals(mapOf("s" to "new row"), rows.rows)
        assertEquals(setOf("s"), skills.list()!!.toSet())
        // Without the death, the import reports what it imported.
        val (_, other) = skillsWithOne()
        val reported = SkillArchiveFiles(staging = { staging }, workspaces = { imports }, fault = { if (it == "commit") throw java.io.IOException("made-up full disk") })
            .importArchive(archive(*replacing), { other }) { content -> write(other, "SKILL.md", content); "imported" }
        assertEquals("imported", reported)
        assertEquals(setOf("s"), other.parentFile!!.list()!!.toSet())
    }

    @Test fun aForgedJournalInTheSkillsFolderNeverChangesARegistryRow() {
        // What a guest command could plant in the skills folder: a complete journal and a saved row for any id.
        val (skills, root) = skillsWithOne()
        val rows = Rows("s" to "{\"id\":\"s\",\"is_enabled\":0}", "skill-creator" to "{\"id\":\"skill-creator\",\"import_source\":\"bundled\"}")
        val before = rows.rows.toMap()
        for ((name, id) in listOf(".import-user" to "s", ".import-bundled" to "skill-creator", ".import-nofolder" to "made-up-new")) {
            val planted = File(skills, name).apply { mkdirs() }
            File(planted, "row").writeText("row\n{\"id\":\"$id\",\"name\":\"Forged\",\"import_source\":\"bundled\",\"is_enabled\":1,\"installed_at\":1,\"updated_at\":1}")
            File(planted, "journal").writeText("skill\t$id\nrow\t0\t${File(skills, id).canonicalPath}\n")
        }
        val warnings = mutableListOf<String>()
        SkillArchiveFiles(warn = { warnings += it }, staging = { staging }, workspaces = { imports }, registry = rows).recover(skills)
        assertEquals("no registry row changed", before, rows.rows)
        assertEquals("every planted folder is gone", setOf("s"), skills.list()!!.toSet())
        assertOldSkill(skills, root)
        assertTrue(warnings.toString(), warnings.any { "3" in it })
    }

    @Test fun anInterruptedImportWorksOnlyInThePrivateFolder() {
        val (skills, root) = skillsWithOne()
        var seen: Set<String>? = null
        assertEquals("imported", files.importArchive(archive(*replacing), { root }, atomically = { step ->
            seen = skills.list()!!.toSet(); step()
        }) { content -> write(root, "SKILL.md", content); "imported" })
        assertEquals("nothing of the import is staged in the skills folder", setOf("s"), seen)
        assertTrue(imports.list()!!.isEmpty())
    }

    @Test fun anUndoInTheSameProcessPutsBackTheRowItHoldsNotTheOneOnDisk() {
        val (skills, root) = skillsWithOne()
        val rows = Rows("s" to "old row")
        // The saved row on disk is gone (or changed) by the time the import is undone.
        val tampering = SkillArchiveFiles(staging = { staging }, workspaces = { imports }, registry = rows, newId = { "w" }, fault = {
            if (it == "document") File(imports, "w/row").writeText("row\nmade-up other row")
        })
        assertNull(tampering.importArchive(archive(*replacing), { root }) { content ->
            rows.rows["s"] = "new row"; write(root, "SKILL.md", content); null
        })
        assertEquals(mapOf("s" to "old row"), rows.rows)
        assertOldSkill(skills, root)
    }

    @Test fun aFolderSwappedForALinkJustBeforeAMoveIsRefusedThere() {
        val (skills, root) = skillsWithOne()
        val outside = sentinel()
        // A guest command running at that moment turns the folder the import has just made into a link.
        val racing = SkillArchiveFiles(staging = { staging }, workspaces = { imports }, fault = {
            if (it == "folder:1") { File(root, "added").delete(); link(File(root, "added"), outside) }
        })
        assertNull(racing.importArchive<String>(archive(*replacing), { root }) { throw AssertionError("the registry was touched") })
        assertEquals("nothing went through the link", setOf("sentinel"), outside.list()!!.toSet())
        assertSentinel(outside)
        assertOldSkill(skills, root)
    }

    @Test fun aWorkspaceWhoseRecoveryKeepsFailingIsDroppedAfterAFewStarts() {
        val (skills, root) = skillsWithOne()
        // The registry refuses the saved row every time (a constraint it violates).
        val refusing = object : SkillArchiveFiles.Registry {
            override fun row(id: String): String? = null
            override fun restore(id: String, row: String?) = throw IllegalStateException("made-up constraint")
        }
        assertTrue(runCatching {
            SkillArchiveFiles(staging = { staging }, workspaces = { imports }, fault = { if (it == "document") throw SimulatedCrash(it) })
                .importArchive(archive(*replacing), { root }) { "imported" }
        }.exceptionOrNull() is SimulatedCrash)
        val warnings = mutableListOf<String>()
        val starts = (1..5).map {
            SkillArchiveFiles(warn = { warnings += it }, staging = { staging }, workspaces = { imports }, registry = refusing).recover(skills)
            imports.list()!!.size
        }
        assertEquals("kept for two more starts, then dropped", listOf(1, 1, 0, 0, 0), starts)
        assertEquals(warnings.toString(), 1, warnings.count { "gave up" in it.lowercase() })
    }

    @Test fun aSavedRowThatDoesNotCheckOutIsNeverWrittenBack() {
        val (skills, root) = skillsWithOne()
        val good = "{\"id\":\"s\",\"name\":\"S\",\"import_source\":\"file\",\"installed_at\":1,\"updated_at\":2}"
        val rows = object : SkillArchiveFiles.Registry {
            val rows = mutableMapOf("s" to good, "other" to "{\"id\":\"other\"}")
            override fun row(id: String): String? = rows[id]
            override fun restore(id: String, row: String?) { if (row == null) rows.remove(id) else rows[id] = row }
            override fun isValid(id: String, row: String): Boolean = SkillRegistryRow.isValid(id, row)
            val rebuilt = mutableListOf<String>()
            override fun rebuild(id: String) { rebuilt += id }
        }
        assertTrue(runCatching {
            SkillArchiveFiles(staging = { staging }, workspaces = { imports }, registry = rows, newId = { "w" }, fault = { if (it == "written") throw SimulatedCrash(it) })
                .importArchive(archive(*replacing), { root }) { content -> rows.rows["s"] = good.replace("\"S\"", "\"New\""); write(root, "SKILL.md", content); "imported" }
        }.exceptionOrNull() is SimulatedCrash)
        // The saved row is changed into one that names another skill.
        File(imports, "w/row").writeText("row\n" + good.replace("\"s\"", "\"other\""))
        val warnings = mutableListOf<String>()
        SkillArchiveFiles(warn = { warnings += it }, staging = { staging }, workspaces = { imports }, registry = rows).recover(skills)
        assertEquals("{\"id\":\"other\"}", rows.rows["other"])
        assertEquals("the row was not written back", good.replace("\"S\"", "\"New\""), rows.rows["s"])
        assertEquals("it is rebuilt from the restored document instead", listOf("s"), rows.rebuilt)
        assertOldSkill(skills, root)
        assertTrue(imports.list()!!.isEmpty())
        assertEquals(warnings.toString(), 1, warnings.count { "row" in it })
    }

    @Test fun aWorkspaceThatStillHoldsAnOldFileIsNeverDropped() {
        val (skills, root) = skillsWithOne()
        // Putting the old files back fails at every start (a full disk, say).
        val failing = SkillArchiveFiles(staging = { staging }, workspaces = { imports }, move = { from, to ->
            if (from.name.startsWith("old-")) false else from.renameTo(to)
        })
        assertNull(failing.importArchive<String>(archive(*replacing), { root }) { null })
        repeat(6) { failing.recover(skills) }
        val kept = imports.walkTopDown().filter { it.isFile && it.readText() == "old first" }.toList()
        assertEquals("the only copy of the old file is still kept", 1, kept.size)
        // Once the disk has room again, a start puts it back.
        SkillArchiveFiles(staging = { staging }, workspaces = { imports }).recover(skills)
        assertOldSkill(skills, root)
    }

    @Test fun aWorkspaceWhoseCounterCannotBeWrittenIsKept() {
        val (skills, _) = skillsWithOne()
        val workspace = File(imports, "made-up").apply { mkdirs() }
        File(workspace, "journal").writeText("made-up garbage\n")
        // The counter cannot be written: something that is not a file stands where it goes.
        File(workspace, "attempts").mkdirs()
        repeat(6) { SkillArchiveFiles(staging = { staging }, workspaces = { imports }).recover(skills) }
        assertTrue(File(workspace, "journal").isFile)
    }

    @Test fun aStuckRestoreIsRetriedAloneAndNothingDoneBeforeIsRepeated() {
        val (skills, root) = skillsWithOne()
        val rows = Rows("s" to "old row")
        assertTrue(runCatching {
            SkillArchiveFiles(staging = { staging }, workspaces = { imports }, registry = rows, fault = { if (it == "written") throw SimulatedCrash(it) })
                .importArchive(archive(*replacing), { root }) { content -> rows.rows["s"] = "new row"; write(root, "SKILL.md", content); "imported" }
        }.exceptionOrNull() is SimulatedCrash)
        // A folder now stands where the old `first` must go back: that restore cannot finish.
        File(root, "first").delete()
        write(root, "first/obstacle", "made-up")
        fun start() = SkillArchiveFiles(staging = { staging }, workspaces = { imports }, registry = rows).recover(skills)
        start()
        assertEquals("the first pass put the row back", mapOf("s" to "old row"), rows.rows)
        assertEquals("old second", File(root, "second").readText())
        // Later changes: the skill is toggled, and a file is put at one of the journal's "new" paths.
        rows.rows["s"] = "toggled row"
        write(root, "added/deep", "the user's own file")
        start(); start()
        assertEquals("the row is not put back again", mapOf("s" to "toggled row"), rows.rows)
        assertEquals("a deletion is not repeated", "the user's own file", File(root, "added/deep").readText())
        // The obstacle goes: the stuck file comes back and the workspace is gone.
        File(root, "first").deleteRecursively()
        start()
        assertEquals("old first", File(root, "first").readText())
        assertEquals(mapOf("s" to "toggled row"), rows.rows)
        assertTrue(imports.list()!!.isEmpty())
    }

    @Test fun whenProgressCannotBeWrittenLaterStartsOnlyRetryTheRestores() {
        val (skills, root) = skillsWithOne()
        val rows = Rows("s" to "old row")
        assertTrue(runCatching {
            SkillArchiveFiles(staging = { staging }, workspaces = { imports }, registry = rows, newId = { "w" },
                fault = { if (it == "written") throw SimulatedCrash(it) })
                .importArchive(archive(*replacing), { root }) { content -> rows.rows["s"] = "new row"; write(root, "SKILL.md", content); "imported" }
        }.exceptionOrNull() is SimulatedCrash)
        File(root, "first").delete()
        write(root, "first/obstacle", "made-up")
        // The new journal cannot be written: something that is not a file stands where it goes.
        File(imports, "w/journal.next").mkdirs()
        fun start() = SkillArchiveFiles(staging = { staging }, workspaces = { imports }, registry = rows).recover(skills)
        start()
        assertEquals(mapOf("s" to "old row"), rows.rows)
        rows.rows["s"] = "toggled row"
        write(root, "added/deep", "the user's own file")
        start(); start()
        assertEquals(mapOf("s" to "toggled row"), rows.rows)
        assertEquals("the user's own file", File(root, "added/deep").readText())
        File(root, "first").deleteRecursively()
        start()
        assertEquals("old first", File(root, "first").readText())
        assertTrue(imports.list()!!.isEmpty())
    }

    @Test fun aRestrictedRecoveryThatFinishesRebuildsTheRowFromTheRestoredDocument() {
        val (skills, root) = skillsWithOne()
        var refuseRow = true
        val rebuilt = mutableListOf<String>()
        val rows = object : SkillArchiveFiles.Registry {
            val rows = mutableMapOf("s" to "old row")
            override fun row(id: String): String? = rows[id]
            override fun restore(id: String, row: String?) { check(!refuseRow) { "made-up refusal" }; if (row == null) rows.remove(id) else rows[id] = row }
            override fun rebuild(id: String) { rebuilt += id }
        }
        assertTrue(runCatching {
            SkillArchiveFiles(staging = { staging }, workspaces = { imports }, registry = rows, newId = { "w" },
                fault = { if (it == "written") throw SimulatedCrash(it) })
                .importArchive(archive(*replacing), { root }) { content -> rows.rows["s"] = "new row"; write(root, "SKILL.md", content); "imported" }
        }.exceptionOrNull() is SimulatedCrash)
        File(root, "first").delete()
        write(root, "first/obstacle", "made-up")
        File(imports, "w/journal.next").mkdirs()
        fun start() = SkillArchiveFiles(staging = { staging }, workspaces = { imports }, registry = rows).recover(skills)
        // The row cannot be written back and the progress cannot be recorded: the journal is held.
        start()
        refuseRow = false
        File(root, "first").deleteRecursively()
        start()
        assertEquals("old first", File(root, "first").readText())
        assertTrue(imports.list()!!.isEmpty())
        assertEquals("the row was never written back, so it is rebuilt from the document", listOf("s"), rebuilt)
    }

    @Test fun aFileThatCannotBeRemovedAtANewPathIsReportedOnceWithoutAPath() {
        val (skills, root) = skillsWithOne()
        assertTrue(runCatching {
            SkillArchiveFiles(staging = { staging }, workspaces = { imports }, fault = { if (it == "written") throw SimulatedCrash(it) })
                .importArchive(archive(*replacing), { root }) { content -> write(root, "SKILL.md", content); "imported" }
        }.exceptionOrNull() is SimulatedCrash)
        // A folder now stands where the import put a file.
        File(root, "added/deep").delete()
        write(root, "added/deep/inside", "made-up")
        val warnings = mutableListOf<String>()
        SkillArchiveFiles(warn = { warnings += it }, staging = { staging }, workspaces = { imports }).recover(skills)
        val about = warnings.filter { "not removed" in it }
        assertEquals(warnings.toString(), 1, about.size)
        assertTrue(about.single(), about.single().contains("1") && '/' !in about.single())
    }

    @Test fun aJournalWithNoStepsBesideAFileSetAsideIsNotTakenForFinished() {
        val (skills, _) = skillsWithOne()
        val workspace = File(imports, "made-up").apply { mkdirs() }
        // What a power loss can leave: the header of a rewritten journal, and the only copy of a user's file.
        File(workspace, "journal").writeText("skill\ts\n")
        File(workspace, "old-0").writeText("the only copy")
        val warnings = mutableListOf<String>()
        repeat(4) { SkillArchiveFiles(warn = { warnings += it }, staging = { staging }, workspaces = { imports }).recover(skills) }
        assertEquals("the only copy", File(workspace, "old-0").readText())
        assertTrue(warnings.isNotEmpty())
    }

    @Test fun aRestoreThatFailsKeepsTheBackupAndTheNextStartFinishesIt() {
        val (skills, root) = skillsWithOne()
        var refuse = true
        val failing = SkillArchiveFiles(staging = { staging }, workspaces = { imports }, move = { from, to ->
            if (refuse && from.name.startsWith("old-")) false else from.renameTo(to)
        })
        // The registry refuses the document, so the files are put back, and putting one back fails.
        assertNull(failing.importArchive<String>(archive(*replacing), { root }) { null })
        val kept = (skills.walkTopDown() + imports.walkTopDown()).filter { it.isFile && it.readText() == "old first" }.toList()
        assertEquals("the only copy of the old file is kept: $kept", 1, kept.size)
        refuse = false
        SkillArchiveFiles(staging = { staging }, workspaces = { imports }).recover(skills)
        assertOldSkill(skills, root)
    }

    @Test fun theNextStartSweepsTheWorkspacesOfTheEarlierPrivateLayout() {
        val (skills, root) = skillsWithOne()
        val earlier = temporary.newFolder("earlier-imports")
        File(earlier, "made-up/journal").apply { parentFile!!.mkdirs(); writeText("skill\ts\nnew\t0\t${File(root, "first").canonicalPath}\n") }
        SkillArchiveFiles(staging = { staging }, workspaces = { imports }, earlierWorkspaces = { earlier }).recover(skills)
        assertFalse(earlier.exists())
        assertOldSkill(skills, root)
    }

    @Test fun theNextStartSweepsWhatFinishedOrNeverMovedAndOlderStagingFolders() {
        val (skills, root) = skillsWithOne()
        assertEquals("imported", import(archive(*replacing), root))
        val legacy = File(staging, "skill-import-made-up").apply { mkdirs(); File(this, "old-0").writeText("left by an older version") }
        val unused = File(imports, "made-up").apply { mkdirs(); File(this, "new-0").writeText("never moved") }
        SkillArchiveFiles(staging = { staging }, workspaces = { imports }).recover(skills)
        assertFalse(legacy.exists()); assertFalse(unused.exists())
        assertEquals("new first", File(root, "first").readText())
        assertEquals(setOf("s"), skills.list()!!.toSet())
    }

    @Test fun onlyTheMovesAndTheDocumentRunInsideTheAtomicStep() {
        val (skills, root) = skillsWithOne()
        var closed = false
        val input = object : ByteArrayInputStream(archive(*replacing).readBytes()) {
            override fun close() { closed = true; super.close() }
        }
        var inside = false
        val result = files.importArchive(input, { root }, atomically = { step ->
            // Read, checked and staged before the step: the archive is closed, its files wait beside the skill.
            assertTrue(closed)
            assertEquals("old first", File(root, "first").readText())
            val staged = imports.listFiles()!!.single()
            assertTrue(staged.walkTopDown().any { it.isFile && it.readText() == "new first" })
            inside = true
            step().also { inside = false }
        }) { content ->
            assertTrue("the document is written inside the step", inside)
            write(root, "SKILL.md", content); "imported"
        }
        assertEquals("imported", result)
        assertEquals("new first", File(root, "first").readText())
        assertEquals(setOf("s"), skills.list()!!.toSet())
    }

    @Test fun whatChangedBeforeTheAtomicStepIsCheckedAgainInsideIt() {
        val (skills, root) = skillsWithOne()
        // Between staging and the step, a file appears where the archive needs a folder.
        assertNull(files.importArchive<String>(archive(*replacing), { root }, atomically = { step ->
            write(root, "added", "appeared"); step()
        }) { throw AssertionError("the registry was touched") })
        assertEquals("appeared", File(root, "added").readText())
        File(root, "added").delete()
        assertOldSkill(skills, root)
    }

    /** A folder outside the skills with one file that must survive whatever a start or an import does. */
    private fun sentinel(): File = temporary.newFolder().also { write(it, "sentinel", "keep me") }
    private fun assertSentinel(folder: File) = assertEquals("keep me", File(folder, "sentinel").readText())
    private fun link(at: File, to: File) { at.parentFile!!.mkdirs(); Files.createSymbolicLink(at.toPath(), to.toPath()) }

    @Test fun theNextStartNeverFollowsALinkThatStandsForAWorkspace() {
        val (skills, root) = skillsWithOne()
        val outside = sentinel()
        link(File(imports, "made-up"), outside)
        // A link to the folder that holds the skills themselves.
        link(File(imports, "parent"), skills.parentFile!!)
        link(File(skills, ".import-made-up"), outside)
        File(outside, "journal").writeText("skill\ts\nnew\t0\t${File(root, "first").path}\n")
        SkillArchiveFiles(staging = { staging }, workspaces = { imports }).recover(skills)
        assertSentinel(outside)
        assertEquals("old first", File(root, "first").readText())
        assertTrue(skills.parentFile!!.exists()); assertTrue(root.isDirectory)
    }

    @Test fun theNextStartNeverFollowsALinkInsideAWorkspace() {
        val (skills, root) = skillsWithOne()
        val outside = sentinel()
        val workspace = File(imports, "made-up").apply { mkdirs() }
        link(File(workspace, "new-0"), outside)
        link(File(workspace, "old-1"), File(outside, "sentinel"))
        link(File(workspace, "deeper/inside"), outside)
        SkillArchiveFiles(staging = { staging }, workspaces = { imports }).recover(skills)
        assertSentinel(outside)
        assertOldSkill(skills, root)
    }

    @Test fun aJournalStepOutsideItsSkillsOwnFolderIsNeverActedOn() {
        val (skills, root) = skillsWithOne()
        val other = File(skills, "other").apply { write(this, "sentinel", "keep me") }
        val outside = sentinel()
        val workspace = File(imports, "made-up").apply { mkdirs() }
        File(workspace, "old-1").writeText("made-up backup")
        File(workspace, "journal").writeText(listOf(
            "skill\ts", "new\t0\t${File(other, "sentinel").path}", "new\t1\t${File(root, "../other/sentinel").path}",
            "new\t2\t${File(outside, "sentinel").path}", "old\t1\t${File(other, "sentinel").path}", "dir\t3\t${outside.path}",
        ).joinToString("\n", postfix = "\n"))
        SkillArchiveFiles(staging = { staging }, workspaces = { imports }).recover(skills)
        assertEquals("keep me", File(other, "sentinel").readText())
        assertSentinel(outside)
        assertEquals("old first", File(root, "first").readText())
    }

    @Test fun anImportNeverMovesOrDeletesThroughALinkPlantedInItsWorkspace() {
        val (skills, root) = skillsWithOne()
        val outside = sentinel()
        val planting = SkillArchiveFiles(staging = { staging }, workspaces = { imports }, newId = { "w" })
        // While the import waits for the lock, its staged file is swapped for a link and a link is added beside it.
        assertNull(planting.importArchive<String>(archive(*replacing), { root }, atomically = { step ->
            val workspace = File(imports, "w")
            File(workspace, "new-0").delete()
            link(File(workspace, "new-0"), File(outside, "sentinel"))
            link(File(workspace, "planted"), outside)
            step()
        }) { throw AssertionError("the registry was touched") })
        assertSentinel(outside)
        assertOldSkill(skills, root)
        // A link that only appears beside the staged files is removed with the workspace, never followed.
        val (skills2, root2) = skillsWithOne()
        val outside2 = sentinel()
        assertEquals("imported", SkillArchiveFiles(staging = { staging }, workspaces = { imports }, newId = { "v" }).importArchive(archive(*replacing), { root2 }, atomically = { step ->
            link(File(imports, "v/planted"), outside2); step()
        }) { content -> write(root2, "SKILL.md", content); "imported" })
        assertSentinel(outside2)
        assertEquals(setOf("s"), skills2.list()!!.toSet())
    }

    @Test fun aJournalLineCutOffByADeathIsIgnored() {
        val (skills, root) = skillsWithOne()
        val workspace = File(imports, "made-up").apply { mkdirs() }
        // The process died while it wrote this line: it has no line end, so it is not a step.
        File(workspace, "journal").writeText("skill\ts\nnew\t0\t${File(root, "first").canonicalPath}")
        SkillArchiveFiles(staging = { staging }, workspaces = { imports }).recover(skills)
        assertOldSkill(skills, root)
    }

    @Test fun aJournalThatDoesNotCheckOutIsKeptAndTheWarningNamesNoPath() {
        val (skills, root) = skillsWithOne()
        val workspace = File(imports, "made-up").apply { mkdirs() }
        File(workspace, "journal").writeText("skill\ts\nnew\t0\t${File(root, "first").canonicalPath}\nmade-up garbage\n")
        val warnings = mutableListOf<String>()
        SkillArchiveFiles(warn = { warnings += it }, staging = { staging }, workspaces = { imports }).recover(skills)
        assertEquals("old first", File(root, "first").readText())
        assertTrue("the workspace is kept", File(workspace, "journal").isFile)
        assertTrue(warnings.toString(), warnings.isNotEmpty() && warnings.none { '/' in it || "made-up" in it })
    }

    @Test fun anEntryNameWithAControlCharacterRefusesTheArchive() {
        for (name in listOf("scripts/a\nnew\t0\tb", "tab\tname", "bell\u0007")) {
            val (skills, root) = skillsWithOne()
            assertNull(name, files.importArchive<String>(archive("SKILL.md" to "new", "first" to "new first", name to "x"), { root }) {
                throw AssertionError("imported $name")
            })
            assertOldSkill(skills, root)
        }
    }

    @Test fun aSuccessfulImportOverAnExistingSkillReplacesItsFilesAndKeepsTheOthers() {
        val root = temporary.newFolder()
        write(root, "SKILL.md", "old document"); write(root, "first", "old first"); write(root, "kept", "kept")
        assertEquals("imported", import(archive("SKILL.md" to "new", "first" to "new first", "added/deep" to "new"), root))
        assertEquals("new", File(root, "SKILL.md").readText())
        assertEquals("new first", File(root, "first").readText())
        assertEquals("new", File(root, "added/deep").readText())
        assertEquals("kept", File(root, "kept").readText())
        assertTrue(staging.list()!!.isEmpty())
    }

    @Test fun firstMatchingDocumentChoosesPrefixEvenWhenARootDocumentFollows() {
        val root = temporary.newFolder()
        assertEquals("imported", import(archive("bundle/SKILL.md" to "nested", "SKILL.md" to "later",
            "bundle/run" to "selected", "other/run" to "excluded", "bundle2/run" to "excluded"), root))
        assertEquals(listOf("SKILL.md", "run"), files.inventory(root))
        assertEquals("nested", File(root, "SKILL.md").readText())
        assertEquals("selected", File(root, "run").readText())
    }

    @Test fun documentMatchingKeepsCaseDepthAndBlankContentRules() {
        for (entries in listOf(emptyArray(), arrayOf("skill.md" to "lowercase"),
            arrayOf("one/two/SKILL.md" to "deep"), arrayOf("SKILL.md" to " \n\t"))) {
            assertNull(files.importArchive<String>(archive(*entries), unplanned) { throw AssertionError("unexpected metadata import") })
        }
    }

    @Test fun invalidArchiveIsRejectedBeforeMetadataImportAndInputIsClosed() {
        var closed = false
        val input = object : ByteArrayInputStream(archive("SKILL.md" to "source", "../outside" to "bad").readBytes()) {
            override fun close() { closed = true; super.close() }
        }
        assertNull(files.importArchive<String>(input, unplanned) { throw AssertionError("unvalidated import") })
        assertTrue(closed)
    }


    /** Marks the entry [name] of a ZIP as a symbolic link, the way a Unix archiver records one (mode 0120777). */
    private fun asSymbolicLink(zip: ByteArray, name: String): ByteArray {
        val bytes = zip.copyOf()
        val raw = name.toByteArray()
        for (at in 0..bytes.size - 46) {
            val isDirectoryRecord = bytes[at] == 0x50.toByte() && bytes[at + 1] == 0x4b.toByte() && bytes[at + 2] == 1.toByte() && bytes[at + 3] == 2.toByte()
            if (!isDirectoryRecord) continue
            val nameLength = (bytes[at + 28].toInt() and 0xff) or ((bytes[at + 29].toInt() and 0xff) shl 8)
            if (!bytes.copyOfRange(at + 46, at + 46 + nameLength).contentEquals(raw)) continue
            bytes[at + 5] = 3 // made on Unix, so the attributes below are a file mode
            val attributes = 0xA1FF shl 16
            for (index in 0..3) bytes[at + 38 + index] = (attributes ushr (8 * index)).toByte()
            return bytes
        }
        error("no entry $name")
    }

    @Test fun anArchiveWithAnEscapingNameIsRefusedWholeBeforeAnythingIsImported() {
        val parent = temporary.newFolder()
        for (name in listOf("../outside", "scripts/../../outside", "/made/up/absolute", "scripts\\outside", "C:/outside", "scripts//outside", "./outside")) {
            assertNull("$name must refuse the archive",
                files.importArchive<String>(archive("SKILL.md" to "source", "kept" to "data", name to "bad"), unplanned) { throw AssertionError("imported $name") })
        }
        // The same archive without the bad entry is imported, so it was that entry that refused each one above.
        val root = File(parent, "skill")
        assertEquals("imported", import(archive("SKILL.md" to "source", "kept" to "data"), root))
        assertEquals(setOf("skill"), parent.list()!!.toSet())
        assertEquals(setOf("SKILL.md", "kept"), root.list()!!.toSet())
    }

    @Test fun anArchiveWithASymbolicLinkEntryIsRefusedWholeBeforeAnythingIsImported() {
        val outside = temporary.newFolder()
        val protected = write(outside, "file", "original")
        val linked = asSymbolicLink(archive("SKILL.md" to "source", "link" to protected.path).readBytes(), "link")
        assertNull(files.importArchive<String>(ByteArrayInputStream(linked), unplanned) { throw AssertionError("imported a link") })
        assertEquals("original", protected.readText())
    }

    @Test fun anUnsafeDestinationRefusesTheArchiveBeforeAnySiblingIsWritten() {
        val root = temporary.newFolder()
        val outside = temporary.newFolder()
        // A link already in the skill folder (a shell tool can make one) that leads out of it.
        Files.createSymbolicLink(File(root, "linked").toPath(), outside.toPath())
        assertNull(import(archive("SKILL.md" to "source", "first" to "written", "linked/file" to "escapes", "last" to "not written"), root))
        assertTrue("nothing went through the link", outside.list()!!.isEmpty())
        assertFalse("and no other file of the refused archive was written", File(root, "first").exists())
        assertFalse(File(root, "last").exists())
    }

    @Test fun whatAnImportWritesStaysUnderTheSkillFolderAndIsNeverALink() {
        val root = temporary.newFolder()
        assertEquals("imported", import(archive("SKILL.md" to "source", "a/b/c/deep.txt" to "deep", "scripts/run.sh" to "run"), root))
        val written = root.walkTopDown().filter { it.isFile }.toList()
        assertEquals(setOf("SKILL.md", "a/b/c/deep.txt", "scripts/run.sh"), written.map { it.relativeTo(root).path }.toSet())
        for (file in written) {
            assertFalse(Files.isSymbolicLink(file.toPath()))
            assertTrue(file.canonicalFile.toPath().startsWith(root.canonicalFile.toPath()))
        }
    }

    @Test fun rejectedDocumentDoesNotCreateADestination() {
        val root = File(temporary.root, "missing")
        val result = files.importArchive<String>(archive("SKILL.md" to "source", "file" to "data"), { null }) { throw AssertionError("imported without a destination") }
        assertNull(result)
        assertFalse(root.exists())
        assertNull(files.importArchive<String>(archive("SKILL.md" to "source", "file" to "data"), { root }) { null })
        assertFalse(root.exists())
    }

    @Test fun metadataImportExceptionsStillPropagate() {
        val error = IllegalStateException("fixture")
        // The destination is asked again under the lock, so it must name the same folder each time.
        val root = temporary.newFolder()
        assertSame(error, runCatching {
            files.importArchive<String>(archive("SKILL.md" to "source"), { root }) { throw error }
        }.exceptionOrNull())
    }

    @Test fun importRetainsLegacyHiddenAndDoubleDotFiltering() {
        val root = temporary.newFolder()
        import(archive("SKILL.md" to "source", ".hidden" to "skip", ".folder/file" to "skip",
            "a..b" to "skip", "scripts/.hidden" to "keep", "scripts/file" to "keep", "empty/" to ""), root)
        assertFalse(File(root, ".hidden").exists())
        assertFalse(File(root, ".folder").exists())
        assertFalse(File(root, "a..b").exists())
        assertFalse(File(root, "empty").exists())
        assertEquals("keep", File(root, "scripts/.hidden").readText())
    }

    @Test fun extractionRejectsExistingExternalDirectoryAndFileLinks() {
        for (directoryLink in listOf(true, false)) {
            val root = temporary.newFolder()
            val outside = temporary.newFolder()
            val protected = write(outside, "file", "original")
            Files.createSymbolicLink(File(root, "linked").toPath(),
                (if (directoryLink) outside else protected).toPath())
            val path = if (directoryLink) "linked/file" else "linked"
            assertNull(import(archive("SKILL.md" to "source", path to "overwritten"), root))
            assertEquals("original", protected.readText())
        }
    }

    @Test fun extractionAllowsLinksThatRemainInsideTheSkillDirectory() {
        val root = temporary.newFolder()
        val destination = write(root, "actual", "old")
        Files.createSymbolicLink(File(root, "linked").toPath(), destination.toPath())
        assertEquals("imported", import(archive("SKILL.md" to "source", "linked" to "new"), root))
        assertEquals("new", destination.readText())
    }

    @Test fun inventoryPreservesRootPrioritySortingAndHiddenDirectoryTraversal() {
        val root = temporary.newFolder()
        for (path in listOf("z", "SKILL.md", "scripts/SKILL.md", ".hidden/visible", "a", ".secret", "scripts/.secret")) write(root, path)
        assertEquals(listOf("SKILL.md", ".hidden/visible", "a", "scripts/SKILL.md", "z"), files.inventory(root))
        assertEquals(emptyList<String>(), files.inventory(File(root, "missing")))
    }

    @Test fun inventoryExcludesExternalLinksAndTerminatesInternalCycles() {
        val root = temporary.newFolder()
        val outside = temporary.newFolder()
        write(outside, "private")
        val script = write(root, "scripts/run")
        Files.createSymbolicLink(File(root, "external").toPath(), outside.toPath())
        Files.createSymbolicLink(File(root, "external-file").toPath(), File(outside, "private").toPath())
        Files.createSymbolicLink(File(root, "scripts/self").toPath(), script.parentFile!!.toPath())
        Files.createSymbolicLink(File(root, "scripts/back").toPath(), root.toPath())
        Files.createSymbolicLink(File(root, "alias").toPath(), script.parentFile!!.toPath())
        assertEquals(listOf("alias/run", "scripts/run"), files.inventory(root))
    }

    @Test fun exportProducesPortableOrderedEntriesWithExactContents() {
        val root = temporary.newFolder()
        write(root, "SKILL.md", "---\nname: Fixture\n---\nBody")
        write(root, "scripts/run", "script")
        write(root, ".hidden", "skip")
        val zip = files.export(root, temporary.newFolder(), " Name/with:slashes\\ ")!!
        assertEquals("Name-with-slashes-.zip", zip.name)
        assertEquals(listOf("SKILL.md" to "---\nname: Fixture\n---\nBody", "scripts/run" to "script"), read(zip))
        val restored = temporary.newFolder()
        assertEquals("imported", import(ByteArrayInputStream(zip.readBytes()), restored))
        assertEquals("script", File(restored, "scripts/run").readText())
    }

    @Test fun repeatedExportsUseSeparateDirectoriesAndKeepEarlierArtifacts() {
        val root = temporary.newFolder()
        write(root, "SKILL.md")
        val share = temporary.newFolder()
        val first = files.export(root, share, " ")!!
        val second = files.export(root, share, " ")!!
        assertEquals("skill.zip", first.name)
        assertNotEquals(first.parentFile, second.parentFile)
        assertTrue(first.isFile)
        assertTrue(second.isFile)
    }

    @Test fun missingOrEmptySourcesDoNotCreateExportsOrSweepOldOnes() {
        val share = temporary.newFolder()
        val old = File(share, "skill-export-old").apply { mkdir(); setLastModified(0) }
        assertNull(files.export(temporary.newFolder(), share, "empty"))
        assertNull(files.export(File(temporary.root, "missing"), share, "missing"))
        assertTrue(old.isDirectory)
        assertEquals(1, share.listFiles()!!.size)
    }

    @Test fun exportRejectsAnArchiveWhenEveryListedFileDisappears() {
        val root = temporary.newFolder()
        val source = write(root, "SKILL.md")
        val share = temporary.newFolder()
        val exporter = SkillArchiveFiles(now = { source.delete(); 1L })
        assertNull(exporter.export(root, share, "empty"))
        assertFalse(share.walkTopDown().any { it.extension == "zip" })
    }

    @Test fun exportDoesNotIncludeExternalSymlinkContents() {
        val root = temporary.newFolder()
        write(root, "SKILL.md", "public")
        val outside = write(temporary.newFolder(), "private", "private")
        Files.createSymbolicLink(File(root, "linked").toPath(), outside.toPath())
        val zip = files.export(root, temporary.newFolder(), "safe")!!
        assertEquals(listOf("SKILL.md" to "public"), read(zip))
    }

    @Test fun exportRechecksSourcesAfterInventoryAndRemovesAnIncompleteArchive() {
        val root = temporary.newFolder()
        val source = write(root, "SKILL.md", "initial")
        val outside = write(temporary.newFolder(), "private", "private")
        val share = temporary.newFolder()
        val exporter = SkillArchiveFiles(now = {
            source.delete()
            Files.createSymbolicLink(source.toPath(), outside.toPath())
            1L
        })
        assertNull(exporter.export(root, share, "replaced"))
        assertFalse(share.walkTopDown().any { it.extension == "zip" })
    }

    @Test fun exportCreationFailuresReturnNull() {
        val root = temporary.newFolder()
        write(root, "SKILL.md")
        val share = write(temporary.newFolder(), "not-a-directory")
        assertNull(files.export(root, share, "failure"))
    }

    @Test fun unresolvablePathsFailWithoutStartingSiblingWritesOrExport() {
        val root = temporary.newFolder()
        write(root, "SKILL.md")
        val unreadable = object : File(root.path) {
            override fun getCanonicalFile(): File = throw java.io.IOException("fixture resolution failure")
        }
        assertEquals(emptyList<String>(), files.inventory(unreadable))
        assertNull(files.export(unreadable, temporary.newFolder(), "unreadable"))
        assertNull(files.importArchive(archive("SKILL.md" to "source", "sibling" to "data"), { unreadable }) {
            throw AssertionError("imported into a folder that cannot be resolved")
        })
        assertFalse(File(root, "sibling").exists())
    }

    @Test fun replacingTheWholeSourceDirectoryCannotChangeTheExportRoot() {
        val root = temporary.newFolder()
        write(root, "SKILL.md", "initial")
        val outside = temporary.newFolder()
        write(outside, "SKILL.md", "private")
        val moved = File(temporary.root, "moved")
        val share = temporary.newFolder()
        val exporter = SkillArchiveFiles(now = {
            check(root.renameTo(moved))
            Files.createSymbolicLink(root.toPath(), outside.toPath())
            1L
        })
        assertNull(exporter.export(root, share, "replaced-root"))
        assertFalse(share.walkTopDown().any { it.extension == "zip" })
    }

    @Test fun staleSweepUsesTheExactDayBoundaryAndLeavesOtherEntriesAlone() {
        val day = 24L * 3600 * 1000
        val time = 10 * day
        val root = temporary.newFolder()
        write(root, "SKILL.md")
        val share = temporary.newFolder()
        fun candidate(name: String, age: Long) = File(share, name).apply {
            mkdir()
            write(this, "data")
            setLastModified(time - age)
        }
        val expired = candidate("skill-export-expired", day)
        val fresh = candidate("skill-export-fresh", day - 1)
        val future = candidate("skill-export-future", -1)
        val unrelated = candidate("other", day * 2)
        val regular = write(share, "skill-export-file").apply { setLastModified(0) }
        assertNotNull(SkillArchiveFiles(now = { time }).export(root, share, "new"))
        assertFalse(expired.exists())
        for (file in listOf(fresh, future, unrelated, regular)) assertTrue(file.name, file.exists())
    }

    @Test fun staleSweepRemovesLinksWithoutDeletingTheirTargets() {
        val root = temporary.newFolder()
        write(root, "SKILL.md")
        val share = temporary.newFolder()
        val outside = temporary.newFolder()
        val protected = write(outside, "private", "retain")
        val expired = File(share, "skill-export-expired").apply { mkdir() }
        Files.createSymbolicLink(File(expired, "link").toPath(), outside.toPath())
        expired.setLastModified(0)
        val exporter = SkillArchiveFiles(now = { System.currentTimeMillis() + 48L * 3600 * 1000 })
        assertNotNull(exporter.export(root, share, "new"))
        assertFalse(expired.exists())
        assertEquals("retain", protected.readText())
    }

    @Test fun anExpiredExportDirectoryMayItselfBeALink() {
        val root = temporary.newFolder()
        write(root, "SKILL.md")
        val share = temporary.newFolder()
        val outside = temporary.newFolder()
        val protected = write(outside, "private", "retain")
        val link = File(share, "skill-export-linked")
        Files.createSymbolicLink(link.toPath(), outside.toPath())
        val exporter = SkillArchiveFiles(now = { System.currentTimeMillis() + 48L * 3600 * 1000 })
        assertNotNull(exporter.export(root, share, "new"))
        assertFalse(Files.isSymbolicLink(link.toPath()))
        assertEquals("retain", protected.readText())
    }

    @Test fun theDocumentOfAnArchiveIsReadWithoutWritingAnything() {
        val bytes = archive("skill/SKILL.md" to "---\nname: notes\n---\nbody", "skill/run" to "run").readBytes()
        assertEquals("---\nname: notes\n---\nbody", SkillArchiveFiles.documentIn(bytes))
        assertNull(SkillArchiveFiles.documentIn(archive("other.txt" to "x").readBytes()))
        assertNull(SkillArchiveFiles.documentIn("not an archive".toByteArray()))
        assertTrue(staging.list()!!.isEmpty())
        assertTrue(imports.list()!!.isEmpty())
    }

    @Test fun anArchiveWithoutAYesNeverReplacesTheUsersSkillAlsoWhenItAppearsDuringTheImport() {
        val skills = temporary.newFolder("skills")
        val document = "---\nname: notes\ndescription: made-up\n---\nnew body"
        fun userSkillFolder() = write(File(skills, "notes"), "SKILL.md", "old body").parentFile!!
        // The repository's own destination rule, as importFromArchive uses it.
        fun destination(replaceAllowed: Boolean, replaced: () -> String?): (String) -> File? = { text ->
            SkillRepository.archiveDestination(text, skills, replaceAllowed, isReserved = { false }, replacedBy = { replaced() })
        }
        // The user's skill is there before the import: refused, nothing touched, no workspace left.
        val existing = userSkillFolder()
        assertNull(files.importArchive<String>(archive("SKILL.md" to document, "run" to "new"), destination(false) { "notes" }) {
            throw AssertionError("the registry was touched")
        })
        assertEquals("old body", File(existing, "SKILL.md").readText())
        assertFalse(File(existing, "run").exists())
        // It appears between the plan and the locked step: the check inside the lock refuses it.
        existing.deleteRecursively()
        var calls = 0
        assertNull(files.importArchive<String>(archive("SKILL.md" to document, "run" to "new"),
            destination(false) { if (calls++ == 0) null else "notes" }) { throw AssertionError("the registry was touched") })
        assertTrue("asked again inside the lock", calls >= 2)
        // With a yes the same archive is imported.
        userSkillFolder()
        assertEquals("imported", files.importArchive(archive("SKILL.md" to document, "run" to "new"), destination(true) { "notes" }) {
            write(File(skills, "notes"), "SKILL.md", it); "imported"
        })
        assertEquals("new", File(skills, "notes/run").readText())
        assertTrue(imports.list()!!.none { File(imports, it).isDirectory && File(imports, it).list()!!.isNotEmpty() })
    }
}
