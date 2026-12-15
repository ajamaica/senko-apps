package com.usesenko.app.office.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** The `document` card (src/shared/blocks/document/README.md), pinned by its fixtures. iOS mirror: DocsCardTests.swift. */
class DocsCardTest {
    private val folder = File(OfficeFixtures.root.parentFile, "blocks/document/fixtures")

    private fun fixture(name: String) = File(folder, name).readText()

    @Test fun sharedCases() {
        @Suppress("UNCHECKED_CAST")
        val cases = (org.json.JSONObject(fixture("cases.json")).toMap()["cases"] as List<Map<String, Any?>>)
        val names = cases.map { it["name"] as String }.toSet()
        for (required in listOf("dot-dot", "subfolder", "workspace", "upper-case extension", "4096 bytes", "4097 bytes", "v 2")) {
            assertTrue(required, required in names)
        }
        for (c in cases) {
            val name = c["name"] as String
            val card = DocsCard.parse(c["body"] as String)
            if (c["valid"] != true) {
                assertNull(name, card)
                continue
            }
            assertNotNull("$name should be valid", card)
            assertEquals(name, c["title"], card!!.title)
            assertEquals(name, c["preview"], card.preview)
            assertEquals(name, (c["words"] as Number?)?.toInt(), card.words)
            assertEquals(name, c["link"], card.link)
        }
    }

    @Test fun validAndMinimalFixtures() {
        val valid = DocsCard.parse(fixture("valid.json"))!!
        assertEquals(DocsCard.Card("/var/senko/shared/Documents/Q3 Report.docx", "Q3 Report", "Revenue grew…", 523), valid)
        assertEquals("senko://shared/Documents/Q3%20Report.docx", valid.link)
        assertEquals(DocsCard.Card("/var/senko/shared/Documents/Notes.docx", "Notes", null, null), DocsCard.parse(fixture("minimal.json")))
    }

    @Test fun fenceTextIsExact() {
        // The body's plain text as the core gives it (WD_OUTLINE's plainText): paragraphs and cells, joined by spaces.
        val plainText = "Say \"hi\" to\\all Café\u0001 end"
        assertEquals(
            "```document\n{\"v\":1,\"path\":\"/var/senko/shared/Documents/A.docx\",\"title\":\"A\"," +
                "\"preview\":\"Say \\\"hi\\\" to\\\\all Café\\u0001 end\",\"words\":5}\n```",
            DocsCard.fence("/var/senko/shared/Documents/A.docx", " A ", plainText),
        )
        assertEquals(
            "```document\n{\"v\":1,\"path\":\"/var/senko/shared/Documents/Empty.docx\",\"title\":\"Empty\",\"words\":0}\n```",
            DocsCard.fence("/var/senko/shared/Documents/Empty.docx", "", ""),
        )
    }

    @Test fun fenceOutputParsesBackUnderEveryRule() {
        val long = "word ".repeat(100) + "😀" + "x".repeat(200)
        val texts = listOf("", "Plain body text", "Say \"hi\" to\\all\u0007 end", long, "Café 😀 \u2028 tabs\tand\nlines")
        for (text in texts) {
            for (title in listOf("Report", "  padded  ", "", "t".repeat(119) + " 😀😀", "\"quoted\" \\ \u0007")) {
                val path = "/var/senko/shared/Documents/Doc.docx"
                val fence = DocsCard.fence(path, title, text)
                assertTrue(fence.startsWith("```${DocsCard.LANGUAGE}\n") && fence.endsWith("\n```"))
                val body = fence.removePrefix("```document\n").removeSuffix("\n```")
                assertFalse(body.contains("\n"))
                val card = DocsCard.parse(body)
                assertNotNull(title, card)
                assertEquals(path, card!!.path)
                assertEquals(DocsCard.words(text), card.words)
                assertTrue((card.preview?.let { it.codePointCount(0, it.length) } ?: 0) <= 280)
                assertTrue(card.title.codePointCount(0, card.title.length) <= 120)
                assertTrue(text.isNotBlank() || card.preview == null)
                // Parsing is the identity on what the fence wrote.
                assertEquals(fence, DocsCard.fence(card.path, card.title, text))
            }
        }
    }
}
