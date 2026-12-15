package com.usesenko.app.decks.ask

import com.usesenko.app.decks.office.SlidesSharedCases
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Ask Senko's pure parts (spec §3): the shared prompt texts word for word (src/shared/decks/agent-prompts.json, which iOS
 * tests too), the first message, the capped reads, the command check, the image arguments and the selection chip.
 * iOS twin: SlidesAskTests.swift (its testOutlineAndReadOfARealDeck needs the engine and has no JVM counterpart).
 */
class SlidesAskTest {
    private val fixture = SlidesSharedCases.read("shared/decks/agent-prompts.json")

    private fun keys(o: JSONObject) = o.keys().asSequence().filter { !it.startsWith("_") }.toSet()

    private fun ids(a: JSONArray, key: String = "id") = List(a.length()) { a.getJSONObject(it).getString(key) }

    private fun refusal(value: Any?) = (SlidesAsk.commands(value) as SlidesAsk.Parsed.No).refusal

    private fun shape(id: Int, extra: Map<String, Any> = emptyMap()): JSONObject {
        val o = JSONObject().put("id", id).put("name", "Box $id").put("kind", "text").put("box", JSONArray(listOf(0.0, 0.0, 10.0, 10.0)))
        for ((key, value) in extra) o.put(key, value)
        return o
    }

    private val english = SlidesAsk.ChipText(
        unnamed = { id -> "#$id" }, more = { name, count -> "$name +$count" }, slide = { name, slide -> "$name · Slide $slide" },
    )

    @Test fun thePromptTextsAreTheSharedFixtures() {
        assertEquals(fixture.getString("askSystemPrompt"), SlidesAsk.SYSTEM_PROMPT)
        for ((key, tool) in listOf("askTool" to SlidesAsk.TOOL, "imageTool" to SlidesAsk.IMAGE_TOOL)) {
            val spec = fixture.getJSONObject(key)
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
            "deck" to SlidesAsk.DECK, "slides" to SlidesAsk.SLIDES, "current" to SlidesAsk.CURRENT, "selection" to SlidesAsk.SELECTION,
            "selectionItem" to SlidesAsk.SELECTION_ITEM, "selectionText" to SlidesAsk.SELECTION_TEXT, "selectionSeparator" to SlidesAsk.SELECTION_SEPARATOR,
            "selectionMore" to SlidesAsk.SELECTION_MORE, "currentRead" to SlidesAsk.CURRENT_READ, "readFailed" to SlidesAsk.READ_FAILED,
            "empty" to SlidesAsk.EMPTY, "request" to SlidesAsk.REQUEST,
        )
        val first = fixture.getJSONObject("askFirstMessage")
        assertEquals(keys(first), message.keys)
        message.forEach { (key, mine) -> assertEquals(key, first.getString(key), mine) }
        val notes = mapOf(
            "outlineCut" to SlidesAsk.Notes.OUTLINE_CUT, "readCut" to SlidesAsk.Notes.READ_CUT,
            "readSummarized" to SlidesAsk.Notes.READ_SUMMARIZED, "toolsCut" to SlidesAsk.Notes.TOOLS_CUT,
        )
        assertEquals(keys(fixture.getJSONObject("notes")), notes.keys)
        notes.forEach { (key, mine) -> assertEquals(key, fixture.getJSONObject("notes").getString(key), mine) }
        val refusals = mapOf(
            "unknownTool" to SlidesAsk.Refusals.UNKNOWN_TOOL, "badCommands" to SlidesAsk.Refusals.BAD_COMMANDS, "notAllowed" to SlidesAsk.Refusals.NOT_ALLOWED,
            "noSlide" to SlidesAsk.Refusals.NO_SLIDE, "staleRetry" to SlidesAsk.Refusals.STALE_RETRY, "staleStop" to SlidesAsk.Refusals.STALE_STOP,
            "badPrompt" to SlidesAsk.Refusals.BAD_PROMPT, "imageUnavailable" to SlidesAsk.Refusals.IMAGE_UNAVAILABLE, "imageFailed" to SlidesAsk.Refusals.IMAGE_FAILED,
        )
        assertEquals(keys(fixture.getJSONObject("refusals")), refusals.keys)
        refusals.forEach { (key, mine) -> assertEquals(key, fixture.getJSONObject("refusals").getString(key), mine) }
        assertEquals(8, SlidesAsk.MAX_TURNS)
    }

    @Test fun theFirstMessageCarriesTheDeckSlideAndSelection() {
        val shapes = listOf(
            JSONObject().put("id", 5).put("name", "Title 1").put("kind", "text").put("text", "Q3 results\nby region"),
            JSONObject().put("id", 9).put("name", "Picture 2").put("kind", "picture"),
        )
        assertEquals(
            "Presentation: Budget\nSlides: 12\nCurrent slide: 3\n" +
                "Selected: Title 1 (text, id 5): \"Q3 results by region\"; Picture 2 (picture, id 9)\n" +
                "\nThe current slide:\n{\"slide\":3}\n\nRequest: Make this blue",
            SlidesAsk.message("Budget", 12, 3, shapes, SlidesAsk.Read.Slide("{\"slide\":3}"), "Make this blue"),
        )
    }

    @Test fun theFirstMessageWithoutSlidesOrARead() {
        assertEquals("Presentation: Empty\nSlides: 0\n\nThe presentation has no slides.\n\nRequest: Add a title slide",
            SlidesAsk.message("Empty", 0, null, emptyList(), SlidesAsk.Read.NoSlides, "Add a title slide"))
        val failed = SlidesAsk.message("D", 2, 1, emptyList(), SlidesAsk.Read.Failed, "x")
        assertTrue(failed.contains("\nSenko couldn't read this slide.\n"))
        assertFalse("a failed read never says the deck is empty", failed.contains("no slides"))
    }

