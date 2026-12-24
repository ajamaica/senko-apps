package com.usesenko.app.decks.office

import com.usesenko.app.R
import androidx.compose.ui.graphics.vector.PathParser
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Galleries and swatches; the same rows as iOS SlideGalleryTests. */
class SlideGalleryTest {
    private val catalog = JSONObject("""
    {"galleries": {
     "shapes": [{"name":"rect","label":"Rectangle","category":"Rectangles"},
                {"name":"mysteryShape","label":"Mystery Shape","category":"Flowchart"},
                {"name":"wave","label":"","category":"Stars and Banners"},
                {"name":"","label":"broken"}],
     "layouts": [{"name":"Title Slide","label":"Office Theme · Title Slide","id":1},
                 {"name":"Title and Content","label":"Office Theme · Title and Content","id":2},
                 {"name":"Vertical Title and Text","label":"Office Theme · Vertical Title and Text","id":"lay9"}],
     "themes": [{"name":"Office","major":"Aptos Display","minor":"Aptos","colors":["#0E2841","#E8E8E8","#156082","#E97132","#196B24","#0F9ED5"]},
                {"name":"Bare","major":"","minor":"","colors":[]}],
     "colorSchemes": ["Office","Grayscale","Ocean","Mystery"],
     "fontSchemes": [{"name":"Office","major":"Aptos Display","minor":"Aptos"}],
     "transitions": [{"id":"fade","label":"Fade","category":"Subtle","duration":700,"options":["smoothly","throughBlack"]}],
     "animations": [{"id":"fade","label":"Fade","class":"entr","options":[]},
                    {"id":"fadeOut","label":"Fade","class":"exit","options":[]},
                    {"id":"mystery","label":"","class":"mediacall","options":[]}],
     "tableStyles": [{"name":"{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}","label":"Medium Style 2 - Accent 1"}]
    }}
    """)

    /** Walks up from the working directory to the directory holding src/shared/core/decks/engine/controls.json. */
    private fun controlsFile(): File {
        val relative = "src/shared/core/decks/engine/controls.json"
        var dir: File? = File("").absoluteFile
        while (dir != null) {
            val candidate = File(dir, relative)
            if (candidate.isFile) return candidate
            dir = dir.parentFile
        }
        throw AssertionError("$relative not found in any parent of ${File("").absolutePath}")
    }

    private val controls by lazy { JSONObject(controlsFile().readText()).getJSONArray("controls") }

    private fun galleryOf(key: String, entries: String) = JSONObject("""{"galleries":{"$key":$entries}}""")

    @Test fun shapesDrawCommonPresetsAndLabelTheRest() {
        val tiles = SlideGallery.tiles(SlideGallery.SHAPES, catalog)
        assertEquals(listOf("rect", "mysteryShape", "wave"), tiles.map { it.key })
        assertEquals("Rectangle", tiles[0].label)
        assertTrue(tiles[0].drawn)
        assertEquals("Rectangles", tiles[0].section)
        assertEquals(mapOf("preset" to "rect"), tiles[0].params)
        assertFalse(tiles[1].drawn)
        assertTrue("every engine preset draws its glyph (S4 critique #1)", tiles[2].drawn)
        assertEquals("wave", tiles[2].label)
    }

    /** Fix round 1 M3: the glyph generator reads the engine's pin, so a moved pin fails here until the glyphs are regenerated. */
    @Test fun theGlyphGeneratorPinsTheEnginesRev() {
        val rev = Regex("""deckcraft[-\w]* = \{ git = "[^"]+", rev = "([0-9a-f]{40})" \}""")
        val engine = rev.findAll(sharedFile("src/shared/core/decks/engine/Cargo.toml").readText()).map { it.groupValues[1] }.toSet()
        val generator = rev.findAll(sharedFile("scripts/office/slides_shape_glyphs/Cargo.toml").readText()).map { it.groupValues[1] }.toSet()
        assertEquals("one engine pin", 1, engine.size)
        assertEquals("regenerate the glyphs at the engine's pin (scripts/office/slides_shape_glyphs/README.md)", engine, generator)
        val comment = JSONObject(sharedFile("src/shared/decks/ui/shape-glyphs.json").readText()).getString("_comment")
        assertTrue("the generated table names the pin", comment.contains("deckcraft ${engine.single().take(7)}"))
    }

