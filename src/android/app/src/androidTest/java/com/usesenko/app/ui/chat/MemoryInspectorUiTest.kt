package com.usesenko.app.ui.chat

import androidx.activity.ComponentActivity
import androidx.compose.runtime.*
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.data.repository.MemoryRepository.EntryMutationResult
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class MemoryInspectorUiTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    @Test fun saveReopenCancelRepeatSaveAndRevokeUseCurrentRecords() {
        val files = mutableMapOf("GLOBAL.md" to "original file")
        val write = MemoryToolRecord("Saved note", true, "original", "receipt", "original", id = "write")
        val read = MemoryToolRecord("Read notes", false, "topic", "read output", keywords = "topic", id = "read")
        var records by mutableStateOf(listOf(write, read))
        var savedCount = 0
        var revokedCount = 0
        compose.setContent {
            SenkoTheme {
                MemoryInspectorSheet(read = { files[it].orEmpty() }, saveFile = { name, body -> files[name] = body }, toolRecords = records,
                    onDismiss = {}, onSaveRecord = { current, body ->
                        assertSame(records.first(), current)
                        savedCount++
                        records = records.map { if (it.id == current.id) it.copy(writtenContent = body, preview = body) else it }
                        EntryMutationResult.Success("2026-10-21")
                    }, onRevokeRecord = { current ->
                        assertSame(records.first(), current)
                        assertEquals("second", current.writtenContent)
                        revokedCount++
                        records = records.filterNot { it.id == current.id }
                        EntryMutationResult.Success("2026-10-21")
                    })
            }
        }
        compose.onNodeWithTag("memory.file.GLOBAL.md").performClick()
        compose.onNodeWithTag("memory.edit").performClick()
        compose.onNodeWithTag("memory.editor").performTextReplacement("saved file")
        compose.onNodeWithTag("memory.save").performClick()
        compose.onNodeWithTag("memory.body").assertTextEquals("saved file")
        compose.onNodeWithTag("memory.back").performClick()
        compose.onNodeWithTag("memory.file.GLOBAL.md").performClick()
        compose.onNodeWithTag("memory.edit").performClick()
        compose.onNodeWithTag("memory.editor").assertTextEquals("saved file")
        compose.onNodeWithTag("memory.editor").performTextReplacement("discard")
        compose.onNodeWithTag("memory.back").performClick()
        compose.onNodeWithTag("memory.body").assertTextEquals("saved file")
        compose.onNodeWithTag("memory.back").performClick()
        compose.onNodeWithTag("memory.activity.write").performClick()
        for (body in listOf("first", "second")) {
            compose.onNodeWithTag("memory.edit").performClick()
            compose.onNodeWithTag("memory.editor").performTextReplacement(body)
            compose.onNodeWithTag("memory.save").performClick()
            compose.onNodeWithTag("memory.body").assertTextEquals(body)
        }
        compose.onNodeWithTag("memory.revoke").performClick()
        compose.onNodeWithText("Cancel").performClick()
        compose.runOnIdle { assertEquals(0, revokedCount) }
        compose.onNodeWithTag("memory.revoke").performClick()
        compose.onNodeWithText("Revoke").performClick()
        compose.onNodeWithText("Removed from 2026-10-21.md").assertExists()
        compose.onNodeWithText("OK").performClick()
        compose.onNodeWithTag("memory.activity.write").assertDoesNotExist()
        compose.onNodeWithTag("memory.activity.read").performClick()
        compose.onNodeWithTag("memory.output").assertTextEquals("read output")
        compose.onNodeWithText("topic").assertExists()
        compose.onNodeWithTag("memory.edit").assertDoesNotExist()
        compose.onNodeWithTag("memory.revoke").assertDoesNotExist()
        compose.runOnIdle { assertEquals(2, savedCount); assertEquals(1, revokedCount); assertEquals("saved file", files["GLOBAL.md"]) }
    }

    @Test fun errorsRetainDraftAndMissingBodiesAreReadOnly() {
        val incomplete = MemoryToolRecord("Incomplete", true, "", "receipt", id = "missing")
        compose.setContent {
            SenkoTheme {
                MemoryInspectorSheet(read = { "" }, saveFile = { _, _ -> error("Synthetic write failure") }, toolRecords = listOf(incomplete),
                    onDismiss = {}, onSaveRecord = { _, _ -> error("must not save missing body") }, onRevokeRecord = { error("must not revoke missing body") })
            }
        }
        compose.onNodeWithTag("memory.activity.missing").performClick()
        compose.onNodeWithTag("memory.edit").assertDoesNotExist()
        compose.onNodeWithTag("memory.revoke").assertDoesNotExist()
        compose.onNodeWithTag("memory.back").performClick()
        compose.onNodeWithTag("memory.file.GLOBAL.md").performClick()
        compose.onNodeWithTag("memory.edit").performClick()
        compose.onNodeWithTag("memory.editor").assertTextEquals("")
        compose.onNodeWithTag("memory.editor").performTextReplacement("keep draft")
        compose.onNodeWithTag("memory.save").performClick()
        compose.onNodeWithText("Error writing file: Synthetic write failure").assertExists()
        compose.onNodeWithText("OK").performClick()
        compose.onNodeWithTag("memory.editor").assertTextEquals("keep draft")
    }
}