    /** Review Focus 4: the request goes out as typed; no placeholder is filled from user text, a name or a read. */
    @Test fun aNonEnglishRequestIsSentAsTyped() {
        for (request in listOf("このスライドを青くして", "اجعل هذه الشريحة زرقاء", "Pon {deck} y {count} en el título", "Ünvanı büyüt 👍")) {
            val text = SlidesAsk.message("Q3 {count}", 4, 2, emptyList(), SlidesAsk.Read.Slide("{\"title\":\"{request}\"}"), request)
            assertTrue(request, text.endsWith("\nRequest: $request"))
            assertTrue("a name with braces stays as named", text.startsWith("Presentation: Q3 {count}\nSlides: 4\n"))
            assertTrue("a read's braces are not filled", text.contains("{\"title\":\"{request}\"}"))
        }
        assertEquals("دليل المبيعات", SlidesAsk.excerpt("دليل\nالمبيعات"))
        assertEquals("one pass: a filled value is never filled again", "{b} x", SlidesAsk.fill("{a} {b}", mapOf("a" to "{b}", "b" to "x")))
    }

    /** Review Focus 3: a 600-slide deck and a 400-object slide with a 100 000-character text stay under the cap and say so. */
    @Test fun aHugeDeckStaysUnderTheReadCap() {
        val slides = JSONArray((0 until 600).map { i ->
            JSONObject().put("index", i).put("id", 1000 + i).put("layout", "Title and Content").put("title", "Slide $i " + "word ".repeat(20))
                .put("shapes", 4).put("notes", if (i % 2 == 0) "n" else "")
        })
        val inspected = JSONObject().put("document", JSONObject().put("document", JSONObject().put("slides", slides).put("selection", JSONObject().put("slide", 7))))
        val outline = SlidesAsk.outline(inspected)
        assertTrue(outline.length <= SlidesAsk.READ_CAP)
        val parsed = JSONObject(outline)
        val shown = parsed.getJSONArray("slides").length()
        assertTrue("$shown", shown in 11..599)
        assertEquals("Showing slides 1-$shown of 600. Read a slide by its number for its objects.", parsed.getString("note"))
        assertEquals(600, parsed.getInt("count"))
        assertEquals(8, parsed.getInt("current"))
        assertEquals(1, parsed.getJSONArray("slides").getJSONObject(0).getInt("slide"))
        assertTrue(parsed.getJSONArray("slides").getJSONObject(0).getBoolean("notes"))
        assertFalse(parsed.getJSONArray("slides").getJSONObject(1).getBoolean("notes"))
        val shapes = JSONArray((0 until 400).map { i ->
            JSONObject().put("id", i).put("name", "Box $i").put("kind", "text").put("box", JSONArray(listOf(0, 0, 10, 10))).put("rotation", 0)
                .put("text", if (i == 0) "a".repeat(100_000) else "Item $i")
        })
        val read = SlidesAsk.slideRead(JSONObject().put("index", 2).put("id", 77).put("title", "Big").put("shapes", shapes))
        assertTrue(read.length <= SlidesAsk.READ_CAP)
        val slide = JSONObject(read)
        assertEquals(3, slide.getInt("slide"))
        assertEquals("a long text is cut to 2000 characters and an ellipsis", 2001, slide.getJSONArray("objects").getJSONObject(0).getString("text").length)
        assertFalse("rotation 0 is left out", slide.getJSONArray("objects").getJSONObject(0).has("rotation"))
        assertTrue(slide.getString("note"), slide.getString("note").startsWith("Showing objects 1-"))
        assertTrue(slide.getString("note").endsWith(" of 400; the rest didn't fit."))
    }

    @Test fun editCommandsAreCheckedBeforeTheyRun() {
        val ok = SlidesAsk.commands("""[{"id":"shape.fill","params":{"id":12,"color":"#1F4E79"}},{"id":"slide.go","params":{"index":3}}]""")
        val ops = (ok as SlidesAsk.Parsed.Ok).value
        assertEquals("shape.fill", ops.getJSONObject(0).getString("id"))
        assertEquals(12, ops.getJSONObject(0).getJSONObject("params").getInt("id"))
        assertEquals("#1F4E79", ops.getJSONObject(0).getJSONObject("params").getString("color"))
        assertEquals(4, SlidesAsk.editingSlide(ops, 2))
        assertEquals(2, SlidesAsk.editingSlide(JSONArray().put(ops.getJSONObject(0)), 2))
        val array = SlidesAsk.commands(JSONArray().put(JSONObject().put("id", "slide.new"))) as SlidesAsk.Parsed.Ok
        assertEquals("an array works too, params default to {}", 0, array.value.getJSONObject(0).getJSONObject("params").length())
        val bad = listOf(
            "[]" to "invalid", "not json" to "invalid", """{"id":"slide.new"}""" to "invalid",
            """[{"kind":"pointer","id":"x"}]""" to "invalid", """[{"id":"slide.new","params":[1]}]""" to "invalid",
            """[{"id":"edit.undo"}]""" to "not_allowed", """[{"id":"edit.paste"}]""" to "not_allowed",
            """[{"id":"insert.picture","params":{"data":"AAAA"}}]""" to "not_allowed",
            """[{"id":"file.open"}]""" to "not_allowed", """[{"id":"view.slideMaster"}]""" to "not_allowed",
        )
        for ((text, code) in bad) assertEquals(text, code, refusal(text).code)
        val many = "[" + List(101) { """{"id":"slide.new"}""" }.joinToString(",") + "]"
        assertTrue("at most 100", SlidesAsk.commands(many) is SlidesAsk.Parsed.No)
        val redo = refusal("""[{"id":"edit.redo"}]""")
        assertEquals("edit.redo isn't available here. Use the editing commands from tools.", redo.message)
        assertEquals("not_allowed", JSONObject(redo.json).getString("code"))
    }

