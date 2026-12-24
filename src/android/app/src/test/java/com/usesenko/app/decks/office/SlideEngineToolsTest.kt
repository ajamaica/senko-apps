package com.usesenko.app.decks.office

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The pure parts of Find and Replace, the Icons and Variants galleries, Reuse Slides, Photo Album, Compare, guides and disabled reasons. */
class SlideEngineToolsTest {
    // Icon paths

    @Test fun anIconPathParsesItsFiveCommands() {
        val path = SlideIconPath.parse("M4 12 L20 12 Q12 2 4 12 C1 2 3 4 5 6 Z", 1.5f)!!
        assertEquals(listOf(
            SlideIconPath.Move(4f, 12f), SlideIconPath.Line(20f, 12f), SlideIconPath.Quad(12f, 2f, 4f, 12f),
            SlideIconPath.Cubic(1f, 2f, 3f, 4f, 5f, 6f), SlideIconPath.Close,
        ), path.segments)
        assertEquals(1.5f, path.stroke)
    }

    @Test fun anIconPathReadsTightAndRepeatedNumbers() {
        val path = SlideIconPath.parse("M3,4L5,6 7,8M-1.5.5 2e1 3")!!
        assertEquals(listOf(
            SlideIconPath.Move(3f, 4f), SlideIconPath.Line(5f, 6f), SlideIconPath.Line(7f, 8f),
            SlideIconPath.Move(-1.5f, 0.5f), SlideIconPath.Line(20f, 3f),
        ), path.segments)
        assertEquals(2f, path.stroke)
    }

    @Test fun whatIsNotAnIconPathIsRefused() {
        for (bad in listOf("", "L1 2", "M1 2", "M1 2 L3", "m1 2 l3 4", "M1 2 H5", "M1 2 A1 1 0 0 0 3 4", "M1 2 Q3 4 5", "M L1 2", "hello")) {
            assertNull(bad, SlideIconPath.parse(bad))
        }
        assertEquals(2f, SlideIconPath.parse("M0 0 L1 1", 40f)!!.stroke)
        assertEquals(2f, SlideIconPath.parse("M0 0 L1 1", 0f)!!.stroke)
    }

    // Galleries

    private fun icon(name: String, label: String, category: String, path: String = "M2 2 L22 22") =
        JSONObject().put("name", name).put("label", label).put("category", category).put("stroke", 2).put("path", path)

    @Test fun iconTilesKeepTheEnginesOrderUnderTheirCategories() {
        val icons = JSONArray().put(icon("arrowUp", "Arrow up", "Arrows")).put(icon("heart", "Heart", "Signs")).put(icon("arrowDown", "Arrow down", "Arrows"))
            .put(icon("broken", "Broken", "Signs", "nothing")).put(JSONObject().put("label", "No name"))
        val tiles = SlideGallery.iconTiles(icons)
        assertEquals(listOf("arrowUp", "heart", "arrowDown"), tiles.map { it.key })
        assertEquals(listOf("Arrows", "Signs", "Arrows"), tiles.map { it.section })
        assertEquals(mapOf("name" to "heart"), tiles[1].params)
        assertNotNull(tiles[0].icon)
        assertTrue(tiles.all { it.drawn })
        assertEquals(listOf("heart"), SlideGallery.iconTiles(icons, search = " HEAR ").map { it.key })
        assertEquals(listOf("arrowUp", "arrowDown"), SlideGallery.iconTiles(icons, search = "arrows").map { it.key })
        assertTrue(SlideGallery.iconTiles(icons, search = "zzz").isEmpty())
        assertTrue(SlideGallery.iconTiles(null).isEmpty())
        assertTrue(SlideGallery.tiles(SlideGallery.ICONS, JSONObject().put("galleries", JSONObject().put("icons", icons))).isEmpty())
    }

