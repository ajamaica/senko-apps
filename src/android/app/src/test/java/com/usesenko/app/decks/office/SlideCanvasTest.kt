package com.usesenko.app.decks.office

import com.usesenko.app.decks.DeckModel
import androidx.compose.ui.geometry.Size
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** SlideCanvas and SlideContextMenu against src/shared/decks/ui/canvas-cases.json. iOS twin: SlideCanvasTests. */
class SlideCanvasTest {
    private fun read(path: String): JSONObject = SlidesSharedCases.read(path)

    private val cases by lazy { read("shared/decks/ui/canvas-cases.json") }
    private fun JSONArray.objects() = List(length()) { getJSONObject(it) }
    private fun JSONArray.strings() = List(length()) { getString(it) }
    private fun tool(value: String) = SlideCanvas.Tool.entries.single { it.value == value }

    @Test fun toolsMatchTheSharedCases() {
        assertEquals(cases.getJSONArray("tools").objects().map { it.getString("tool") }, SlideCanvas.Tool.entries.map { it.value })
        for (entry in cases.getJSONArray("tools").objects()) {
            val t = tool(entry.getString("tool"))
            assertEquals(entry.getString("touchTool"), t.touchTool)
            assertEquals(entry.getBoolean("draw"), t.isDraw)
            assertEquals(entry.getString("id"), t.tag)
        }
        assertEquals(cases.getJSONArray("drawTools").strings(), SlideCanvas.DRAW_TOOLS.map { it.value })
        for (entry in cases.getJSONArray("fromTouchTool").objects()) {
            assertEquals(entry.getString("touchTool"), entry.getString("tool"), SlideCanvas.tool(entry.getString("touchTool")).value)
        }
        for (entry in cases.getJSONArray("drawFace").objects()) {
            val last = if (entry.isNull("last")) null else tool(entry.getString("last"))
            assertEquals(entry.getString("face"), SlideCanvas.drawFace(tool(entry.getString("current")), last).value)
        }
        assertTrue(SlideCanvas.Tool.entries.none { it.touchTool in setOf("Shape", "Text", "Pan") })
    }

    /** S4 critique #5: a near-zero selection (a picture on its way in) draws no handles; a line still does. iOS twin: testANearZeroSelectionDrawsNoHandles. */
    @Test fun aNearZeroSelectionDrawsNoHandles() {
        assertFalse(SlideCanvas.drawsHandles(2f, 1f))
        assertTrue("a vertical line", SlideCanvas.drawsHandles(0f, 80f))
        assertTrue(SlideCanvas.drawsHandles(16f, 4f))
    }

    @Test fun zoomStepsAndPinch() {
        for (entry in cases.getJSONArray("zoom").objects()) {
            val step = SlideCanvas.Zoom.entries.single { it.value == entry.getString("step") }
            val from = entry.getDouble("from")
            assertEquals("$step from $from", entry.getDouble("to"), SlideCanvas.zoom(step, from), 1e-9)
            assertEquals("$step from $from enabled", entry.getBoolean("enabled"), SlideCanvas.canZoom(step, from))
        }
        for (entry in cases.getJSONArray("pinch").objects()) {
            assertEquals(entry.getDouble("to"), SlideCanvas.pinch(entry.getDouble("start"), entry.getDouble("scale")), 1e-9)
        }
        assertEquals("slides.canvas.tool.zoom.in", SlideCanvas.Zoom.IN.tag)
    }

    /** Review Focus 4 (S4 carry; ruling 16): a pinch keeps the point under the fingers still, with the clamped zoom. */
    @Test fun aPinchKeepsItsFocalPoint() {
        for (entry in cases.getJSONArray("focalPinch").objects()) {
            val to = SlideCanvas.pinch(entry.getDouble("start"), entry.getDouble("scale"))
            val offset = entry.getJSONArray("offset")
            val (dx, dy) = SlideCanvas.focalShift(offset.getDouble(0), offset.getDouble(1), entry.getDouble("start"), to)
            val shift = entry.getJSONArray("shift")
            assertEquals(entry.getString("name"), shift.getDouble(0), dx, 1e-9)
            assertEquals(entry.getString("name"), shift.getDouble(1), dy, 1e-9)
        }
    }

