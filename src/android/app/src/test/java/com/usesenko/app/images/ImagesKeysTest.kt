package com.usesenko.app.images

import com.usesenko.app.R
import com.usesenko.app.decks.office.SlidesSharedCases
import com.usesenko.app.images.ui.ImagesCanvasZoom
import com.usesenko.app.images.ui.ImagesKeys
import com.usesenko.app.images.ui.ImagesKeys.Action
import com.usesenko.app.images.ui.ImagesKeys.Outcome
import com.usesenko.app.office.core.OfficeShortcuts.Modifier
import java.io.File
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import com.usesenko.app.images.ImagesTools.Inspector as Panel

/**
 * The Photos editor's hardware keyboard (P3 Task 11): the table equals src/shared/images/shortcuts/cases.json (iOS twin:
 * ImagesKeyCommandsTests), and each key's outcome follows ImagesKeyCommands.swift's rules.
 */
class ImagesKeysTest {
    private val cases = SlidesSharedCases.read("shared/images/shortcuts/cases.json")
    private val rows = cases.getJSONArray("shortcuts").let { array -> (0 until array.length()).map { array.getJSONObject(it) } }

    private fun JSONArray.strings() = (0 until length()).map { getString(it) }

    @Test fun keysMatchSharedCases() {
        assertEquals(rows.map { it.getString("id") }, ImagesKeys.ALL.map { it.id })
        rows.zip(ImagesKeys.ALL).forEach { (row, item) ->
            val id = row.getString("id")
            assertEquals(id, row.getString("key"), item.key)
            assertEquals(id, row.getJSONArray("modifiers").strings().toSet(), item.modifiers.map { it.value }.toSet())
            assertEquals(id, row.getString("action"), item.action.id)
            assertEquals(id, row.getString("scope"), item.scope)
            assertEquals(id, row.getString("title"), item.title)
            assertEquals(id, row.optBoolean("hidden", false), item.hidden)
        }
        // Every action the JSON describes, and only those; `editing` is the busy-swallowed set.
        assertEquals(cases.getJSONObject("actions").keys().asSequence().toSet(), Action.entries.map { it.id }.toSet())
        assertEquals(cases.getJSONArray("editing").strings().toSet(), Action.entries.filter { it.editing }.map { it.id }.toSet())
        // Return and Esc stay the open bar's (P2): no shortcut takes them.
        val pass = cases.getJSONArray("passThrough")
        (0 until pass.length()).map { pass.getJSONObject(it) }.forEach { row ->
            assertNull(row.getString("key"), ImagesKeys.match(row.getString("key"), row.getJSONArray("modifiers").strings().map { name ->
                Modifier.entries.first { it.value == name } }.toSet()))
        }
    }

    @Test fun titlesAreTheirLocalizedStrings() {
        var dir: File? = File(System.getProperty("user.dir"))
        var xml: File? = null
        while (dir != null && xml == null) {
            xml = File(dir, "src/android/app/src/main/res/values/images_strings.xml").takeIf { it.isFile }
                ?: File(dir, "src/main/res/values/images_strings.xml").takeIf { it.isFile }
            dir = dir.parentFile
        }
        val values = Regex("""<string name="([a-z0-9_]+)">(.*?)</string>""").findAll(xml!!.readText()).associate { it.groupValues[1] to it.groupValues[2] }
        val names = R.string::class.java.fields.associate { it.getInt(null) to it.name }
        ImagesKeys.ALL.forEach { assertEquals(it.id, it.title, values[names.getValue(it.titleRes)]) }
        ImagesKeys.Group.entries.forEach { assertEquals(it.name, it.title, values[names.getValue(it.titleRes)]) }
    }

    @Test fun matchReadsTheTableAndPlusIsShiftEquals() {
        val primary = setOf(Modifier.PRIMARY)
        assertEquals(Action.TOOL_MOVE, ImagesKeys.match("v", emptySet()))
        assertNull("Ctrl+V is not Move", ImagesKeys.match("v", primary))
        assertEquals(Action.UNDO, ImagesKeys.match("z", primary))
        assertEquals(Action.REDO, ImagesKeys.match("z", primary + Modifier.SHIFT))
        assertEquals(Action.ZOOM_IN, ImagesKeys.match("=", primary + Modifier.SHIFT))
        assertEquals("=" to primary + Modifier.SHIFT, ImagesKeys.normalize("+", primary))
        assertEquals("=" to primary + Modifier.SHIFT, ImagesKeys.normalize("+", primary + Modifier.SHIFT))
        assertEquals("v" to emptySet<Modifier>(), ImagesKeys.normalize("v", emptySet()))
        assertEquals(Action.DELETE_LAYER, ImagesKeys.match("delete", emptySet()))
        assertEquals(Action.DELETE_LAYER, ImagesKeys.match("backspace", emptySet()))
        assertNull("Alt chords are the system's", ImagesKeys.match("z", primary + Modifier.ALT))
    }