    @Test fun toolsHidesWhatAskCannotRun() {
        val commands = JSONArray()
            .put(JSONObject().put("id", "shape.fill").put("label", "Shape Fill").put("params", "{id?, color}").put("enabled", true))
            .put(JSONObject().put("id", "edit.undo").put("label", "Undo").put("params", "{}").put("enabled", true))
            .put(JSONObject().put("id", "document.inspect").put("label", "Inspect Presentation").put("params", "{}").put("enabled", true).put("readOnly", true))
            .put(JSONObject().put("id", "file.save").put("label", "Save").put("params", "{}").put("enabled", false).put("hostRequired", true))
            .put(JSONObject().put("id", "slide.new").put("label", "New Slide").put("params", "{layout?}").put("enabled", true))
        val all = JSONObject(SlidesAsk.tools(commands, null))
        assertEquals(listOf("shape.fill", "slide.new"), ids(all.getJSONArray("commands")))
        assertFalse(all.has("note"))
        val slides = JSONObject(SlidesAsk.tools(commands, "SLIDE"))
        assertEquals(listOf("slide.new"), ids(slides.getJSONArray("commands")))
    }

    @Test fun imageArguments() {
        assertEquals(SlidesAsk.ImageRequest("A mountain at dawn", "1536x1024", "auto", null),
            (SlidesAsk.image(JSONObject().put("prompt", " A mountain at dawn ")) as SlidesAsk.Parsed.Ok).value)
        assertEquals(SlidesAsk.ImageRequest("x", "1024x1536", "high", 3),
            (SlidesAsk.image(JSONObject().put("prompt", "x").put("size", "1024x1536").put("quality", "high").put("slide", 3)) as SlidesAsk.Parsed.Ok).value)
        assertEquals(SlidesAsk.ImageRequest("x", "1536x1024", "auto", 2),
            (SlidesAsk.image(JSONObject().put("prompt", "x").put("size", "4096x4096").put("quality", "ultra").put("slide", "2")) as SlidesAsk.Parsed.Ok).value)
        assertNull("a boolean isn't a slide number", SlidesAsk.number(true))
        assertEquals(4, SlidesAsk.number(4.0))
        for (args in listOf(JSONObject(), JSONObject().put("prompt", "  "), JSONObject().put("prompt", "x".repeat(4001)))) {
            assertEquals(SlidesAsk.Refusals.BAD_PROMPT, (SlidesAsk.image(args) as SlidesAsk.Parsed.No).refusal.message)
        }
    }

    @Test fun theSelectionChip() {
        val state = JSONObject()
            .put("document", JSONObject().put("selection", JSONObject().put("slide", 2).put("shapes", JSONArray(listOf(5, 9)))))
            .put("slide", JSONObject().put("shapes", JSONArray()
                .put(JSONObject().put("id", 5).put("name", "Title 1")).put(JSONObject().put("id", 9).put("name", "Picture 2"))))
        assertEquals(SlidesAsk.Selection(listOf(5L, 9L), "Title 1 +1 · Slide 3"), SlidesAsk.selection(state, english))
        assertNull(SlidesAsk.selection(JSONObject(), english))
        assertEquals("an object that went away is dropped", listOf("Picture 2"), SlidesAsk.shapes(listOf(9L, 42L), state).map { it.getString("name") })
    }

    // Fix round 1 (iOS SlidesAskTests "Fix round 1").

    /** Review I1: one big table no longer empties the read; the small shapes after it are still listed in full. */
    @Test fun oneBigTableLeavesRoomForTheRest() {
        val row = JSONArray(List(20) { "c".repeat(30) })
        val table = JSONObject().put("rows", 50).put("cols", 20).put("cells", JSONArray(List(50) { row }))
        val shapes = listOf(shape(0, mapOf("kind" to "table", "table" to table))) + (1..10).map { shape(it, mapOf("text" to "Item $it")) }
        val read = SlidesAsk.slideRead(JSONObject().put("index", 0).put("id", 1).put("shapes", JSONArray(shapes)))
        assertTrue(read.length <= SlidesAsk.READ_CAP)
        val parsed = JSONObject(read)
        val objects = parsed.getJSONArray("objects")
        assertEquals((0..10).toList(), List(objects.length()) { objects.getJSONObject(it).getInt("id") })
        val cells = objects.getJSONObject(0).getJSONObject("table").getJSONArray("cells")
        assertTrue(cells.length() >= 1)
        assertTrue("the table's rows are cut to its own cap", cells.length() < 50)
        assertEquals("the table still says how many rows it has", 50, objects.getJSONObject(0).getJSONObject("table").getInt("rows"))
        assertEquals("Item 10", objects.getJSONObject(10).getString("text"))
        assertFalse(parsed.has("note"))
    }