    @Test fun variantTilesSendTheirIndexAsANumber() {
        val catalog = JSONObject().put("galleries", JSONObject().put("variants", JSONArray()
            .put(JSONObject().put("name", 0).put("label", "Variant 1").put("colors", JSONArray(listOf("#112233", "#445566"))))
            .put(JSONObject().put("name", 1).put("label", "Variant 2").put("colors", JSONArray(listOf("#AABBCC"))).put("current", true))
            .put(JSONObject().put("name", "2").put("label", "A string is not an index"))
            .put(JSONObject().put("name", 1.5).put("label", "Nor is a fraction"))))
        val tiles = SlideGallery.tiles(SlideGallery.VARIANTS, catalog)
        assertEquals(listOf("0", "1"), tiles.map { it.key })
        assertEquals(listOf("Variant 1", "Variant 2"), tiles.map { it.label })
        assertEquals(mapOf<String, Any>("index" to 1L), tiles[1].params)
        assertEquals("""{"index":1}""", JSONObject(tiles[1].params).toString())
        assertEquals(listOf(false, true), tiles.map { it.current })
        assertTrue(tiles.all { it.strip && it.drawn })
        assertEquals("design.variant", SlideGallery.VARIANTS.command)
        assertEquals("insert.icon", SlideGallery.ICONS.command)
    }

    // Find and Replace

    private fun found(slide: Int, before: String, match: String, after: String, notes: Boolean = false, shape: Any = 7, cell: Any = JSONObject.NULL) =
        JSONObject().put("slide", slide).put("number", slide + 1).put("shape", shape).put("cell", cell).put("para", 1).put("start", 4).put("end", 4 + match.length)
            .put("notes", notes).put("before", before).put("match", match).put("after", after)

    @Test fun findReadsItsMatchesAndBuildsOneLine() {
        val matches = SlideFind.matches(JSONArray().put(found(0, "The ", "quick", " fox")).put(found(2, "عنوان ", "quick", "\nnext", notes = true)).put("junk").put(JSONObject()))
        assertEquals(2, matches.size)
        assertEquals(listOf(1, 3), matches.map { it.number })
        assertEquals(listOf(false, true), matches.map { it.notes })
        val line = SlideFind.line(matches[0])
        assertEquals("The quick fox", line.text)
        assertEquals("quick", line.text.substring(line.start, line.end))
        val second = SlideFind.line(matches[1])
        assertEquals("عنوان quick next", second.text)
        assertEquals("quick", second.text.substring(second.start, second.end))
        assertTrue(SlideFind.matches(JSONObject()).isEmpty())
        assertTrue(SlideFind.matches(null).isEmpty())
    }

    @Test fun replaceTakesTheCurrentMatchOrTheFirst() {
        val matches = SlideFind.matches(JSONArray().put(found(0, "", "a", "")).put(found(1, "", "a", "", cell = JSONArray(listOf(1, 2)))))
        assertEquals(matches[0], SlideFind.target(matches, null))
        assertEquals(matches[1], SlideFind.target(matches, matches[1].place))
        assertEquals(matches[0], SlideFind.target(matches, "gone"))
        assertNull(SlideFind.target(emptyList(), null))
        val one = SlideFind.replace("a", "", matchCase = true, wholeWords = false, only = matches[1])
        assertEquals("a", one.getString("text"))
        assertEquals("", one.getString("with"))
        assertTrue(one.getBoolean("matchCase"))
        assertFalse(one.getBoolean("wholeWords"))
        val at = one.getJSONObject("at")
        assertEquals(setOf("slide", "shape", "cell", "para", "start", "end"), at.keys().asSequence().toSet())
        assertEquals(1, at.getInt("slide"))
        assertEquals(7, at.getInt("shape"))
        assertEquals("[1,2]", at.getJSONArray("cell").toString())
        assertTrue(SlideFind.replace("a", "b", false, false, matches[0]).getJSONObject("at").isNull("cell"))
        assertFalse(SlideFind.replace("a", "b", false, false, null).has("at"))
        val query = SlideFind.query("a", false, true)
        assertEquals(setOf("text", "matchCase", "wholeWords"), query.keys().asSequence().toSet())
        assertTrue(query.getBoolean("wholeWords"))
    }

    // Photo Album

