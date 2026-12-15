package com.usesenko.app.data.repository

import com.usesenko.app.data.repository.SkillRepository.ParsedSkill
import org.junit.Assert.*
import org.junit.Test

class SkillDocumentCodecTest {
    private fun document(header: String, body: String = "") = "---\n$header\n---\n$body"

    @Test fun missingOpeningClosingOrUsableNameReturnsNull() {
        for (value in listOf("", "name: X", "---\nname: X", "---\n---", document("name: "),
            "\uFEFF" + document("name: X"))) assertNull(value, SkillDocumentCodec.decode(value))
    }

    @Test fun leadingWhitespaceAndHistoricalOpeningPrefixRemainAccepted() {
        assertEquals(ParsedSkill("X", "", "1.0.0", "body"),
            SkillDocumentCodec.decode(" \t\n---legacy-prefix\nname: X\n---\nbody"))
    }

    @Test fun keysIgnoreCaseAndWhitespaceButValuesKeepQuotesAndComments() {
        val parsed = SkillDocumentCodec.decode(document("  NAME : \"Quoted\"\nDESCRIPTION: text # note\nVeRsIoN: '2'"))!!
        assertEquals(ParsedSkill("\"Quoted\"", "text # note", "'2'", ""), parsed)
    }

    @Test fun lastRecognizedKeyWinsIncludingAnExplicitlyBlankValue() {
        val header = "name: First\nname: Last\ndescription: old\ndescription:\nversion: 2\nversion:"
        assertEquals(ParsedSkill("Last", "", "", ""), SkillDocumentCodec.decode(document(header)))
        assertNull(SkillDocumentCodec.decode(document("name: First\nname:")))
    }

    @Test fun onlyTheFirstColonSeparatesKeyFromValue() {
        assertEquals(ParsedSkill("namespace:name", "https://example.invalid:123/path", "1.0.0", ""),
            SkillDocumentCodec.decode(document("name: namespace:name\ndescription: https://example.invalid:123/path")))
    }

    @Test fun literalBlocksTrimIndentAndOuterEmptyLinesButRetainInternalNewlines() {
        val source = document("name: X\ndescription: |-\n\n  first\n    deeper\n\n  last\n\nversion: 2")
        assertEquals(ParsedSkill("X", "first\ndeeper\n\nlast", "2", ""), SkillDocumentCodec.decode(source))
    }

    @Test fun foldedBlocksRetainTheExistingSpaceJoiningRules() {
        val source = document("name: X\ndescription: >+\n  first\n\n   second\n \nversion: 2")
        assertEquals("first  second", SkillDocumentCodec.decode(source)!!.description)
    }

    @Test fun everyMarkerPrefixUsesTheExistingBlockRules() {
        for (marker in listOf("|", "|-", "|+", "|2", "|2-", "|anything", ">", ">-", ">+", ">2", ">anything")) {
            val source = document("name: X\ndescription: $marker\n  one\n  two")
            assertEquals(marker, if (marker.startsWith("|")) "one\ntwo" else "one two",
                SkillDocumentCodec.decode(source)!!.description)
        }
    }

    @Test fun aFinalMarkerWithoutAnyHeaderLineAfterItRemainsLiteral() {
        for (marker in listOf("|", ">", ">-")) {
            assertEquals(marker, SkillDocumentCodec.decode(document("name: X\ndescription: $marker"))!!.description)
        }
    }

    @Test fun aMarkerFollowedByADedentedKeyProducesAnEmptyBlock() {
        val value = SkillDocumentCodec.decode(document("name: X\ndescription: >\nversion: 3"))!!
        assertEquals("", value.description)
        assertEquals("3", value.version)
    }

    @Test fun unknownBlockFieldsStillConsumeTheirIndentedLines() {
        val value = SkillDocumentCodec.decode(document("name: Real\nunknown: |\n  name: Hidden\n  version: 9\ndescription: Keep"))!!
        assertEquals(ParsedSkill("Real", "Keep", "1.0.0", ""), value)
    }

    @Test fun tabAndUnicodeIndentAreAcceptedAndBlankLinesBelongToBlocks() {
        val value = SkillDocumentCodec.decode(document("name: X\ndescription: |\n\tfirst\n\u2003second\n\nthird: ignored"))!!
        assertEquals("first\nsecond", value.description)
    }

    @Test fun firstTrimmedClosingFenceWinsEvenInsideAnIndentedBlock() {
        val value = SkillDocumentCodec.decode("---\nname: X\ndescription: |\n  first\n  ---\n  after\n---\nlast")!!
        assertEquals("first", value.description)
        assertEquals("  after\n---\nlast", value.body)
    }

    @Test fun bodyLineEndingsNormalizeWithoutTrimmingTextWhitespace() {
        for (separator in listOf("\n", "\r\n", "\r")) {
            val value = listOf("---", "name: X", "---", "", "  body  ", "", "end", "", "").joinToString(separator)
            assertEquals("  body  \n\nend", SkillDocumentCodec.decode(value)!!.body)
        }
        assertEquals("  ", SkillDocumentCodec.decode(document("name: X", "\n  \n"))!!.body)
    }

    @Test fun namesCanUseBlocksAndNonAsciiText() {
        val value = SkillDocumentCodec.decode(document("name: >\n  雪\n  技能\ndescription: 本文"))!!
        assertEquals("雪 技能", value.name)
        assertEquals("本文", value.description)
    }

    @Test fun writerPreservesTheExistingExactTextIncludingEmbeddedNewlines() {
        val value = ParsedSkill("X", "line one\nline two", "", "\n body \r\n")
        assertEquals("---\nname: X\ndescription: line one\nline two\nversion: \n---\n\n body \r\n",
            SkillDocumentCodec.encode(value))
        assertEquals("---\nname: X\ndescription: \nversion: 1.0.0\n---\n",
            SkillDocumentCodec.encode(ParsedSkill("X", "", body = "")))
    }

    @Test fun ordinaryDocumentsRoundTripThroughTheSharedCodec() {
        val value = ParsedSkill("工具", "A useful skill", "2.1", "# Instructions\n\nDo the work.")
        assertEquals(value, SkillDocumentCodec.decode(SkillDocumentCodec.encode(value)))
    }
}