    /** The fingers' point is measured from the slide box's centre (graphicsLayer scales about it). */
    @Test fun theFocalOffsetIsFromTheBoxCentre() {
        assertEquals(50.0 to -30.0, SlideCanvas.focalOffset(150.0, 20.0, 200.0, 100.0))
    }

    private fun written(item: SlideContextMenu.Item) =
        if (item.children.isEmpty()) item.action.value else item.action.value + ":" + item.children.joinToString(",") { it.value }
    private fun written(value: Any): String =
        if (value is JSONObject) value.keys().next().let { key -> key + ":" + value.getJSONArray(key).strings().joinToString(",") } else value as String

    @Test fun menuPerSelectionKind() {
        for (entry in cases.getJSONArray("menu").objects()) {
            val kind = SlideSelectionFormat.Kind.entries.single { it.value == entry.getString("kind") }
            val expected = entry.getJSONArray("items").let { a -> List(a.length()) { written(a.get(it)) } }
            assertEquals(entry.getString("name"), expected, SlideContextMenu.items(kind, entry.getBoolean("onObject")).map(::written))
        }
        assertEquals(
            listOf("cut", "copy", "paste", "duplicate", "delete", "arrange", "front", "forward", "backward", "back", "group", "ungroup", "edittext", "alttext", "asksenko")
                .map { "slides.menu.$it" },
            SlideContextMenu.Action.entries.map { it.tag },
        )
        for (kind in listOf(SlideSelectionFormat.Kind.SHAPE, SlideSelectionFormat.Kind.PICTURE, SlideSelectionFormat.Kind.MIXED)) {
            for (item in SlideContextMenu.items(kind, true)) {
                if (item.action != SlideContextMenu.Action.ARRANGE) assertTrue("${item.action}", item.children.isEmpty())
            }
        }
    }

    @Test fun everyMenuCommandIsInTheCatalog() {
        val commands = cases.getJSONObject("commands")
        val catalog = read("shared/core/decks/engine/controls.json").getJSONArray("controls").objects().map { it.getString("id") }.toSet()
        for (action in SlideContextMenu.Action.entries) {
            assertEquals(action.value, if (commands.isNull(action.value)) null else commands.getString(action.value), action.command)
            action.command?.let { assertTrue("$action runs $it", it in catalog) }
        }
    }

    /** With two or more objects selected a press inside one of them keeps the selection; the engine decides every other press. */
    @Test fun whichPressesKeepTheSelection() {
        val keeps = cases.getJSONArray("keepsSelection").objects()
        assertEquals(7, keeps.size)
        for (entry in keeps) {
            val press = entry.getJSONArray("press")
            assertEquals(entry.getString("name"), entry.getBoolean("keeps"),
                SlideContextMenu.keepsSelection(press.getDouble(0), press.getDouble(1), entry.getJSONArray("selection")))
        }
    }

    @Test fun selectedIds() {
        val state = JSONObject().put("document", JSONObject().put("selection", JSONObject().put("shapes", JSONArray(listOf(2, 5)))))
        assertEquals(listOf(2L, 5L), SlideContextMenu.selected(state))
    }

