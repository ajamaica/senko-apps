package com.usesenko.app.office.docs

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.core.DocsCommand
import com.usesenko.app.office.core.DocsCoreSession
import com.usesenko.app.office.core.DocsEnvironment
import com.usesenko.app.office.core.DocsOpenDocument
import com.usesenko.app.office.core.DocsShowResult
import com.usesenko.app.office.core.OfficeCommand
import com.usesenko.app.office.docs.core.DocsEngine
import com.usesenko.app.office.docs.editor.DocsCanvasCore
import com.usesenko.app.office.docs.editor.DocsCanvasSession
import com.usesenko.app.office.docs.editor.DocsPos
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.UUID

/** A document open in the WordCraft editor, as the agent tool sees it: the editor's own session. */
private class WordCraftOpenDocument(val canvas: DocsCanvasSession) : DocsOpenDocument {
    var edited = 0

    override fun prepareForAgent() {}
    override val coreSession: DocsCoreSession get() = DocsCanvasCore(canvas) { edited++ }
}

/**
 * D2: the agent's edits and `export --to pdf` on the WordCraft
 * editor's own `wd_call` session. The session runs on the main thread, so each test does too. iOS:
 * DocsWordCraftAITests.swift.
 */
@RunWith(AndroidJUnit4::class)
class DocsWordCraftAITest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private lateinit var root: File

    @Before
    fun setUp() {
        root = File(instrumentation.targetContext.cacheDir, "wordcraft-ai-${UUID.randomUUID()}")
        File(root, "Documents").mkdirs()
        File(root, "workspace").mkdirs()
    }

    @After
    fun tearDown() {
        root.deleteRecursively()
    }

    private fun template(name: String): ByteArray = instrumentation.context.assets.open("templates/$name.docx").use { it.readBytes() }

    /** The blank template in WordCraft, holding [text]. */
    private suspend fun canvas(text: String): DocsCanvasSession {
        val canvas = DocsCanvasSession()
        canvas.open("blank.docx", template("blank"))
        canvas.insert(text)
        canvas.idle()
        assertNull(canvas.failure)
        return canvas
    }

    private suspend fun undoLabel(canvas: DocsCanvasSession): String =
        canvas.queued { engine -> engine.inspect().json().optString("undo") }

    private fun environment(open: WordCraftOpenDocument): DocsEnvironment {
        val documents = File(root, "Documents")
        val workspace = File(root, "workspace")
        fun guest(path: String) = if (path.startsWith(DocsCommand.WORKSPACE)) File(workspace, path.removePrefix(DocsCommand.WORKSPACE)) else null
        return DocsEnvironment(
            documentsDir = documents,
            template = ::template,
            readInput = { path -> guest(path)?.takeIf { it.isFile }?.readText() },
            resolveOutput = ::guest,
            openDocument = { file -> if (file.name == "Doc.docx") open else null },
            showInEditor = { DocsShowResult.SHOWN },
            openCore = { _, _ -> throw AssertionError("Doc.docx is open: the agent goes through the editor's session") },
        )
    }

    @Test
    fun theAgentReadsEditsAndExportsWhatTheEditorShows() = runBlocking(Dispatchers.Main) {
        val canvas = canvas("First line")
        val open = WordCraftOpenDocument(canvas)
        val file = File(root, "Documents/Doc.docx")
        file.writeBytes(canvas.queued { engine -> engine.save("docx").bytes })
        val env = environment(open)

        // Typed after the last save: the agent reads the editor's document, not the file.
        canvas.insert(" and more")
        canvas.idle()
        val read = DocsCommand.run(listOf("read", "Doc"), env)
        assertEquals(read.message, 0, read.exit)
        assertTrue(read.data!!.optString("content").contains("First line and more"))

        val outline = DocsCommand.run(listOf("outline", "Doc"), env)
        val blocks = outline.data!!.getJSONArray("blocks")
        assertEquals(1, blocks.length())
        val id = blocks.getJSONObject(0).getString("id")
        File(root, "workspace/ops.json").writeText("""[{"op":"replace","id":"$id","markdown":"Rewritten by Senko"}]""")
        val edited = DocsCommand.run(listOf("edit", "Doc", "--ops=/var/senko/workspace/ops.json"), env)
        assertEquals(edited.message, 0, edited.exit)
        assertEquals("the canvas shows the edit", "Rewritten by Senko", canvas.text())
        assertEquals("one undo step", "Senko Edit", undoLabel(canvas))
        assertEquals("the editor took the written file as saved", 1, open.edited)
        val reopened = DocsEngine.open("Doc.docx", file.readBytes())
        val persisted = reopened.run("""{"id":"document.text","params":{}}""", 1).json().getJSONObject("result").getString("text")
        assertEquals("the file holds the edit", "Rewritten by Senko", persisted)
        reopened.close()

        // Undo takes the one step back on the canvas.
        canvas.perform(OfficeCommand.UNDO)
        canvas.idle()
        assertEquals("First line and more", canvas.text())

        val pdf = DocsCommand.run(listOf("export", "Doc", "--to", "pdf"), env)
        assertEquals(pdf.message, 0, pdf.exit)
        val bytes = File(root, "workspace/Doc.pdf").readBytes()
        assertTrue("WordCraft's PDF", bytes.copyOfRange(0, 4).toString(Charsets.US_ASCII) == "%PDF")
        canvas.close()
    }
}
