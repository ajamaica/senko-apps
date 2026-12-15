package com.usesenko.app.code

import com.usesenko.app.code.core.CodeDiagnostic
import com.usesenko.app.code.core.CodeDiagnostic.Severity
import com.usesenko.app.code.core.CodeDiagnosticsAnswer
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.ui.CodeDiagnosticMark
import com.usesenko.app.code.ui.CodeDiagnosticSpans
import com.usesenko.app.code.ui.CodeDiagnosticsModel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Phase 5 Android-B: the open files' diagnostics (groups, counts, the status label, the chip's source, the hover card's)
 * and the editor's per-frame underline work, bounded by the visible lines (the interval lookup finds a long diagnostic
 * that starts above the screen; a whole-file diagnostic and 1,000 overlapping ones cost the visible lines only). iOS
 * twins: CodeDiagnosticsTests (testCountsInStatusBar, testProblemsListGroupsAndJumps' grouping,
 * testALongDiagnosticIsDrawnWhereverItReaches).
 */
class CodeDiagnosticsModelTest {
    private fun d(path: String, line: Int, severity: Severity, col: Int = 0, endLine: Int = line, endCol: Int = col + 3, message: String = "m") =
        CodeDiagnostic(path, CodePos(line, col), CodePos(endLine, endCol), severity, message)

    private val sample = CodeDiagnosticsAnswer(listOf(
        d("b.py", 2, Severity.WARNING), d("a.py", 9, Severity.HINT), d("b.py", 1, Severity.ERROR), d("a.py", 3, Severity.WARNING),
        d("closed.py", 0, Severity.ERROR), d("a.py", 3, Severity.ERROR, col = 2, endCol = 8),
    ))

    @Test fun countsInStatusBar() {
        val model = CodeDiagnosticsModel()
        model.set(sample)
        model.openPaths = listOf("a.py", "b.py")
        assertEquals(CodeDiagnosticsModel.Counts(errors = 2, warnings = 2, others = 1), model.counts)
        val plural = { severity: Severity, n: Int -> "$n ${severity.raw}" }
        assertEquals("2 error, 2 warning", CodeDiagnosticsModel.label(model.counts, plural))
        assertEquals("1 info", CodeDiagnosticsModel.label(CodeDiagnosticsModel.Counts(others = 1), plural))
        assertNull(CodeDiagnosticsModel.label(CodeDiagnosticsModel.Counts(), plural))
        // A tab that closes takes its file's counts with it.
        model.openPaths = listOf("a.py")
        assertEquals(CodeDiagnosticsModel.Counts(errors = 1, warnings = 1, others = 1), model.counts)
        // No server: nothing.
        model.set(null)
        assertTrue(model.counts.isEmpty)
    }

    @Test fun problemsGroupByFileErrorsFirst() {
        val model = CodeDiagnosticsModel()
        model.set(sample)
        model.openPaths = listOf("c.py", "b.py", "a.py")
        val groups = model.groups
        assertEquals(listOf("b.py", "a.py"), groups.map { it.path })
        assertEquals(listOf(Severity.ERROR, Severity.WARNING, Severity.HINT), groups[1].items.map { it.severity })
        assertEquals(Severity.ERROR, model.diagnostic("a.py", 4)!!.severity)
        assertNull("only open files", model.diagnostic("closed.py", 1))
        assertEquals(listOf(Severity.ERROR, Severity.WARNING), model.at("a.py", CodePos(3, 2)).map { it.severity })
        assertEquals(listOf(3, 3, 9), model.marks("a.py").map { it.start.line })
    }

    private fun mark(line: Int, col: Int, endLine: Int, endCol: Int, severity: Severity = Severity.ERROR) =
        CodeDiagnosticMark(CodePos(line, col), CodePos(endLine, endCol), severity, false)

    @Test fun aLongDiagnosticIsDrawnWhereverItReaches() {
        // A mark over lines 0–1000, then a one-line mark at line 5: at line 500 the long one still draws.
        val marks = listOf(mark(0, 0, 1_000, 3), mark(5, 0, 5, 2))
        val frame = CodeDiagnosticSpans.frame(marks, CodeDiagnosticSpans.reach(marks), 500..520) { 40 }
        assertEquals((500..520).toList(), frame.spans.map { it.line })
        assertTrue(frame.spans.all { it.start == 0 && it.end == 40 })
        assertEquals(Severity.ERROR, frame.dots[510])
        // Clamped: a mark starting mid-line and ending mid-line is cut at the screen's edges only.
        val partial = listOf(mark(498, 7, 502, 4, Severity.WARNING))
        val spans = CodeDiagnosticSpans.frame(partial, CodeDiagnosticSpans.reach(partial), 500..520) { 40 }.spans
        assertEquals(listOf(Triple(500, 0, 40), Triple(501, 0, 40), Triple(502, 0, 4)), spans.map { Triple(it.line, it.start, it.end) })
    }

    @Test fun thousandOverlappingDiagnosticsStayBounded() {
        // 950 one-line marks, one whole-file mark and 49 overlapping 300-line marks over a 2,000-line file (iOS's case),
        // then 1,000 whole-file marks (a hostile server): per frame, at most one span per visible line and key.
        val lines = 45
        val mixed = (List(950) { mark(it * 2, 4, it * 2, 12, Severity.entries[it % 4]) } + mark(0, 0, 1_999, 10) +
            List(49) { mark(it * 30, 3, it * 30 + 300, 5, Severity.WARNING) }).sortedWith(compareBy({ it.start }, { it.end }))
        val hostile = List(1_000) { mark(0, it % 7, 1_999, 10 + it % 5, Severity.entries[it % 4]) }
        for (marks in listOf(mixed, hostile)) {
            val reach = CodeDiagnosticSpans.reach(marks)
            var worst = 0L
            for (first in 0 until 1_950 step 15) {
                val started = System.nanoTime()
                val frame = CodeDiagnosticSpans.frame(marks, reach, first until first + lines) { 80 }
                worst = maxOf(worst, System.nanoTime() - started)
                assertTrue("bounded spans", frame.spans.size <= lines * 8 * 2)
                assertTrue(frame.dots.size <= lines)
            }
            assertTrue("a frame's spans in ${worst / 1_000_000} ms", worst < 50_000_000)
        }
        // Many separate ranges on one line that merge to no more than the cap keep their gaps (a busy linter line).
        val busy = List(30) { mark(3, it * 4, 3, it * 4 + 2) } + List(30) { mark(3, it * 4 + 1, 3, it * 4 + 2) }
        val sortedBusy = busy.sortedWith(compareBy({ it.start }, { it.end }))
        val kept = CodeDiagnosticSpans.frame(sortedBusy, CodeDiagnosticSpans.reach(sortedBusy), 0..10) { 500 }.spans
        assertEquals("30 underlines, gaps kept", 30, kept.size)
        // Past the per-line cap, ranges collapse into one (the underline still shows, bounded).
        val crowd = List(200) { mark(3, it * 2, 3, it * 2 + 1) }
        val spans = CodeDiagnosticSpans.frame(crowd, CodeDiagnosticSpans.reach(crowd), 0..10) { 500 }.spans
        assertTrue(spans.size <= CodeDiagnosticSpans.MAX_PER_LINE + 1)
        assertEquals(0, spans.minOf { it.start })
        assertEquals(399, spans.maxOf { it.end })
    }
}
