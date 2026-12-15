package com.usesenko.app.videos

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * "Updated by Senko"'s run (V5 Task 9, VideoSenkoRun in VideosModel.kt): agent pushes add up while the banner is up, counted
 * with `history.serial`; the banner's Undo jumps to the row before the run only when every step since it began is the
 * agent's and still on History (capped at 50 steps), else one Undo. iOS twin: VideosChromeTests.testSenkoRun*.
 */
class VideosModelTest {
    private fun h(past: Int, serial: Long) = VideoSenkoRun.History(past, serial)

    @Test fun senkoRunRules() {
        // A fresh run: 3 pushes from past 4 (serial 10).
        var run = VideoSenkoRun.next(null, h(4, 10), h(5, 11))
        run = VideoSenkoRun.next(run, h(5, 11), h(7, 13))
        assertEquals(3, run.steps)
        assertEquals(VideoSenkoRun.Undo.Jump(4), run.undo(h(7, 13)))
        // One agent step: plain Undo (as before).
        assertEquals(VideoSenkoRun.Undo.UndoLast, VideoSenkoRun.next(null, h(4, 10), h(5, 11)).undo(h(5, 11)))
        // A step nobody counted (serial moved on): one Undo.
        assertEquals(VideoSenkoRun.Undo.UndoLast, run.undo(h(8, 14)))
        // The agent undid within the run (past fell without a push): the run is no longer clean.
        assertEquals(VideoSenkoRun.Undo.UndoLast, VideoSenkoRun.next(run, h(7, 13), h(6, 13)).undo(h(6, 13)))
        // An undo and a push in one sync: past stays, serial +1.
        assertEquals(VideoSenkoRun.Undo.UndoLast, VideoSenkoRun.next(run, h(7, 13), h(7, 14)).undo(h(7, 14)))
        // No push (only editor state moved): nothing to add.
        assertEquals(VideoSenkoRun.Undo.Jump(4), VideoSenkoRun.next(run, h(7, 13), h(7, 13)).undo(h(7, 13)))
    }

    /** History capped at 50: `past` stays 50 while the serial grows. A run still on History jumps to `past - steps`; a run
     *  whose first steps fell off the bottom falls back to one Undo. */
    @Test fun senkoRunOnAFullHistory() {
        assertEquals(50, VideoSenkoRun.HISTORY_LIMIT)
        var run = VideoSenkoRun.next(null, h(48, 100), h(49, 101))
        run = VideoSenkoRun.next(run, h(49, 101), h(50, 102))
        run = VideoSenkoRun.next(run, h(50, 102), h(50, 103))
        assertEquals(3, run.steps)
        assertEquals("senkoFirstPast (48) moved down by the one trimmed step", VideoSenkoRun.Undo.Jump(47), run.undo(h(50, 103)))
        // Already full when it began: still a jump.
        assertEquals(VideoSenkoRun.Undo.Jump(45), VideoSenkoRun.next(null, h(50, 200), h(50, 205)).undo(h(50, 205)))
        // 52 agent steps: the run's first two fell off the bottom, so the jump target is gone: one Undo.
        val long = VideoSenkoRun.next(null, h(10, 300), h(50, 352))
        assertEquals(52, long.steps)
        assertEquals(VideoSenkoRun.Undo.UndoLast, long.undo(h(50, 352)))
        // Exactly the whole History: row 0 is the state before the run.
        assertEquals(VideoSenkoRun.Undo.Jump(0), VideoSenkoRun.next(null, h(0, 0), h(50, 50)).undo(h(50, 50)))
    }

    /** At the cap, the agent undoing one of its steps and pushing another in one sync keeps the counts of a plain trim:
     *  rows 1–48 the person's, 49–50 the agent's. The rows below no longer match, so the run is unclean and the banner's
     *  Undo is one step (a jump to 47 would take back the person's step 48). */
    @Test fun senkoRunAgentUndoAtTheCap() {
        fun l(labels: List<String>, serial: Long) = VideoSenkoRun.History(labels, serial)
        val own = (1..48).map { "Own $it" }
        var run = VideoSenkoRun.next(null, l(own, 48), l(own + "A1", 49))
        run = VideoSenkoRun.next(run, l(own + "A1", 49), l(own + listOf("A1", "A2"), 50))
        assertEquals(VideoSenkoRun.Undo.Jump(48), run.undo(l(own + listOf("A1", "A2"), 50)))
        // A plain trim (one push at the cap): the old rows slide down by one.
        val trimmed = own.drop(1) + listOf("A1", "A2", "A3")
        assertEquals(VideoSenkoRun.Undo.Jump(47), VideoSenkoRun.next(run, l(own + listOf("A1", "A2"), 50), l(trimmed, 51)).undo(l(trimmed, 51)))
        // Undo A2 and push A3 in one sync: still 50 rows, serial +1, but the rows didn't slide.
        val mixed = own + listOf("A1", "A3")
        val undid = VideoSenkoRun.next(run, l(own + listOf("A1", "A2"), 50), l(mixed, 51))
        assertEquals(3, undid.steps)
        assertEquals(VideoSenkoRun.Undo.UndoLast, undid.undo(l(mixed, 51)))
        // Below the cap the rows must stay as they were too.
        assertEquals(VideoSenkoRun.Undo.UndoLast, VideoSenkoRun.next(null, l(listOf("a", "b"), 2), l(listOf("a", "x", "c"), 3)).undo(l(listOf("a", "x", "c"), 3)))
    }

    /** The History a snapshot carries: `past`'s length and `serial`. */
    @Test fun senkoRunReadsTheSnapshot() {
        val snapshot = JSONObject().put("history", JSONObject().put("past", JSONArray().put("Split").put("Split")).put("redo", JSONArray()).put("serial", 7))
        assertEquals(VideoSenkoRun.History(listOf("Split", "Split"), 7), VideoSenkoRun.History.of(snapshot))
        assertEquals(VideoSenkoRun.History(emptyList(), 0), VideoSenkoRun.History.of(JSONObject()))
    }
}