    /** Review I2: every field is cut, so the whole read stays under the cap; what doesn't fit becomes a summary and the read says so. */
    @Test fun everyFieldIsCutSoTheWholeReadFits() {
        val huge = "t".repeat(50_000)
        val chart = JSONObject().put("type", "Bar").put("title", huge)
            .put("categories", JSONArray(List(10_000) { "Category $it" }))
            .put("series", JSONArray(List(100) { s -> JSONObject().put("name", "S$s").put("values", JSONArray(List(10_000) { it.toDouble() })) }))
        val shapes = (0 until 30).map { shape(it, mapOf("name" to huge, "altText" to huge, "chart" to chart, "kind" to "chart")) }
        val read = SlidesAsk.slideRead(JSONObject().put("index", 0).put("id", 1).put("title", huge).put("layout", huge)
            .put("background", huge).put("notes", huge).put("shapes", JSONArray(shapes)))
        assertTrue(read.length <= SlidesAsk.READ_CAP)
        val parsed = JSONObject(read)
        assertEquals(501, parsed.getString("title").length)
        assertEquals(201, parsed.getString("layout").length)
        assertEquals(4001, parsed.getString("notes").length)
        assertTrue(parsed.getString("background").length <= 1001)
        val objects = parsed.getJSONArray("objects")
        assertTrue(objects.length() > 0)
        val first = objects.getJSONObject(0)
        assertFalse("the first object always fits in full", first.has("cut"))
        assertEquals(201, first.getString("name").length)
        assertEquals(501, first.getString("altText").length)
        assertTrue(first.has("chart"))
        assertTrue("objects that don't fit become summaries", (0 until objects.length()).any { objects.getJSONObject(it).optBoolean("cut") })
        assertTrue(parsed.getString("note"), parsed.getString("note").startsWith("Showing objects 1-${objects.length()} of 30"))
        val chartRead = SlidesAsk.objectRead(shape(0, mapOf("chart" to JSONObject().put("title", "T").put("categories", JSONArray(List(60) { "c$it" }))
            .put("series", JSONArray().put(JSONObject().put("name", "A").put("values", JSONArray(List(60) { it.toDouble() })))))))
        assertEquals(50, chartRead.getJSONObject("chart").getJSONArray("categories").length())
        assertEquals(50, chartRead.getJSONObject("chart").getJSONArray("series").getJSONObject(0).getJSONArray("values").length())
    }

    /** Review M3: caps count UTF-16 units (String.length, as Swift's utf16.count) and never split a surrogate pair. */
    @Test fun multiByteTextStaysUnderTheCap() {
        val slides = JSONArray((0 until 600).map { i ->
            JSONObject().put("index", i).put("id", i).put("layout", "タイトルとコンテンツ")
                .put("title", "スライド $i 👨‍👩‍👧‍👦 " + "売上😀".repeat(80)).put("shapes", 3).put("notes", "")
        })
        val inspected = JSONObject().put("document", JSONObject().put("document", JSONObject().put("slides", slides).put("selection", JSONObject().put("slide", 0))))
        val outline = SlidesAsk.outline(inspected)
        assertTrue(outline.length <= SlidesAsk.READ_CAP)
        val parsed = JSONObject(outline)
        val shown = parsed.getJSONArray("slides").length()
        assertTrue("$shown", shown > 10)
        assertEquals("Showing slides 1-$shown of 600. Read a slide by its number for its objects.", parsed.getString("note"))
        val title = parsed.getJSONArray("slides").getJSONObject(0).getString("title")
        assertTrue(title.length <= 201)
        assertTrue(title.endsWith("…"))
        val shapes = (0 until 400).map { shape(it, mapOf("text" to if (it == 0) "😀".repeat(100_000) else "دليل المبيعات ".repeat(40))) }
        val read = SlidesAsk.slideRead(JSONObject().put("index", 0).put("id", 1).put("shapes", JSONArray(shapes)))
        assertTrue(read.length <= SlidesAsk.READ_CAP)
        val first = JSONObject(read).getJSONArray("objects").getJSONObject(0).getString("text")
        assertEquals("1000 emoji (2000 units) and an ellipsis", 2001, first.length)
        assertEquals("a surrogate pair is never split", "a…", SlidesAsk.cut("a😀", 2))
        assertEquals("a😀", SlidesAsk.cut("a😀", 3))
        assertEquals(81, SlidesAsk.excerpt("😀".repeat(50)).length)
    }

    @Test fun outlineFlagsNotesCapTablesChildrenAndToolsCut() {
        val inspected = JSONObject().put("document", JSONObject().put("document", JSONObject()
            .put("slides", JSONArray().put(JSONObject().put("index", 0).put("id", 3).put("title", "A").put("shapes", 1).put("hidden", true)))
            .put("selection", JSONObject().put("slide", 0))))
        val outline = JSONObject(SlidesAsk.outline(inspected))
        assertTrue(outline.getJSONArray("slides").getJSONObject(0).getBoolean("hidden"))
        assertFalse(outline.has("note"))
        val row = JSONArray(List(30) { "x".repeat(300) })
        val group = shape(2, mapOf("children" to JSONArray().put(shape(3)).put(shape(4))))
        val read = JSONObject(SlidesAsk.slideRead(JSONObject().put("index", 0).put("notes", "n".repeat(5000))
            .put("shapes", JSONArray().put(shape(1, mapOf("table" to JSONObject().put("cells", JSONArray(List(80) { row }))))).put(group))))
        assertEquals(4001, read.getString("notes").length)
        val cells = read.getJSONArray("objects").getJSONObject(0).getJSONObject("table").getJSONArray("cells")
        assertTrue(cells.length() <= 50)
        assertEquals(20, cells.getJSONArray(0).length())
        assertEquals(201, cells.getJSONArray(0).getString(0).length)
        assertEquals(2, read.getJSONArray("objects").getJSONObject(1).getInt("children"))
        val commands = JSONArray(List(300) { i ->
            JSONObject().put("id", "shape.op$i").put("label", "Op $i").put("params", "p".repeat(600)).put("enabled", true)
        })
        val tools = SlidesAsk.tools(commands, null)
        assertTrue(tools.length <= SlidesAsk.READ_CAP)
        val parsed = JSONObject(tools)
        val shown = parsed.getJSONArray("commands").length()
        assertTrue("$shown", shown < 300)
        assertEquals(501, parsed.getJSONArray("commands").getJSONObject(0).getString("params").length)
        assertEquals("Showing $shown of 300 commands; use filter to narrow them.", parsed.getString("note"))
    }