    private val identity = ImageIdentity(UUID.randomUUID(), 1, 1)
    private fun layers(n: Int) = JSONArray().apply { repeat(n) { put(JSONObject().put("id", it).put("kind", "Pixel")) } }
    private fun state(busy: Boolean = false, undo: Int = 1, redo: Int = 1, inspector: Panel = Panel.NONE, selection: Boolean = false,
                      layerCount: Int = 2, enabled: Set<String> = setOf("select.all", "select.deselect", "edit.clear", "layer.duplicate", "layer.delete")) =
        ImagesState(identity = identity, busy = busy, undo = undo, redo = redo, inspector = inspector,
            document = JSONObject().put("hasSelection", selection).put("layers", layers(layerCount)),
            commands = listOf("select.all", "select.deselect", "edit.clear", "layer.duplicate", "layer.delete").map { JSONObject().put("id", it).put("enabled", it in enabled) })

    @Test fun toolKeysIgnoredWhileTyping() {
        Action.entries.forEach { action ->
            assertEquals(action.id, Outcome.Pass, ImagesKeys.outcome(action, state(inspector = Panel.MOVE), typing = true))
            assertEquals("busy too: $action", Outcome.Pass, ImagesKeys.outcome(action, state(busy = true), typing = true))
        }
        assertEquals(Outcome.Run(Action.TOOL_MOVE), ImagesKeys.outcome(Action.TOOL_MOVE, state(), typing = false))
    }

    @Test fun busyModelSwallowsEditingKeys() {
        Action.entries.forEach { action ->
            val expected = if (action.editing) Outcome.Swallow else Outcome.Run(action)
            assertEquals(action.id, expected, ImagesKeys.outcome(action, state(busy = true, inspector = Panel.MOVE, selection = true), typing = false))
        }
    }

    @Test fun editingKeysRunOnlyWhenTheirButtonWould() {
        fun outcome(action: Action, s: ImagesState) = ImagesKeys.outcome(action, s, typing = false)
        assertEquals(Outcome.Pass, outcome(Action.UNDO, state(undo = 0)))
        assertEquals(Outcome.Run(Action.UNDO), outcome(Action.UNDO, state(undo = 1)))
        assertEquals(Outcome.Pass, outcome(Action.REDO, state(redo = 0)))
        assertEquals(Outcome.Run(Action.REDO), outcome(Action.REDO, state(redo = 2)))
        assertEquals(Outcome.Pass, outcome(Action.SELECT_ALL, state(enabled = emptySet())))
        assertEquals(Outcome.Run(Action.SELECT_ALL), outcome(Action.SELECT_ALL, state()))
        // Ctrl+D with nothing to deselect is still taken (cases.json's rule on both platforms).
        assertEquals(Outcome.Swallow, outcome(Action.DESELECT, state(enabled = emptySet())))
        assertEquals(Outcome.Run(Action.DESELECT), outcome(Action.DESELECT, state()))
        assertEquals(Outcome.Pass, outcome(Action.DUPLICATE_LAYER, state(enabled = emptySet())))
        assertEquals(Outcome.Run(Action.DUPLICATE_LAYER), outcome(Action.DUPLICATE_LAYER, state()))
    }

    @Test fun aCommandsOpenSettingsTakeTheKeysThatWouldLeaveThemBehind() {
        fun outcome(action: Action, settings: ImagesKeys.Settings) = ImagesKeys.outcome(action, state(redo = 2), typing = false, settings)
        for (settings in listOf(ImagesKeys.Settings.OPEN, ImagesKeys.Settings.CHANGED)) {
            for (action in Action.entries.filter { it.editing }) assertEquals("$action $settings", Outcome.Swallow, outcome(action, settings))
            assertEquals(Outcome.Run(Action.ZOOM_IN), outcome(Action.ZOOM_IN, settings))
        }
        // Another tool closes settings that hold no change, and waits for Cancel or Apply when they do.
        assertEquals(Outcome.Run(Action.TOOL_PAINT), outcome(Action.TOOL_PAINT, ImagesKeys.Settings.OPEN))
        assertEquals(Outcome.Swallow, outcome(Action.TOOL_PAINT, ImagesKeys.Settings.CHANGED))
        assertEquals("A field has every key", Outcome.Pass, ImagesKeys.outcome(Action.UNDO, state(), typing = true, ImagesKeys.Settings.CHANGED))
    }