    /** DeckModel.selectAt (ruling 25): the context-menu press is the engine's own Select-tool tap, whatever the tool or multiselect. */
    @Test fun selectAtSendsTheSelectToolTap() {
        val ops = DeckModel.selectAtOps(3.0, 4.0, 6.0)
        val list = List(ops.length()) { ops.getJSONObject(it) }
        assertEquals(listOf("tool", "pointer", "pointer", "pointer"), list.map { it.getString("kind") })
        assertEquals("select", list[0].getJSONObject("tool").getString("kind"))
        assertFalse(list[0].getBoolean("resume"))
        assertEquals(listOf("down", "drag", "up"), list.drop(1).map { it.getJSONObject("event").getString("kind") })
        for (op in list.drop(1)) {
            val event = op.getJSONObject("event")
            assertEquals(3.0, event.getDouble("x"), 0.0)
            assertEquals(4.0, event.getDouble("y"), 0.0)
            assertEquals(6.0, event.getDouble("tol"), 0.0)
            assertFalse("multiselect is off", event.getJSONObject("mods").getBoolean("shift"))
        }
        // forceSelect overrides a draw tool and a multiselect that is on; without it the same inputs keep the draw tool and shift.
        val forced = DeckModel.gestureOps("Pen", "rect", true, listOf(3.0 to 4.0), 6.0, true, forceSelect = true)
        assertEquals(ops.toString(), forced.toString())
        val pen = DeckModel.gestureOps("Pen", "rect", true, listOf(3.0 to 4.0), 6.0, true)
        assertEquals("ink", pen.getJSONObject(0).getJSONObject("tool").getString("kind"))
        assertTrue(pen.getJSONObject(1).getJSONObject("event").getJSONObject("mods").getBoolean("shift"))
    }

    /** The refactored builder without forceSelect: each tool's first op and the shift flag, as the old private builder wrote them. */
    @Test fun gestureOpsPerToolAreUnchanged() {
        fun first(tool: String, multiselect: Boolean = false): JSONArray =
            DeckModel.gestureOps(tool, "ellipse", multiselect, listOf(1.0 to 2.0, 5.0 to 6.0, 9.0 to 9.0), 3.0, true)
        fun tool(ops: JSONArray) = ops.getJSONObject(0).getJSONObject("tool")
        assertEquals("ellipse", tool(first("Shape")).getString("preset"))
        assertFalse(first("Shape").getJSONObject(0).getBoolean("resume"))
        assertEquals("textBox", tool(first("Text")).getString("kind"))
        assertEquals("curve", tool(first("Curve")).getString("preset"))
        assertTrue(first("Curve").getJSONObject(0).getBoolean("resume"))
        assertEquals("freeform", tool(first("Freeform")).getString("preset"))
        assertEquals("scribble", tool(first("Scribble")).getString("preset"))
        assertEquals("eraser", tool(first("Eraser")).getString("mode"))
        assertEquals(2, tool(first("Eraser")).getInt("width"))
        assertEquals("highlighter", tool(first("Highlighter")).getString("mode"))
        assertEquals(12, tool(first("Highlighter")).getInt("width"))
        assertEquals("select", tool(first("Select")).getString("kind"))
        assertEquals("select", tool(first("Pan")).getString("kind"))
        val ops = first("Select", multiselect = true)
        assertEquals(listOf("tool", "pointer", "pointer", "pointer", "pointer"), List(ops.length()) { ops.getJSONObject(it).getString("kind") })
        assertTrue(ops.getJSONObject(4).getJSONObject("event").getJSONObject("mods").getBoolean("shift"))
        assertEquals(0, DeckModel.gestureOps("Select", "rect", false, emptyList(), 3.0, true).length())
    }

    /**
     * Palm rejection (iOS twin: testAPalmNeverCancelsThePencil): a finger or palm landing while the stylus draws is ignored; a
     * stylus landing on a finger's or palm's stroke ends it uncommitted and starts its own; a second touch of the stroke's own
     * type cancels it; with no stroke, one touch tracks and a second of its type cancels.
     */
    @Test fun aPalmNeverCancelsTheStylus() {
        val finger = SlideCanvas.Pointer.FINGER
        val stylus = SlideCanvas.Pointer.STYLUS
        assertEquals(SlideCanvas.Start.IGNORE, SlideCanvas.start(tracking = stylus, new = finger, sameTypeDown = 1))
        assertEquals(SlideCanvas.Start.IGNORE, SlideCanvas.start(tracking = stylus, new = finger, sameTypeDown = 2))
        assertEquals(SlideCanvas.Start.CANCEL, SlideCanvas.start(tracking = stylus, new = stylus, sameTypeDown = 2))
        assertEquals(SlideCanvas.Start.REPLACE, SlideCanvas.start(tracking = finger, new = stylus, sameTypeDown = 1))
        assertEquals(SlideCanvas.Start.CANCEL, SlideCanvas.start(tracking = finger, new = finger, sameTypeDown = 2))
        assertEquals(SlideCanvas.Start.TRACK, SlideCanvas.start(tracking = null, new = finger, sameTypeDown = 1))
        assertEquals(SlideCanvas.Start.TRACK, SlideCanvas.start(tracking = null, new = stylus, sameTypeDown = 1))
        assertEquals(SlideCanvas.Start.CANCEL, SlideCanvas.start(tracking = null, new = finger, sameTypeDown = 2))
    }