    /** Review M5/M6/M7 and the design.background ruling. */
    @Test fun everyRefusedIdVariantAndParameter() {
        val ids = SlidesAsk.REFUSED_IDS.toList() + listOf("file.save", "window.close", "ui.formValues", "view.slideMaster",
            " edit.undo", "EDIT.UNDO", "Edit.Paste\n", "File.Open")
        for (id in ids) assertEquals(id, "not_allowed", refusal(JSONArray().put(JSONObject().put("id", id))).code)
        val hundred = "[" + List(100) { """{"id":"slide.new"}""" }.joinToString(",") + "]"
        assertEquals(100, (SlidesAsk.commands(hundred) as SlidesAsk.Parsed.Ok).value.length())
        for (kind in listOf("tool", "finish")) assertEquals(kind, "invalid", refusal("""[{"kind":"$kind","id":"slide.new"}]""").code)
        val nullParams = (SlidesAsk.commands("""[{"id":"slide.new","params":null}]""") as SlidesAsk.Parsed.Ok).value.getJSONObject(0)
        assertEquals("params: null is {}", "{}", SlidesAsk.text(nullParams.get("params")))
        assertEquals("NaN", "invalid", refusal(JSONArray().put(JSONObject().put("id", "shape.move").put("params", JSONObject().put("x", NotANumber)))).code)
        val embeds = listOf(
            """[{"id":"design.background","params":{"picture":"iVBORw0KGgo="}}]""" to "design.background picture",
            """[{"id":"design.background","params":{"picture":true,"path":"/etc/hosts"}}]""" to "design.background path",
            """[{"id":"shape.fill","params":{"id":3,"picture":"AAAA"}}]""" to "shape.fill picture",
            """[{"id":"shape.fill","params":{"PATH":"/x"}}]""" to "shape.fill PATH",
        )
        for ((text, named) in embeds) {
            val no = refusal(text)
            assertEquals(text, "not_allowed", no.code)
            assertEquals("$named isn't available here. Use the editing commands from tools.", no.message)
        }
        assertTrue("colors and gradients still work",
            SlidesAsk.commands("""[{"id":"design.background","params":{"color":"#1F4E79","all":true}}]""") is SlidesAsk.Parsed.Ok)
    }

    @Test fun theSelectionListIsCapped() {
        val shapes = (0 until 25).map { shape(it, mapOf("name" to "N".repeat(300))) }
        val list = SlidesAsk.selectionList(shapes)
        val items = list.split(SlidesAsk.SELECTION_SEPARATOR)
        assertEquals(21, items.size)
        assertEquals("+5 more", items.last())
        assertTrue(items[0], items[0].startsWith("N".repeat(100) + "… (text, id 0)"))
        assertTrue(list.length < 21 * 140)
    }

    @Test fun imageSlideNumbersAndPromptUnits() {
        fun slide(value: Any): Int? = (SlidesAsk.image(JSONObject().put("prompt", "x").put("slide", value)) as SlidesAsk.Parsed.Ok).value.slide
        assertEquals("a fraction arrives as 0 and the handler refuses it", 0, slide(2.7))
        assertEquals(2, slide("2.0"))
        assertEquals(2, slide(2.0))
        assertEquals(0, slide(0))
        assertEquals(-1, slide(-1))
        assertEquals(0, slide(true))
        assertNull(slide(JSONObject.NULL))
        assertNull(SlidesAsk.number("3.5"))
        assertEquals(3, SlidesAsk.number(" 3 "))
        assertNull("Kotlin's float suffix isn't a number to Swift", SlidesAsk.number("3d"))
        assertNull(SlidesAsk.number(1e9))
        assertTrue("4000 units", SlidesAsk.image(JSONObject().put("prompt", "😀".repeat(2000))) is SlidesAsk.Parsed.Ok)
        assertTrue("4002 units", SlidesAsk.image(JSONObject().put("prompt", "😀".repeat(2001))) is SlidesAsk.Parsed.No)
    }

    @Test fun theChipNamesAnUnnamedObject() {
        val state = JSONObject()
            .put("document", JSONObject().put("selection", JSONObject().put("slide", 0).put("shapes", JSONArray(listOf(5, 9, 11)))))
            .put("slide", JSONObject().put("shapes", JSONArray().put(JSONObject().put("id", 5).put("name", ""))))
        assertEquals("#5 +2 · Slide 1", SlidesAsk.selection(state, english)?.label)
    }

    // Fix round 2 (iOS SlidesAskTests "Fix round 2").

    /** Re-review 1: picture and path keys are refused at any depth, through objects and arrays. */
    @Test fun nestedPictureAndPathKeysAreRefused() {
        val nested = listOf(
            """[{"id":"shape.fill","params":{"style":{"fill":[{"Picture":"AAAA"}]}}}]""" to "shape.fill Picture",
            """[{"id":"design.background","params":{"gradient":{"stops":[[0,{"path":"/etc/hosts"}]]}}}]""" to "design.background path",
        )
        for ((text, named) in nested) {
            val no = refusal(text)
            assertEquals(text, "not_allowed", no.code)
            assertEquals("$named isn't available here. Use the editing commands from tools.", no.message)
        }
        assertEquals("PATH", SlidesAsk.refusedKey(JSONObject("""{"a":[{"b":1}],"z":{"PATH":1}}""")))
        assertNull(SlidesAsk.refusedKey(JSONObject("""{"gradient":{"stops":[[0,"bg1"],[1,{"scheme":"accent2"}]]}}""")))
        assertTrue(SlidesAsk.commands("""[{"id":"design.background","params":{"gradient":{"stops":[[0,"bg1"],[1,"accent1"]]}}}]""") is SlidesAsk.Parsed.Ok)
    }

