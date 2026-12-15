package com.usesenko.app.ui.editor.host

import com.usesenko.app.ui.sessions.DocumentSessionRow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DocumentRefTest {
    @Test
    fun documentRefJsonRoundTrip() {
        val ref = DocumentRef("slides", "abc-1", "Q3 Review")
        assertEquals("""{"kind":"slides","id":"abc-1","name":"Q3 Review"}""", ref.toJson())
        val back = DocumentRef.fromJson(ref.toJson())!!
        assertEquals("Q3 Review", back.name)
        assertTrue(ref.sameDocument(back))
    }

    @Test
    fun jsonEscapingMatchesIos() {
        val ref = DocumentRef("docs", "i\\d", "a \"q\"\nb\r\t\u0001\u001f é")
        assertEquals(
            "{\"kind\":\"docs\",\"id\":\"i\\\\d\",\"name\":\"a \\\"q\\\"\\nb\\r\\t\\u0001\\u001f é\"}",
            ref.toJson(),
        )
        assertEquals(ref.name, DocumentRef.fromJson(ref.toJson())!!.name)
    }

    @Test
    fun identityIgnoresName() {
        assertTrue(DocumentRef("docs", "1", "A").sameDocument(DocumentRef("docs", "1", "B")))
        assertFalse(DocumentRef("docs", "1", "A").sameDocument(DocumentRef("sheets", "1", "A")))
        assertEquals(DocumentRef("docs", "1", "A"), DocumentRef("docs", "1", "B"))
    }

    @Test
    fun badJsonIsNull() {
        assertNull(DocumentRef.fromJson("nope"))
        assertNull(DocumentRef.fromJson("""{"kind":"docs"}"""))
    }

    @Test
    fun catalogWithoutResolverDoesNotOpen() {
        EditorDocumentCatalog.reset()
        assertFalse(EditorDocumentCatalog.open(null, DocumentRef("docs", "1", "A")))
        assertTrue(EditorDocumentCatalog.stubTools("docs").isEmpty())
    }

    @Test
    fun rowIconFallback() {
        assertEquals(com.usesenko.app.R.drawable.home_sheet, DocumentSessionRow.icon("sheets"))
        assertEquals(com.usesenko.app.R.drawable.home_slides, DocumentSessionRow.icon("slides"))
        assertEquals(com.usesenko.app.R.drawable.home_photo, DocumentSessionRow.icon("photos"))
        assertEquals(com.usesenko.app.R.drawable.home_video, DocumentSessionRow.icon("videos"))
        assertEquals(com.usesenko.app.R.drawable.home_doc, DocumentSessionRow.icon("docs"))
        assertEquals(com.usesenko.app.R.drawable.home_doc, DocumentSessionRow.icon("unknown"))
        assertEquals(com.usesenko.app.R.string.document_app_docs, DocumentSessionRow.appNameRes("unknown"))
        assertEquals(com.usesenko.app.R.string.document_app_videos, DocumentSessionRow.appNameRes("videos"))
    }

    /** The DAO matches a document by this prefix of the stored JSON, so it must be exactly toJson's start. */
    @Test
    fun identityPrefixIsTheStartOfToJson() {
        for (ref in listOf(
            DocumentRef("slides", "A1", "Q3"),
            DocumentRef("docs", "id \"with\" quote\\ and\nnewline", "N\tame"),
            DocumentRef("sheets", "100%_done", "x"),
        )) {
            val prefix = DocumentRef.identityPrefix(ref.kind, ref.id)
            assertTrue(ref.toJson(), ref.toJson().startsWith(prefix))
            assertEquals(',', prefix.last())
        }
        assertEquals("{\"kind\":\"slides\",\"id\":\"A1\",", DocumentRef.identityPrefix("slides", "A1"))
        // An id that is a prefix of another id doesn't match it.
        assertFalse(DocumentRef("slides", "A10", "x").toJson().startsWith(DocumentRef.identityPrefix("slides", "A1")))
    }
}