    /** S4 critique #3: the ribbon popup fits the room beside its tool, so the panel hangs from the tool, not the window's top. */
    @Test fun galleryPopupFitsBesideItsTool() {
        // The shot's tablet (emulator-5590 at 2560 x 1600, 320 dpi): the popup window is 724 dp tall, the Transition tool 140..196.
        assertEquals("480 fits under the tool", 480f, galleryPopupHeight(724f, 140f, 196f), 0.001f)
        assertEquals("a short window: what fits below", 500f - 196f - 28f, galleryPopupHeight(500f, 140f, 196f), 0.001f)
        assertEquals("a tool low in the window: the room above", 480f - 28f, galleryPopupHeight(600f, 480f, 560f), 0.001f)
        assertEquals("never under a row and a half", 160f, galleryPopupHeight(200f, 40f, 90f), 0.001f)
        assertEquals("no window yet", 480f, galleryPopupHeight(0f, 0f, 0f), 0.001f)
    }

    /** Walks up from the working directory and returns [relative] under the repo root (shared files). */
    private fun sharedFile(relative: String): File {
        var dir: File? = File("").absoluteFile
        while (dir != null) {
            val candidate = File(dir, relative)
            if (candidate.isFile) return candidate
            dir = dir.parentFile
        }
        throw AssertionError("$relative not found")
    }

    /**
     * S4 critique #1: every preset the engine's Shapes gallery offers draws its own glyph (never the placeholder), the
     * generated table matches the shared one, and no two neighbours in a category draw the same outline. iOS twin:
     * testEveryEnginePresetDrawsItsOwnGlyph.
     */
    @Test fun everyEnginePresetDrawsItsOwnGlyph() {
        val glyphs = JSONObject(sharedFile("src/shared/decks/ui/shape-glyphs.json").readText()).getJSONArray("glyphs")
        val rows = (0 until glyphs.length()).map { glyphs.getJSONObject(it) }
        assertEquals("the pinned engine's 183 presets", 183, rows.size)
        assertEquals(rows.map { it.getString("name") }.toSet(), SLIDE_SHAPE_GLYPHS.keys)
        val labels = JSONObject(sharedFile("src/shared/decks/ui/command-names.json").readText()).getJSONObject("galleries").getJSONObject("shapes")
        assertEquals("one glyph per gallery label", labels.keys().asSequence().toSet(), rows.map { it.getString("label") }.toSet())
        val shapes = JSONArray()
        for (row in rows) shapes.put(JSONObject().put("name", row.getString("name")).put("label", row.getString("label")).put("category", row.getString("category")))
        val tiles = SlideGallery.tiles(SlideGallery.SHAPES, JSONObject().put("galleries", JSONObject().put("shapes", shapes)))
        assertEquals(183, tiles.size)
        for ((tile, row) in tiles.zip(rows)) {
            assertTrue("${tile.key} is a placeholder", tile.drawn)
            val glyph = SLIDE_SHAPE_GLYPHS.getValue(tile.key)
            assertEquals(tile.key, row.getString("fill"), glyph.fill)
            assertEquals(tile.key, row.getString("stroke"), glyph.stroke)
            assertEquals(tile.key, row.getBoolean("evenOdd"), glyph.evenOdd)
            val box = row.getJSONArray("box")
            assertEquals(tile.key, (0 until 4).map { box.getDouble(it).toFloat() }, glyph.box.toList())
            assertTrue(tile.key, PathParser().parsePathString(glyph.stroke).toNodes().isNotEmpty() || PathParser().parsePathString(glyph.fill).toNodes().isNotEmpty())
        }
        for ((a, b) in rows.zipWithNext()) {
            if (a.getString("category") != b.getString("category")) continue
            assertFalse("${a.getString("name")} and ${b.getString("name")} look alike", a.getString("fill") == b.getString("fill") && a.getString("stroke") == b.getString("stroke"))
        }
        assertFalse("an unknown preset stays a placeholder", "mysteryShape" in SlideGallery.DRAWN_SHAPES)
    }

    @Test fun layoutsSketchByName() {
        val tiles = SlideGallery.tiles(SlideGallery.NEW_SLIDE, catalog)
        assertEquals(listOf("1", "2", "lay9"), tiles.map { it.key })
        assertEquals(listOf(SlideGallery.Sketch.TITLE, SlideGallery.Sketch.TITLE_CONTENT, null), tiles.map { it.sketch })
        assertEquals(listOf(true, true, false), tiles.map { it.drawn })
        assertEquals(mapOf("layout" to 1L), tiles[0].params)
        assertEquals(mapOf("layout" to "lay9"), tiles[2].params)
        assertEquals(tiles, SlideGallery.tiles(SlideGallery.SLIDE_LAYOUT, catalog))
        assertEquals("slide.layout", SlideGallery.SLIDE_LAYOUT.command)
        assertEquals(SlideGallery.Sketch.COMPARISON, SlideGallery.layoutSketch("Comparison"))
        assertEquals(SlideGallery.Sketch.CAPTION, SlideGallery.layoutSketch("Content with Caption"))
    }

