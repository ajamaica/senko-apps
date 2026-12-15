package com.usesenko.app.images

import android.app.Application
import androidx.activity.ComponentActivity
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.test.core.app.ApplicationProvider
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.ui.editor.host.ScriptedEditorTurns
import com.usesenko.app.images.ui.ImagesScreen
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.util.UUID
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit

/**
 * P3 Layers panel on the real engine (iOS twin: ImagesLayersTests): reorder, refusals, rename and thumbnails; P4's phone
 * panel (its height beside the canvas) and a group's Pass Through.
 */
class ImagesLayersTest {
    @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val root = File(app.filesDir, "images-layers-test-${UUID.randomUUID()}")
    private val model = ImagesModel(app, root)

    @After fun tearDown() {
        ImagesEditorLayout.wideMinWidthOverride = null
        InstrumentationRegistry.getInstrumentation().runOnMainSync { model.dropAsk() }
        model.askProviderOverride = null
        model.library(); model.submit {}.get(); model.shutdown(); root.deleteRecursively()
    }

    private fun flush() { model.submit {}.get(); assertNull(model.state.value.error) }
    private fun active() = checkNotNull(model.state.value.document).getLong("activeLayer")
    /** A white Background with two layers A (lower) and B (upper, active) above it. */
    private fun layers(title: String): Triple<Long, Long, Long> {
        model.submit {}.get(); model.create(title, 64, 64, "white"); flush()
        val background = active()
        model.run("layer.new.layer"); flush()
        val a = active()
        model.run("layer.new.layer"); flush()
        return Triple(background, a, active())
    }
    private fun order(): List<Long> {
        fun walk(array: org.json.JSONArray?): List<Long> = buildList {
            if (array != null) for (i in 0 until array.length()) { val l = array.getJSONObject(i); add(l.getLong("id")); addAll(walk(l.optJSONArray("children"))) }
        }
        return walk(model.state.value.document?.optJSONArray("layers"))
    }
    private fun steps() = model.state.value.document?.optJSONArray("history")?.length() ?: 0
    private fun row(id: Long) = model.layerRows().indexOfFirst { it.id == id }.also { assertTrue("row $id", it >= 0) }
    private fun reorder(moving: Long, onto: Long, edge: ImagesLayerDropEdge, began: ImageIdentity? = model.state.value.identity): Boolean {
        val result = CompletableFuture<Boolean>()
        model.reorderLayer(moving, onto, edge, began) { result.complete(it) }
        return result.get(10, TimeUnit.SECONDS).also { model.submit {}.get() }
    }
    private fun rename(id: Long, text: String): Boolean {
        val result = CompletableFuture<Boolean>()
        model.renameLayer(id, text) { result.complete(it != null) }
        return result.get(10, TimeUnit.SECONDS).also { model.submit {}.get() }
    }

    @Test fun reorderAboveBelowIntoRunsOneStep() {
        val (background, a, b) = layers("Reorder")
        assertEquals(listOf(b, a, background), order())
        var history = steps()
        // A above B.
        assertTrue(reorder(a, b, ImagesLayerDropEdge.ABOVE)); assertNull(model.state.value.error)
        assertEquals(listOf(a, b, background), order())
        assertEquals(history + 1, steps()); history++
        // A back below B.
        assertTrue(reorder(a, b, ImagesLayerDropEdge.BELOW))
        assertEquals(listOf(b, a, background), order())
        assertEquals(history + 1, steps()); history++
        // B into a new group (made from A): the top of the group.
        model.run("layer.groupLayers", org.json.JSONObject().put("layer", a)); flush()
        val group = active()
        history = steps()
        assertTrue(reorder(b, group, ImagesLayerDropEdge.INTO))
        assertEquals(history + 1, steps())
        val children = model.state.value.document!!.getJSONArray("layers").let { layers ->
            (0 until layers.length()).map { layers.getJSONObject(it) }.first { it.getLong("id") == group }.getJSONArray("children")
        }
        assertEquals("Into puts it at the top of the group", listOf(b, a), (0 until children.length()).map { children.getJSONObject(it).getLong("id") })
        assertEquals(1, model.layerRows().first { it.id == b }.depth)
        // Collapsing is panel state: no engine step.
        model.toggleCollapsed(group)
        assertEquals(listOf(group, background), model.layerRows().map { it.id })
        assertEquals(history + 1, steps())
        model.toggleCollapsed(group)
        assertEquals(4, model.layerRows().size)
    }

