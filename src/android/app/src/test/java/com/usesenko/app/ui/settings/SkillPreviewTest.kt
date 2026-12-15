package com.usesenko.app.ui.settings

import org.junit.Assert.assertEquals
import org.junit.Test

/** The description preview on a skill's page keeps the markdown's paragraphs. Made-up text only. */
class SkillPreviewTest {
    @Test fun fix10_aBlankLineStaysAParagraphBreakSoAHeadingIsDrawnAsOne() {
        assertEquals("Intro\n\n# Heading\ntext", skillPreview("\n\nIntro\n\n\n# Heading\ntext\n\n"))
        assertEquals("one\n\ntwo", skillPreview("one\n \t\ntwo"))
    }

    @Test fun fix10_fiveLinesWithTextAreShownAndAnEllipsisMarksTheCut() {
        val body = "line one\n\nline two\nline three\n\n\nline four\nline five\nline six\nline seven\n"
        assertEquals("line one\n\nline two\nline three\n\nline four\nline five\n\n…", skillPreview(body))
        assertEquals("only one\n\nonly two", skillPreview("only one\n\nonly two\n"))
        assertEquals("", skillPreview("  \n\n"))
    }

    @Test fun fix10_aCodeFenceCutOpenIsClosedSoTheEllipsisIsNotCode() {
        val body = "Run:\n```\none\ntwo\nthree\nfour\nfive\n```\n"
        assertEquals("Run:\n```\none\ntwo\nthree\n```\n\n…", skillPreview(body))
    }
}