    @Test fun deleteClearsASelectionOrDeletesTheLayerInMoveAndLayers() {
        fun outcome(s: ImagesState) = ImagesKeys.outcome(Action.DELETE_LAYER, s, typing = false)
        val run = Outcome.Run(Action.DELETE_LAYER)
        assertEquals(ImagesKeys.DeleteTarget.PIXELS, ImagesKeys.deleteTarget(state(selection = true, inspector = Panel.PAINT)))
        assertEquals(run, outcome(state(selection = true, inspector = Panel.PAINT)))
        assertEquals("No edit.clear: nothing, even in Move", Outcome.Pass, outcome(state(selection = true, inspector = Panel.MOVE, enabled = setOf("layer.delete"))))
        assertEquals(ImagesKeys.DeleteTarget.LAYER, ImagesKeys.deleteTarget(state(inspector = Panel.MOVE)))
        assertEquals(run, outcome(state(inspector = Panel.LAYERS)))
        assertEquals(Outcome.Pass, outcome(state(inspector = Panel.PAINT)))
        assertEquals(Outcome.Pass, outcome(state(inspector = Panel.NONE)))
        assertEquals("Never the last layer", Outcome.Pass, outcome(state(inspector = Panel.MOVE, layerCount = 1)))
        assertEquals(Outcome.Pass, outcome(state(inspector = Panel.MOVE, enabled = emptySet())))
    }

    @Test fun eraseOpensTheEraseToolOnWideAndTogglesBrushElsewhere() {
        val pick = { action: Action, panel: Panel, erasing: Boolean, mode: ImagesLayoutMode -> ImagesKeys.pick(action, panel, erasing, mode) }
        assertEquals(ImagesTools.Pick(Panel.PAINT, true), pick(Action.TOOL_ERASE, Panel.NONE, false, ImagesLayoutMode.WIDE))
        assertEquals("Wide: E again stays on Erase", ImagesTools.Pick(Panel.PAINT, true), pick(Action.TOOL_ERASE, Panel.PAINT, true, ImagesLayoutMode.WIDE))
        assertEquals(ImagesTools.Pick(Panel.PAINT, true), pick(Action.TOOL_ERASE, Panel.MOVE, false, ImagesLayoutMode.COMPACT))
        assertEquals(ImagesTools.Pick(Panel.PAINT, true), pick(Action.TOOL_ERASE, Panel.PAINT, false, ImagesLayoutMode.COMPACT))
        assertEquals(ImagesTools.Pick(Panel.PAINT, false), pick(Action.TOOL_ERASE, Panel.PAINT, true, ImagesLayoutMode.TABLETOP))
        assertEquals("B paints", ImagesTools.Pick(Panel.PAINT, false), pick(Action.TOOL_PAINT, Panel.PAINT, true, ImagesLayoutMode.WIDE))
        assertEquals("A tool key never closes its panel", ImagesTools.Pick(Panel.MOVE, true), pick(Action.TOOL_MOVE, Panel.MOVE, true, ImagesLayoutMode.COMPACT))
        assertEquals(ImagesTools.Pick(Panel.SELECTION, false), pick(Action.TOOL_SELECTION, Panel.NONE, false, ImagesLayoutMode.COMPACT))
        assertEquals(ImagesTools.Pick(Panel.CROP, false), pick(Action.TOOL_CROP, Panel.NONE, false, ImagesLayoutMode.COMPACT))
        assertEquals(ImagesTools.Pick(Panel.TEXT, false), pick(Action.TOOL_TEXT, Panel.NONE, false, ImagesLayoutMode.COMPACT))
        assertEquals(ImagesTools.Pick(Panel.PATHS, false), pick(Action.TOOL_PATHS, Panel.NONE, false, ImagesLayoutMode.COMPACT))
        assertNull(pick(Action.UNDO, Panel.NONE, false, ImagesLayoutMode.COMPACT))
    }

    @Test fun zoomKeysAreTheToolbarsSteps() {
        assertEquals(ImagesCanvasZoom.Step.FIT, ImagesKeys.zoomStep(Action.ZOOM_FIT))
        assertEquals(ImagesCanvasZoom.Step.PERCENT_100, ImagesKeys.zoomStep(Action.ZOOM_ACTUAL))
        assertEquals(ImagesCanvasZoom.Step.IN, ImagesKeys.zoomStep(Action.ZOOM_IN))
        assertEquals(ImagesCanvasZoom.Step.OUT, ImagesKeys.zoomStep(Action.ZOOM_OUT))
        assertNull(ImagesKeys.zoomStep(Action.UNDO))
        assertEquals(1f, ImagesCanvasZoom.zoom(ImagesCanvasZoom.Step.FIT, 3f, 0.5f))
        assertEquals(2f, ImagesCanvasZoom.zoom(ImagesCanvasZoom.Step.PERCENT_100, 3f, 0.5f))
        assertEquals(16f, ImagesCanvasZoom.zoom(ImagesCanvasZoom.Step.IN, 15f))
        assertEquals(0.25f, ImagesCanvasZoom.zoom(ImagesCanvasZoom.Step.OUT, 0.3f))
        // A held key repeats only for Undo, Redo and the zoom steps.
        assertEquals(setOf(Action.UNDO, Action.REDO, Action.ZOOM_IN, Action.ZOOM_OUT), Action.entries.filter { it.repeats }.toSet())
    }

