package com.usesenko.app.ui.chat.blocks.document

import com.usesenko.app.ui.chat.blocks.RichBlockRegistry
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** The ```document card (src/shared/blocks/document/README.md). iOS mirror: DocumentBlockTests. */
class DocumentBlockTest {
    private fun srcFile(path: String): File = File("../../$path").takeIf { it.exists() } ?: File("../../../$path")
    private fun fixture(name: String) = srcFile("shared/blocks/document/fixtures/$name").readText()

    @Test fun everySharedCase() {
        @Suppress("UNCHECKED_CAST")
        val cases = JSONObject(fixture("cases.json")).toMap()["cases"] as List<Map<String, Any?>>
        assertTrue(cases.size >= 20)
        for (c in cases) {
            val name = c["name"] as String
            val body = c["body"] as String
            val block = DocumentBlock.parse(body)
            // The chat renders a body only when the registry accepts its size, then the renderer parses it.
            val renderer = RichBlockRegistry.renderer("document")!!
            val shown = RichBlockRegistry.accepts(renderer, body) && block != null
            if (c["valid"] != true) {
                assertNull(name, block)
                assertFalse(name, shown)
                continue
            }
            assertNotNull("$name should be valid", block)
            assertTrue(name, shown)
            assertEquals(name, c["title"], block!!.title)
            assertEquals(name, c["preview"], block.preview)
            assertEquals(name, (c["words"] as Number?)?.toInt(), block.words)
            assertEquals(name, c["link"], block.link)
        }
    }

    @Test fun validAndMinimal() {
        assertEquals(DocumentBlock("/var/senko/shared/Documents/Q3 Report.docx", "Q3 Report", "Revenue grew…", 523), DocumentBlock.parse(fixture("valid.json")))
        val minimal = DocumentBlock.parse(fixture("minimal.json"))!!
        assertEquals(DocumentBlock("/var/senko/shared/Documents/Notes.docx", "Notes", null, null), minimal)
        assertEquals("senko://shared/Documents/Notes.docx", minimal.link)
    }

    @Test fun maxBytes() {
        assertEquals(4096, DocumentBlock.MAX_BYTES)
        assertEquals(4096, DocumentBlockRenderer.maxBytes)
        val head = "{\"path\":\"/var/senko/shared/Documents/a.docx\",\"preview\":\""
        val tail = "\"}"
        val exact = head + "x".repeat(4096 - head.length - tail.length) + tail
        assertEquals(4096, exact.toByteArray().size)
        assertNotNull(DocumentBlock.parse(exact))
        assertNull(DocumentBlock.parse(head + "x".repeat(4097 - head.length - tail.length) + tail))
    }

    @Test fun theRendererIsRegisteredUnderAnyCase() {
        assertSame(DocumentBlockRenderer, RichBlockRegistry.renderer("document"))
        assertSame(DocumentBlockRenderer, RichBlockRegistry.renderer("Document"))
        assertEquals(132, DocumentBlockRenderer.HEIGHT_DP)
    }

    @Test fun wordsLine() {
        assertNull(DocumentBlock("/var/senko/shared/Documents/a.docx", "a", null, null).words)
        assertEquals(1, DocumentBlock.parse("{\"path\":\"/var/senko/shared/Documents/a.docx\",\"words\":1}")!!.words)
    }
}
