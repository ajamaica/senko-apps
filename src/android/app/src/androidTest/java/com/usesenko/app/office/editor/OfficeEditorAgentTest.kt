package com.usesenko.app.office.editor

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.OfficeOpenDocuments
import com.usesenko.app.office.core.DocsCommand
import com.usesenko.app.office.core.DocsEnvironment
import com.usesenko.app.office.core.DocsShowResult
import com.usesenko.app.office.core.DocumentSession
import com.usesenko.app.office.docs.core.DocsEngine
import com.usesenko.app.office.docs.core.DocsEngineCore
import com.usesenko.app.sandbox.offload.DocsOffloadHandler
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.file.Files

/**
 * `senko-docs` on a document open in the WordCraft editor (SPEC.md "Agent tool and Draft with Senko" F): reads and edits
 * go through the editor's own session (`DocsCanvasCore`), an edit is one "Senko Edit" undo step there with a banner and
 * the session writes it, and the open-document registry. Review Focus 1 and 2. The model and WordCraft's session live on
 * the main thread, so each test runs there. iOS mirror: OfficeEditorAgentTests.
 */
@RunWith(AndroidJUnit4::class)
class OfficeEditorAgentTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private lateinit var support: OfficeEditorTestSupport
    private val inputs = mutableMapOf<String, String>()
    private val opened = mutableListOf<OfficeEditorModel>()

    @Before fun setUp() {
        support = OfficeEditorTestSupport("office-editor-agent-test")
    }

    @After fun tearDown() {
        instrumentation.runOnMainSync { opened.forEach(OfficeOpenDocuments::unregister) }
        support.release()
    }

    private val env = DocsEnvironment(
        documentsDir = File(InstrumentationRegistry.getInstrumentation().targetContext.cacheDir, "office-editor-agent-test"),
        template = { OfficeTestAssets.file("templates/$it.docx").readBytes() },
        readInput = { inputs[it] },
        resolveOutput = { null },
        openDocument = { OfficeOpenDocuments.model(it) },
        showInEditor = { DocsShowResult.SHOWN },
        openCore = { name, bytes -> DocsEngineCore.open(name, bytes) },
    )

    /** A document made by `senko-docs create --from-markdown`, open on WordCraft and registered as the screen does. Main thread. */
    private suspend fun openModel(markdown: String, name: String = "Doc"): Pair<OfficeEditorModel, File> {
        inputs["/in/create.md"] = markdown
        val created = DocsCommand.run(listOf("create", name, "--from-markdown", "/in/create.md"), env)
        assertEquals(created.message, 0, created.exit)
        val file = File(support.store.root, created.data!!.getString("path").substringAfterLast('/'))
        val model = support.openOnWordCraft(file)
        OfficeOpenDocuments.register(model)
        opened += model
        return model to file
    }

    private var inputCount = 0

    private suspend fun run(vararg args: String): DocsCommand.Output = DocsCommand.run(args.toList(), env)

    private suspend fun edit(file: File, ops: String): DocsCommand.Output {
        val path = "/in/${inputCount++}.json"
        inputs[path] = ops
        return run("edit", file.name, "--ops", path)
    }

    /** The id of body block [index] as `outline` reports it now (through the editor when it is open). */
    private suspend fun id(file: File, index: Int): String {
        val blocks = run("outline", file.name).data!!.getJSONArray("blocks")
        assertTrue(blocks.length() > index)
        return blocks.getJSONObject(index).getString("id")
    }

    /** The file's body as WordCraft reads it. */
    private suspend fun onDisk(file: File): String = DocsEngine.open(file.name, file.readBytes()).use { it.markdown() }

    // Review Focus 1

    @Test fun agentEditOnAnOpenDocumentKeepsUnsavedTyping() = runBlocking(Dispatchers.Main) {
        val (model, file) = openModel("One\n\nTwo\n\nThree")
        model.selectInBlock(0, 3, 3)
        model.typeOnWordCraft(" typed")
        val out = edit(file, """[{"op":"replace","id":"${id(file, 2)}","markdown":"3"}]""")
        assertEquals(out.message, 0, out.exit)
        val edited = model.shownMarkdown()
        assertTrue(edited, edited.contains("One typed") && edited.contains("3") && !edited.contains("Three"))
        val saved = onDisk(file)
        assertTrue("the editor's session wrote what it shows: $saved", saved.contains("One typed") && saved.contains("3"))
        assertEquals(DocumentSession.SaveState.Saved, model.session.state)
        model.undo()
        model.wordcraft!!.idle()
        val undone = model.shownMarkdown()
        assertTrue(undone, undone.contains("One typed") && undone.contains("Three"))
    }

    // Review Focus 2

    @Test fun editWithIdsReadBeforeTheUserTypedIsRefused() = runBlocking(Dispatchers.Main) {
        val (model, file) = openModel("One\n\nTwo\n\nThree")
        val stale = id(file, 1)
        model.selectInBlock(1, 3, 3)
        model.typeOnWordCraft("!")
        val before = model.shownMarkdown()
        val refused = edit(file, """[{"op":"replace","id":"$stale","markdown":"2"}]""")
        assertEquals("stale_ids", refused.code)
        assertTrue(refused.message!!.startsWith("Document changed, run `senko-docs read` again"))
        assertEquals(before, model.shownMarkdown())
        assertNull(model.agentUpdate)
        // A fresh read, then the edit works.
        val fresh = edit(file, """[{"op":"replace","id":"${id(file, 1)}","markdown":"2"}]""")
        assertEquals(fresh.message, 0, fresh.exit)
        val after = model.shownMarkdown()
        assertTrue(after, after.contains("2") && !after.contains("Two!"))
    }

    @Test fun readOfAnOpenDocumentIncludesUnsavedTyping() = runBlocking(Dispatchers.Main) {
        val (model, file) = openModel("One")
        model.selectInBlock(0, 3, 3)
        model.typeOnWordCraft(" more")
        val out = run("read", file.name)
        assertEquals(out.message, 0, out.exit)
        assertTrue(out.data.toString(), out.data!!.getString("content").contains("One more"))
        assertFalse("a read writes nothing", onDisk(file).contains("more"))
    }

    @Test fun theBannerShowsAfterAnAgentEditAndHidesOnTheNextKeystroke() = runBlocking(Dispatchers.Main) {
        val (model, file) = openModel("One\n\nTwo")
        assertNull(model.agentUpdate)
        val out = edit(file, """[{"op":"replace","id":"${id(file, 1)}","markdown":"2"}]""")
        assertEquals(out.message, 0, out.exit)
        val update = model.agentUpdate
        assertNotNull(update)
        model.agentUpdateExpired(update!! - 1)
        assertEquals("another update's timer ends nothing", update, model.agentUpdate)
        model.selectInBlock(0, 3, 3)
        model.typeOnWordCraft("x")
        assertNull("the next keystroke hides it (SPEC F.4)", model.agentUpdate)
        edit(file, """[{"op":"replace","id":"${id(file, 1)}","markdown":"Two"}]""")
        val second = model.agentUpdate!!
        model.agentUpdateExpired(second)
        assertNull(model.agentUpdate)
        assertEquals(6_000L, OfficeEditorModel.AGENT_BANNER_MS)
    }

    @Test fun undoAgentEditUndoesAndRedoReappliesIt() = runBlocking(Dispatchers.Main) {
        val (model, file) = openModel("One\n\nTwo")
        val out = edit(file, """[{"op":"insert_after","id":"${id(file, 1)}","markdown":"## Three"}]""")
        assertEquals(out.message, 0, out.exit)
        val edited = model.shownMarkdown()
        assertTrue(edited, edited.contains("## Three"))
        model.undoAgentEdit()
        model.wordcraft!!.idle()
        assertFalse(model.shownMarkdown().contains("Three"))
        assertNull(model.agentUpdate)
        assertTrue(model.canRedo)
        model.redo()
        model.wordcraft!!.idle()
        assertEquals(edited, model.shownMarkdown())
        assertTrue(model.close())
        assertTrue(onDisk(file).contains("## Three"))
    }

    @Test fun anEditAddingAListKeepsIt() = runBlocking(Dispatchers.Main) {
        val (model, file) = openModel("One")
        val out = edit(file, """[{"op":"insert_after","id":"${id(file, 0)}","markdown":"- a\n- b"}]""")
        assertEquals(out.message, 0, out.exit)
        assertTrue(model.close())
        val saved = onDisk(file)
        assertTrue(saved, saved.contains("- a") && saved.contains("- b"))
    }

    /** Several ops are one step on the editor's session: one Undo takes them all back. */
    @Test fun anAgentEditIsOneSenkoEditStep() = runBlocking(Dispatchers.Main) {
        val (model, file) = openModel("One\n\nTwo")
        edit(file, """[{"op":"replace","id":"${id(file, 0)}","markdown":"Uno"},{"op":"replace","id":"${id(file, 1)}","markdown":"Dos"}]""")
        assertTrue(model.canUndo)
        model.undo()
        model.wordcraft!!.idle()
        val undone = model.shownMarkdown()
        assertTrue("one step takes both back: $undone", undone.contains("One") && undone.contains("Two"))
    }

    // The registry (SPEC B.1, F.6)

    @Test fun openDocumentsFollowARenameAndForgetOnClose() = runBlocking(Dispatchers.Main) {
        val (model, file) = openModel("One", name = "Before")
        assertSame(model, OfficeOpenDocuments.model(file))
        assertSame(model, OfficeOpenDocuments.current)
        assertSame("a spelling with .. is the same file", model, OfficeOpenDocuments.model(File(file.parentFile, "x/../${file.name}")))
        model.rename("After")
        assertNull(OfficeOpenDocuments.model(file))
        assertSame(model, OfficeOpenDocuments.model(File(file.parentFile, "After.docx")))
        OfficeOpenDocuments.unregister(model)
        assertNull(OfficeOpenDocuments.model(File(file.parentFile, "After.docx")))
    }

    @Test fun aDocumentsFolderReachedThroughALinkFindsTheEditor() = runBlocking(Dispatchers.Main) {
        val (model, file) = openModel("One")
        val alias = File(support.store.root.parentFile, "office-editor-agent-alias").apply { delete() }
        Files.createSymbolicLink(alias.toPath(), support.store.root.toPath())
        try {
            assertSame(model, OfficeOpenDocuments.model(File(alias, file.name)))
        } finally {
            alias.delete()
        }
    }

    @Test fun aDeletedDocumentIsNotOpen() = runBlocking(Dispatchers.Main) {
        val (model, file) = openModel("One")
        assertTrue(model.deleteDocument())
        assertNull(OfficeOpenDocuments.model(file))
        assertNull(OfficeOpenDocuments.current)
        OfficeOpenDocuments.register(model)
        assertNull("a deleted model never counts", OfficeOpenDocuments.current)
    }

    @Test fun openSaysAlreadyOpenOrBusyOrCovered() = runBlocking(Dispatchers.Main) {
        val (model, file) = openModel("One", name = "First")
        val (second, other) = openModel("Two", name = "Second")
        OfficeOpenDocuments.unregister(second)
        val handler = DocsOffloadHandler(instrumentation.targetContext, documents = { support.store.root.parentFile!!.canonicalFile to support.store.root.name })
        val handlerEnv = handler.environment(null)
        assertSame(model, OfficeOpenDocuments.current)
        assertEquals("another document is open", DocsShowResult.BUSY, handlerEnv.showInEditor(other))
        // No activity of the app is in front in this test, so the open editor can't be seen or brought
        // forward: covered (review M3), never "already open".
        assertEquals(DocsShowResult.COVERED, handlerEnv.showInEditor(file))
        OfficeOpenDocuments.unregister(model)
        assertEquals(DocsShowResult.COVERED, handlerEnv.showInEditor(other))
    }
}
