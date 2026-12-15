package com.usesenko.app.decks

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.decks.office.LocalSlidesRouter
import com.usesenko.app.decks.office.SlideGallery
import com.usesenko.app.decks.office.SlideRibbon
import com.usesenko.app.decks.office.SlidesFormatPanel
import com.usesenko.app.decks.office.SlidesFormatSheet
import com.usesenko.app.decks.office.SlidesFormatTab
import com.usesenko.app.decks.office.SlidesInsertGrid
import com.usesenko.app.decks.office.SlidesRouter
import com.usesenko.app.decks.office.SlidesWords
import com.usesenko.app.decks.office.slidesFormatPalette
import com.usesenko.app.decks.office.slidesTabsFit
import com.usesenko.app.office.editor.LocalOfficeFormatPalette
import com.usesenko.app.ui.components.SenkoPanelTabs
import com.usesenko.app.ui.theme.SenkoTheme
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.util.Collections

/**
 * The Aa panel's tabs follow the selection, Bold runs, a lost tab falls back, the tabs wrap at the largest text size
 * and the fit follows the shared Tabs; the + grid has every insert, closes only once an insert succeeded and hands off
 * only after it has gone; the Aa sheet closes before every hand-off (form, More Tools, importer, the editors).
 * iOS twin: SlidesFormatSheetTests.
 */
@RunWith(AndroidJUnit4::class)
class SlidesFormatSheetTest {
    @get:Rule val rule = createComposeRule()
    private val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as android.app.Application
    private val model get() = DeckModel.get(app)
    private var project: DeckModel.Project? = null
    private fun settle() = rule.waitUntil(20_000) { !model.busy }

    /** A router that writes down what it was asked, in order. */
    private val events: MutableList<String> = Collections.synchronizedList(mutableListOf())
    private val recorder = SlidesRouter(
        form = { events += "form:${it.optString("id")}" }, moreTools = { events += "moreTools:$it" }, importer = { id, _ -> events += "importer:$id" },
        review = { events += "review:$it" }, dismiss = { events += "routerDismiss" },
    )

    @Before fun open() {
        settle()
        if (model.opened) { rule.runOnUiThread { model.back() }; settle() }
        project = model.office { officeCreate() }
        rule.runOnUiThread { model.openID(project!!.id) }
        rule.waitUntil(20_000) { model.opened && !model.busy }
    }

    @After fun close() {
        settle()
        rule.runOnUiThread { model.textEditing = false; model.tableEditing = false; model.error = null }
        if (model.opened) { rule.runOnUiThread { model.back() }; settle() }
        project?.let { p -> runCatching { model.office { officeDelete(p) } } }
    }

    private fun insertTextBox() {
        rule.runOnUiThread { model.insertTextBox("Text") }
        settle()
        rule.waitUntil(5_000) { SlidesFormatTab.TEXT in model.selectionFormat.phoneTabs }
    }

    @Test fun tabsFollowTheSelectionAndBoldRuns() {
        var tab by mutableStateOf(SlidesFormatTab.TEXT)
        rule.setContent { SenkoTheme(darkTheme = false) { SlidesFormatPanel(model, tab, { tab = it }, {}) } }
        rule.waitForIdle()
        assertEquals("nothing selected: the first of Slide · Design · Animate", SlidesFormatTab.SLIDE, tab)
        listOf(SlidesFormatTab.SLIDE, SlidesFormatTab.DESIGN, SlidesFormatTab.ANIMATE).forEach { rule.onNodeWithTag(it.testTag).assertExists() }
        listOf(SlidesFormatTab.TEXT, SlidesFormatTab.SHAPE, SlidesFormatTab.ARRANGE).forEach { rule.onNodeWithTag(it.testTag).assertDoesNotExist() }
        listOf("slides.format.panel", "slides.format.undo", "slides.format.redo", "slides.format.close", "slides.format.newslide", "slides.format.moretools").forEach { rule.onNodeWithTag(it).assertExists() }
        insertTextBox()
        rule.runOnUiThread { tab = SlidesFormatTab.TEXT }
        rule.onNodeWithTag(SlidesFormatTab.TEXT.testTag).assertIsSelected()
        rule.onNodeWithTag("slides.format.bold").performClick()
        settle()
        assertTrue(model.selectionFormat.bold)
        // Review Focus 1: Shape open, the selection goes: the new first tab.
        rule.runOnUiThread { tab = SlidesFormatTab.SHAPE; model.command("edit.deselect") }
        settle()
        rule.waitForIdle()
        assertEquals(SlidesFormatTab.SLIDE, tab)
    }