    @Test fun themesColorsFontsTransitionsAnimationsStyles() {
        val themes = SlideGallery.tiles(SlideGallery.THEMES, catalog)
        assertEquals(listOf(true, false), themes.map { it.drawn })
        assertEquals("Aptos Display", themes[0].font)
        val colors = SlideGallery.tiles(SlideGallery.COLORS, catalog)
        assertEquals(6, colors[0].colors.size)
        assertEquals(listOf("Office", "Grayscale", "Ocean", "Mystery"), colors.map { it.key })
        assertEquals(listOf(true, true, true, false), colors.map { it.drawn })
        assertEquals(mapOf("name" to "Grayscale"), colors[1].params)
        assertEquals(mapOf("name" to "Office"), SlideGallery.tiles(SlideGallery.FONTS, catalog)[0].params)
        assertEquals(mapOf("kind" to "fade"), SlideGallery.tiles(SlideGallery.TRANSITIONS, catalog)[0].params)
        val animations = SlideGallery.tiles(SlideGallery.ANIMATIONS, catalog)
        assertEquals(listOf("entrance.fade", "exit.fadeOut"), animations.map { it.key })
        assertEquals(mapOf("effect" to "fade", "class" to "entrance"), animations[0].params)
        val styles = SlideGallery.tiles(SlideGallery.TABLE_STYLES, catalog)
        assertFalse(styles[0].drawn)
        assertEquals("Medium Style 2 - Accent 1", styles[0].label)
    }

    @Test fun builtinSchemesDrawFromTheStaticTableWhenNoThemeMatches() {
        val expected = mapOf(
            "Grayscale" to "000000 FFFFFF 000000 F8F8F8 DDDDDD B2B2B2 969696 808080 5F5F5F 4D4D4D 5F5F5F 919191",
            "Ocean" to "000000 FFFFFF 13293D E8F1F2 006494 247BA0 1B98E0 6CC1E8 13293D 0B3954 1B98E0 6CC1E8",
            "Sunset" to "2B2118 FFFFFF 6F1A07 FFF3E6 FF9F1C FFBF69 CB997E E76F51 F4A261 2A9D8F E76F51 2A9D8F",
            "Forest" to "1B1B1B FFFFFF 283618 FEFAE0 606C38 DDA15E BC6C25 283618 8A9A5B 4F772D 606C38 BC6C25",
            "Berry" to "1F0A1D FFFFFF 4A1942 F7E8F3 893168 C6426E EB6A8F 4A1942 7D7ABC 56A3A6 893168 56A3A6",
        )
        val c = galleryOf("colorSchemes", """["Grayscale","Ocean","Sunset","Forest","Berry"]""")
        val tiles = SlideGallery.tiles(SlideGallery.COLORS, c)
        assertEquals(expected.keys.toList(), tiles.map { it.key })
        for (tile in tiles) {
            assertEquals(tile.key, expected.getValue(tile.key).split(" ").map { "#$it" }, tile.colors)
            assertTrue(tile.drawn)
        }
        // A same-named theme wins over the table.
        val withTheme = JSONObject("""{"galleries":{"colorSchemes":["ocean"],"themes":[{"name":"Ocean","colors":["#111111","#222222","#333333","#444444"]}]}}""")
        assertEquals(listOf("#111111", "#222222", "#333333", "#444444"), SlideGallery.tiles(SlideGallery.COLORS, withTheme)[0].colors)
    }

    @Test fun layoutIdsAreWholeNumbersOrStringsElseDropped() {
        val c = galleryOf(
            "layouts",
            """[{"name":"Blank","id":3},{"name":"Blank","id":1000000000000000},{"name":"Blank","id":-1000000000000000},{"name":"Blank","id":4.0},{"name":"Blank","id":2.5},{"name":"Blank","id":"s"},{"name":"Blank","id":""},
               {"name":"Blank","id":true},{"name":"Blank","id":null},{"name":"Blank"},{"name":"Blank","id":"7"}]""",
        )
        val tiles = SlideGallery.tiles(SlideGallery.NEW_SLIDE, c)
        assertEquals(listOf("3", "4", "s", "7"), tiles.map { it.key })
        assertEquals(mapOf("layout" to "s"), tiles[2].params)
    }

    @Test fun themeColoursKeepOnlyExactHexAndJunkDoesNotCount() {
        val c = galleryOf(
            "themes",
            """[{"name":"T","colors":["#0e2841","#E8E8E8","+12345","#12345","#1234567","156082",5,null,"#ABCDEG","#٠٠٠٠٠٠"]}]""",
        )
        val t = SlideGallery.tiles(SlideGallery.THEMES, c)[0]
        assertEquals(listOf("#0E2841", "#E8E8E8"), t.colors)
        assertFalse("two valid colours do not make a drawn swatch", t.drawn)
    }

