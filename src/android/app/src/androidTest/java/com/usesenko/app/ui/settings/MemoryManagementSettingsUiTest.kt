package com.usesenko.app.ui.settings

import androidx.activity.ComponentActivity
import androidx.compose.runtime.*
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.data.repository.MemoryRepository
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class MemoryManagementSettingsUiTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    /** File work runs on IO, which the compose rule doesn't wait for. */
    private fun waitForEnabled(tag: String) = compose.waitUntil(5_000) {
        compose.onAllNodes(hasTestTag(tag) and isEnabled()).fetchSemanticsNodes().isNotEmpty()
    }

    private fun openFile(tag: String) {
        waitForEnabled(tag)
        compose.onNodeWithTag(tag).performClick()
        waitForEnabled("memory.save")
    }

    @Test fun emptyGlobalEditSaveBackDeleteCancelAndConfirm() {
        val dir = File(compose.activity.cacheDir, "memory-settings-" + System.nanoTime()).apply { mkdirs() }
        val repository = MemoryRepository(dir)
        File(dir, "notes.md").writeText("Delete this note")
        val sibling = File(dir, "2026-10-18.md").apply { writeText("Keep sibling\n日本語\n") }
        val unrelated = File(dir, "keep.txt").apply { writeText("Keep unrelated bytes\n") }
        val siblingBytes = sibling.readBytes()
        val unrelatedBytes = unrelated.readBytes()
        var saved = 0
        val state = MemorySettingsState(repository::listAllFiles, repository::deleteFile, true) {}
        try {
            compose.setContent {
                var selected by remember { mutableStateOf<Pair<String, Boolean>?>(null) }
                SenkoTheme {
                    val file = selected
                    if (file == null) MemorySettingsContent(state, {}, { name, global -> selected = name to global })
                    else {
                        val editor = remember(file) { MemorySettingsEditor(file.first, repository::readFile, repository::saveFile) }
                        MemorySettingsEditorContent(file.first, file.second, editor, { selected = null }) { saved++ }
                    }
                }
            }
            waitForEnabled("memory.file.GLOBAL.md")
            compose.onNodeWithText("No saved preferences yet. Open this file to add them.").assertExists()
            compose.onNodeWithTag("memory.delete.GLOBAL.md").assertDoesNotExist()
            openFile("memory.file.GLOBAL.md")
            compose.onNodeWithTag("memory.save").assertIsEnabled()
            compose.onNodeWithTag("memory.editor").performTextReplacement("Fixture\n日本語\n")
            compose.onNodeWithTag("memory.save").performClick()
            compose.waitUntil(5_000) { saved == 1 }
            compose.runOnIdle {
                assertEquals("Fixture\n日本語\n", repository.readFile("GLOBAL.md"))
            }
            compose.onNodeWithContentDescription("Back").performClick()
            openFile("memory.file.GLOBAL.md")
            compose.onNodeWithTag("memory.editor").assertTextContains("Fixture\n日本語\n")
            compose.onNodeWithTag("memory.editor").performTextReplacement("Discard this edit")
            compose.onNodeWithContentDescription("Back").performClick()
            openFile("memory.file.GLOBAL.md")
            compose.onNodeWithTag("memory.editor").assertTextContains("Fixture\n日本語\n")
            compose.onNodeWithContentDescription("Back").performClick()
            waitForEnabled("memory.delete.notes.md")
            compose.onNodeWithTag("memory.delete.notes.md").performClick()
            compose.onNodeWithText("Cancel").performClick()
            compose.runOnIdle { assertTrue(File(dir, "notes.md").exists()) }
            compose.onNodeWithTag("memory.delete.notes.md").performClick()
            compose.onNodeWithText("Delete", useUnmergedTree = true).performClick()
            compose.waitUntil(5_000) {
                compose.onAllNodesWithTag("memory.delete.notes.md").fetchSemanticsNodes().isEmpty()
            }
            compose.runOnIdle {
                assertFalse(File(dir, "notes.md").exists())
                assertEquals("Fixture\n日本語\n", repository.readFile("GLOBAL.md"))
                assertArrayEquals(siblingBytes, sibling.readBytes())
                assertArrayEquals(unrelatedBytes, unrelated.readBytes())
            }
        } finally { dir.deleteRecursively() }
    }

    @Test fun failedSaveKeepsTextAndNeverConfirmsSuccess() {
        var saved = 0
        val editor = MemorySettingsEditor("notes.md", { "before" }, { _, _ -> error("Fixture write failed") })
        compose.setContent {
            SenkoTheme {
                MemorySettingsEditorContent("notes.md", false, editor, {}) { saved++ }
            }
        }
        waitForEnabled("memory.save")
        compose.onNodeWithTag("memory.editor").performTextReplacement("Keep my draft")
        compose.onNodeWithTag("memory.save").performClick()
        compose.waitUntil(5_000) {
            compose.onAllNodesWithTag("memory.saveError").fetchSemanticsNodes().isNotEmpty()
        }
        compose.onNodeWithTag("memory.saveError").assertTextEquals("Fixture write failed")
        compose.onNodeWithTag("memory.editor").assertTextContains("Keep my draft")
        compose.runOnIdle { assertEquals(0, saved) }
    }
}
