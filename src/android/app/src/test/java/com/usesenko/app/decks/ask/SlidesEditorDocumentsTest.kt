package com.usesenko.app.decks.ask

import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMStreamChunk
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.decks.DeckModel
import com.usesenko.app.ui.editor.host.ScriptedEditorChatProvider
import com.usesenko.app.ui.editor.host.ScriptedEditorTurns
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorDocumentCatalog
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Slides in the chat list (phase 3 Task 8; iOS twin SlidesAskPanelTests' catalog cases): a "slides" row opens its deck by
 * project id, renamed or not, with the panel; a deleted deck returns false so the row opens as a plain chat; the stub
 * tools are Slides' own. Also the scripted chat model the UI tests run the panel on.
 */
class SlidesEditorDocumentsTest {
    private val folder = kotlin.io.path.createTempDirectory("slides-docs").toFile()

    @After fun cleanUp() {
        folder.deleteRecursively()
        EditorDocumentCatalog.reset()
    }

    private fun deck(name: String): File = File(folder, "$name.${DeckModel.EXTENSION}").apply { writeText("deck") }

    @Test fun aRowOpensItsDeckWithThePanel() {
        val file = deck("Q3 Review")
        val id = DeckModel.idOf(file)
        val opened = mutableListOf<String>()
        assertTrue(SlidesEditorDocuments.open(DocumentRef("slides", id, "Q3 Review"), folder) { opened += it })
        assertEquals("DeckActivity gets the deck's id (and the ask extra)", listOf(id), opened)
    }

    @Test fun theDeckIsFoundByItsIdNotItsName() {
        val file = deck("Budget")
        val id = DeckModel.idOf(file)
        assertEquals(file, SlidesEditorDocuments.find(folder, id))
        val opened = mutableListOf<String>()
        assertTrue("the row's old name doesn't matter", SlidesEditorDocuments.open(DocumentRef("slides", id, "Old name"), folder) { opened += it })
        assertEquals(listOf(id), opened)
    }

    @Test fun aDeletedDeckReturnsFalse() {
        val file = deck("Gone")
        val id = DeckModel.idOf(file)
        file.delete()
        val opened = mutableListOf<String>()
        assertFalse(SlidesEditorDocuments.open(DocumentRef("slides", id, "Gone"), folder) { opened += it })
        assertTrue("nothing opens", opened.isEmpty())
        assertNull(SlidesEditorDocuments.find(folder, id))
    }

    @Test fun anotherKindIsntSlides() {
        val file = deck("Deck")
        assertFalse(SlidesEditorDocuments.open(DocumentRef("sheets", DeckModel.idOf(file), "Deck"), folder) { error("never") })
    }

    @Test fun hiddenAndOtherFilesAreSkipped() {
        val hidden = File(folder, ".saving.${DeckModel.EXTENSION}").apply { writeText("x") }
        val other = File(folder, "Notes.txt").apply { writeText("x") }
        assertNull(SlidesEditorDocuments.find(folder, DeckModel.idOf(hidden)))
        assertNull(SlidesEditorDocuments.find(folder, DeckModel.idOf(other)))
    }

    @Test fun theCatalogListsSlidesToolsWhileTheDeckIsClosed() {
        EditorDocumentCatalog.reset()
        EditorDocumentCatalog.register(SlidesEditorDocuments.KIND, listOf(SlidesAsk.TOOL, SlidesAsk.IMAGE_TOOL)) { _, _ -> false }
        assertEquals(listOf(SlidesAsk.TOOL_NAME, SlidesAsk.IMAGE_TOOL_NAME), EditorDocumentCatalog.stubTools("slides").map { it.name })
    }

    /** The scripted chat model: the runner's turns, with each tool call streamed whole and the turn's stop reason. */
    @Test fun theScriptedChatModelStreamsTheRunnersTurns() = runTest {
        val runner = ScriptedEditorTurns(listOf(
            ScriptedEditorTurns.Turn("Adding it. ", tool = JSONObject().put("action", "outline")),
            ScriptedEditorTurns.Turn("Done."),
        ), defaultName = SlidesAsk.TOOL_NAME)
        val provider = ScriptedEditorChatProvider(runner, "Slides")
        val first = provider.streamMessage(listOf(LLMMessage(LLMMessage.Role.USER, "hi")), "system", 4096, tools = listOf(SlidesAsk.TOOL),
            thinkingLevel = ThinkingLevel.OFF).toList()
        assertTrue(first.first() is LLMStreamChunk.Text)
        val start = first.filterIsInstance<LLMStreamChunk.ToolUseStart>().single()
        assertEquals(SlidesAsk.TOOL_NAME, start.name)
        assertEquals("outline", JSONObject(first.filterIsInstance<LLMStreamChunk.ToolInputDelta>().single().accumulated).getString("action"))
        assertEquals(start.id, first.filterIsInstance<LLMStreamChunk.ToolCallComplete>().single().id)
        assertEquals(LLMStreamChunk.Finished("tool_use"), first.last())
        val second = provider.streamMessage(listOf(LLMMessage(LLMMessage.Role.USER, "hi")), "system", 4096).toList()
        assertEquals(listOf(LLMStreamChunk.Text("Done."), LLMStreamChunk.Finished("end_turn")), second)
        assertEquals("one scripted turn per request", 2, runner.requests.size)
    }
}
