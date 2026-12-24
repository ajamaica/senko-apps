package com.usesenko.app.decks.office

import com.usesenko.app.office.core.OfficeRibbonFit
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

private typealias Tab = SlideRibbon.Tab
private typealias Kind = SlideSelectionFormat.Kind

/** SlideRibbon and SlideMoreTools against ribbon-cases.json and controls.json; the same rows as iOS SlideRibbonTests. */
class SlideRibbonTest {
    /** Walks up from the working directory to the directory holding src/<path>. */
    private fun read(path: String): JSONObject {
        val relative = "src/$path"
        var dir: File? = File("").absoluteFile
        while (dir != null) {
            val candidate = File(dir, relative)
            if (candidate.isFile) return JSONObject(candidate.readText())
            dir = dir.parentFile
        }
        throw AssertionError("$relative not found in any parent of ${File("").absolutePath}")
    }

    private val cases by lazy { read("shared/decks/ui/ribbon-cases.json") }
    private val catalog by lazy { read("shared/core/decks/engine/controls.json") }
    private val controls by lazy { catalog.getJSONArray("controls") }

    // Strict reads, as the pure types: a value of the wrong JSON type is unknown, never coerced.
    private fun JSONArray.strings() = List(length()) { opt(it) as String }
    private fun JSONArray.objects() = List(length()) { opt(it) as JSONObject }
    private fun JSONObject.str(key: String): String? = opt(key) as? String
    private fun JSONObject.flag(key: String): Boolean? = opt(key) as? Boolean
    private fun camel(name: String) = name.lowercase().split('_').mapIndexed { i, p -> if (i == 0) p else p.replaceFirstChar(Char::uppercase) }.joinToString("")
    private fun SlideRibbon.Tool.actionString() = when (action) {
        SlideRibbon.Action.SWATCH -> "swatch:" + swatch!!.name.lowercase()
        SlideRibbon.Action.GALLERY -> "gallery:" + camel(gallery!!.name)
        else -> camel(action.name)
    }
    private fun tabOf(tag: String) = SlideRibbon.Tab.entries.single { it.tag == tag }
    private fun context(tag: String?) = tag?.let { t -> SlideSelectionFormat.Context.entries.single { it.value == t } }

    /** S4 critique #6: Aa › Slide keeps Duplicate · Hide Slide · Delete on one line, as iOS; two labelled tools still go two to a line. */
    @Test fun aRowWithOneLabelledToolStaysOnOneLine() {
        val slide = SlideRibbon.phoneRows(SlidesFormatTab.SLIDE)
        val row = slide.single { SlideRibbon.Tool.HIDE_SLIDE in it }
        assertEquals(listOf(row), SlideRibbon.sheetLines(row))
        val two = listOf(SlideRibbon.Tool.NEW_SLIDE, SlideRibbon.Tool.HIDE_SLIDE, SlideRibbon.Tool.DELETE_SLIDE)
        assertEquals(listOf(two.take(2), two.drop(2)), SlideRibbon.sheetLines(two))
        val swatches = SlideRibbon.phoneRows(SlidesFormatTab.TEXT).single { SlideRibbon.Tool.COLOR in it }
        assertEquals(swatches.map { listOf(it) }, SlideRibbon.sheetLines(swatches))
    }

    /** A labelled drop-down in a row of three or more has a line of its own; a pair keeps sharing one. */
    @Test fun aLabelledDropDownInALongRowHasItsOwnLine() {
        val picture = SlideRibbon.phoneRows(SlidesFormatTab.PICTURE).single { SlideRibbon.Tool.TRANSPARENT_COLOR in it }
        assertEquals(picture.map { listOf(it) }, SlideRibbon.sheetLines(picture))
        val shape = SlideRibbon.phoneRows(SlidesFormatTab.SHAPE).single { SlideRibbon.Tool.DIAGRAM in it }
        assertEquals(listOf(shape), SlideRibbon.sheetLines(shape))
        val design = SlideRibbon.phoneRows(SlidesFormatTab.DESIGN).first()
        assertEquals(design.chunked(2), SlideRibbon.sheetLines(design))
    }

