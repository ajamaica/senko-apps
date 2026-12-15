package com.usesenko.app.code.core

import kotlinx.serialization.json.JsonNull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Phase 5 Android-C's pure navigation types: the locations answer, its groups, the history, the peek's text. iOS twin: CodeNavigationTests' type cases. */
class CodeNavigationTypesTest {
    private fun step(path: String, line: Int) = CodeNavigationStep(path, CodeSel.caret(CodePos(line, 0)), 0)

    private fun range(line: Int, a: Int, b: Int) = """{"start":{"line":$line,"character":$a},"end":{"line":$line,"character":$b}}"""

    @Test fun locationsAnswerReadsCapsAndCountsWhatItDrops() {
        val json = codeJson.parseToJsonElement("""{"locations":[
            {"path":"app.py","range":${range(4, 4, 15)},"preview":"def print_value(value):"},
            {"external":"tok-1","name":"os_stub.py","range":${range(1, 4, 10)}},
            {"path":"","range":${range(0, 0, 1)}},
            {"path":"bad.py"},
            {"external":"tok-2","range":${range(0, 0, 1)}}
        ],"truncated":false,"dropped":2}""")
        val answer = CodeLocationsAnswer.of(json)!!
        assertEquals(2, answer.locations.size)
        assertEquals("app.py", (answer.locations[0] as CodeLocation.Project).path)
        assertEquals("def print_value(value):", (answer.locations[0] as CodeLocation.Project).preview)
        assertEquals("os_stub.py", (answer.locations[1] as CodeLocation.External).name)
        assertEquals("the engine's 2 and the 3 that don't read", 5, answer.dropped)
        assertFalse(answer.truncated)
        // Never more than 2,000, whatever an answer holds.
        val many = (0 until 2_001).joinToString(",") { """{"path":"a.py","range":${range(it, 0, 1)}}""" }
        val capped = CodeLocationsAnswer.of(codeJson.parseToJsonElement("""{"locations":[$many]}"""))!!
        assertEquals(2_000, capped.locations.size)
        assertTrue(capped.truncated)
        assertTrue("null is nothing found", CodeLocationsAnswer.of(JsonNull)!!.locations.isEmpty())
        assertNull(CodeLocationsAnswer.of(codeJson.parseToJsonElement("[1]")))
        // Nothing a server sent shows in a log line.
        assertFalse(answer.locations[0].toString().contains("app.py"))
        assertFalse(answer.locations[1].toString().contains("tok-1"))
    }

    @Test fun locationsGroupByFileProjectFirst() {
        val r = CodeLspRange(CodePos(0, 0), CodePos(0, 1))
        val shown = CodeLocationsShown(CodeLocationsShown.Kind.REFERENCES, 9, CodeLocationsAnswer(listOf(
            CodeLocation.External("t", "os_stub.py", r), CodeLocation.Project("app.py", r, "a"), CodeLocation.Project("other.py", r, null),
            CodeLocation.Project("app.py", r, "b"))))
        assertEquals(listOf("app.py", "other.py", "os_stub.py"), shown.groups.map { it.name })
        assertEquals(listOf(1, 3), shown.groups[0].rows.map { it.first })
        assertNull("outside: no path", shown.groups[2].path)
    }

    @Test fun historyGoesBackAndForwardAndForgetsForwardOnANewJump() {
        val history = CodeNavigationHistory()
        history.leave(step("a.py", 1))
        history.leave(step("a.py", 1))
        assertEquals("not twice in a row", 1, history.back.size)
        history.leave(step("b.py", 2))
        assertEquals(step("b.py", 2), history.goBack(step("c.py", 3)))
        assertEquals(listOf(step("c.py", 3)), history.forward)
        assertEquals(step("c.py", 3), history.goForward(step("b.py", 2)))
        history.goBack(step("c.py", 3))
        history.leave(step("d.py", 4))
        assertFalse("a new jump forgets Forward", history.canGoForward)
        repeat(60) { history.leave(step("x.py", it)) }
        assertEquals(CodeNavigationHistory.LIMIT, history.back.size)
        history.renamed("x.py", "y.py")
        assertTrue(history.back.all { it.path == "y.py" })
        // A step whose file is gone leaves the history.
        val gone = history.back.last()
        history.drop(gone, fromBack = true)
        assertFalse(gone in history.back)
        assertNull(CodeNavigationHistory().goBack(null))
    }

    /** Fix round 1 (M4): a travel takes the very step it opened, even when a jump added another one meanwhile. */
    @Test fun travelTakesTheStepItOpened() {
        val history = CodeNavigationHistory()
        history.leave(step("a.py", 1))
        history.leave(step("b.py", 2))
        val opening = history.back.last()
        // A definition jump lands while b.py opens.
        history.leave(step("c.py", 3))
        history.travelled(opening, step("x.py", 9), back = true)
        assertEquals(listOf(step("a.py", 1), step("c.py", 3)), history.back)
        assertEquals(listOf(step("x.py", 9)), history.forward)
        val ahead = history.forward.last()
        history.travelled(ahead, step("y.py", 8), back = false)
        assertTrue(history.forward.isEmpty())
        assertEquals(step("y.py", 8), history.back.last())
    }

    @Test fun peekTextIsEscapedAndItsRangeMovesWithTheEscapes() {
        val text = "# outside\r\nx = \"‮evil‬\"  # bidi\n\tdef f(): pass"
        val (lines, selection) = CodePeekTab.shown(text, CodeLspRange(CodePos(1, 5), CodePos(1, 11)))
        assertEquals(3, lines.size)
        assertFalse("no bidi override drawn as is", lines[1].contains('‮'))
        assertTrue(lines[1].contains("\\u{202E}"))
        assertEquals("tabs as spaces", "    def f(): pass", lines[2])
        // Column 5 sits after the opening quote; the override's escape before column 11 moves it right.
        assertEquals(CodePos(1, 5), selection.anchor)
        assertEquals(CodePos(1, 5 + "\\u{202E}evil\\u{202C}".length), selection.head)
        // A range past the end clamps into the text.
        val (_, clamped) = CodePeekTab.shown("a\nb", CodeLspRange(CodePos(9, 0), CodePos(9, 4)))
        assertEquals(CodePos(1, 1), clamped.head)
        // Cut at 1 MiB whatever the answer holds.
        val (big, _) = CodePeekTab.shown("x".repeat(CodePeekTab.MAX_BYTES + 10), CodeLspRange(CodePos(0, 0), CodePos(0, 0)))
        assertTrue(big[0].length <= CodePeekTab.MAX_BYTES + 1)
    }
}