    /** The text's line is as wide as its word (an ellipsis lays it out narrower than its intrinsic width). */
    private fun whole(node: SemanticsNodeInteraction): Boolean {
        val results = mutableListOf<TextLayoutResult>()
        node.fetchSemanticsNode().config[SemanticsActions.GetTextLayoutResult].action?.invoke(results)
        val line = results.single()
        return line.multiParagraph.intrinsics.maxIntrinsicWidth <= line.size.width + 1
    }

    private fun wordIn(word: String, tag: String) = rule.onNode(hasText(word) and hasAnyAncestor(hasTestTag(tag)), useUnmergedTree = true)

    /** Every tab of the selection is on screen with its word whole (never ellipsized, never scrolled away). */
    private fun assertTabsWhole() {
        rule.waitForIdle()
        for (tab in model.selectionFormat.phoneTabs) {
            rule.onNodeWithTag(tab.testTag).assertIsDisplayed()
            val word = app.getString(SlidesWords.phoneTab(tab))
            assertTrue("$word is cut", whole(wordIn(word, tab.testTag)))
        }
    }

    @Test fun tabsWrapAtTheLargestTextSize() {
        rule.setContent {
            SenkoTheme(darkTheme = false) {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = 2f)) {
                    Box(Modifier.requiredWidth(260.dp)) { SlidesFormatPanel(model, SlidesFormatTab.TEXT, {}, {}) }
                }
            }
        }
        assertTabsWhole()   // Slide · Design · Animate
        insertTextBox()
        assertTabsWhole()   // Text · Shape · Arrange
        // Wrapped onto more lines: TalkBack hears the real rows.
        rule.waitForIdle()
        val rows = rule.onNodeWithTag("slides.format.tab").fetchSemanticsNode().config[SemanticsProperties.CollectionInfo].rowCount
        assertTrue("the pills wrapped onto $rows rows", rows > 1)
    }

    /** S4 critique #6: on a phone-wide panel, Duplicate · Hide Slide · Delete share one line, as iOS (Delete no longer wraps). */
    @Test fun theSlideRowKeepsDeleteBesideHideSlide() {
        rule.setContent { SenkoTheme(darkTheme = false) { Box(Modifier.requiredWidth(393.dp)) { SlidesFormatPanel(model, SlidesFormatTab.SLIDE, {}, {}) } } }
        rule.waitForIdle()
        val duplicate = rule.onNodeWithTag("slides.format.duplicateslide").getUnclippedBoundsInRoot()
        val hide = rule.onNodeWithTag("slides.format.hideslide").getUnclippedBoundsInRoot()
        val delete = rule.onNodeWithTag("slides.format.deleteslide").getUnclippedBoundsInRoot()
        fun middle(r: androidx.compose.ui.unit.DpRect) = (r.top + r.bottom) / 2
        assertTrue("one line: $duplicate $hide $delete", (middle(duplicate) - middle(hide)).value in -2f..2f && (middle(hide) - middle(delete)).value in -2f..2f)
        assertTrue("in order", duplicate.right <= hide.left && hide.right <= delete.left)
        assertTrue("Hide Slide fits between them", delete.right <= 393.dp)
    }

    @Test fun tabsSitBesideTheButtonsWhenTheyFit() {
        rule.setContent { SenkoTheme(darkTheme = false) { Box(Modifier.requiredWidth(480.dp)) { SlidesFormatPanel(model, SlidesFormatTab.SLIDE, {}, {}) } } }
        assertTabsWhole()
        val tab = rule.onNodeWithTag(SlidesFormatTab.SLIDE.testTag).getUnclippedBoundsInRoot()
        val undo = rule.onNodeWithTag("slides.format.undo").getUnclippedBoundsInRoot()
        assertTrue("one header line", tab.top < undo.bottom && undo.top < tab.bottom)
        assertTrue("tabs first", tab.right <= undo.left)
    }

    /**
     * slidesTabsFit mirrors the shared Tabs' private geometry: at its threshold the shared Tabs show every word whole,
     * and 4 dp narrower they cut one. Fails if SenkoPanelTabs' weights, dividers or padding drift. Every Aa tab set, at 1× and 2×.
     */
    @Test fun tabsFitFollowsTheSharedTabs() {
        val sets = listOf(
            listOf(SlidesFormatTab.SLIDE, SlidesFormatTab.DESIGN, SlidesFormatTab.ANIMATE),
            listOf(SlidesFormatTab.TEXT, SlidesFormatTab.SHAPE, SlidesFormatTab.ARRANGE),
            listOf(SlidesFormatTab.SHAPE, SlidesFormatTab.ARRANGE),
            listOf(SlidesFormatTab.PICTURE, SlidesFormatTab.ARRANGE),
            listOf(SlidesFormatTab.TABLE, SlidesFormatTab.TEXT),
            listOf(SlidesFormatTab.CHART, SlidesFormatTab.ARRANGE),
        )
        val cases = sets.flatMap { set -> listOf(1f, 2f).map { set to it } }
        val thresholds = arrayOfNulls<Dp>(cases.size)
        rule.setContent {
            SenkoTheme(darkTheme = false) {
                CompositionLocalProvider(LocalOfficeFormatPalette provides slidesFormatPalette()) {
                    Column {
                        cases.forEachIndexed { c, (set, scale) ->
                            CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = scale)) {
                                val measurer = rememberTextMeasurer()
                                val style = MaterialTheme.typography.labelLarge
                                val density = LocalDensity.current
                                val labels = set.map { app.getString(SlidesWords.phoneTab(it)) }
                                val words = labels.map { measurer.measure(it, style, maxLines = 1, softWrap = false).size.width }
                                val threshold = (60..1200).first { slidesTabsFit(labels, words, it.dp, density) }.dp
                                thresholds[c] = threshold
                                for ((name, width) in listOf("fit" to threshold, "tight" to threshold - 4.dp)) {
                                    val pills = set.mapIndexed { i, tab -> labels[i] to "$name.$c.$i" }
                                    Box(Modifier.requiredWidth(width)) { SenkoPanelTabs(0, {}, pills, "$name.$c", Modifier.fillMaxWidth()) }
                                }
                            }
                        }
                    }
                }
            }
        }
        rule.waitForIdle()
        cases.forEachIndexed { c, (set, scale) ->
            assertNotNull(thresholds[c])
            val words = set.map { app.getString(SlidesWords.phoneTab(it)) }
            words.forEachIndexed { i, word -> assertTrue("$word cut at the threshold ($scale×)", whole(wordIn(word, "fit.$c.$i"))) }
            assertFalse("4 dp under the threshold still fits $words ($scale×)", words.indices.all { i -> whole(wordIn(words[i], "tight.$c.$i")) })
        }
    }

    @Test fun insertGridHasEveryInsert() {
        rule.setContent { SenkoTheme(darkTheme = false) { SlidesInsertGrid(model) {} } }
        rule.onNodeWithTag("slides.insert").assertExists()
        SlideRibbon.INSERT_GRID.forEach {
            rule.onNodeWithTag("slides.insert.grid").performScrollToNode(hasTestTag("slides.insert.${it.tag}"))
            rule.onNodeWithTag("slides.insert.${it.tag}").assertExists()
        }
    }

    private fun showGrid() {
        rule.setContent {
            SenkoTheme(darkTheme = false) {
                CompositionLocalProvider(LocalSlidesRouter provides recorder) { SlidesInsertGrid(model) { events += "dismiss" } }
            }
        }
    }

    @Test fun insertGridHandsOffAfterItHasGone() {
        showGrid()
        rule.onNodeWithTag("slides.insert.grid").performScrollToNode(hasTestTag("slides.insert.moretools"))
        rule.onNodeWithTag("slides.insert.moretools").performClick()
        rule.waitUntil(5_000) { events.size >= 2 }
        rule.waitForIdle()
        assertEquals("the grid goes first, then More Tools reaches the screen; one close", listOf("dismiss", "moreTools:Insert"), events.toList())
    }

    @Test fun insertGridClosesOnceTheInsertRan() {
        showGrid()
        rule.onNodeWithTag("slides.insert.textbox").performClick()
        settle()
        rule.waitUntil(5_000) { events.size >= 2 }
        assertEquals(listOf("dismiss", "routerDismiss"), events.toList())
        assertTrue("the new text box is selected", SlidesFormatTab.TEXT in model.selectionFormat.phoneTabs)
    }

    /** A form tool whose catalog entry has no fields runs at once; when that run fails the grid stays open. */
    @Test fun aFailedInsertLeavesTheGridOpen() {
        rule.runOnUiThread {
            val catalog = JSONObject(model.catalog.toString())
            val controls = catalog.getJSONArray("controls")
            for (i in 0 until controls.length()) {
                val control = controls.getJSONObject(i)
                // Symbol without its field: the engine refuses an empty insert.
                if (control.optString("id") == "insert.symbol") control.put("fields", JSONArray()).put("params", JSONObject())
            }
            model.catalog = catalog
        }
        showGrid()
        rule.onNodeWithTag("slides.insert.grid").performScrollToNode(hasTestTag("slides.insert.symbol"))
        rule.onNodeWithTag("slides.insert.symbol").performClick()
        settle()
        rule.waitForIdle()
        assertNotNull("the run failed", model.error)
        assertEquals("nothing closed the grid", emptyList<String>(), events.toList())
        rule.onNodeWithTag("slides.insert.symbol").assertIsDisplayed()
    }

    /** The Aa sheet with the recorder behind it; [dismissed] records the editors' state when the sheet went. */
    private fun showSheet(tab: SlidesFormatTab) {
        rule.setContent {
            SenkoTheme(darkTheme = false) {
                CompositionLocalProvider(LocalSlidesRouter provides recorder) {
                    SlidesFormatSheet(model, tab, {}) { events += "dismiss(text=${model.textEditing},table=${model.tableEditing})" }
                }
            }
        }
    }

    @Test fun theSheetClosesBeforeAForm() {
        insertTextBox()
        showSheet(SlidesFormatTab.TEXT)
        rule.onNodeWithTag("slides.format.color.custom").performScrollTo().performClick()
        rule.waitUntil(5_000) { events.size >= 2 }
        rule.waitForIdle()
        assertEquals(2, events.size)
        assertEquals("the sheet goes first", "dismiss(text=false,table=false)", events[0])
        assertTrue("then Font Color's form reaches the screen: ${events[1]}", events[1].startsWith("form:"))
    }

    @Test fun theSheetClosesBeforeAnImporter() {
        showSheet(SlidesFormatTab.SLIDE)
        rule.onNodeWithTag("slides.format.background").performScrollTo().performClick()
        rule.onNodeWithTag("slides.format.background.picture").performClick()
        rule.waitUntil(5_000) { events.size >= 2 }
        assertEquals(listOf("dismiss(text=false,table=false)", "importer:design.background"), events.toList())
    }

    @Test fun theSheetClosesBeforeMoreTools() {
        showSheet(SlidesFormatTab.SLIDE)
        rule.onNodeWithTag("slides.format.moretools").performScrollTo().performClick()
        rule.waitUntil(5_000) { events.size >= 2 }
        assertEquals(listOf("dismiss(text=false,table=false)", "moreTools:Slides"), events.toList())
    }

    @Test fun editTextClosesTheSheetFirst() {
        insertTextBox()
        showSheet(SlidesFormatTab.TEXT)
        rule.onNodeWithTag("slides.format.edittext").performScrollTo().performClick()
        rule.waitUntil(10_000) { model.textEditing }
        assertEquals("the editor started only after the sheet had gone", listOf("dismiss(text=false,table=false)"), events.toList())
    }

    @Test fun editCellsClosesTheSheetFirst() {
        rule.runOnUiThread { model.command("insert.table", JSONObject().put("rows", 2).put("cols", 2)) }
        settle()
        rule.waitUntil(5_000) { SlidesFormatTab.TABLE in model.selectionFormat.phoneTabs }
        showSheet(SlidesFormatTab.TABLE)
        rule.onNodeWithTag("slides.format.editcells").performScrollTo().performClick()
        rule.waitUntil(10_000) { model.tableEditing }
        assertEquals("the table editor started only after the sheet had gone", listOf("dismiss(text=false,table=false)"), events.toList())
    }

    private fun slideCount() = model.state.optJSONObject("document")?.optJSONArray("slides")?.length() ?: 0

    /** Opens [owner]'s gallery and picks its first tile; waits for the command. */
    private fun pickFirst(owner: String, gallery: SlideGallery) {
        rule.onNodeWithTag(owner).performScrollTo().performClick()
        val key = SlideGallery.tiles(gallery, model.catalog).first().key
        rule.onNodeWithTag("$owner.gallery").performScrollToNode(hasTestTag("$owner.$key"))
        rule.onNodeWithTag("$owner.$key").performClick()
        settle()
        rule.waitForIdle()
    }

    /** Review N1 (iOS parity): a gallery pick in the Aa sheet keeps it open for more formatting; nothing dismisses it. */
    @Test fun galleryPicksKeepTheSheetOpen() {
        var tab by mutableStateOf(SlidesFormatTab.SLIDE)
        rule.setContent {
            SenkoTheme(darkTheme = false) {
                CompositionLocalProvider(LocalSlidesRouter provides recorder) { SlidesFormatSheet(model, tab, { tab = it }) { events += "dismiss" } }
            }
        }
        val slides = slideCount()
        pickFirst("slides.format.newslide", SlideGallery.NEW_SLIDE)
        assertEquals("New Slide ran", slides + 1, slideCount())
        rule.runOnUiThread { tab = SlidesFormatTab.DESIGN }
        val revision = model.state.opt("revision")
        pickFirst("slides.format.theme", SlideGallery.THEMES)
        assertTrue("the theme ran", model.state.opt("revision") != revision)
        assertEquals("no close, no dismiss", emptyList<String>(), events.toList())
        rule.onNodeWithTag(SlidesFormatTab.DESIGN.testTag).assertIsDisplayed()
    }

    @Test fun aTableStylePickKeepsTheSheetOpen() {
        rule.runOnUiThread { model.command("insert.table", JSONObject().put("rows", 2).put("cols", 2)) }
        settle()
        rule.waitUntil(5_000) { SlidesFormatTab.TABLE in model.selectionFormat.phoneTabs }
        showSheet(SlidesFormatTab.TABLE)
        val revision = model.state.opt("revision")
        pickFirst("slides.format.tablestyle", SlideGallery.TABLE_STYLES)
        assertTrue("the table style ran", model.state.opt("revision") != revision)
        assertEquals(emptyList<String>(), events.toList())
        rule.onNodeWithTag(SlidesFormatTab.TABLE.testTag).assertIsDisplayed()
    }

    @Test fun aShapePickClosesTheGrid() {
        showGrid()
        pickFirst("slides.insert.shape", SlideGallery.SHAPES)
        rule.waitUntil(5_000) { events.size >= 2 }
        assertEquals(listOf("dismiss", "routerDismiss"), events.toList())
        assertTrue("the shape is selected", SlidesFormatTab.SHAPE in model.selectionFormat.phoneTabs)
    }

    @Test fun aTableSizePickClosesTheGrid() {
        showGrid()
        rule.onNodeWithTag("slides.insert.table").performClick()
        rule.onNodeWithTag("slides.insert.table.insert").performClick()
        settle()
        rule.waitUntil(5_000) { events.size >= 2 }
        assertEquals(listOf("dismiss", "routerDismiss"), events.toList())
        assertTrue("the table is selected", SlidesFormatTab.TABLE in model.selectionFormat.phoneTabs)
    }
}
