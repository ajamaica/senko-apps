package com.usesenko.app.ui.settings

import androidx.activity.ComponentActivity
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.unit.DpRect
import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.R
import com.usesenko.app.data.db.ProviderDatabase
import com.usesenko.app.data.model.ModelGroup
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoTheme
import java.util.UUID
import kotlin.math.abs
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Model groups: the rows around "Default assignments" stay attached to it as it opens, and slide when they themselves change. */
@RunWith(AndroidJUnit4::class)
class ModelGroupRowMotionTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    private fun text(id: Int) = compose.activity.getString(id)

    /** The page with groups named [names], those in [pinned] also listed for tasks. */
    private fun page(names: List<String>, pinned: List<String>, reduceMotion: Boolean = false, check: (ProviderRepository) -> Unit) {
        val context = compose.activity
        val name = "model-group-motion-" + UUID.randomUUID()
        val database = Room.inMemoryDatabaseBuilder(context, ProviderDatabase::class.java).build()
        val repo = ProviderRepository(context, context.getSharedPreferences(name, 0), database.providerConfigDao(), false)
        val visible = mutableStateOf(true)
        try {
            names.map { ModelGroup(id = UUID.randomUUID().toString(), name = it) }.forEach {
                repo.addGroup(it)
                if (it.name in pinned) repo.addAgentLoopGroup(it.id)
            }
            compose.setContent {
                SenkoTheme { CompositionLocalProvider(LocalReduceMotion provides reduceMotion) { if (visible.value) ModelGroupsScreen(repo, {}, {}) } }
            }
            compose.waitForIdle()
            check(repo)
        } finally {
            compose.mainClock.autoAdvance = true
            compose.runOnIdle { visible.value = false }
            database.close(); context.deleteSharedPreferences(name)
        }
    }

    /** Where [value] is drawn. A row the list keeps ready off the page has no place. */
    private fun all(value: String): List<DpRect> = compose.onAllNodesWithText(value, useUnmergedTree = true).let { nodes ->
        List(nodes.fetchSemanticsNodes().size) { nodes[it].getUnclippedBoundsInRoot() }.filterNot { it.top.value.isNaN() }
    }

    private fun assignments() = compose.onNode(hasText(text(R.string.model_groups_assignments)) and hasClickAction())

    /** The group's note, the last thing in its item. */
    private fun noteBottom() = all(text(R.string.model_groups_primary_is_used_for_main_agent_tasks_sub)).single().bottom.value

    /** The row of [name] among the models for tasks, below its row among the groups. */
    private fun pinnedTop(name: String) = all(name).maxOf { it.top.value }

    private fun frames(count: Int = FRAMES, look: (Int) -> Unit) = repeat(count) {
        compose.mainClock.advanceTimeByFrame()
        look(it)
    }

    @Test fun rowsBelowTheAssignmentsStayBelowThemAsTheyOpenAndClose() = page(listOf("One"), pinned = listOf("One")) {
        val closed = pinnedTop("One")
        val distance = closed - noteBottom()
        assertTrue("$distance dp below", distance > 0f)
        compose.mainClock.autoAdvance = false
        for (way in listOf("opening", "closing")) {
            assignments().performClick()
            var between = 0
            val from = pinnedTop("One")
            frames {
                assertEquals("$way, frame $it", distance, pinnedTop("One") - noteBottom(), 0.5f)
                if (pinnedTop("One") != from) between++
            }
            assertTrue("$way moved it", between > 5)
        }
        assertEquals(closed, pinnedTop("One"), 0.5f)
    }

    /** Closed at the end of the page, the group brings the rows above it down with it. */
    @Test fun rowsAboveTheAssignmentsStayAboveThemAsTheyCloseAtTheEndOfThePage() {
        val names = List(12) { "Group $it" }
        page(names, pinned = names.take(1)) {
            val list = compose.onNode(hasScrollToIndexAction())
            list.performScrollToNode(hasText(text(R.string.model_groups_assignments)))
            assignments().performClick()
            compose.waitForIdle()
            repeat(3) { list.performTouchInput { swipeUp() } }
            compose.waitForIdle()
            compose.mainClock.autoAdvance = false
            fun top() = assignments().getUnclippedBoundsInRoot().top.value
            val from = top()
            assignments().performClick()
            val distances = mutableListOf<Float>()
            frames { all(names.last()).singleOrNull()?.let { row -> distances += top() - row.bottom.value } }
            assertTrue("it came down from $from to ${top()}", top() > from + 50f)
            assertTrue("seen on ${distances.size} frames", distances.size > FRAMES / 2)
            distances.forEachIndexed { i, it -> assertEquals("reading $i: $distances", distances.last(), it, 0.5f) }
        }
    }

    /** The page with the group just opened and the models for tasks at its top, enough of them to fill it. */
    private fun opened(check: (ProviderRepository) -> Unit) = page(TASKS, pinned = TASKS) { repo ->
        val list = compose.onNode(hasScrollToIndexAction())
        list.performScrollToNode(hasText(text(R.string.model_groups_assignments)))
        assignments().performClick()
        compose.waitForIdle()
        list.performScrollToKey("agent_loop_section_header")
        compose.waitForIdle()
        compose.mainClock.autoAdvance = false
        check(repo)
    }

    /** Dragged right after the group was opened, a row still slides its neighbour out of the way. */
    @Test fun aDragAfterOpeningSlidesTheNeighbour() = opened {
        val to = pinnedTop(TASKS[1])
        val from = pinnedTop(TASKS[2])
        val y = all(TASKS[1]).maxBy { it.top }.let { (it.top + it.bottom).value / 2 } * compose.density.density
        val handles = compose.onAllNodesWithContentDescription(text(R.string.model_group_detail_drag_to_reorder)).fetchSemanticsNodes()
        val handle = handles.map { it.boundsInRoot.center }.minBy { abs(it.y - y) }
        compose.onRoot().performTouchInput {
            down(handle)
            repeat(20) { moveBy(Offset(0f, (from - to) * density / 20)) }
        }
        slides(TASKS[2], from, to)
        compose.onRoot().performTouchInput { up() }
    }

    /** Removed right after the group was opened, a row lets the next one slide up. */
    @Test fun aRemovalAfterOpeningSlidesTheNextRow() = opened { repo ->
        val to = pinnedTop(TASKS[1])
        val from = pinnedTop(TASKS[2])
        compose.runOnUiThread { repo.removeAgentLoopGroup(repo.config.value.agentLoopGroupIds[1]) }
        slides(TASKS[2], from, to)
    }

    /** Under reduced motion nothing slides: the next row is in its place as soon as the removal shows. */
    @Test fun aRemovalUnderReducedMotionLandsAtOnce() = page(TASKS, pinned = TASKS, reduceMotion = true) { repo ->
        // The assignments stay closed, so the rows are not merely pushed.
        compose.onNode(hasScrollToIndexAction()).performScrollToKey("agent_loop_section_header")
        compose.waitForIdle()
        compose.mainClock.autoAdvance = false
        val to = pinnedTop(TASKS[1])
        val from = pinnedTop(TASKS[2])
        assertTrue("$from below $to", from > to + 10f)
        compose.runOnUiThread { repo.removeAgentLoopGroup(repo.config.value.agentLoopGroupIds[1]) }
        val seen = mutableListOf<Float>()
        frames { seen += pinnedTop(TASKS[2]) }
        assertTrue("only at $from or $to: $seen", seen.all { abs(it - from) < 0.5f || abs(it - to) < 0.5f })
        assertEquals("$seen", to, seen.last(), 0.5f)
    }

    private fun slides(name: String, from: Float, to: Float) {
        val seen = mutableListOf<Float>()
        frames { seen += pinnedTop(name) }
        assertTrue("on its way from $from to $to: $seen", seen.count { it < from - 1f && it > to + 1f } >= 3)
        assertEquals("$seen", to, seen.last(), 1f)
    }

    private companion object {
        /** Longer than anything here moves. */
        val FRAMES = SenkoMotion.EMPHASIZED * 3 / 16
        val TASKS = List(14) { "Task ${'A' + it}" }
    }
}
