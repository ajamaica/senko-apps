package com.usesenko.app.code

import android.app.Application
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.performTouchInput
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import com.usesenko.app.code.core.CodeCommand
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.core.CodeProjectLocation
import com.usesenko.app.code.core.CodeProjectState
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeStore
import com.usesenko.app.code.core.CodeTabState
import com.usesenko.app.code.ui.CodeActivity
import com.usesenko.app.code.ui.CodeNotice
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.code.ui.createEntry
import com.usesenko.app.code.ui.deleteEntry
import com.usesenko.app.code.ui.hasUnsavedTabs
import com.usesenko.app.code.ui.keepMine
import com.usesenko.app.code.ui.moveEntry
import com.usesenko.app.code.ui.renameEntry
import java.io.File
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test

/**
 * The Files tree and quick open in the workspace activity on the real engine (Phase 2 Task 8). iOS twin:
 * SenkoUITests/CodeUITests.swift (testFileTreeCreateRenameMoveDelete, testQuickOpenFindsAndOpens).
 */
class CodeFilesTest {
    @get:Rule val compose = createComposeRule()

    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val coordinator = CodeCoordinator.shared(app)

    /** A library project with README.md ("# demo") open in its one tab; deleted afterwards. */
    private fun seeded(block: (CodeProjectId, File) -> Unit) {
        val recent = runBlocking {
            coordinator.create("t8-${UUID.randomUUID().toString().take(8)}").also { recent ->
                coordinator.open(recent.id)
                coordinator.createEntry("README.md", dir = false, project = recent.id)
                coordinator.close(recent.id)
                val caret = listOf(CodeSel.caret(CodePos(0, 0)))
                coordinator.saveState(CodeProjectState(tabs = listOf(CodeTabState("README.md", caret, 0)), activeTab = 0), recent.id)
            }
        }
        val folder = File(CodeStore.application(app).library, (recent.location as CodeProjectLocation.Library).name)
        File(folder, "README.md").writeText("# demo\n")
        try {
            block(recent.id, folder)
        } finally {
            runBlocking {
                // The workspace gives its hold back as it finishes; delete once nobody holds the project.
                val deadline = System.currentTimeMillis() + 10_000
                while (true) {
                    if (runCatching { coordinator.deleteProject(recent.id) }.isSuccess) break
                    if (System.currentTimeMillis() > deadline) fail("the project stayed held")
                    delay(100)
                }
            }
        }
    }

    private fun waitFor(tag: String, timeout: Long = 10_000) =
        compose.waitUntil(timeout) { compose.onAllNodesWithTag(tag).fetchSemanticsNodes().isNotEmpty() }

    private fun waitGone(tag: String, timeout: Long = 10_000) =
        compose.waitUntil(timeout) { compose.onAllNodesWithTag(tag).fetchSemanticsNodes().isEmpty() }

    private fun tap(tag: String) {
        waitFor(tag)
        compose.onNodeWithTag(tag).performClick()
    }

    private fun hold(tag: String) {
        waitFor(tag)
        compose.onNodeWithTag(tag).performTouchInput { longClick() }
    }

    /** Types [name] into the name dialog (replacing what it holds) and confirms. */
    private fun answerName(name: String) {
        waitFor("code.files.name")
        compose.onNodeWithTag("code.files.name").performTextReplacement(name)
        tap("code.files.name.confirm")
        waitGone("code.files.name")
    }

    private fun close(scenario: ActivityScenario<CodeActivity>) {
        tap("code.workspace.close")
        compose.waitUntil(10_000) { scenario.state == Lifecycle.State.DESTROYED }
    }