    /**
     * A palm that landed while the stylus drew stays ignored until it lifts: once the stylus is up, it and a new finger
     * are no pan (the finger alone counts, and starts its own stroke); two fresh fingers still are.
     */
    @Test fun aPalmStaysIgnoredAfterTheStylusLifts() {
        val finger = SlideCanvas.Pointer.FINGER
        val stylus = SlideCanvas.Pointer.STYLUS
        val palms = mutableSetOf<Long>()
        // The stylus draws (pointer 1); a palm lands (pointer 2): ignored, and remembered.
        assertEquals(SlideCanvas.Start.IGNORE, SlideCanvas.start(tracking = stylus, new = finger, sameTypeDown = 1))
        palms += 2L
        assertEquals(emptyList<Long>(), SlideCanvas.panFingers(listOf(1L to stylus, 2L to finger), palms, stylusDrawing = true))
        // The stylus lifts and a finger lands (pointer 3): the palm doesn't count, so the finger alone tracks.
        val fingersDown = listOf(2L to finger, 3L to finger)
        val same = fingersDown.count { it.first !in palms }
        assertEquals(SlideCanvas.Start.TRACK, SlideCanvas.start(tracking = null, new = finger, sameTypeDown = same))
        assertEquals(listOf(3L), SlideCanvas.panFingers(fingersDown, palms, stylusDrawing = false))
        // Two fingers with no palm pan; a stylus never does.
        assertEquals(listOf(3L, 4L), SlideCanvas.panFingers(listOf(3L to finger, 4L to finger), palms, stylusDrawing = false))
        assertEquals(listOf(3L), SlideCanvas.panFingers(listOf(3L to finger, 5L to stylus), emptySet(), stylusDrawing = false))
    }

    /** Compose's pointer types: the stylus and its eraser end are the pen; touch, mouse and anything else are fingers. */
    @Test fun pointerTypesMapToTheStrokeRule() {
        assertEquals(SlideCanvas.Pointer.STYLUS, SlideCanvas.pointer(androidx.compose.ui.input.pointer.PointerType.Stylus))
        assertEquals(SlideCanvas.Pointer.STYLUS, SlideCanvas.pointer(androidx.compose.ui.input.pointer.PointerType.Eraser))
        assertEquals(SlideCanvas.Pointer.FINGER, SlideCanvas.pointer(androidx.compose.ui.input.pointer.PointerType.Touch))
        assertEquals(SlideCanvas.Pointer.FINGER, SlideCanvas.pointer(androidx.compose.ui.input.pointer.PointerType.Mouse))
        assertEquals(SlideCanvas.Pointer.FINGER, SlideCanvas.pointer(androidx.compose.ui.input.pointer.PointerType.Unknown))
    }

    /** Select's tap and every draw tool end Select Multiple; turning it on chooses Select, turning it off keeps the tool. */
    @Test fun selectMultipleEndsWithSelectOrADrawTool() {
        assertEquals(SlideCanvas.Choice("Select", false), SlideCanvas.choose(SlideCanvas.Tool.SELECT))
        for (tool in SlideCanvas.DRAW_TOOLS) assertEquals(SlideCanvas.Choice(tool.touchTool, false), SlideCanvas.choose(tool))
        assertEquals(SlideCanvas.Choice("Select", true), SlideCanvas.selectMultiple(true, "Pen"))
        assertEquals(SlideCanvas.Choice("Select", false), SlideCanvas.selectMultiple(false, "Select"))
        assertEquals(listOf(SlideCanvas.Tool.FREEFORM, SlideCanvas.Tool.CURVE), SlideCanvas.Tool.entries.filter { SlideCanvas.reservesPathRow(it) })
    }