    @Test fun albumPhotosAreScaledToTheLongSide() {
        assertEquals(1600 to 1200, SlideAlbum.scaled(4000, 3000))
        assertEquals(900 to 1600, SlideAlbum.scaled(1800, 3200))
        assertEquals(800 to 600, SlideAlbum.scaled(800, 600))
        assertEquals(1600 to 1, SlideAlbum.scaled(32000, 4))
        assertEquals(1, SlideAlbum.sampleSize(1600, 1200))
        assertEquals(2, SlideAlbum.sampleSize(4000, 3000))
        assertEquals(4, SlideAlbum.sampleSize(6400, 100))
    }

    @Test fun anAlbumStopsAtItsLimits() {
        assertEquals(24, SlideAlbum.MAX_PHOTOS)
        assertEquals(24, SlideAlbum.taken(List(40) { 1000 }))
        val mb = 1024 * 1024
        // The photo that reaches 10 MB is the last one in.
        assertEquals(3, SlideAlbum.taken(listOf(4 * mb, 4 * mb, 4 * mb, 1, 1)))
        assertEquals(2, SlideAlbum.taken(listOf(5 * mb, 5 * mb, 1)))
        assertEquals(0, SlideAlbum.taken(emptyList()))
    }

    @Test fun albumParamsSendNoFrameWithFitToSlide() {
        val photos = listOf(SlideAlbum.Photo("a.jpg", byteArrayOf(1, 2)), SlideAlbum.Photo("b.jpg", byteArrayOf(3)))
        val fit = SlideAlbum.params(photos, SlideAlbum.Layout.FIT, SlideAlbum.Frame.ROUNDED, captions = true, grayscale = false) { "x${it.size}" }
        assertEquals("fit", fit.getString("layout"))
        assertEquals("none", fit.getString("frame"))
        assertTrue(fit.getBoolean("captions"))
        assertFalse(fit.getBoolean("grayscale"))
        val pictures = fit.getJSONArray("pictures")
        assertEquals(listOf("a.jpg" to "x2", "b.jpg" to "x1"), List(pictures.length()) { pictures.getJSONObject(it).let { p -> p.getString("name") to p.getString("data") } })
        val two = SlideAlbum.params(photos, SlideAlbum.Layout.TWO_TITLE, SlideAlbum.Frame.SIMPLE, false, true) { "" }
        assertEquals("2title", two.getString("layout"))
        assertEquals("simple", two.getString("frame"))
        assertEquals(listOf("fit", "1", "2", "4", "1title", "2title", "4title"), SlideAlbum.Layout.entries.map { it.token })
        assertEquals(listOf("none", "rect", "rounded", "simple"), SlideAlbum.Frame.entries.map { it.token })
        assertEquals("IMG_1.jpg", SlideAlbum.name("IMG_1.heic", 0))
        assertEquals("Photo 3.jpg", SlideAlbum.name(null, 2))
    }

    // Reuse Slides, Compare, the picker

    @Test fun reuseListsTheFilesSlidesAndSendsTheTickedOnesInOrder() {
        val answer = JSONObject().put("name", "a.pptx").put("slides", JSONArray()
            .put(JSONObject().put("index", 0).put("title", "Intro").put("hidden", false))
            .put(JSONObject().put("index", 1).put("title", "").put("hidden", true)).put("junk"))
        val slides = SlideReuse.slides(answer)
        assertEquals(listOf(SlideReuse.Slide(0, "Intro", false), SlideReuse.Slide(1, "", true)), slides)
        assertEquals(listOf("1. Intro", "2."), slides.map(SlideReuse::row))
        val params = SlideReuse.params(setOf(5, 0, 2), true)
        assertEquals("[0,2,5]", params.getJSONArray("slides").toString())
        assertTrue(params.getBoolean("keepFormatting"))
        assertTrue(SlideReuse.fits(10L * 1024 * 1024))
        assertFalse(SlideReuse.fits(10L * 1024 * 1024 + 1))
        assertTrue(SlideReuse.slides(null).isEmpty())
    }