    /** S4 critique #22: the shared cases say how wide a labelled tile is and how far each platform widens it. iOS twin: testTheLabelledTileWidthsMatchTheSharedCases. */
    @Test fun labelledTileWidthsMatchTheSharedCases() {
        val tile = cases.getJSONObject("labelledTile")
        assertEquals(SlideRibbon.LABELLED, tile.getDouble("width"), 0.0)
        assertEquals(SlidesCaption.MAX_TILE, tile.getJSONObject("maxWidth").getDouble("android"), 0.0)
    }

    @Test fun tableMatchesTheSharedCases() {
        val tabs = cases.getJSONArray("tabs").objects()
        assertEquals(tabs.map { it.getString("tab") }, SlideRibbon.TABS.keys.map { it.tag })
        for (entry in tabs) {
            val tab = tabOf(entry.getString("tab"))
            val groups = SlideRibbon.TABS.getValue(tab)
            val expected = entry.getJSONArray("groups").objects()
            assertEquals("$tab groups", expected.map { it.getString("group") }, groups.map { it.first.tag })
            assertEquals("$tab tools", expected.map { it.getJSONArray("tools").strings() }, groups.map { g -> g.second.map { it.tag } })
            groups.forEach { g -> assertEquals("$tab: a tool once per group", g.second.size, g.second.toSet().size) }
        }
        val tools = cases.getJSONObject("tools")
        assertEquals(tools.keys().asSequence().toSet(), SlideRibbon.Tool.entries.map { it.tag }.toSet())
        for (tool in SlideRibbon.Tool.entries) {
            val spec = tools.getJSONObject(tool.tag)
            assertEquals("$tool width", spec.getDouble("width"), tool.width, 0.0)
            assertEquals("$tool commands", spec.getJSONArray("commands").strings(), tool.commands)
            assertEquals("$tool native", spec.getJSONArray("native").strings(), tool.native)
            assertEquals("$tool action", spec.getString("action"), tool.actionString())
            assertEquals("slides.ribbon.${tool.tag}", tool.testTag)
        }
        val phone = cases.getJSONObject("phone")
        for (tab in SlidesFormatTab.entries) {
            assertEquals("$tab", phone.getJSONArray(tab.tag).let { rows -> List(rows.length()) { rows.getJSONArray(it).strings() } }, SlideRibbon.phoneRows(tab).map { r -> r.map { it.tag } })
        }
        assertEquals(cases.getJSONArray("insertGrid").strings(), SlideRibbon.INSERT_GRID.map { it.tag })
        assertEquals(cases.getJSONArray("phoneMenu").strings(), SlideRibbon.PHONE_MENU.map { it.tag })
        assertEquals(cases.getJSONArray("arrangeItems").objects().map { it.getString("id") to it.getString("command") }, SlideRibbon.ARRANGE_ITEMS)
        assertEquals(cases.getJSONArray("native").strings().toSet(), SlideRibbon.NATIVE_IDS)
        val groups = cases.getJSONObject("moreToolsGroup")
        SlideRibbon.Tab.entries.forEach { assertEquals(groups.getJSONObject("ribbon").getString(it.tag), SlideRibbon.moreToolsGroup(it)) }
        SlidesFormatTab.entries.forEach { assertEquals(groups.getJSONObject("phone").getString(it.tag), SlideRibbon.moreToolsGroup(it)) }
    }

    @Test fun fitsAtTheFourWidths() {
        for (entry in cases.getJSONArray("tabs").objects()) {
            val tab = tabOf(entry.getString("tab"))
            for (width in listOf(1280, 960, 884, 600)) {
                val e = entry.getJSONObject("fits").getJSONArray("$width")
                assertEquals("$tab at $width", OfficeRibbonFit.Fit(e.getInt(0), e.getInt(1), e.getBoolean(2)),
                    OfficeRibbonFit.fit(SlideRibbon.widths(tab), width - SlideRibbon.ROW_PADDING))
            }
        }
        assertEquals(32.0, cases.getDouble("rowPadding"), 0.0)
        for (tab in SlideRibbon.Tab.entries) {
            val fit = OfficeRibbonFit.fit(SlideRibbon.widths(tab), 600 - SlideRibbon.ROW_PADDING)
            assertTrue("$tab at 600", fit.groups > 0 || fit.items > 0)
        }
    }