    /** Zoom and pan live on the model (Task 7), so the bar under the canvas and the keys read and set them. */
    @OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
    private fun withModel(block: (ImagesModel) -> Unit) {
        // The model's scopes want a main dispatcher; nothing here runs on it.
        Dispatchers.setMain(kotlinx.coroutines.test.StandardTestDispatcher())
        val model = ImagesModel(android.app.Application(), File("/nonexistent-images-root"))
        try { block(model) } finally { model.shutdown(); Dispatchers.resetMain() }
    }

    @Test fun zoomResetsOnAnotherCanvasOnly() {
        val project = ImageProject(UUID.randomUUID(), "A", 0)
        val open = ImagesState(project = project, document = JSONObject().put("canvasId", 1L))
        assertEquals(false, ImagesModel.otherCanvas(open, project.id, 1L))
        assertEquals(true, ImagesModel.otherCanvas(open, project.id, 2L))
        assertEquals(true, ImagesModel.otherCanvas(open, UUID.randomUUID(), 1L))
        // After a close the state is empty: reopening the same image starts at Fit, as a rebuilt canvas did.
        assertEquals(true, ImagesModel.otherCanvas(ImagesState(), project.id, 1L))
        withModel { model ->
            assertEquals(1f, model.canvasZoom); assertEquals(0f, model.canvasPanX); assertEquals(0f, model.canvasPanY)
            model.canvasZoom = 3f; model.canvasPanX = 10f; model.canvasPanY = -20f; model.canvasFitScale = 0.3f
            model.canvasShown(otherCanvas = false)
            assertEquals(3f, model.canvasZoom); assertEquals(10f, model.canvasPanX); assertEquals(-20f, model.canvasPanY)
            assertEquals(0.3f, model.canvasFitScale)
            model.canvasShown(otherCanvas = true)
            assertEquals(1f, model.canvasZoom); assertEquals(0f, model.canvasPanX); assertEquals(0f, model.canvasPanY)
            // The old image's fit goes too: until the canvas lays the new one out, 100% is not the old image's.
            assertEquals(1f, model.canvasFitScale)
        }
    }

    @Test fun zoomStepUsesModelFitScale() {
        withModel { model ->
            model.canvasFitScale = 0.5f
            model.zoom(ImagesCanvasZoom.Step.PERCENT_100)
            assertEquals(2f, model.canvasZoom)
            model.zoom(ImagesCanvasZoom.Step.PERCENT_200)
            assertEquals(4f, model.canvasZoom)
            model.zoom(ImagesCanvasZoom.Step.IN)
            assertEquals(6f, model.canvasZoom)
            model.canvasPanX = 30f; model.canvasPanY = 40f
            model.zoom(ImagesCanvasZoom.Step.OUT)
            assertEquals(4f, model.canvasZoom); assertEquals(30f, model.canvasPanX)
            repeat(20) { model.zoom(ImagesCanvasZoom.Step.IN) }
            assertEquals(ImagesCanvasZoom.MAX, model.canvasZoom)
            repeat(20) { model.zoom(ImagesCanvasZoom.Step.OUT) }
            assertEquals(ImagesCanvasZoom.MIN, model.canvasZoom)
            // Fit is zoom 1 with the pan reset.
            model.zoom(ImagesCanvasZoom.Step.FIT)
            assertEquals(1f, model.canvasZoom); assertEquals(0f, model.canvasPanX); assertEquals(0f, model.canvasPanY)
            // A preset below the fit's limit clamps (50% of a document fitted at 4x would be 0.125).
            model.canvasFitScale = 4f
            model.zoom(ImagesCanvasZoom.Step.PERCENT_50)
            assertEquals(ImagesCanvasZoom.MIN, model.canvasZoom)
            assertEquals(true, model.canvasFitted.not())
            model.zoom(ImagesCanvasZoom.Step.FIT)
            assertEquals(true, model.canvasFitted)
        }
    }
}