    @Test fun compareReadsItsChanges() {
        val answer = JSONObject().put("changes", JSONArray()
            .put(JSONObject().put("kind", "inserted").put("slide", 1).put("number", 2).put("details", JSONArray(listOf("a", "b", "c", "d"))))
            .put(JSONObject().put("kind", "deleted").put("slide", 3).put("number", 4).put("revised", JSONObject.NULL))
            .put(JSONObject().put("kind", "changed").put("slide", 0).put("number", 1).put("details", JSONArray(listOf("Title 1: text")))))
        val changes = SlideCompare.changes(answer)
        assertEquals(listOf(SlideCompare.Kind.INSERTED, SlideCompare.Kind.DELETED, SlideCompare.Kind.CHANGED), changes.map { it.kind })
        assertEquals(listOf(0, 1, 2), changes.map { it.index })
        assertEquals(listOf(2, 4, 1), changes.map { it.number })
        assertEquals(listOf("a", "b", "c"), changes[0].details)
        assertTrue(SlideCompare.changes(JSONObject()).isEmpty())
        assertTrue(SlideCompare.changes(null).isEmpty())
        assertEquals("""{"index":2}""", SlideCompare.one(2).toString())
        assertEquals("""{"all":true}""", SlideCompare.all().toString())
    }

    @Test fun thePickerOffersPresentationsForThePresentationTools() {
        for (id in listOf(SlidePresentationFiles.REUSE, "review.compare", "design.browseTheme")) {
            assertEquals(SlidePresentationFiles.PRESENTATIONS, SlidePresentationFiles.types(id).toList())
        }
        assertEquals(listOf("*/*"), SlidePresentationFiles.types("insert.picture").toList())
    }

    // Guides and disabled reasons

    @Test fun theDecksGuidesAreRead() {
        val document = JSONObject().put("guides", JSONArray()
            .put(JSONObject().put("vertical", true).put("pos", 480.0)).put(JSONObject().put("vertical", false).put("pos", 270))
            .put(JSONObject().put("vertical", true)).put("junk"))
        assertEquals(listOf(SlideCanvas.Guide(true, 480.0), SlideCanvas.Guide(false, 270.0)), SlideCanvas.guides(document))
        assertTrue(SlideCanvas.guides(JSONObject()).isEmpty())
        assertTrue(SlideCanvas.guides(null).isEmpty())
    }

    @Test fun theKnownDisabledReasonsAreTranslatedAndTheRestStay() {
        val words = SlideDisabledReasons.ids.values.associateWith { "word $it" }
        assertEquals(4, SlideDisabledReasons.ids.size)
        assertEquals(4, words.size)
        for ((english, id) in SlideDisabledReasons.ids) assertEquals("word $id", SlideDisabledReasons.shown(english) { words.getValue(it) })
        assertEquals("Select a shape.", SlideDisabledReasons.shown("Select a shape.") { error("not looked up") })
        assertEquals("", SlideDisabledReasons.shown("") { error("not looked up") })
        val commands = JSONArray()
            .put(JSONObject().put("id", "master.insertPlaceholder").put("enabled", false).put("disabled_reason", "Open one of the master's layouts to add a placeholder."))
            .put(JSONObject().put("id", "guide.add").put("enabled", true))
        assertEquals("Open one of the master's layouts to add a placeholder.", SlideDisabledReasons.of("master.insertPlaceholder", commands))
        assertEquals("", SlideDisabledReasons.of("guide.add", commands))
        assertEquals("", SlideDisabledReasons.of("missing", commands))
    }

    @Test fun anEntriesToolListsEveryCommandsEntriesInCatalogOrder() {
        val catalog = JSONObject().put("controls", JSONArray()
            .put(JSONObject().put("id", "guide.add").put("group", "View").put("label", "Add Vertical Guide"))
            .put(JSONObject().put("id", "view.zoom").put("group", "View").put("label", "Zoom"))
            .put(JSONObject().put("id", "guide.move").put("group", "View").put("label", "Move Guide"))
            .put(JSONObject().put("id", "guide.add").put("group", "View").put("label", "Add Horizontal Guide")))
        val entries = SlideMoreTools.entriesFor(listOf("guide.move", "guide.add", "guide.delete"), catalog)
        assertEquals(listOf(0, 2, 3), entries.map { it.index })
        assertEquals(listOf("guide.add", "guide.move", "guide.add"), entries.map { it.command })
    }
}