    @Test fun everyRibbonCommandExists() {
        val ids = controls.objects().map { it.getString("id") }.toSet()
        val ui = cases.getJSONArray("ui").strings().toSet()
        for (tool in SlideRibbon.Tool.entries) {
            tool.commands.forEach { assertTrue("$tool: $it in controls.json", it in ids) }
            tool.native.forEach { assertTrue("$tool: $it allowed", it in SlideRibbon.NATIVE_IDS) }
            if (tool.commands.isEmpty() && tool.native.isEmpty()) assertTrue("$tool is UI-only", tool.tag in ui)
            if (tool.action == SlideRibbon.Action.FORM || tool.action == SlideRibbon.Action.ENTRIES) {
                // An entries tool lists the entries of all its commands, in catalog order (SmartArt's eleven, the guides' three).
                val entries = SlideMoreTools.entriesFor(tool.commands, catalog)
                tool.commands.forEach { command -> assertTrue("$tool opens a catalog form of $command", entries.any { it.command == command }) }
                assertEquals("$tool entries in catalog order", entries.map { it.index }.sorted(), entries.map { it.index })
            }
        }
        SlideRibbon.ARRANGE_ITEMS.forEach { assertTrue(it.second in ids) }
        val groups = controls.objects().map { it.getString("group") }.toSet()
        (SlideRibbon.Tab.entries.map { SlideRibbon.moreToolsGroup(it) } + SlidesFormatTab.entries.map { SlideRibbon.moreToolsGroup(it) })
            .forEach { assertTrue("More Tools opens on $it", it in groups) }
    }

    @Test fun everyCatalogCommandIsReachable() {
        val sections = SlideMoreTools.sections(catalog, "")
        assertEquals((0 until controls.length()).toList(), sections.flatMap { s -> s.second.map { it.index } }.sorted())
        assertEquals(controls.objects().map { it.getString("group") }.distinct(), sections.map { it.first })
        val ribbon = SlideRibbon.Tool.entries.flatMap { it.commands }.toSet()
        val more = sections.flatMap { s -> s.second.map { it.command } }.toSet()
        assertEquals(controls.objects().map { it.getString("id") }.toSet(), ribbon + more)
        assertTrue(more.containsAll(ribbon))
    }

    /** Final review I1: a phone (no ribbon) reaches every native id through the Aa rows, the + grid or the ⋯ menu. */
    @Test fun everyNativeIdIsReachableOnAPhone() {
        val phone = SlidesFormatTab.entries.flatMap { SlideRibbon.phoneRows(it).flatten() } + SlideRibbon.INSERT_GRID + SlideRibbon.PHONE_MENU
        assertEquals(SlideRibbon.NATIVE_IDS, phone.flatMap { it.native }.toSet())
        // Each ⋯ item opens the review dialog on its query, or its own sheet (Find and Replace, Compare).
        SlideRibbon.PHONE_MENU.forEach {
            assertTrue("$it opens the review dialog or a sheet", it.action == SlideRibbon.Action.REVIEW || SlideRibbon.sheet(it.action) != null)
            if (it.action == SlideRibbon.Action.REVIEW) assertEquals("$it has its query", 1, it.native.size)
        }
        assertEquals(SlidesSheet.FIND, SlideRibbon.sheet(SlideRibbon.Tool.FIND.action))
        assertEquals(SlidesSheet.REUSE, SlideRibbon.sheet(SlideRibbon.Tool.REUSE_SLIDES.action))
        assertEquals(SlidesSheet.ALBUM, SlideRibbon.sheet(SlideRibbon.Tool.PHOTO_ALBUM.action))
        assertEquals(SlidesSheet.COMPARE, SlideRibbon.sheet(SlideRibbon.Tool.COMPARE.action))
        assertEquals(null, SlideRibbon.sheet(SlideRibbon.Action.REVIEW))
    }