    /**
     * The band rule (Task 10 parity): at zoom 1 the fitted slide never sits under the floating control (with the path row
     * while it shows or is reserved). Overlay sizes in dp, near those measured on the emulator: the control alone, with
     * the path row, and both at the font-scale cap (the row wrapped).
     */
    @Test fun theFittedSlideKeepsClearOfTheControl() {
        val aspect = 16f / 9f
        val control = Size(236f, 50f)
        val overlays = listOf(control, Size(340f, 108f), Size(260f, 214f))
        // A phone in portrait has room above the slide: no band, the slide fills the width.
        val portrait = Size(360f, 520f)
        assertEquals(0f, SlideCanvas.toolsBand(portrait, aspect, control), 0f)
        assertEquals(328f, SlideCanvas.slideFrame(portrait, aspect, control).width, 0.01f)
        // A phone in landscape: the centred slide would sit under the control, so it fits below the control's band.
        val landscape = Size(600f, 250f)
        assertEquals(50f, SlideCanvas.toolsBand(landscape, aspect, control), 0f)
        val fitted = SlideCanvas.slideFrame(landscape, aspect, control)
        assertFalse(fitted.overlaps(SlideCanvas.toolsFrame(landscape, control)))
        assertEquals(50f + 16f, fitted.top, 0.01f)
        assertEquals(250f - 16f, fitted.bottom, 0.01f)
        // A wide window's side margin holds the control: no band.
        assertEquals(0f, SlideCanvas.toolsBand(Size(1400f, 500f), aspect, control), 0f)
        var banded = 0
        for (width in 240..1400 step 20) for (height in 200..1000 step 20) for (tools in overlays) {
            val area = Size(width.toFloat(), height.toFloat())
            // Too small to hold the overlay and any slide below it.
            if (height < tools.height + 2 * SlideCanvas.TOOLS_INSET + 2 * SlideCanvas.SLIDE_MARGIN) continue
            if (width < tools.width + 2 * SlideCanvas.TOOLS_INSET) continue
            val slide = SlideCanvas.slideFrame(area, aspect, tools)
            val band = SlideCanvas.toolsBand(area, aspect, tools)
            if (band > 0) banded++
            assertFalse("$area $tools: $slide under ${SlideCanvas.toolsFrame(area, tools)}", slide.overlaps(SlideCanvas.toolsFrame(area, tools)))
            val margin = SlideCanvas.SLIDE_MARGIN - 0.01f
            assertTrue("$area $tools: $slide inside the margins", slide.left >= margin && slide.right <= width - margin &&
                slide.top >= band + margin && slide.bottom <= height - margin)
            assertEquals(aspect, slide.width / slide.height, 0.001f)
        }
        assertTrue("the sweep reached banded areas: $banded", banded > 100)
    }

    /** The finger trail (DeckCanvas) is drawn only for the ink tools, which get no engine preview; a Select drag shows the
     * engine preview, with no trail. iOS twin: testOnlyTheInkToolsDrawTheFingerTrail. */
    @Test fun onlyTheInkToolsDrawTheFingerTrail() {
        for (tool in listOf("Pen", "Highlighter", "Eraser")) assertTrue(tool, DeckModel.drawsTrail(tool))
        for (tool in listOf("Select", "Shape", "Text", "Scribble", "Freeform", "Curve", "Pan")) assertFalse(tool, DeckModel.drawsTrail(tool))
        for (tool in SlideCanvas.Tool.entries) assertEquals(tool.value, tool in setOf(SlideCanvas.Tool.PEN, SlideCanvas.Tool.HIGHLIGHTER, SlideCanvas.Tool.ERASER), DeckModel.drawsTrail(tool.touchTool))
    }
}