    @Test
    fun fileTreeCreateRenameMoveDelete() = seeded { id, folder ->
        ActivityScenario.launch<CodeActivity>(CodeActivity.intent(app, id)).use { scenario ->
            tap("code.tab.files")
            waitFor("code.files.row.README.md")

            // New folder src, then New file a.swift in it from the row's hold menu.
            tap("code.files.newFolder")
            answerName("src")
            hold("code.files.row.src")
            tap("code.files.menu.newFile")
            answerName("a.swift")
            waitFor("code.files.row.src/a.swift")
            assertTrue(File(folder, "src/a.swift").isFile)

            // Rename to b.swift.
            hold("code.files.row.src/a.swift")
            tap("code.files.rename")
            answerName("b.swift")
            waitFor("code.files.row.src/b.swift")
            waitGone("code.files.row.src/a.swift")

            // Move into a new folder lib/.
            tap("code.files.newFolder")
            answerName("lib")
            hold("code.files.row.src/b.swift")
            tap("code.files.move")
            tap("code.move.folder.lib")
            tap("code.move.here")
            waitFor("code.files.row.lib/b.swift")
            waitGone("code.files.row.src/b.swift")
            assertTrue(File(folder, "lib/b.swift").isFile)

            // Delete asks, naming the file; Delete removes it.
            hold("code.files.row.lib/b.swift")
            tap("code.files.delete")
            compose.waitUntil(5_000) { compose.onAllNodes(androidx.compose.ui.test.hasText("Delete b.swift?")).fetchSemanticsNodes().isNotEmpty() }
            compose.onNodeWithText("Delete b.swift?").assertExists()
            tap("code.files.delete.confirm")
            waitGone("code.files.row.lib/b.swift")
            assertFalse(File(folder, "lib/b.swift").exists())
            waitFor("code.files.row.lib")
            close(scenario)
        }
    }

    @Test
    fun quickOpenFindsAndOpens() = seeded { id, _ ->
        ActivityScenario.launch<CodeActivity>(CodeActivity.intent(app, id)).use { scenario ->
            tap("code.tab.code")
            // The seeded README.md tab is closed first, so the tab can only come from quick open.
            tap("code.tabs.close")
            waitGone("code.tabs.tab.README.md")

            tap("code.workspace.quickOpen")
            waitFor("code.quickOpen.field")
            compose.onNodeWithTag("code.quickOpen.field").performTextInput("readme")
            compose.onNodeWithTag("code.quickOpen.field").assertTextContains("readme")
            waitFor("code.quickOpen.result")
            compose.waitUntil(10_000) {
                val first = compose.onAllNodesWithTag("code.quickOpen.result").fetchSemanticsNodes().firstOrNull()
                first?.config?.getOrNull(SemanticsProperties.ContentDescription)?.firstOrNull() == "README.md"
            }
            compose.onAllNodesWithTag("code.quickOpen.result").onFirst().performClick()

            waitFor("code.tabs.tab.README.md")
            waitFor("code.editor.text")
            compose.onNodeWithTag("code.editor.text").assertTextContains("# demo", substring = true)
            assertEquals(1, compose.onAllNodesWithTag("code.tabs.tab.README.md").fetchSemanticsNodes().size)
            close(scenario)
        }
    }