    @Test fun moreToolsSearchEntriesAndForms() {
        assertTrue(SlideMoreTools.sections(catalog, "  FILL ").flatMap { it.second }.any { it.label == "Solid fill" })
        assertTrue(SlideMoreTools.sections(catalog, "transitions").flatMap { it.second }.any { it.command == "transition.set" })
        assertTrue(SlideMoreTools.sections(catalog, "zzzz").isEmpty())
        val fills = SlideMoreTools.entriesFor("shape.fill", catalog)
        assertEquals(6, fills.size)
        val noFill = fills.single { it.label == "No fill" }
        assertFalse(SlideMoreTools.needsForm(SlideMoreTools.control(noFill, catalog)!!))
        assertEquals(true, SlideMoreTools.control(noFill, catalog)!!.getJSONObject("params").getBoolean("none"))
        assertTrue(SlideMoreTools.needsForm(SlideMoreTools.control(fills.single { it.label == "Solid fill" }, catalog)!!))
        assertEquals("slides.moretools.${noFill.index}", noFill.testTag)
    }

    @Test fun moreToolsSearchTrimsNewlines() {
        val plain = SlideMoreTools.sections(catalog, "fill").flatMap { it.second }.map { it.index }
        assertFalse(plain.isEmpty())
        assertEquals(plain, SlideMoreTools.sections(catalog, "\n fill\t\n").flatMap { it.second }.map { it.index })
    }

    /** iOS twin: testTheTabIsCarriedAcrossAWidthChange (rotate, unfold, multi-window). */
    @Test fun theTabIsCarriedAcrossAWidthChange() {
        val wide = mapOf(
            SlidesFormatTab.TEXT to Tab.HOME, SlidesFormatTab.SHAPE to Tab.SHAPE, SlidesFormatTab.ARRANGE to Tab.HOME,
            SlidesFormatTab.TABLE to Tab.TABLE, SlidesFormatTab.PICTURE to Tab.PICTURE, SlidesFormatTab.CHART to Tab.CHART,
            SlidesFormatTab.SLIDE to Tab.HOME, SlidesFormatTab.DESIGN to Tab.DESIGN, SlidesFormatTab.ANIMATE to Tab.ANIMATE,
        )
        for (tab in SlidesFormatTab.entries) assertEquals("$tab", wide[tab], Tab.carrying(tab))
        val narrow = mapOf(
            Tab.HOME to SlidesFormatTab.TEXT, Tab.DESIGN to SlidesFormatTab.DESIGN, Tab.ANIMATE to SlidesFormatTab.ANIMATE,
            Tab.SHAPE to SlidesFormatTab.SHAPE, Tab.PICTURE to SlidesFormatTab.PICTURE, Tab.TABLE to SlidesFormatTab.TABLE,
            Tab.CHART to SlidesFormatTab.CHART,
        )
        for (tab in Tab.entries) assertEquals("$tab", narrow[tab], SlidesFormatTab.carrying(tab))
    }

    @Test fun contextTabsAndTheTabAfterASelectionChange() {
        assertEquals(listOf(Tab.HOME, Tab.INSERT, Tab.DESIGN, Tab.ANIMATE, Tab.SLIDE_SHOW, Tab.REVIEW, Tab.VIEW), SlideRibbon.tabs(null))
        assertEquals(Tab.TABLE, SlideRibbon.tabs(SlideSelectionFormat.Context.TABLE).last())
        assertEquals(8, SlideRibbon.tabs(SlideSelectionFormat.Context.PICTURE).size)
        val rows = cases.getJSONArray("nextTab").objects()
        assertTrue(rows.isNotEmpty())
        for (row in rows) {
            val old = context(row.str("old"))
            val new = context(row.str("new"))
            assertEquals("${row.str("current")} $old->$new", row.getString("expected"),
                SlideRibbon.nextTab(tabOf(row.getString("current")), old, new).tag)
        }
    }

