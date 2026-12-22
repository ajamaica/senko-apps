package com.usesenko.app.images.ask

import com.usesenko.app.decks.office.SlidesSharedCases
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Ask Senko in Images, the pure parts (plan 2026-10-19 Task 3): the shared prompt texts word for word, the first message and
 * the fill geometry. iOS twin: SenkoTests/Images/ImagesAskTests.swift.
 */
class ImagesAskTest {
    private fun prompts() = SlidesSharedCases.read("shared/images/agent-prompts.json")
    private fun fillCases() = SlidesSharedCases.read("shared/images/ask-fill-cases.json").getJSONArray("cases")
    private fun keys(o: JSONObject) = o.keys().asSequence().filter { !it.startsWith("_") }.toSet()
    private fun ints(a: JSONArray) = List(a.length()) { a.getInt(it) }

    @Test fun lookMeasuresAsTheSharedCases() {
        val cases = SlidesSharedCases.read("shared/images/look-cases.json").getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val case = cases.getJSONObject(i)
            val pixels = case.getJSONArray("pixels")
            val argb = IntArray(pixels.length()) { at -> ints(pixels.getJSONArray(at)).let { (r, g, b, a) -> (a shl 24) or (r shl 16) or (g shl 8) or b } }
            val expected = case.getJSONObject("expected")
            assertEquals(case.getString("name"), keys(expected).associateWith { expected.getInt(it) }, ImagesLook.measure(argb))
        }
    }

    @Test fun theCanvasKeepsThePhotoAboveASheet() {
        val zoom = com.usesenko.app.images.ui.ImagesCanvasZoom
        assertEquals(0f, zoom.band(0f, covered = 0f, height = 500f, least = 64f))
        assertEquals(72f, zoom.band(72f, covered = 0f, height = 500f, least = 64f))
        assertEquals("the sheet covers the toolbar's band too", 200f, zoom.band(72f, covered = 200f, height = 500f, least = 64f))
        assertEquals("a tall sheet still leaves a small picture", 436f, zoom.band(0f, covered = 480f, height = 500f, least = 64f))
        assertEquals("before the canvas is measured", 0f, zoom.band(0f, covered = 0f, height = 0f, least = 64f))
    }

    @Test fun promptsMatchSharedJson() {
        val f = prompts()
        assertEquals(setOf("askSystemPrompt", "askTool", "pictureTool", "askFirstMessage", "notes", "refusals"), keys(f))
        assertEquals(f.getString("askSystemPrompt"), ImagesAsk.SYSTEM_PROMPT)
        assertEquals(f.getJSONObject("askTool").getString("name"), ImagesAsk.TOOL_NAME)
        assertEquals(f.getJSONObject("pictureTool").getString("name"), ImagesAsk.PICTURE_TOOL_NAME)
        for ((key, tool) in listOf("askTool" to ImagesAsk.TOOL, "pictureTool" to ImagesAsk.PICTURE_TOOL)) {
            val spec = f.getJSONObject(key)
            assertEquals(key, spec.getString("name"), tool.name)
            assertEquals(key, spec.getString("description"), tool.description)
            val params = spec.getJSONArray("parameters")
            val names = List(params.length()) { params.getJSONObject(it).getString("name") }
            assertEquals("$key: the parameters, in order", names, tool.parameters.keys.toList())
            assertEquals("$key: the property ordering", names, tool.propertyOrdering)
            for (i in 0 until params.length()) {
                val p = params.getJSONObject(i)
                val mine = tool.parameters.getValue(p.getString("name"))
                assertEquals(p.getString("type"), mine.type)
                assertEquals(p.getString("description"), mine.description)
                assertEquals(p.optJSONArray("enum")?.let { a -> List(a.length()) { a.getString(it) } }, mine.enumValues)
            }
            val required = spec.getJSONArray("required")
            assertEquals(List(required.length()) { required.getString(it) }, tool.required)
        }
        val message = mapOf(
            "image" to ImagesAsk.IMAGE_LINE, "layers" to ImagesAsk.LAYERS_LINE, "layerItem" to ImagesAsk.LAYER_ITEM,
            "layerHidden" to ImagesAsk.LAYER_HIDDEN, "layerLocked" to ImagesAsk.LAYER_LOCKED, "layerSeparator" to ImagesAsk.LAYER_SEPARATOR,
            "layerMore" to ImagesAsk.LAYER_MORE, "active" to ImagesAsk.ACTIVE_LINE, "selection" to ImagesAsk.SELECTION_LINE, "crop" to ImagesAsk.CROP_LINE,
            "request" to ImagesAsk.REQUEST_LINE,
        )
        val first = f.getJSONObject("askFirstMessage")
        assertEquals(message.keys, keys(first))
        message.forEach { (key, mine) -> assertEquals(key, first.getString(key), mine) }
        val notes = mapOf("outlineCut" to ImagesAsk.Notes.OUTLINE_CUT, "commandsCut" to ImagesAsk.Notes.COMMANDS_CUT,
            "commandNames" to ImagesAsk.Notes.COMMAND_NAMES, "unseen" to ImagesAsk.Notes.UNSEEN)
        assertEquals(notes.keys, keys(f.getJSONObject("notes")))
        notes.forEach { (key, mine) -> assertEquals(key, f.getJSONObject("notes").getString(key), mine) }
        val refusals = mapOf(
            "unknownTool" to ImagesAsk.Refusals.UNKNOWN_TOOL, "badCommands" to ImagesAsk.Refusals.BAD_COMMANDS,
            "notAllowed" to ImagesAsk.Refusals.NOT_ALLOWED, "staleRetry" to ImagesAsk.Refusals.STALE_RETRY,
            "staleStop" to ImagesAsk.Refusals.STALE_STOP, "badPrompt" to ImagesAsk.Refusals.BAD_PROMPT,
            "noSelection" to ImagesAsk.Refusals.NO_SELECTION, "imageUnavailable" to ImagesAsk.Refusals.IMAGE_UNAVAILABLE,
            "imageFailed" to ImagesAsk.Refusals.IMAGE_FAILED,
        )
        assertEquals(refusals.keys, keys(f.getJSONObject("refusals")))
        refusals.forEach { (key, mine) -> assertEquals(key, f.getJSONObject("refusals").getString(key), mine) }
        assertEquals(8, ImagesAsk.MAX_TURNS)
        assertEquals(24_000, ImagesAsk.READ_CAP)
    }

    /** A group (Sky active inside it, a hidden position-locked adjustment), a text layer and the locked Background. */
    private fun document(name: String = "Tree", layers: String? = null, selection: String = "[2,3,4,5]"): JSONObject {
        val tree = layers ?: """
            [{"id":5,"name":"Group 1","kind":"Group","visible":true,"opacity":1,"blend":"Pass Through","hasMask":false,"selected":false,
              "children":[
               {"id":3,"name":"Sky","kind":"Pixel","visible":true,"opacity":0.6,"blend":"Multiply","hasMask":true,"selected":true},
               {"id":4,"name":"Tone","kind":"Adjustment","visible":false,"opacity":1,"blend":"Normal","hasMask":false,"selected":false,
                "locks":{"all":false,"position":true,"pixels":false,"transparency":false}}]},
             {"id":2,"name":"Logo","kind":"Type","visible":true,"opacity":1,"blend":"Screen","hasMask":false,"selected":false},
             {"id":1,"name":"Background","kind":"Pixel","visible":true,"opacity":1,"blend":"Normal","hasMask":false,"selected":false,
              "locks":{"all":false,"position":true,"pixels":false,"transparency":true}}]
        """
        return JSONObject(
            """{"name":${JSONObject.quote(name)},"width":1200,"height":800,"mode":"RGB","depth":8,"activeLayer":3,"canUndo":false,"canRedo":false,
             "history":["New"],"hasSelection":true,"selectionBounds":$selection,"revision":4,"warnings":[],"layers":$tree}""",
        )
    }

    @Test fun firstMessageListsLayersAndSelection() {
        val doc = document()
        val layers = "Layers (top first): Group 1 (Group, id 5); Sky (Pixel, id 3); Tone (Adjustment, id 4, hidden, locked); " +
            "Logo (Type, id 2); Background (Pixel, id 1, locked)\n"
        assertEquals(
            "Image: Tree, 1200x800 px\n" + layers + "Active layer: Sky (Pixel, id 3)\n" + "Selection: 4x5 px at x 2, y 3\n\nRequest: Make the sky warmer",
            ImagesAsk.firstMessage(doc, "Make the sky warmer", selection = true),
        )
        assertEquals(
            "the chip removed: no selection, though the image has one",
            "Image: Tree, 1200x800 px\n" + layers + "Active layer: Sky (Pixel, id 3)\n\nRequest: Make the sky warmer",
            ImagesAsk.firstMessage(doc, "Make the sky warmer", selection = false),
        )
        // Braces in a name or the request are never filled.
        val text = ImagesAsk.firstMessage(document(name = "Q3 {width}"), "Pon {layers} aquí 👍", selection = false)
        assertTrue(text, text.startsWith("Image: Q3 {width}, 1200x800 px\n"))
        assertTrue(text, text.endsWith("\nRequest: Pon {layers} aquí 👍"))
        // The image name is cut like a layer name: whole code points, never half a surrogate pair, then "…".
        val long = document(name = "a".repeat(99) + "😀😀")
        assertTrue(ImagesAsk.firstMessage(long, "x", selection = false).startsWith("Image: " + "a".repeat(99) + "…, 1200x800 px\n"))
    }

    @Test fun firstMessageCapsTheLayerList() {
        val rows = (0 until 45).map { i ->
            """{"id":${100 + i},"name":"Layer $i","kind":"Pixel","visible":true,"opacity":1,"blend":"Normal","hasMask":false,"selected":false}"""
        }
        val text = ImagesAsk.firstMessage(document(layers = "[" + rows.joinToString(",") + "]"), "x", selection = true)
        assertTrue(text, text.contains("; Layer 29 (Pixel, id 129); +15 more\n"))
        assertFalse(text.contains("Layer 30 "))
        assertFalse("id 3 is not a layer here", text.contains("Active layer:"))
        val long = document(
            layers = """[{"id":1,"name":"${"a".repeat(300)}","kind":"Pixel","visible":true,"opacity":1,"blend":"Normal","hasMask":false,"selected":false}]""",
        )
        assertTrue(
            "a long name is cut to 100 units",
            ImagesAsk.firstMessage(long, "x", selection = false).contains("a".repeat(100) + "… (Pixel, id 1)"),
        )
    }

    @Test fun fillPlanMatchesSharedCases() {
        val cases = fillCases()
        assertTrue(cases.length() >= 12)
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val canvas = ints(c.getJSONArray("canvas"))
            val plan = ImagesAsk.fillPlan(canvas[0], canvas[1], ints(c.getJSONArray("selection")))
            assertEquals(
                c.getString("name"),
                ImagesAsk.FillPlan(ints(c.getJSONArray("rect")), ints(c.getJSONArray("pad")), c.getString("size"), c.getInt("feather")),
                plan,
            )
        }
    }

    @Test fun fillPlanNeverShrinksSelection() {
        val cases = fillCases()
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val canvas = ints(c.getJSONArray("canvas"))
            val raw = ints(c.getJSONArray("selection"))
            val plan = ImagesAsk.fillPlan(canvas[0], canvas[1], raw)
            // The selection as the rules clamp it: inside the canvas and at least 1x1.
            val x0 = minOf(maxOf(raw[0], 0), canvas[0] - 1)
            val y0 = minOf(maxOf(raw[1], 0), canvas[1] - 1)
            val s = listOf(x0, y0, minOf(maxOf(raw[2], x0 + 1), canvas[0]), minOf(maxOf(raw[3], y0 + 1), canvas[1]))
            val r = plan.rect
            val name = c.getString("name")
            assertTrue(name, r[0] <= s[0] && r[1] <= s[1])
            assertTrue(name, r[0] + r[2] >= s[2] && r[1] + r[3] >= s[3])
            assertTrue(name, r[0] >= 0 && r[1] >= 0)
            assertTrue(name, r[0] + r[2] <= canvas[0] && r[1] + r[3] <= canvas[1])
            // The padded crop has the chosen size's aspect, give or take the one pixel ceil adds.
            val size = plan.size.split("x").map { it.toDouble() }
            val w = (r[2] + plan.pad[0] + plan.pad[2]).toDouble()
            val h = (r[3] + plan.pad[1] + plan.pad[3]).toDouble()
            assertEquals(name, size[0] / size[1], w / h, 2 / minOf(w, h))
        }
    }

    /** The engine's selectionBounds is [x, y, width, height]; fillPlan takes [x0, y0, x1, y1]. */
    @Test fun fillSelectionConvertsTheEngineBox() {
        assertEquals(listOf(2, 3, 6, 8), ImagesAsk.fillSelection(document()))
        assertNull("an empty width", ImagesAsk.fillSelection(document(selection = "[2,3,0,5]")))
        assertNull("a negative height", ImagesAsk.fillSelection(document(selection = "[2,3,4,-1]")))
        assertNull("no box", ImagesAsk.fillSelection(document(selection = "null")))
    }
}