    @Test fun illegalReorderLeavesHistoryUnchanged() {
        val (background, a, b) = layers("Illegal reorder")
        // A group holding a nested group holding A: G ⊃ G2 ⊃ A.
        model.run("layer.groupLayers", org.json.JSONObject().put("layer", a)); flush()
        val g2 = active()
        model.run("layer.groupLayers", org.json.JSONObject().put("layer", g2)); flush()
        val g = active()
        val rows = model.layerRows()
        assertEquals(2, rows.first { it.id == a }.depth)
        assertTrue(rows.first { it.id == background }.isBackground)
        val identity = model.state.value.identity; val history = steps(); val before = order()
        assertNull(ImagesLayerTree.drop(g, row(g2), ImagesLayerDropEdge.INTO, rows))
        assertNull(ImagesLayerTree.drop(g, row(a), ImagesLayerDropEdge.ABOVE, rows))
        assertNull(ImagesLayerTree.drop(background, row(b), ImagesLayerDropEdge.ABOVE, rows))
        assertNull(ImagesLayerTree.drop(b, row(background), ImagesLayerDropEdge.BELOW, rows))
        assertNull(ImagesLayerTree.drop(b, row(b), ImagesLayerDropEdge.ABOVE, rows))
        assertNull(ImagesLayerTree.drop(b, row(a), ImagesLayerDropEdge.INTO, rows))
        assertNull(ImagesLayerTree.drop(b, rows.size, ImagesLayerDropEdge.ABOVE, rows))
        assertNull("Already there: no step", ImagesLayerTree.drop(b, row(g), ImagesLayerDropEdge.ABOVE, rows))
        for ((moving, target, edge) in listOf(Triple(g, g2, ImagesLayerDropEdge.INTO), Triple(background, b, ImagesLayerDropEdge.ABOVE),
                Triple(b, background, ImagesLayerDropEdge.BELOW), Triple(b, b, ImagesLayerDropEdge.ABOVE))) {
            assertFalse(reorder(moving, target, edge))
        }
        // A legal drop that began on an older image (Senko or undo changed it mid-drag) is refused too, silently.
        assertFalse(reorder(b, g, ImagesLayerDropEdge.INTO, began = identity!!.copy(revision = identity.revision - 1)))
        assertNull(model.state.value.error)
        assertEquals("A refused drop runs nothing", identity, model.state.value.identity)
        assertEquals(history, steps())
        assertEquals(before, order())
    }

    @Test fun renameTrimsAndRefusesEmptyAndThumbnailsAreReads() {
        val (background, a, _) = layers("Rename")
        val history = steps()
        assertTrue(rename(a, "  Sky photo \n")); assertNull(model.state.value.error)
        assertEquals("Sky photo", model.layerRows().first { it.id == a }.name)
        assertEquals(history + 1, steps())
        val identity = model.state.value.identity
        for (text in listOf("", "   ", "\n", "Sky photo", " Sky photo ")) assertFalse(text, rename(a, text))
        assertEquals(identity, model.state.value.identity)
        // A thumbnail is a read on the worker: no revision or history change.
        val revision = checkNotNull(identity).revision
        model.thumbnails.request(listOf(background, a), revision)
        val deadline = System.nanoTime() + 10_000_000_000L
        while ((model.thumbnails.thumbnail(background) == null || !model.thumbnails.isIdle) && System.nanoTime() < deadline) Thread.sleep(10)
        val image = checkNotNull(model.thumbnails.thumbnail(background)) { "the Background's thumbnail rendered" }
        // Fitted within THUMBNAIL_SIZE, never enlarged: this 64×64 image stays 64.
        assertEquals(minOf(64, ImagesModel.THUMBNAIL_SIZE), maxOf(image.width, image.height))
        model.submit {}.get()
        assertEquals(identity, model.state.value.identity)
        assertEquals(history + 1, steps())
        // A drag that began while a rename was open commits it first and adopts the identity it produced: the drop runs.
        // Without the adoption, that same rename would read as a foreign edit and refuse the drop.
        val b = model.layerRows().first().id
        val before = model.state.value.identity
        val own = CompletableFuture<ImagesOwnEdit?>()
        model.renameLayer(a, "Sea") { own.complete(it) }
        val edit = checkNotNull(own.get(10, TimeUnit.SECONDS)); model.submit {}.get()
        assertEquals(before, edit.ranFrom); assertEquals(model.state.value.identity, edit.produced)
        assertFalse("own rename unadopted reads as foreign", reorder(a, b, ImagesLayerDropEdge.ABOVE, began = before))
        assertTrue(reorder(a, b, ImagesLayerDropEdge.ABOVE, began = ImagesLayerTree.adopt(before, edit)))
        assertEquals(a, model.layerRows().first().id)
    }