    @Test fun togglesSendTheStateTheySet() {
        val rows = cases.getJSONArray("toggles").objects()
        assertTrue(rows.isNotEmpty())
        for (row in rows) {
            val f = row.getJSONObject("format")
            val format = SlideSelectionFormat(
                kind = SlideSelectionFormat.Kind.entries.single { it.value == f.str("kind") },
                bold = f.flag("bold") == true, bullets = f.flag("bullets") == true,
                italic = f.flag("italic") == true, underline = f.flag("underline") == true,
                strike = f.flag("strike") == true, numbering = f.flag("numbering") == true,
                align = SlideSelectionFormat.Align.entries.firstOrNull { it.value == f.str("align") },
            )
            val tool = SlideRibbon.Tool.entries.single { it.tag == row.getString("tool") }
            assertEquals("$tool isOn", row.opt("isOn") as? Boolean, SlideRibbon.isOn(tool, format))
            val expected = row.getJSONObject("params").let { p -> p.keys().asSequence().associateWith { p.get(it) } }
            assertEquals("$tool params", expected, SlideRibbon.params(tool, format))
        }
    }

    @Test fun enabledFollowsTheCommandsAndBusy() {
        val rows = cases.getJSONArray("enabled").objects()
        assertTrue(rows.isNotEmpty())
        for (row in rows) {
            val tool = SlideRibbon.Tool.entries.single { it.tag == row.getString("tool") }
            val on = row.getJSONArray("enabledCommands").strings().toSet()
            assertEquals("$tool", row.getBoolean("expected"), SlideRibbon.enabled(tool, row.getBoolean("busy")) { it in on })
        }
    }

    /** A video or audio selection opens More Tools on Media, a picture on Pictures. */
    @Test fun mediaSelectionOpensMoreToolsOnMedia() {
        val media = cases.getJSONObject("moreToolsGroupForMedia")
        assertEquals(media.getJSONObject("ribbon").getString("picture"), SlideRibbon.moreToolsGroup(SlideRibbon.Tab.PICTURE, Kind.MEDIA))
        assertEquals("Pictures", SlideRibbon.moreToolsGroup(SlideRibbon.Tab.PICTURE, Kind.PICTURE))
        assertEquals("Pictures", SlideRibbon.moreToolsGroup(SlideRibbon.Tab.PICTURE))
        assertEquals(media.getJSONObject("phone").getString("picture"), SlideRibbon.moreToolsGroup(SlidesFormatTab.PICTURE, Kind.MEDIA))
        assertEquals("Pictures", SlideRibbon.moreToolsGroup(SlidesFormatTab.PICTURE, Kind.PICTURE))
        assertEquals("only the Picture tab changes", "Fill and line", SlideRibbon.moreToolsGroup(SlideRibbon.Tab.SHAPE, Kind.MEDIA))
        val group = media.getJSONObject("ribbon").getString("picture")
        assertTrue(controls.objects().any { it.str("group") == group })
    }

    /** Ruling 3: More Tools ends every tab; the ribbon draws only catalog commands (or allowed native ones). */
    @Test fun moreToolsEndsEveryTabAndRibbonCommandsAreCatalogCommands() {
        for ((tab, groups) in SlideRibbon.TABS) {
            val last = groups.last()
            assertEquals("$tab", SlideRibbon.Group.TOOLS, last.first)
            assertEquals("$tab", listOf(SlideRibbon.Tool.MORE_TOOLS), last.second)
        }
        val ids = controls.objects().map { it.getString("id") }.toSet()
        assertTrue(ids.containsAll(SlideRibbon.Tool.entries.flatMap { it.commands }))
        assertNotNull(SlideRibbon.TABS[SlideRibbon.Tab.CHART])
    }
}
