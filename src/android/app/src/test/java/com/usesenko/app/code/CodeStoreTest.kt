package com.usesenko.app.code

import com.usesenko.app.InternalBuild
import com.usesenko.app.code.core.CodeFailure
import com.usesenko.app.code.core.CodeFailureException
import com.usesenko.app.code.core.CodeFeature
import com.usesenko.app.code.core.CodeOpenFolder
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeProjectLocation
import com.usesenko.app.code.core.CodeProjectState
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeStore
import com.usesenko.app.code.core.CodeTabState
import com.usesenko.app.office.core.OfficeDocumentId
import com.usesenko.app.office.sheets.ask.SheetsEditorHostTest
import java.io.File
import java.nio.file.Files
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test

/**
 * Code's app-data store (Phase 2 Task 3) on the JVM: the internal-build flag, recents, project ids (on the host's real
 * extended attributes through NIO) and per-project state. No engine. iOS twin: SenkoTests/Code/CodeStoreTests.swift.
 */
class CodeStoreTest {
    private lateinit var base: File

    @Before
    fun setUp() {
        base = Files.createTempDirectory("CodeStoreTest").toFile().canonicalFile
        OfficeDocumentId.attributes = SheetsEditorHostTest.NioAttributes
    }

    @After
    fun tearDown() {
        OfficeDocumentId.attributes = OfficeDocumentId.OsAttributes
        base.deleteRecursively()
    }

    private fun store() = CodeStore(library = File(base, "Library"), appData = File(base, "AppData"), trash = File(base, "Trash"))

    private fun folder(path: String) = File(base, path).apply { mkdirs() }

    private fun expectFailure(expected: CodeFailure, block: () -> Unit) {
        try {
            block()
            fail("expected $expected")
        } catch (e: CodeFailureException) {
            assertEquals(expected, e.failure)
        }
    }

    @Test
    fun internalBuildFlagDoesNotHideCode() {
        assertFalse(InternalBuild.resolve(debug = false, key = null))
        assertTrue(InternalBuild.resolve(debug = false, key = "1"))
        assertFalse(InternalBuild.resolve(debug = false, key = "0"))
        assertFalse(InternalBuild.resolve(debug = false, key = ""))
        assertTrue("Code is available without the internal-build key", CodeFeature.isEnabled)
    }

    @Test
    fun recentsSurviveRestartAndDropMissing() {
        val first = store()
        val a = first.create("alpha")
        Thread.sleep(10)
        val b = first.create("beta")

        val restarted = store()
        assertEquals(listOf(b.id, a.id), restarted.recents().map { it.id })

        File(restarted.library, "beta").deleteRecursively()
        assertEquals(listOf(a.id), restarted.recents().map { it.id })
        assertEquals(listOf(a.id), store().recents().map { it.id })
    }

    @Test
    fun projectIdSurvivesRenameAndMove() {
        val store = store()
        val renamed = store.create("renamed")
        val outside = folder("Outside/moved")
        val moved = (store.openFolder(outside.path) as CodeOpenFolder.Opened).recent
        assertTrue(moved.location is CodeProjectLocation.Folder)

        // A rename in Files, and a move of the opened folder into the library.
        assertTrue(File(store.library, "renamed").renameTo(File(store.library, "renamed 2")))
        val destination = File(store.library, "moved")
        assertTrue(outside.renameTo(destination))

        val recents = store.recents()
        assertEquals(setOf(renamed.id, moved.id), recents.map { it.id }.toSet())
        val renamedNow = recents.first { it.id == renamed.id }
        assertEquals(CodeProjectLocation.Library("renamed 2"), renamedNow.location)
        assertEquals("renamed 2", renamedNow.title)
        assertEquals(destination.canonicalPath, store.resolve(recents.first { it.id == moved.id }).canonicalPath)
        assertEquals(moved.id, store.projectId(destination))

        // A copy carries the attributes, but gets an id of its own.
        val copy = File(store.library, "renamed copy")
        SheetsEditorHostTest.NioAttributes.copyWithAttributes(File(store.library, "renamed 2"), copy)
        val copied = (store.openFolder(copy.path) as CodeOpenFolder.Opened).recent
        assertNotEquals(renamed.id, copied.id)
        assertEquals(renamed.id, store.projectId(File(store.library, "renamed 2")))
    }