    @Test fun nonStringFieldsAreNotCoerced() {
        val c = galleryOf("shapes", """[{"name":5},{"name":"rect","label":7,"category":false},{"name":true}]""")
        val tiles = SlideGallery.tiles(SlideGallery.SHAPES, c)
        assertEquals(listOf("rect"), tiles.map { it.key })
        assertEquals("rect", tiles[0].label)
        assertNull(tiles[0].section)
    }

    @Test fun animationClassesOnlyEntrEmphExitPath() {
        val c = galleryOf(
            "animations",
            """[{"id":"a","class":"entr"},{"id":"b","class":"emph"},{"id":"c","class":"exit"},{"id":"d","class":"path"},
               {"id":"e","class":"mediacall"},{"id":"f","class":""},{"id":"g"},{"id":"h","class":"bogus"}]""",
        )
        val tiles = SlideGallery.tiles(SlideGallery.ANIMATIONS, c)
        assertEquals(listOf("entrance.a", "emphasis.b", "exit.c", "motionPath.d"), tiles.map { it.key })
        assertEquals(mapOf("effect" to "d", "class" to "motionPath"), tiles[3].params)
    }

    @Test fun missingGalleriesAreEmpty() {
        for (gallery in SlideGallery.entries) {
            assertEquals(emptyList<SlideGallery.Tile>(), SlideGallery.tiles(gallery, null))
            assertEquals(emptyList<SlideGallery.Tile>(), SlideGallery.tiles(gallery, JSONObject("""{"galleries":{}}""")))
        }
    }

    @Test fun galleryAndSwatchCommandsAreInTheCatalog() {
        val ids = (0 until controls.length()).map { controls.getJSONObject(it).getString("id") }.toSet()
        val labels = (0 until controls.length()).map { controls.getJSONObject(it).getString("label") }.toSet()
        SlideGallery.entries.forEach { assertTrue(it.command, it.command in ids) }
        SlideSwatches.Kind.entries.forEach {
            assertTrue(SlideSwatches.command(it) in ids)
            assertTrue(SlideSwatches.customLabel(it), SlideSwatches.customLabel(it) in labels)
        }
    }

    @Test fun swatchChoicesAndParams() {
        assertEquals(SlideSwatches.Choice(R.string.office_color_automatic, null), SlideSwatches.choices(SlideSwatches.Kind.TEXT).first())
        assertEquals(10, SlideSwatches.choices(SlideSwatches.Kind.TEXT).size)
        assertEquals(listOf(null, "FFFF00", "00FF00", "00FFFF", "FF00FF", "FF0000", "0000FF", "C0C0C0"), SlideSwatches.choices(SlideSwatches.Kind.HIGHLIGHT).map { it.hex })
        assertEquals(listOf(R.string.deck_color_no_fill, R.string.deck_color_white, R.string.deck_color_light_gray), SlideSwatches.choices(SlideSwatches.Kind.FILL).take(3).map { it.name })
        assertEquals(R.string.deck_color_no_outline, SlideSwatches.choices(SlideSwatches.Kind.LINE).first().name)
        assertEquals(mapOf("color" to "tx1"), SlideSwatches.params(SlideSwatches.Kind.TEXT, null))
        assertEquals(mapOf("color" to "#C00000"), SlideSwatches.params(SlideSwatches.Kind.TEXT, "C00000"))
        assertEquals(emptyMap<String, Any>(), SlideSwatches.params(SlideSwatches.Kind.HIGHLIGHT, null))
        assertEquals(mapOf("none" to true), SlideSwatches.params(SlideSwatches.Kind.FILL, null))
        assertEquals(mapOf("reset" to true), SlideSwatches.params(SlideSwatches.Kind.BACKGROUND, null))
        assertEquals("table.cellFill", SlideSwatches.command(SlideSwatches.Kind.SHADING))
        assertEquals("C26742", SlideSwatches.normalized("#c26742"))
        assertNull(SlideSwatches.normalized("accent1"))
        assertEquals("C26742", SlideSwatches.normalized(" C26742 "))
        assertNull(SlideSwatches.normalized("#C2674"))
        assertNull(SlideSwatches.normalized("+12345"))
        assertNull(SlideSwatches.normalized("#C267420"))
        assertNull(SlideSwatches.normalized("٠٠٠٠٠٠"))
        for (kind in SlideSwatches.Kind.entries) {
            val hexes = SlideSwatches.choices(kind).mapNotNull { it.hex }
            assertEquals("$kind: no duplicates", hexes.size, hexes.toSet().size)
            assertNull(SlideSwatches.choices(kind).first().hex)
        }
    }
}