    /** Re-review 2: tools caps params of any shape with fit, an object included. */
    @Test fun toolsCapsObjectParams() {
        val commands = JSONArray().put(JSONObject().put("id", "shape.big").put("label", "Big").put("enabled", true)
            .put("params", JSONObject().put("help", "p".repeat(600))))
        val params = JSONObject(SlidesAsk.tools(commands, null)).getJSONArray("commands").getJSONObject(0).get("params")
        assertTrue("the object's JSON, cut, as a string: $params", params is String && params.isNotEmpty() && params.length <= 501)
    }

    /** Re-review 3: a malformed id or box is bounded in a full object and in a summary. */
    @Test fun idAndBoxAreCut() {
        val odd = shape(0, mapOf("id" to "9".repeat(500), "box" to JSONArray(List(1000) { it.toDouble() })))
        for (value in listOf(SlidesAsk.objectRead(odd), SlidesAsk.summary(odd))) {
            assertTrue(value.toString(), SlidesAsk.text(value.get("id")).length <= 53)
            assertTrue(SlidesAsk.text(value.get("box")).length <= 203)
        }
        assertEquals("a real box is kept", "[0,0,10,10]", SlidesAsk.text(SlidesAsk.objectRead(shape(4)).get("box")))
        assertEquals(4, SlidesAsk.summary(shape(4)).getInt("id"))
    }

    /** Re-review 4: every object listed but some summarized says so, not "the rest didn't fit". */
    @Test fun allListedButSummarizedSaysSo() {
        val row = JSONArray(List(20) { "c".repeat(300) })
        fun big() = mapOf(
            "text" to "t".repeat(3000), "altText" to "a".repeat(1000), "fill" to "f".repeat(2000), "media" to "m".repeat(2000),
            "table" to JSONObject().put("cells", JSONArray(List(50) { row })),
            "chart" to JSONObject().put("categories", JSONArray(List(50) { "k".repeat(150) + "$it" })),
        )
        val read = SlidesAsk.slideRead(JSONObject().put("index", 0).put("shapes", JSONArray(listOf(shape(1, big()), shape(2, big()), shape(3, big())))))
        assertTrue(read.length <= SlidesAsk.READ_CAP)
        val parsed = JSONObject(read)
        val objects = parsed.getJSONArray("objects")
        assertEquals(listOf(false, true, true), List(objects.length()) { objects.getJSONObject(it).optBoolean("cut") })
        assertEquals("Showing all 3 objects; 2 of them show only id, name, kind and box (\"cut\": true).", parsed.getString("note"))
    }

    /** The JSON the model reads is the iOS encoder's: sorted keys, `/` and non-ASCII as written, whole numbers without `.0`. */
    @Test fun theJsonMatchesTheIosEncoder() {
        val value = JSONObject().put("z", 1).put("a", "a/b…é\n\"").put("m", JSONArray(listOf(4.0, 1.5, true))).put("n", JSONObject.NULL)
        assertEquals("{\"a\":\"a/b…é\\n\\\"\",\"m\":[4,1.5,true],\"n\":null,\"z\":1}", SlidesAsk.text(value))
        assertNotNull(SlidesAsk.Refusal("c", "m").json.let(::JSONObject))
    }

    // Fix round 1 (Android review).

    private fun one(value: Any) = JSONArray().put(value)

    /** Review I1: the writer, case by case, as exact strings; and every output parses back to itself. */
    @Test fun theWriterCaseByCase() {
        val cases = listOf(
            one("\\\"") to """["\\\""]""",
            one("\b\t\n\u000C\r") to """["\b\t\n\f\r"]""",
            one("\u0000\u0001\u000B\u000E\u001F") to """["\u0000\u0001\u000b\u000e\u001f"]""",
            one("\u007F/\u2028\u2029é…") to "[\"\u007F/\u2028\u2029é…\"]",
            one("😀") to "[\"😀\"]",
            JSONObject("""{"b":{"z":1,"a":2},"a":[{"y":1,"x":2}]}""") to """{"a":[{"x":2,"y":1}],"b":{"a":2,"z":1}}""",
            JSONObject().put("Z", 1).put("a", 2).put("_", 3).put("é", 4) to """{"Z":1,"_":3,"a":2,"é":4}""",
            JSONArray(listOf(-1, -0.5, 0.1, 123_456_789_012L, 1e14, 4.0, 0.0, 1.25, -123.456)) to "[-1,-0.5,0.1,123456789012,100000000000000,4,0,1.25,-123.456]",
            // Swift's JSONEncoder output for these doubles, run on this Mac (task-8-report "Fix round 2").
            JSONArray(listOf(1e15, 9_007_199_254_740_992.0, 1e16, 18_014_398_509_481_984.0, 1e17, 1.5e20, 1e22, 1e-4, 5e-5)) to
                "[1000000000000000,9007199254740992,1e+16,1.8014398509481984e+16,1e+17,1.5e+20,1e+22,0.0001,5e-05]",
            JSONArray(listOf(0.00012, 1e-7, 123_456_789_012.0, 9.223372036854776e18, 0.00030000000000000003, 36_028_797_018_963_968.0, 2e16)) to
                "[0.00012,1e-07,123456789012,9.223372036854776e+18,0.00030000000000000003,3.602879701896397e+16,2e+16]",
            JSONArray(listOf(9.1e15, 9_999_999_999_999_998.0, 9.9e-5, 0.000099999, 1.5e-4, -1e16, -9e15, 123.456e10)) to
                "[9.1e+15,9.999999999999998e+15,9.9e-05,9.9999e-05,0.00015,-1e+16,-9000000000000000,1234560000000]",
            JSONArray(listOf(1.7976931348623157e308, Double.MIN_VALUE, Long.MAX_VALUE)) to "[1.7976931348623157e+308,5e-324,9.223372036854776e+18]",
        )
        for ((value, expected) in cases) {
            val written = SlidesAsk.text(value)
            assertEquals(expected, written)
            val again = if (value is JSONObject) JSONObject(written) else JSONArray(written)
            assertEquals("org.json reads it back: $expected", expected, SlidesAsk.text(again))
            assertEquals("the strict parser reads it back: $expected", expected, SlidesAsk.text(SlidesAsk.parse(written)))
        }
        assertEquals("Swift writes -0.0 as -0", "[-0]", SlidesAsk.text(one(-0.0)))
        assertEquals("JSONSerialization reads -0 as the integer 0", "[0]", SlidesAsk.text(SlidesAsk.parse("[-0]")))
        assertEquals("[-0]", SlidesAsk.text(SlidesAsk.parse("[-0.0]")))
        assertEquals("[-0]", SlidesAsk.text(SlidesAsk.parse("[-0e0]")))
        assertEquals("a lone surrogate (never in a Swift string) is escaped", """["a\ud800b\udc00"]""", SlidesAsk.text(one("a\uD800b\uDC00")))
        assertEquals("NaN fails the value, as iOS's encoder throws", "{}", SlidesAsk.text(JSONObject().put("x", NotANumber)))
        assertEquals("{}", SlidesAsk.text(one(Infinite)))
        var deep = JSONArray()
        repeat(599) { deep = JSONArray().put(deep) }
        assertEquals("nesting past 512 is written as null", "[".repeat(512) + "null" + "]".repeat(512), SlidesAsk.text(deep))
    }