    /**
     * A rename that goes stale on the worker (Senko edited first) hands `done` null, never the foreign identity, so a
     * drag that committed it adopts nothing and its drop is refused.
     */
    @Test fun staleRenameIsNotAdoptedAndTheDropIsRefused() {
        val (_, a, b) = layers("Stale rename")
        val project = checkNotNull(model.state.value.identity).project
        val before = model.state.value.identity
        // Hold the worker, queue the rename behind a Senko edit that lands first.
        val gate = java.util.concurrent.CountDownLatch(1)
        model.submit { gate.await(); model.editForAgent(project, before!!.revision, """[{"id":"image.adjustments.invert","params":{}}]""", model.versionForAgent(project)) }
        val own = CompletableFuture<ImagesOwnEdit?>()
        model.renameLayer(a, "Sky") { own.complete(it) }
        gate.countDown()
        assertNull("a stale rename is no own edit", own.get(10, TimeUnit.SECONDS))
        model.submit {}.get()
        assertTrue("the rename was refused as stale", model.state.value.error?.startsWith("stale_revision") == true)
        model.error(null)
        val foreign = model.state.value.identity
        assertTrue(foreign != before)
        val began = ImagesLayerTree.adopt(before, own.get())
        assertEquals(before, began)
        val stack = order(); val history = steps()
        assertFalse(reorder(a, b, ImagesLayerDropEdge.ABOVE, began = began))
        assertEquals(foreign, model.state.value.identity); assertEquals(stack, order()); assertEquals(history, steps())
    }

    // Rename lifecycle (final review I1): each trigger ends an open rename, committing or dropping it as the review rules.

    private fun name(id: Long) = model.layerRows(model.state.value.copy(collapsedLayers = emptySet())).firstOrNull { it.id == id }?.name
    /** A rename of [id] open with [typed] in its field, in typing mode. */
    private fun typing(id: Long, typed: String) {
        model.beginLayerRename(id, checkNotNull(name(id))); model.layerRename.edit(typed); model.textEditing = true
    }
    private fun assertEnded() { assertNull(model.layerRename.current); assertFalse(model.textEditing) }

    @Test fun undoDropsAnOpenRename() {
        val (_, _, b) = layers("Rename undo")
        model.run("layer.setProps", org.json.JSONObject().put("layer", b).put("opacity", 0.5)); flush()
        typing(b, "Typed")
        model.apply("""{"op":"undo"}"""); flush()
        assertEnded()
        assertTrue("Typed" != name(b))
        assertEquals("the redo step survives", 1, model.state.value.redo)
    }

    @Test fun historyJumpDropsAnOpenRename() {
        val (_, _, b) = layers("Rename jump")
        typing(b, "Typed")
        model.jumpHistory(1); flush()
        assertEnded()
        assertTrue("the redo steps survive", (model.state.value.document?.optJSONArray("redoHistory")?.length() ?: 0) > 0)
    }

    @Test fun renameEndsWhenItsLayerIsGone() {
        val (_, a, b) = layers("Rename gone")
        typing(a, "Typed")
        // Another writer selects A and deletes it (not the panel's Delete, which handles its own rename).
        model.run("layer.select", org.json.JSONObject().put("layer", a)); flush()
        assertEquals("still there: still open", a, model.layerRename.current?.id)
        val history = steps()
        model.run("layer.delete"); flush()
        assertFalse(a in order()); assertTrue(b in order())
        assertEnded()
        assertEquals("only the delete", history + 1, steps())
    }

    @Test fun renameEndsOnAnotherCanvas() {
        layers("Rename canvas")
        model.run("edit.fill", org.json.JSONObject().put("color", "#ff0000")); flush()
        model.run("layer.smartObjects.convertToSmartObject"); flush()
        val smart = active()
        typing(smart, "Typed")
        model.run("layer.smartObjects.editContents", org.json.JSONObject().put("layer", smart)); flush()
        assertEnded()
    }

    @Test fun beginOverBeginCommitsThePreviousRename() {
        val (_, a, b) = layers("Rename twice")
        val history = steps()
        typing(b, "First")
        model.beginLayerRename(a, checkNotNull(name(a))); flush()
        assertEquals("First", name(b))
        assertEquals(history + 1, steps())
        assertEquals("the new rename stays open", a, model.layerRename.current?.id)
    }