    @Test
    fun stateIsNotInTheProjectFolder() {
        val store = store()
        val recent = store.create("tidy")
        val root = store.resolve(recent)
        File(root, "main.kt").writeText("hi")
        val state = CodeProjectState(
            tabs = listOf(CodeTabState("main.kt", listOf(CodeSel.caret(CodePos(0, 1))), 0)),
            activeTab = 0,
            expandedFolders = listOf("src"),
            paneWidths = mapOf("files" to 240.0),
        )
        store.saveState(state, recent.id)

        assertEquals(listOf("main.kt"), root.list()!!.toList())
        assertEquals(state, store.state(recent.id))
        assertFalse(store.appData.canonicalPath.startsWith(store.library.canonicalPath))
    }

    @Test
    fun untranslatableTreeOffersCopy() {
        val store = store()
        assertEquals(CodeOpenFolder.CopyNeeded, store.openFolder(null))
        assertTrue(store.recents().isEmpty())
        assertTrue(store.openFolder(folder("Plain").path) is CodeOpenFolder.Opened)
    }

    @Test
    fun idIsKeptOnStorageWithoutAttributes() {
        OfficeDocumentId.attributes = SheetsEditorHostTest.NoAttributes
        val store = store()
        val folder = folder("Picked/plain")
        val first = (store.openFolder(folder.path) as CodeOpenFolder.Opened).recent
        assertEquals(null, store.projectId(folder))
        val second = (store.openFolder(folder.path) as CodeOpenFolder.Opened).recent
        assertEquals(first.id, second.id)
        assertEquals(listOf(first.id), store.recents().map { it.id })

        val made = store.create("made")
        assertEquals(made.id, store.addLibraryFolder("made").id)
        assertEquals(2, store.recents().size)
    }

    @Test
    fun copyElsewhereGetsItsOwnIdAndAMovedFolderKeepsIt() {
        val store = store()
        val original = folder("One/app")
        val first = (store.openFolder(original.path) as CodeOpenFolder.Opened).recent
        val copy = File(folder("Two"), "app")
        SheetsEditorHostTest.NioAttributes.copyWithAttributes(original, copy)
        val copied = (store.openFolder(copy.path) as CodeOpenFolder.Opened).recent
        assertNotEquals(first.id, copied.id)
        assertEquals(copied.id, store.projectId(copy))
        assertEquals(first.id, store.projectId(original))
        assertEquals(setOf(first.id, copied.id), store.recents().map { it.id }.toSet())

        // An opened folder moved to another parent: its old location is gone, so it keeps its id.
        val wanderer = folder("Three/site")
        val before = (store.openFolder(wanderer.path) as CodeOpenFolder.Opened).recent
        val moved = File(folder("Four"), "site")
        assertTrue(wanderer.renameTo(moved))
        val after = (store.openFolder(moved.path) as CodeOpenFolder.Opened).recent
        assertEquals(before.id, after.id)
        assertEquals(setOf(first.id, copied.id, before.id), store.recents().map { it.id }.toSet())
    }

    @Test
    fun openedFolderKeepsItsTitle() {
        val store = store()
        val recent = (store.openFolder(folder("Picked/site").path) as CodeOpenFolder.Opened).recent
        store.renameProject(recent.id, "My site")
        assertEquals("My site", store.recents().first().title)
        assertEquals("My site", store.recents().first().title)
    }

    @Test
    fun projectNamesAreChecked() {
        val store = store()
        for (name in listOf("", ".", "..", "../up", "a/b", ".hidden", "x".repeat(129))) {
            expectFailure(CodeFailure.InvalidName) { store.create(name) }
        }
        store.create("taken")
        expectFailure(CodeFailure.NameTaken) { store.create("taken") }
    }
}