    /** Review M2: `commands` reads text strictly on device too, refusing what iOS JSONSerialization refuses. */
    @Test fun commandsTextIsReadStrictly() {
        for (text in listOf(
            """[{"id":"slide.new"}] junk""", """[{'id':'slide.new'}]""", """[{id:"slide.new"}]""", """[{"id":"slide.new"},]""",
            """[{"id":"shape.move","params":{"x":NaN}}]""", """[{"id":"shape.move","params":{"x":1e400}}]""",
            """[{"id":"slide.new"}] // note""", """[{"id":"shape.move","params":{"x":01}}]""", "[{\"id\":\"slide\tnew\"}]",
            """[{"id":"slide.new","params":{"a":"\x"}}]""", """[{"id":"slide.new","params":{"a":"\u12"}}]""", "",
        )) assertEquals(text, "invalid", refusal(text).code)
        val ok = SlidesAsk.commands("""  [ {"id" : "slide.new" , "params" : {"a":[1,-2.5e1,true,false,null,"\u00e9\/"]}} ]  """)
        assertEquals("[1,-25,true,false,null,\"é/\"]", SlidesAsk.text((ok as SlidesAsk.Parsed.Ok).value.getJSONObject(0).getJSONObject("params").get("a")))
        assertNull(SlidesAsk.parse("1 2"))
        // Fix round 2, as JSONSerialization on this Mac: \u wants four ASCII hex digits, surrogates come in escaped pairs.
        for (text in listOf("[\"\\u\uFF10\uFF10\uFF14\uFF11\"]", """["\u+041"]""", """["\ud800"]""", """["a\udc00b"]""",
            """["\ud83dx"]""", """["\ud83d\u0041"]""", "[\"\uD800\"]", "[\"\uDC00\"]")) assertNull(text, SlidesAsk.parse(text))
        assertEquals("😀", (SlidesAsk.parse("""["\ud83d\ude00"]""") as JSONArray).getString(0))
        assertEquals("😀", (SlidesAsk.parse("[\"😀\"]") as JSONArray).getString(0))
        assertEquals("an escaped full-width digit is a character, not a digit", "\uFF11", (SlidesAsk.parse("""["\uFF11"]""") as JSONArray).getString(0))
        assertEquals("a fragment is JSON, as with fragmentsAllowed", "x", SlidesAsk.parse("\"x\""))
        assertEquals(JSONObject.NULL, SlidesAsk.parse("null"))
    }

    /** Review M1: params nested past 512 are invalid, as text or as values; refusedKey stops there too. */
    @Test fun deepParamsAreRefused() {
        val text = """[{"id":"shape.move","params":{"a":""" + "[".repeat(600) + "]".repeat(600) + "}}]"
        assertEquals("invalid", refusal(text).code)
        var deep = JSONArray()
        repeat(600) { deep = JSONArray().put(deep) }
        assertEquals("invalid", refusal(one(JSONObject().put("id", "shape.move").put("params", JSONObject().put("a", deep)))).code)
        var fine = JSONArray()
        repeat(100) { fine = JSONArray().put(fine) }
        assertTrue(SlidesAsk.commands(one(JSONObject().put("id", "shape.move").put("params", JSONObject().put("a", fine)))) is SlidesAsk.Parsed.Ok)
        var chain = JSONObject().put("path", 1)
        repeat(10) { chain = JSONObject().put("k", chain) }
        assertEquals("path", SlidesAsk.refusedKey(chain))
        repeat(600) { chain = JSONObject().put("k", chain) }
        assertNull(SlidesAsk.refusedKey(chain))
    }