    @Test fun deleteDropsOrCommitsAnOpenRename() {
        val (_, a, b) = layers("Rename delete")
        var history = steps()
        typing(b, "Gone")
        model.deleteActiveLayer(); flush()
        assertFalse(b in order()); assertEnded()
        assertEquals("only the delete", history + 1, steps())
        // A new layer C is active; a rename of A (another layer) is applied before C goes (the canvas menu's Delete).
        model.run("layer.new.layer"); flush()
        val c = active()
        history = steps()
        typing(a, "Kept")
        model.menuAction(ImagesMenuAction.DELETE); flush(); flush()
        assertEquals("Kept", name(a)); assertFalse(c in order())
        assertEquals(history + 2, steps())
    }

    /** Back and Done close through close(): the rename commits, and nothing of it reaches the next image. */
    @Test fun closeCommitsAndNothingSurvivesIntoTheNextImage() {
        val (_, _, b) = layers("Rename back")
        val project = checkNotNull(model.state.value.project)
        typing(b, "Sea")
        model.close(); flush(); flush()
        assertNull(model.state.value.project); assertEnded()
        model.open(project); flush()
        assertEquals("Sea", name(b))
        // Even a rename left open when the image closes another way (library) is gone.
        typing(b, "Lost")
        model.library(); flush()
        assertEnded()
    }

    /** Backgrounding while other work runs: the queued rename waits its turn and lands as exactly one step. */
    @Test fun backgroundWhileBusyCommitsOnce() {
        val (_, _, b) = layers("Rename busy background")
        val history = steps()
        typing(b, "Sky")
        val gate = java.util.concurrent.CountDownLatch(1)
        model.submit { gate.await() }
        model.commitLayerRenameQueued()
        assertEnded()
        gate.countDown(); flush()
        assertEquals("Sky", name(b))
        assertEquals(history + 1, steps())
    }

    // P4: the phone panel and Pass Through, on screen.

    private fun idle() { rule.waitForIdle(); model.submit {}.get(); rule.waitForIdle() }
    private fun bounds(tag: String) = rule.onNodeWithTag(tag).getBoundsInRoot()
    /** The phone editor (the width rule raised so this phone stays compact) with Layers open. */
    private fun phoneLayers() {
        ImagesEditorLayout.wideMinWidthOverride = 100_000f
        rule.setContent { SenkoTheme { ImagesScreen(model, emptyList()) {} } }
        idle()
        rule.onNodeWithTag("images.tool.layers").performScrollTo().performClick(); idle()
    }
    private fun shot(name: String) {
        InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand("screencap -p /data/local/tmp/$name.png").close()
        Thread.sleep(1500)
    }

