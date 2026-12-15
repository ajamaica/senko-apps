package com.usesenko.app.code.core

import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Phase 5 Android-C's edit types: previews, held edits, prepareRename, code actions, refusals, the request kinds. */
class CodeEditTypesTest {
    private val previewJson = """{"preview":"p1","fileCount":3,"editCount":4,"truncated":false,"unlisted":0,"files":[
        {"path":"app.py","op":"edit","open":true,"edits":2,"more":false,"changes":[
            {"start":{"line":0,"col":0},"end":{"line":0,"col":3},"old":"old","new":"renamed"},
            {"start":{"line":9,"col":12},"end":{"line":9,"col":15},"old":"old","new":"renamed"}]},
        {"path":"new.py","op":"create","edits":1,"changes":[{"start":{"line":0,"col":0},"end":{"line":0,"col":0},"old":"","new":"x"}]},
        {"path":"a.py","op":"rename","newPath":"b.py","edits":1,"changes":[]}]}"""

    @Test fun previewReadsWholeOrNotAtAll() {
        val preview = CodeEditPreview.of(previewJson.toByteArray())!!
        assertEquals("p1", preview.preview)
        assertEquals(3, preview.fileCount)
        assertEquals(4, preview.editCount)
        assertEquals(CodeEditPreview.Op.CREATE, preview.files[1].op)
        assertEquals("b.py", preview.files[2].newPath)
        assertTrue(preview.files[0].open)
        assertEquals("renamed", preview.files[0].changes[1].new)
        assertTrue(preview.listedWhole)
        assertFalse("three files are not a format", preview.isOnlyEdits("app.py"))
        // A file or change that doesn't read refuses the whole preview.
        assertNull(CodeEditPreview.of(previewJson.replace("\"op\":\"create\"", "\"op\":\"delete\"").toByteArray()))
        assertNull(CodeEditPreview.of(previewJson.replace("\"old\":\"\"", "\"old\":1").toByteArray()))
        assertFalse(preview.toString().contains("renamed"))
    }

    @Test fun listedWholeAndFormatsOneFile() {
        val one = CodeEditPreview("h", listOf(CodeEditPreview.File("app.py", edits = 1)))
        assertTrue(one.isOnlyEdits("app.py"))
        assertFalse(one.isOnlyEdits("other.py"))
        assertFalse(CodeEditPreview("h", listOf(CodeEditPreview.File("app.py", edits = 1)), unlisted = 3).listedWhole)
        assertFalse(CodeEditPreview("h", listOf(CodeEditPreview.File("app.py", edits = 1)), truncated = true).isOnlyEdits("app.py"))
        assertFalse(CodeEditPreview("h", listOf(CodeEditPreview.File("app.py", edits = 1, more = true))).listedWhole)
        assertFalse(CodeEditPreview("h", listOf(CodeEditPreview.File("app.py", CodeEditPreview.Op.CREATE, edits = 1))).isOnlyEdits("app.py"))
        assertFalse(CodeEditPreview("h", listOf(CodeEditPreview.File("app.py", CodeEditPreview.Op.RENAME, "b.py", edits = 1))).isOnlyEdits("app.py"))
        assertFalse("a file the listing left out", CodeEditPreview("h", listOf(CodeEditPreview.File("app.py", edits = 1)), fileCount = 2).isOnlyEdits("app.py"))
    }

    @Test fun heldEditsPrepareRenameAndApplyAnswersRead() {
        assertEquals("h7", (CodeHeldEdit.of(codeJson.parseToJsonElement("""{"edit":"h7"}""")) as CodeHeldEdit.Edit).handle)
        assertEquals(CodeHeldEdit.Unavailable("outsideProject"), CodeHeldEdit.of(codeJson.parseToJsonElement("""{"unavailable":"outsideProject"}""")))
        assertNull(CodeHeldEdit.of(codeJson.parseToJsonElement("""{"edit":""}""")))
        assertEquals(CodePrepareRename.Empty, CodePrepareRename.of(JsonNull))
        assertEquals(CodePrepareRename.DefaultBehavior, CodePrepareRename.of(codeJson.parseToJsonElement("""{"defaultBehavior":true}""")))
        val range = CodePrepareRename.of(codeJson.parseToJsonElement("""{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":3}},"placeholder":"old"}""")) as CodePrepareRename.Range
        assertEquals(CodePos(0, 3), range.range.end)
        assertEquals("old", range.placeholder)
        val applied = CodeApplyAnswer.of("""{"files":[{"path":"app.py","revision":7,"buffer":3},{"path":"other.py","revision":0}]}""".toByteArray())!!
        assertEquals(3L, applied.files[0].buffer)
        assertNull(applied.files[1].buffer)
    }