    /**
     * The workspace follows a rename and a folder move, keeps a dirty tab of a file deleted on disk (Save again writes
     * it and its folder again), closes a clean one, and an in-app delete closes the tab with its edits. Model calls run
     * on the main thread, as in the app.
     */
    @Test
    fun renameMoveAndDeleteFollowTabs() {
        val base = File(app.filesDir, "code-files-test-${UUID.randomUUID()}")
        val store = CodeStore(library = File(base, "Library"), appData = File(base, "AppData"), trash = File(base, "Trash"))
        val local = CodeCoordinator(store)
        try {
            runBlocking(Dispatchers.Main) {
                val recent = local.create("demo")
                val root = File(store.library, "demo")
                File(root, "src").mkdirs()
                File(root, "src/a.swift").writeText("let a = 1\n")
                File(root, "src/b.txt").writeText("b\n")
                val model = CodeWorkspaceModel(recent.id, local, CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate))
                try {
                    model.load()
                    model.open("src/a.swift")
                    model.open("src/b.txt")
                    assertTrue(model.renameEntry("src/a.swift", "main.swift"))
                    assertEquals(listOf("src/main.swift", "src/b.txt"), model.tabs.map { it.path })
                    assertTrue(model.createEntry("lib", "", dir = true))
                    assertTrue(model.moveEntry("src/main.swift", "lib"))
                    assertEquals(listOf("lib/main.swift", "src/b.txt"), model.tabs.map { it.path })
                    val moved = model.tabs.first()
                    assertEquals("lib/main.swift", model.session!!.info(moved.buffer).path)
                    // Refused by the engine: out of the project.
                    assertFalse(model.renameEntry("src/b.txt", "../escape.txt"))
                    assertTrue(model.error != null)
                    model.error = null

                    // Edit lib/main.swift, then delete its folder outside the app.
                    model.activate(moved.id)
                    model.editor.selections = listOf(CodeSel.caret(CodePos(0, 0)))
                    model.perform(CodeCommand.Insert("// kept\n"))
                    assertTrue(model.active!!.dirty)
                    File(root, "lib").deleteRecursively()
                    model.foregrounded()
                    assertEquals(listOf("lib/main.swift", "src/b.txt"), model.tabs.map { it.path })
                    assertEquals(CodeNotice.DeletedOnDisk, model.tabs.first().notice)
                    model.flush()
                    assertFalse("autosave waits for Save again", File(root, "lib/main.swift").exists())
                    model.keepMine()
                    assertEquals(null, model.tabs.first().notice)
                    assertFalse(model.tabs.first().dirty)
                    assertEquals("// kept\nlet a = 1\n", File(root, "lib/main.swift").readText())

                    // A clean tab of a file deleted outside the app closes.
                    File(root, "src/b.txt").delete()
                    model.foregrounded()
                    assertEquals(listOf("lib/main.swift"), model.tabs.map { it.path })

                    // Deleted in the app (the screen asked first): the tab closes with its unsaved edits.
                    model.perform(CodeCommand.Insert("x"))
                    assertTrue(model.hasUnsavedTabs("lib"))
                    assertTrue(model.deleteEntry("lib"))
                    assertTrue(model.tabs.isEmpty())
                    assertFalse(File(root, "lib").exists())
                    assertTrue(model.tree.rows.none { it.entry.path == "lib" })
                } finally {
                    model.close()
                }
            }
        } finally {
            runBlocking { local.closeAll(); local.shutdown() }
            base.deleteRecursively()
        }
    }

    /** A tab double-tapped in the tab strip (or edited) is pinned: the next preview opens beside it. */
    @Test
    fun pinFromTabStripKeepsPreview() {
        val base = File(app.filesDir, "code-pin-test-${UUID.randomUUID()}")
        val store = CodeStore(library = File(base, "Library"), appData = File(base, "AppData"), trash = File(base, "Trash"))
        val local = CodeCoordinator(store)
        try {
            runBlocking(Dispatchers.Main) {
                val recent = local.create("demo")
                val root = File(store.library, "demo")
                for (name in listOf("a.txt", "b.txt", "c.txt")) File(root, name).writeText("x")
                val model = CodeWorkspaceModel(recent.id, local, CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate))
                try {
                    model.load()
                    model.open("a.txt", preview = true)
                    model.open("b.txt", preview = true)
                    assertEquals("a preview replaces the preview", listOf("b.txt"), model.tabs.map { it.path })
                    model.pin(model.activeTab!!)
                    model.open("c.txt", preview = true)
                    assertEquals(listOf("b.txt", "c.txt"), model.tabs.map { it.path })
                    assertEquals(listOf(false, true), model.tabs.map { it.preview })
                } finally {
                    model.close()
                }
            }
        } finally {
            runBlocking { local.closeAll(); local.shutdown() }
            base.deleteRecursively()
        }
    }
}