    /**
     * The phone's Layers panel is P3's wide arrangement (Blend + Opacity on one line, the rows in their own scroller, the
     * icon toolbar) at most 45% of the window tall, with three rows in view: the canvas keeps the rest. Ask Senko's card
     * still lies over the panel and strip. iOS twin: testPhoneLayersPanelLeavesCanvasRoom.
     */
    @Test fun phoneLayersPanelLeavesCanvasRoom() {
        layers("Phone layers")
        repeat(3) { model.run("layer.new.layer"); flush() }
        phoneLayers()
        shot("images-phone-layers")
        val window = rule.onRoot().getBoundsInRoot()
        // The phone panel: its header down to the inspector's bottom (the Layers panel and the layer's extras).
        val panel = (bounds("images.inspector").bottom - bounds("images.panel.header").top).value
        assertTrue("panel $panel ≤ 45% of ${window.bottom - window.top}", panel <= (window.bottom - window.top).value * 0.45f + 0.5f)
        rule.onNodeWithTag("images.panel.layers").assertIsDisplayed()
        rule.onNodeWithTag("images.panel.layers.blend").assertIsDisplayed()
        rule.onNodeWithTag("images.panel.layers.opacity").assertIsDisplayed()
        val rows = bounds("images.panel.layers.rows")
        model.layerRows().take(3).forEach {
            val row = bounds("images.layers.row.${it.id}")
            assertTrue("row ${it.name} wholly in view", row.top.value >= rows.top.value - 0.5f && row.bottom.value <= rows.bottom.value + 0.5f)
        }
        listOf("dup", "mask", "group", "delete", "add").forEach { rule.onNodeWithTag("images.layers.$it").assertIsDisplayed() }
        val canvas = bounds("images.canvas")
        assertTrue("the canvas keeps room: ${canvas.bottom - canvas.top}", (canvas.bottom - canvas.top).value >= (window.bottom - window.top).value * 0.3f)
        // Ask Senko's sheet over the panel and strip: the Layers panel stays under it, the sheet on top.
        model.askProviderOverride = com.usesenko.app.ui.editor.host.ScriptedEditorChatProvider(ScriptedEditorTurns(emptyList(), defaultName = com.usesenko.app.images.ask.ImagesAsk.TOOL_NAME), "Photos")
        rule.onNodeWithTag("images.ask").performClick()
        rule.waitUntil(10_000) { rule.onAllNodesWithTag("images.ask.panel", useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() }
        idle()
        rule.onNodeWithTag("images.ask.panel", useUnmergedTree = true).assertIsDisplayed()
        assertTrue("the Layers panel stays under the sheet", rule.onAllNodesWithTag("images.panel.layers").fetchSemanticsNodes().isNotEmpty())
        shot("images-phone-layers-ask")
    }

    /** A locked layer's lock sits in a 48-dp box that says what it is (TalkBack reads "Locked"); it is not a button. */
    @Test fun layerLockIsA48dpBoxWithItsDescription() {
        layers("Lock")
        phoneLayers()
        val locked = model.layerRows().first { it.locked }
        val tag = "images.layers.lock.${locked.id}"
        val box = bounds(tag)
        assertTrue("48dp: $box", (box.right - box.left).value >= 47.5f && (box.bottom - box.top).value >= 47.5f)
        rule.onNodeWithTag(tag).assert(androidx.compose.ui.test.SemanticsMatcher.expectValue(androidx.compose.ui.semantics.SemanticsProperties.ContentDescription,
            listOf(app.getString(com.usesenko.app.R.string.images_locked))))
        rule.onNodeWithTag(tag).assert(androidx.compose.ui.test.SemanticsMatcher.keyNotDefined(androidx.compose.ui.semantics.SemanticsActions.OnClick))
    }

    /** A group's Blend menu lists Pass Through first and picking it sets the group back; a pixel layer's never lists it. */
    @Test fun groupBlendOffersPassThrough() {
        val (_, a, _) = layers("Pass Through")
        model.run("layer.groupLayers", org.json.JSONObject().put("layer", a)); flush()
        val group = active()
        model.run("layer.setProps", org.json.JSONObject().put("layer", group).put("blend", "Multiply")); flush()
        fun blend(id: Long): String {
            fun find(array: org.json.JSONArray?): org.json.JSONObject? {
                if (array != null) for (i in 0 until array.length()) {
                    val layer = array.getJSONObject(i); if (layer.getLong("id") == id) return layer
                    find(layer.optJSONArray("children"))?.let { return it }
                }
                return null
            }
            return checkNotNull(find(model.state.value.document?.optJSONArray("layers"))).getString("blend")
        }
        assertEquals("Multiply", blend(group))
        phoneLayers()
        rule.onNodeWithTag("images.panel.layers.blend").performClick(); idle()
        val pass = bounds("images.panel.layers.blend.Pass Through")
        assertTrue("Pass Through comes first", pass.top < bounds("images.panel.layers.blend.Normal").top)
        rule.onNodeWithTag("images.panel.layers.blend.Pass Through").performClick(); idle()
        assertEquals("Pass Through", blend(group))
        assertNull(model.state.value.error)
        // A pixel layer (inside the group): no Pass Through.
        model.run("layer.select", org.json.JSONObject().put("layer", a)); idle()
        rule.onNodeWithTag("images.panel.layers.blend").performClick(); idle()
        rule.onNodeWithTag("images.panel.layers.blend.Normal").assertIsDisplayed()
        assertTrue(rule.onAllNodesWithTag("images.panel.layers.blend.Pass Through").fetchSemanticsNodes().isEmpty())
    }

    /** The Layers + is the one Add menu: Text sits after Empty layer and enters the Text tool (iOS: images.layers.add.text). */
    @Test fun layersAddMenuHasTextWhichOpensTheTextTool() {
        layers("Add text")
        phoneLayers()
        rule.onNodeWithTag("images.layers.add").performScrollTo().performClick(); idle()
        val layer = bounds("images.layers.add.layer"); val text = bounds("images.layers.add.text")
        assertTrue("Text follows Empty layer", text.top.value >= layer.bottom.value - 0.5f)
        assertTrue("Adjustment follows Text", bounds("images.layers.add.adjustment").top.value >= text.bottom.value - 0.5f)
        rule.onNodeWithTag("images.layers.add.text").performClick(); idle()
        assertEquals(ImagesTools.Inspector.TEXT, model.state.value.inspector)
    }
}