    /** Review M3: trims use Swift's sets (`.whitespaces`, `.whitespacesAndNewlines`, `isNewline`), not Kotlin's `trim()`. */
    @Test fun trimsMatchSwiftsWhitespace() {
        assertTrue("iOS doesn't trim U+001F", SlidesAsk.allowed("\u001Fedit.undo"))
        assertFalse(SlidesAsk.allowed("\u00A0edit.undo\u2028"))
        assertFalse(SlidesAsk.allowed("\u3000EDIT.UNDO\r\n"))
        assertEquals("\u001F", (SlidesAsk.image(JSONObject().put("prompt", "\u001F")) as SlidesAsk.Parsed.Ok).value.prompt)
        assertTrue(SlidesAsk.image(JSONObject().put("prompt", "\u2028 \u00A0\n")) is SlidesAsk.Parsed.No)
        assertEquals(3, SlidesAsk.number("\u00A03\t"))
        assertNull("`.whitespaces` keeps a newline, so Double(\"\\n3\") is nil", SlidesAsk.number("\n3"))
        assertEquals("a b c d e", SlidesAsk.excerpt("a\r\nb\u2028c\u0085d\u000Be\u2029"))
        assertEquals("x y", SlidesAsk.excerpt("\u00A0x\n\ny\t"))
        val commands = JSONArray().put(JSONObject().put("id", "slide.new").put("label", "New Slide").put("params", "{}").put("enabled", true))
        assertEquals(listOf("slide.new"), ids(JSONObject(SlidesAsk.tools(commands, "\tslide\u00A0")).getJSONArray("commands")))
    }

    /** Review M4 and M9: number boundaries, read as Swift's Double(String) reads text (hex included). */
    @Test fun numberBoundaries() {
        assertEquals(999_999_999, SlidesAsk.number(999_999_999))
        assertEquals(-999_999_999, SlidesAsk.number("-999999999"))
        assertNull(SlidesAsk.number(-1e9))
        assertNull(SlidesAsk.number(1_000_000_000L))
        assertEquals(3, SlidesAsk.number("+3"))
        assertNull(SlidesAsk.number(".5"))
        assertEquals(1000, SlidesAsk.number("1e3"))
        assertEquals(3, SlidesAsk.number("3."))
        assertEquals(8, SlidesAsk.number("0x1p3"))
        assertEquals(16, SlidesAsk.number("0x10"))
        assertEquals(-1, SlidesAsk.number("-0x.8p1"))
        for (text in listOf("NaN", "Infinity", "inf", "3d", "3f", "", "1_000", "0x", "3 4")) assertNull(text, SlidesAsk.number(text))
    }

    /** Review M9: refusedKey's order (sorted keys, the key before its value), tools' label filter, kinds and params types. */
    @Test fun refusedKeyOrderLabelFilterKindsAndParams() {
        fun key(json: String) = SlidesAsk.refusedKey(JSONObject(json))
        assertEquals("upper case sorts first", "Picture", key("""{"path":1,"Picture":2}"""))
        assertEquals("an earlier key's value is searched first", "path", key("""{"a":{"path":1},"picture":2}"""))
        assertEquals("a key before its value", "path", key("""{"path":{"picture":1}}"""))
        assertEquals("PATH", key("""{"b":[{"x":{"PATH":1}}],"c":{"picture":1}}"""))
        val commands = JSONArray()
            .put(JSONObject().put("id", "shape.fill").put("label", "Fill Colour").put("params", "{}").put("enabled", true))
            .put(JSONObject().put("id", "slide.new").put("label", "New Slide").put("params", "{}").put("enabled", true))
        assertEquals("the label matches too", listOf("shape.fill"), ids(JSONObject(SlidesAsk.tools(commands, "colour")).getJSONArray("commands")))
        assertTrue(SlidesAsk.commands("""[{"kind":"command","id":"slide.new"}]""") is SlidesAsk.Parsed.Ok)
        assertTrue("a kind that isn't text counts as a command, as on iOS", SlidesAsk.commands("""[{"kind":5,"id":"slide.new"}]""") is SlidesAsk.Parsed.Ok)
        for (params in listOf("\"x\"", "3", "true", "[]")) {
            assertEquals(params, "invalid", refusal("""[{"id":"slide.new","params":$params}]""").code)
        }
        assertEquals("invalid", refusal("""[{"id":"","params":{}}]""").code)
        assertEquals("invalid", refusal("""[{"id":7}]""").code)
    }

    /** Review M9: the shared file's top-level keys and each tool spec's keys. */
    @Test fun theSharedFileHasNoOtherTexts() {
        assertEquals(setOf("askSystemPrompt", "askTool", "imageTool", "askFirstMessage", "notes", "refusals"), keys(fixture))
        for (key in listOf("askTool", "imageTool")) {
            val spec = fixture.getJSONObject(key)
            assertEquals(key, setOf("name", "description", "parameters", "required"), keys(spec))
            val params = spec.getJSONArray("parameters")
            for (i in 0 until params.length()) {
                val p = keys(params.getJSONObject(i))
                assertTrue("$key: $p", p.containsAll(setOf("name", "type", "description")) && (p - setOf("name", "type", "description", "enum")).isEmpty())
            }
        }
    }

    private object Infinite : Number() {
        override fun toByte() = 0.toByte()
        override fun toDouble() = Double.POSITIVE_INFINITY
        override fun toFloat() = Float.POSITIVE_INFINITY
        override fun toInt() = 0
        override fun toLong() = 0L
        override fun toShort() = 0.toShort()
    }

    /** A number type org.json lets in but JSON can't carry. */
    private object NotANumber : Number() {
        override fun toByte() = 0.toByte()
        override fun toDouble() = Double.NaN
        override fun toFloat() = Float.NaN
        override fun toInt() = 0
        override fun toLong() = 0L
        override fun toShort() = 0.toShort()
    }
}