    @Test fun codeActionsOrderChoosableFirstAndNeverOfferACommand() {
        val list = CodeCodeAction.list(codeJson.parseToJsonElement("""[
            {"title":"Run the fake fix","kind":"quickfix","unavailable":"runsCommand"},
            {"title":"Refactor","kind":"refactor","edit":"e1"},
            {"title":"Insert missing import","kind":"quickfix","edit":"e2"},
            {"title":"Disabled","disabled":"no selection"},
            {"title":"Best","isPreferred":true,"action":"a1"},
            {"kind":"quickfix"}
        ]"""))!!
        assertEquals("one that doesn't read is dropped", 5, list.size)
        assertEquals(listOf("Best", "Insert missing import", "Refactor", "Run the fake fix", "Disabled"), CodeCodeAction.ordered(list).map { it.title })
        assertFalse("a command-only action can't be chosen", list[0].choosable)
        assertFalse(list[3].choosable)
        assertTrue(list[4].choosable)
        assertEquals(emptyList<CodeCodeAction>(), CodeCodeAction.list(JsonNull))
        assertNull(CodeCodeAction.list(codeJson.parseToJsonElement("{}")))
    }

    @Test fun refusalsKeepTheCodeAndNamedPaths() {
        val stale = CodeEditRefusal.of(CodeNative.BridgeException(CodeNative.STALE, "", "x", 4, """{"paths":["other.py"]}"""))
        assertEquals(CodeEditRefusal("stale", listOf("other.py")), stale)
        assertEquals(CodeEditRefusal.CLOSED, CodeEditRefusal.of(CodeNative.BridgeException(CodeNative.HANDLE, "x", "x", 0)))
        assertEquals(CodeEditRefusal.CLOSED, CodeEditRefusal.of(CodeNative.BridgeException(CodeNative.INVALID, "cancelled", "x", 0)))
        assertEquals(CodeEditRefusal("previewTruncated", unlisted = 12),
            CodeEditRefusal.of(CodeNative.BridgeException(CodeNative.INVALID, "previewTruncated", "x", 0, """{"unlisted":12}""")))
        assertEquals(CodeEditRefusal("failed"), CodeEditRefusal.of(IllegalStateException()))
        assertTrue(CodeEditRefusal.retries("stale"))
        assertFalse(CodeEditRefusal.retries("previewTruncated"))
        assertFalse(CodeEditRefusal.retries("deletesFiles"))
    }

    @Test fun requestKindsAreTheEnginesShapes() {
        assertEquals("\"definition\"", CodeLspKind.Definition.json().toString())
        assertEquals("""{"references":{"includeDeclaration":true}}""", CodeLspKind.References(true).json().toString())
        assertEquals("""{"rename":{"newName":"new name"}}""", CodeLspKind.Rename("new name").json().toString())
        assertEquals("""{"codeActions":{"end":{"line":3,"col":9},"only":[]}}""", CodeLspKind.CodeActions(CodePos(3, 9)).json().toString())
        assertEquals("""{"codeActionResolve":{"handle":"a1"}}""", CodeLspKind.CodeActionResolve("a1").json().toString())
        assertEquals("""{"format":{"tabSize":2,"insertSpaces":true}}""", CodeLspKind.Format(2, true).json().toString())
        assertEquals("\"organizeImports\"", CodeLspKind.OrganizeImports.json().toString())
        assertEquals("\"prepareRename\"", CodeLspKind.PrepareRename.json().toString())
        assertEquals(4 to false, CodeIndent.settings("go"))
        assertEquals(2 to true, CodeIndent.settings("typescript"))
        assertEquals(4 to true, CodeIndent.settings("python"))
        assertFalse(CodeLspKind.Rename("secret").toString().contains("secret"))
        assertTrue(CodeLspKind.CodeActions(CodePos(0, 0)).json() is JsonObject)
    }
}
