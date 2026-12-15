package com.usesenko.app.decks

import android.content.res.Configuration
import android.os.LocaleList
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.LocalTextStyle
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertContentDescriptionEquals
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.performMouseInput
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.assertCountEquals
import com.usesenko.app.R
import com.usesenko.app.decks.office.LocalSlidesRouter
import com.usesenko.app.decks.office.SlidesRouter
import com.usesenko.app.decks.office.SlidesReviewDialog
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.unit.toSize
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.decks.office.SlideGallery
import com.usesenko.app.decks.office.SlideRibbon
import com.usesenko.app.decks.office.SlideSelectionFormat
import com.usesenko.app.decks.office.SlidesCaption
import com.usesenko.app.decks.office.SlidesGalleryGrid
import com.usesenko.app.decks.office.SlidesRibbon
import com.usesenko.app.decks.office.SlidesSwatchGrid
import com.usesenko.app.decks.office.SlidesToolView
import com.usesenko.app.decks.office.SlidesFormatTab
import com.usesenko.app.decks.office.SlidesWords
import com.usesenko.app.decks.office.slidesTabsFit
import com.usesenko.app.decks.office.slidesFormatPalette
import com.usesenko.app.office.core.OfficeRibbonFit
import com.usesenko.app.office.editor.LocalOfficeFormatPalette
import com.usesenko.app.office.editor.OfficeRibbonProbe
import com.usesenko.app.ui.theme.SenkoTheme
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

/** The Slides controls on emulator-5590: the model's selection format, every tool's tag/label/width, gallery placeholders, swatch tags. iOS twin: SlidesControlsTests. */
@RunWith(AndroidJUnit4::class)
class SlidesControlsTest {
    @get:Rule val rule = createComposeRule()
    private val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as android.app.Application
    private val model get() = DeckModel.get(app)
    private var project: DeckModel.Project? = null

    private fun settle() = rule.waitUntil(20_000) { !model.busy }

    @Before fun open() {
        settle()
        if (model.opened) { rule.runOnUiThread { model.back() }; settle() }
        project = model.office { officeCreate() }
        rule.runOnUiThread { model.openID(project!!.id) }
        rule.waitUntil(20_000) { model.opened && !model.busy }
        rule.runOnUiThread { model.insertTextBox("Text") }
        settle()
    }

    @After fun close() {
        settle()
        if (model.opened) { rule.runOnUiThread { model.back() }; settle() }
        project?.let { p -> runCatching { model.office { officeDelete(p) } } }
    }

    /** Plan ruling 7: format.state follows a selected text box; Bold through the ribbon's params turns it on and off. */
    @Test fun selectionFormatFollowsTheEngine() {
        assertEquals(SlideSelectionFormat.Kind.SHAPE, model.selectionFormat.kind)
        assertNotNull(model.selectionFormat.font)
        assertFalse(model.selectionFormat.bold)
        rule.runOnUiThread { model.command("format.bold", JSONObject(SlideRibbon.params(SlideRibbon.Tool.BOLD, model.selectionFormat))) }
        settle()
        assertTrue(model.selectionFormat.bold)
        rule.runOnUiThread { model.command("format.bold", JSONObject(SlideRibbon.params(SlideRibbon.Tool.BOLD, model.selectionFormat))) }
        settle()
        assertFalse(model.selectionFormat.bold)
    }

    @Test fun everyToolHasItsTagLabelAndWidth() {
        rule.setContent {
            SenkoTheme(darkTheme = false) {
                CompositionLocalProvider(LocalOfficeFormatPalette provides slidesFormatPalette()) {
                    Column(Modifier.verticalScroll(rememberScrollState())) { SlideRibbon.Tool.entries.forEach { SlidesToolView(model, it) } }
                }
            }
        }
        val density = app.resources.displayMetrics.density
        for (tool in SlideRibbon.Tool.entries) {
            val node = rule.onNodeWithTag(tool.testTag, useUnmergedTree = true).fetchSemanticsNode("no ${tool.testTag}")
            val label = node.config.getOrNull(SemanticsProperties.ContentDescription)?.joinToString() ?: node.config.getOrNull(SemanticsProperties.Text)?.joinToString()
            assertTrue("${tool.testTag} has a label", !label.isNullOrBlank())
            val width = node.size.width / density
            if (tool.action == SlideRibbon.Action.FIELD) assertTrue("${tool.testTag} ≥ ${tool.width}: $width", width >= tool.width - 0.5)
            else assertEquals("${tool.testTag} width", tool.width, width.toDouble(), 1.0)
        }
    }

    /** Review Focus 4: placeholder tiles are labelled; an empty gallery says so. */
    @Test fun galleryPlaceholdersAndTheEmptyState() {
        val catalog = JSONObject("""{"galleries":{"shapes":[{"name":"rect","label":"Rectangle"},{"name":"flowChartMagneticDisk","label":"Flowchart: Magnetic Disk"}]}}""")
        rule.setContent {
            SenkoTheme(darkTheme = false) {
                Column {
                    SlidesGalleryGrid(SlideGallery.tiles(SlideGallery.SHAPES, catalog), "slides.ribbon.shape", wide = true) {}
                    SlidesGalleryGrid(emptyList(), "slides.ribbon.theme", wide = true) {}
                }
            }
        }
        rule.onNodeWithTag("slides.ribbon.shape.flowChartMagneticDisk").assertContentDescriptionEquals("Flowchart: Magnetic Disk")
        rule.onNodeWithTag("slides.ribbon.shape.rect").assertExists()
        rule.onNodeWithTag("slides.ribbon.theme.empty").assertExists()
    }

    /**
     * A ribbon gallery opens inside its DropdownMenu (which asks its content for intrinsic sizes a lazy grid can't
     * answer: the SubcomposeLayout crash FixedIntrinsics fixes), with the engine's shapes in it.
     */
    @Test fun ribbonGalleryOpensInItsDropdown() {
        rule.setContent {
            SenkoTheme(darkTheme = false) {
                CompositionLocalProvider(LocalOfficeFormatPalette provides slidesFormatPalette()) {
                    Column(Modifier.verticalScroll(rememberScrollState())) { SlidesToolView(model, SlideRibbon.Tool.SHAPE) }
                }
            }
        }
        rule.onNodeWithTag("slides.ribbon.shape").performClick()
        rule.onNodeWithTag("slides.ribbon.shape.gallery").assertExists()
        rule.onNodeWithTag("slides.ribbon.shape.rect").assertExists()
    }

    @Test fun swatchTags() {
        rule.setContent { SenkoTheme(darkTheme = false) { SlidesSwatchGrid(model, com.usesenko.app.decks.office.SlideSwatches.Kind.FILL, "slides.format.fill", "4472C4") } }
        for (tag in listOf("slides.format.fill.none", "slides.format.fill.4472C4", "slides.format.fill.custom")) rule.onNodeWithTag(tag).assertExists()
        rule.onNodeWithTag("slides.format.fill.4472C4").assertIsSelected()
    }

    /** The fit the ribbon measured after [action], read fresh (a stale probe would pass vacuously), with every tool of [tab] measured. */
    private fun freshFit(tab: SlideRibbon.Tab, action: () -> Unit): OfficeRibbonFit.Fit {
        OfficeRibbonProbe.last = null
        OfficeRibbonProbe.widths = emptyList()
        action()
        rule.waitUntil(5_000) { OfficeRibbonProbe.last != null }
        rule.waitForIdle()
        assertEquals("$tab: every tool measured", SlideRibbon.groups(tab).map { it.size }, OfficeRibbonProbe.widths.map { it.size })
        return OfficeRibbonProbe.last!!
    }

    /** The ribbon composable alone at 1280 dp: tab group, Shape context tab, Home's first tools, More; Shape's row once picked. */
    @Test fun ribbonComposesItsTabsAndRow() {
        var tab by mutableStateOf(SlideRibbon.Tab.HOME)
        val home = freshFit(SlideRibbon.Tab.HOME) {
            rule.setContent {
                SenkoTheme(darkTheme = false) {
                    Box(Modifier.requiredWidth(1280.dp)) { SlidesRibbon(model, tab, { tab = it }) }
                }
            }
        }
        rule.onNodeWithTag("slides.ribbon").assertExists()
        rule.onNodeWithTag("slides.ribbon.tabs").assertExists()
        rule.onNodeWithTag(SlideRibbon.Tab.SHAPE.testTag).assertExists()
        rule.onNodeWithTag(SlideRibbon.Tool.BOLD.testTag).assertExists()
        rule.onNodeWithTag("slides.ribbon.more").assertExists()
        assertEquals(OfficeRibbonFit.Fit(3, 0, true), home)
        val shape = freshFit(SlideRibbon.Tab.SHAPE) {
            rule.onNodeWithTag(SlideRibbon.Tab.SHAPE.testTag).performClick()
            rule.waitForIdle()
        }
        assertEquals(SlideRibbon.Tab.SHAPE, tab)
        assertEquals(OfficeRibbonFit.Fit(6, 0, false), shape)
        rule.onNodeWithTag(SlideRibbon.Tool.FILL.testTag).assertExists()
        rule.onNodeWithTag(SlideRibbon.Tool.MORE_TOOLS.testTag).assertExists()
        rule.onNodeWithTag("slides.ribbon.more").assertDoesNotExist()
    }

    /**
     * Review Focus 3, hosted (the twin of SlidesRibbonFitTest.longLabelsAt600AndLargeText): at 600 dp in German,
     * Russian and Japanese every tab is as wide as its title at the strip's style plus its 16 dp insets (the strip
     * scrolls rather than squeezing); each main tab is reached by scrolling the strip, lies inside its visible bounds
     * and opens on a tap; a newly opened Shape context tab comes into view by itself.
     */
    @Test fun ribbonTabsScrollWholeAt600InLongLanguages() {
        var language by mutableStateOf("de")
        var tab by mutableStateOf(SlideRibbon.Tab.HOME)
        var measurer: TextMeasurer? = null
        var titleStyle = TextStyle.Default
        var words: android.content.Context = app
        rule.setContent {
            val base = LocalContext.current
            val config = Configuration(LocalConfiguration.current).apply { setLocales(LocaleList.forLanguageTags(language)) }
            val localized = base.createConfigurationContext(config)
            CompositionLocalProvider(LocalContext provides localized, LocalConfiguration provides config) {
                SenkoTheme(darkTheme = false) {
                    // OfficeRibbonTabs' title style: the theme's text style at 15 sp, medium.
                    titleStyle = LocalTextStyle.current.merge(TextStyle(fontSize = 15.sp, fontWeight = FontWeight.Medium))
                    measurer = rememberTextMeasurer()
                    words = localized
                    Box(Modifier.requiredWidth(600.dp)) { SlidesRibbon(model, tab, { tab = it }) }
                }
            }
        }
        val density = app.resources.displayMetrics.density
        fun SemanticsNode.rect() = Rect(positionInRoot, size.toSize())
        for (code in listOf("de", "ru", "ja")) {
            language = code
            tab = SlideRibbon.Tab.HOME
            rule.waitForIdle()
            val viewport = rule.onNodeWithTag("slides.ribbon.tabs").fetchSemanticsNode().parent?.rect()
                ?: throw AssertionError("$code: the strip has no scroll container")
            // Home's tab row is the ribbon's width; the strip takes it up to Ask Senko's pill (Ask plan ruling 14).
            val row = rule.onNodeWithTag("slides.ribbon.tabrow").fetchSemanticsNode("$code: no tab row").rect()
            assertEquals("$code: the tab row is the ribbon's width", 600f * density, row.width, 2f)
            val pill = rule.onNodeWithTag("slides.ribbon.asksenko").fetchSemanticsNode("$code: no Ask Senko pill").rect()
            assertEquals("$code: the strip starts at the row's start", row.left, viewport.left, 2f)
            assertTrue("$code: the strip ends before Ask Senko: $viewport, $pill", viewport.right <= pill.left + 0.5f)
            assertTrue("$code: the pill ends inside the row: $pill in $row", pill.right <= row.right + 0.5f)
            for (each in SlideRibbon.tabs(SlideSelectionFormat.Context.SHAPE)) {
                val title = words.getString(SlidesWords.tab(each))
                val natural = rule.runOnUiThread { measurer!!.measure(title, titleStyle, softWrap = false, maxLines = 1).size.width }
                val width = rule.onNodeWithTag(each.testTag).fetchSemanticsNode("$code: no $each").size.width
                assertTrue("$code: $each (\"$title\") is squeezed: $width px for a $natural px title", width >= natural + 32 * density - 1)
            }
            // The strip as it is now: the pill is Home's alone, so the other tabs' strip is the row's whole width.
            fun strip() = rule.onNodeWithTag("slides.ribbon.tabs").fetchSemanticsNode().parent?.rect()
                ?: throw AssertionError("$code: the strip has no scroll container")
            for (each in SlideRibbon.MAIN_TABS) {
                rule.onNodeWithTag(each.testTag).performScrollTo()
                rule.waitForIdle()
                val r = rule.onNodeWithTag(each.testTag).fetchSemanticsNode().rect()
                val now = strip()
                assertTrue("$code: $each inside the strip: $r in $now", r.left >= now.left - 0.5f && r.right <= now.right + 0.5f)
                rule.onNodeWithTag(each.testTag).performClick()
                rule.waitForIdle()
                assertEquals("$code: the tap opened $each", each, tab)
                rule.onNodeWithTag(each.testTag).assertIsSelected()
            }
            // A selection opens the Shape tab (the editor's nextTab): it comes into view without a scroll.
            tab = SlideRibbon.Tab.SHAPE
            rule.waitForIdle()
            val shape = rule.onNodeWithTag(SlideRibbon.Tab.SHAPE.testTag).fetchSemanticsNode().rect()
            val now = strip()
            assertEquals("$code: off Home, the strip is the row's width again", 600f * density, now.width, 2f)
            assertTrue("$code: Shape came into view: $shape in $now", shape.left >= now.left - 0.5f && shape.right <= now.right + 0.5f)
        }
    }

    /**
     * Task 18 #6 / #7: in the long languages (de, tr, ms, es, pt-BR) every labelled ribbon tool of the View and Review
     * tabs (and every other tab, the Shape, Picture, Table and Chart context tabs included) shows its short label whole in the 72 dp button: no single word wider than the label's
     * 68 dp (TableButton: 2 dp inset either side, 10 sp medium) and the label within two lines. And the phone Aa header's
     * words fit one full line at 360 dp (slidesTabsFit), so the pills don't have to wrap. iOS twin:
     * SlidesRibbonViewTests.testLabelledToolsFitInLongLanguages.
     */
    @Test fun labelledToolsAndTheAaHeaderFitInLongLanguages() {
        var measurer: TextMeasurer? = null
        var labelStyle = TextStyle.Default
        var tabStyle = TextStyle.Default
        var density: androidx.compose.ui.unit.Density? = null
        rule.setContent {
            SenkoTheme(darkTheme = false) {
                measurer = rememberTextMeasurer()
                labelStyle = LocalTextStyle.current.merge(TextStyle(fontSize = 10.sp, fontWeight = FontWeight.Medium, lineHeight = 12.sp))
                tabStyle = androidx.compose.material3.MaterialTheme.typography.labelLarge
                density = androidx.compose.ui.platform.LocalDensity.current
            }
        }
        rule.waitForIdle()
        val d = density!!
        val room = with(d) { (SlideRibbon.LABELLED - 4).dp.roundToPx() }
        val tabSets = listOf(
            listOf(SlidesFormatTab.SLIDE, SlidesFormatTab.DESIGN, SlidesFormatTab.ANIMATE),
            listOf(SlidesFormatTab.TEXT, SlidesFormatTab.SHAPE, SlidesFormatTab.ARRANGE),
            listOf(SlidesFormatTab.PICTURE, SlidesFormatTab.ARRANGE),
            listOf(SlidesFormatTab.TABLE, SlidesFormatTab.TEXT),
            listOf(SlidesFormatTab.CHART, SlidesFormatTab.ARRANGE),
        )
        val failures = mutableListOf<String>()
        for (code in listOf("de", "tr", "ms", "es", "pt-BR")) {
            val config = Configuration(app.resources.configuration).apply { setLocales(LocaleList.forLanguageTags(code)) }
            val words = app.createConfigurationContext(config)
            val contexts = listOf(SlideSelectionFormat.Context.SHAPE, SlideSelectionFormat.Context.PICTURE,
                SlideSelectionFormat.Context.TABLE, SlideSelectionFormat.Context.CHART)
            val tools = contexts.flatMap { SlideRibbon.tabs(it) }.distinct().flatMap { SlideRibbon.groups(it).flatten() }
                .filter { it.width == SlideRibbon.LABELLED }.distinct()
            for (tool in tools) {
                val label = words.getString(SlidesWords.short(tool))
                rule.runOnUiThread {
                    for (word in label.split(' ', '\u00A0').filter { it.isNotEmpty() }) {
                        val w = measurer!!.measure(word, labelStyle, softWrap = false, maxLines = 1).size.width
                        if (w > room) failures += "$code ${tool.tag}: \"$word\" is $w px, over $room px"
                    }
                    val whole = measurer!!.measure(label, labelStyle, maxLines = 2,
                        constraints = androidx.compose.ui.unit.Constraints(maxWidth = room))
                    if (whole.hasVisualOverflow) failures += "$code ${tool.tag}: \"$label\" needs more than two lines"
                }
            }
            for (set in tabSets) {
                val labels = set.map { words.getString(SlidesWords.phoneTab(it)) }
                val widths = rule.runOnUiThread { labels.map { measurer!!.measure(it, tabStyle, maxLines = 1, softWrap = false).size.width } }
                if (!slidesTabsFit(labels, widths, 328.dp, d)) failures += "$code Aa header $labels doesn't fit 360 dp"
            }
        }
        assertTrue(failures.joinToString("\n"), failures.isEmpty())
    }

    /** Review Focus 5: nothing selected: no Shape tab, a saved Shape tab shows Home, Bold is disabled and reads Off. */
    @Test fun ribbonWithNothingSelectedLeavesTheTextToolsOff() {
        rule.runOnUiThread { model.command("edit.deselect") }
        settle()
        rule.setContent {
            SenkoTheme(darkTheme = false) {
                Box(Modifier.requiredWidth(1280.dp)) { SlidesRibbon(model, SlideRibbon.Tab.SHAPE, {}) }
            }
        }
        rule.onNodeWithTag(SlideRibbon.Tab.SHAPE.testTag).assertDoesNotExist()
        rule.onNodeWithTag(SlideRibbon.Tab.HOME.testTag).assertIsSelected()
        rule.onNodeWithTag(SlideRibbon.Tool.BOLD.testTag).assertIsNotEnabled()
        rule.onNodeWithTag(SlideRibbon.Tool.BOLD.testTag).assert(
            SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, app.getString(com.usesenko.app.R.string.office_toggle_off)),
        )
    }

    /** S4 carry: a ribbon toggle that is on has the selected state as well as "On" (shared FormatButton's selectedTrait). */
    @Test fun aToggleThatIsOnIsSelected() {
        rule.runOnUiThread { model.command("format.bold", JSONObject(SlideRibbon.params(SlideRibbon.Tool.BOLD, model.selectionFormat))) }
        settle()
        rule.setContent {
            SenkoTheme(darkTheme = false) {
                Box(Modifier.requiredWidth(1280.dp)) { SlidesRibbon(model, SlideRibbon.Tab.HOME, {}) }
            }
        }
        rule.onNodeWithTag(SlideRibbon.Tool.BOLD.testTag).assertIsSelected()
        rule.onNodeWithTag(SlideRibbon.Tool.ITALIC.testTag).assertIsNotSelected()
    }

    /**
     * Final review I2: Picture › Playback offers Relink for the deck's linked media only, and the row hands the router the
     * media item's id (7), not the video shape's (3). The state is the engine's, plus a linked and an embedded clip.
     */
    @Test fun playbackRelinksTheLinkedMediaItemById() {
        val state = JSONObject(model.state.toString())
        state.getJSONObject("slide").put("shapes", org.json.JSONArray().put(JSONObject("""{"id": 3, "kind": "video", "name": "Video 3", "media": {"id": 7, "video": true}}""")))
        state.getJSONObject("document").put("media", org.json.JSONArray()
            .put(JSONObject("""{"id": 7, "name": "clip.mp4", "type": "video/mp4", "linked": true}"""))
            .put(JSONObject("""{"id": 8, "name": "embedded.mp4", "type": "video/mp4", "linked": false}""")))
        rule.runOnUiThread { model.state = state }
        val asked = mutableListOf<Pair<String, Long?>>()
        val router = SlidesRouter({}, {}, { id, media -> asked += id to media }, {}, {})
        rule.setContent {
            SenkoTheme(darkTheme = false) {
                CompositionLocalProvider(LocalOfficeFormatPalette provides slidesFormatPalette(), LocalSlidesRouter provides router) {
                    SlidesToolView(model, SlideRibbon.Tool.PLAYBACK)
                }
            }
        }
        rule.onNodeWithTag("slides.ribbon.playback").performClick()
        rule.onNodeWithTag("slides.ribbon.playback.relink0").assertExists()
        assertTrue("one Relink row", rule.onAllNodesWithTag("slides.ribbon.playback.relink1").fetchSemanticsNodes().isEmpty())
        rule.onNodeWithText("clip.mp4", substring = true).assertExists()
        rule.onNodeWithTag("slides.ribbon.playback.relink0").performClick()
        rule.waitForIdle()
        assertEquals(listOf("media.relink" to 7L), asked)
    }

    /** Final review M4: the size menu has no Default (it set 18 pt), and no size reads "—" as on iOS. */
    @Test fun theSizeMenuHasNoDefaultAndNoSizeReadsADash() {
        rule.runOnUiThread { model.command("edit.deselect") }
        settle()
        rule.setContent {
            SenkoTheme(darkTheme = false) {
                CompositionLocalProvider(LocalOfficeFormatPalette provides slidesFormatPalette()) { SlidesToolView(model, SlideRibbon.Tool.SIZE) }
            }
        }
        rule.onNodeWithText("—").assertExists()
        rule.runOnUiThread { model.command("edit.selectAll") }
        settle()
        rule.onNodeWithTag("slides.ribbon.size").performClick()
        rule.onNodeWithTag("slides.ribbon.size.18").assertExists()
        rule.onAllNodesWithTag("slides.ribbon.size.Default").assertCountEquals(0)
    }

    /** Final review M5: a ribbon gallery is a labelled grid ("Shapes"), so TalkBack names the gallery a tile is in. */
    @Test fun aGalleryIsALabelledGrid() {
        rule.setContent {
            SenkoTheme(darkTheme = false) {
                CompositionLocalProvider(LocalOfficeFormatPalette provides slidesFormatPalette()) { SlidesToolView(model, SlideRibbon.Tool.SHAPE) }
            }
        }
        rule.onNodeWithTag("slides.ribbon.shape").performClick()
        rule.onNodeWithTag("slides.ribbon.shape.gallery").assertContentDescriptionEquals(app.getString(com.usesenko.app.R.string.deck_tool_shape))
    }

    /**
     * Final review M6: a review opened while the model is busy runs once it is free (it used to be dropped, leaving the
     * dialog empty), and closing it ends the review so later commands stop re-running its query.
     */
    @Test fun aReviewWaitsForABusyModelAndEndsWhenClosed() {
        var shown by mutableStateOf(true)
        rule.runOnUiThread { model.endReview(); model.busy = true }
        rule.setContent { SenkoTheme(darkTheme = false) { if (shown) SlidesReviewDialog(model, "review.spelling") { shown = false } } }
        rule.waitForIdle()
        Thread.sleep(300)
        assertEquals("nothing runs while busy", "", model.reviewKind)
        rule.runOnUiThread { model.busy = false }
        rule.waitUntil(10_000) { model.reviewKind == "review.spelling" }
        rule.onNodeWithTag("slides.review.done").performClick()
        rule.waitUntil(5_000) { model.reviewKind.isEmpty() }
    }

    /**
     * N1: a review closed while it waits for a busy model never starts. (That a later command doesn't revive an ended review
     * is M6's `aReviewWaitsForABusyModelAndEndsWhenClosed`; not repeated here, pre-flight D9.)
     */
    @Test fun aReviewClosedWhileItWaitsNeverStarts() {
        var shown by mutableStateOf(true)
        rule.runOnUiThread { model.endReview(); model.busy = true }
        rule.setContent { SenkoTheme(darkTheme = false) { if (shown) SlidesReviewDialog(model, "review.spelling") { shown = false } } }
        rule.waitForIdle()
        Thread.sleep(300)
        rule.runOnUiThread { shown = false }
        rule.waitForIdle()
        // The worker is held, so a review that did start would keep the model busy: "never ran" means never claimed.
        val hold = java.util.concurrent.CountDownLatch(1)
        try {
            rule.runOnUiThread { model.submit { hold.await() }; model.busy = false }
            Thread.sleep(800)
            assertFalse("the closed review never started its query", model.busy)
        } finally { hold.countDown() }
        settle()
        assertEquals("the closed review never ran", "", model.reviewKind)
        assertEquals("…and published nothing", 0, model.reviewResult.length())
    }

    /**
     * iOS parity (Task 6): a review ended while its query runs publishes nothing, neither its result nor its error. On the main
     * thread DeckModel.review starts the query before it returns (the model is free), so endReview lands mid-flight.
     */
    @Test fun aReviewEndedWhileItsQueryRunsPublishesNothing() {
        rule.runOnUiThread {
            model.endReview(); model.error = null
            model.review("review.spelling")
            assertTrue("the query is in flight", model.busy)
            model.endReview()
        }
        settle()
        Thread.sleep(300)
        assertEquals("the ended review published no result", "", model.reviewKind)
        assertEquals(0, model.reviewResult.length())
        rule.runOnUiThread {
            model.review("review.noSuchQuery")
            assertTrue("the failing query is in flight", model.busy)
            model.endReview()
        }
        settle()
        Thread.sleep(300)
        org.junit.Assert.assertNull("the ended review published no error", model.error)
        // The same failing query, not ended, does report it: the guard hides only an ended review's error.
        rule.runOnUiThread { model.review("review.noSuchQuery") }
        settle()
        assertNotNull("a live review's failure is shown", model.error)
        rule.runOnUiThread { model.endReview(); model.error = null }
    }

    /**
     * Review M3: an ended review's query that finishes after a newer review claimed the model can't clear the newer one's
     * busy. Public calls make the newer review wait for the old query, so the overlap is forced: the busy flag is released
     * by hand while the old query is held on the worker. The worker is held twice so the check lands between the two queries.
     */
    @Test fun anEndedReviewNeverFreesANewerReviewsBusy() {
        val first = java.util.concurrent.CountDownLatch(1)
        val between = java.util.concurrent.CountDownLatch(1)
        val reachedBetween = java.util.concurrent.CountDownLatch(1)
        // A failed check must still free the worker, or every later test waits on it.
        try { holdTheWorkerBetweenTwoReviews(first, between, reachedBetween) } finally { first.countDown(); between.countDown() }
        rule.waitUntil(10_000) { model.reviewKind == "review.spelling" }
        settle()
        assertFalse("the newer review freed its own busy", model.busy)
        rule.runOnUiThread { model.endReview() }
    }

    private fun holdTheWorkerBetweenTwoReviews(
        first: java.util.concurrent.CountDownLatch, between: java.util.concurrent.CountDownLatch, reachedBetween: java.util.concurrent.CountDownLatch,
    ) {
        rule.runOnUiThread {
            model.endReview()
            model.submit { first.await() }
            model.review("review.spelling").cancel()
            assertTrue("the old query is queued on the worker", model.busy)
            model.endReview()
            model.submit { reachedBetween.countDown(); between.await() }
            model.busy = false
            model.review("review.spelling")
            assertTrue("the newer review claimed the model", model.busy)
        }
        first.countDown()
        assertTrue(reachedBetween.await(10, java.util.concurrent.TimeUnit.SECONDS))
        Thread.sleep(200)
        rule.waitForIdle()
        assertTrue("the ended review's finish left the newer review's busy alone", model.busy)
        assertEquals("…and published nothing", "", model.reviewKind)
    }

    /** Every S3 word is translated in the long and the CJK languages, and Meta+/ groups in them (spec §6). */
    @Test fun theS3WordsAreTranslated() {
        val names = listOf(R.string.deck_key_nudge_left, R.string.deck_key_nudge_down_far, R.string.deck_canvas_select, R.string.deck_canvas_scribble,
            R.string.deck_canvas_fit, R.string.deck_canvas_select_multiple, R.string.deck_path_finish, R.string.deck_canvas_tools,
            R.string.deck_canvas_draw, R.string.deck_hide_keyboard, R.string.deck_shortcuts_clipboard, R.string.deck_shortcuts_slides)
        val english = names.map(app::getString)
        for (code in listOf("de", "ru", "ja")) {
            val config = Configuration(app.resources.configuration).apply { setLocales(LocaleList.forLanguageTags(code)) }
            val words = app.createConfigurationContext(config)
            names.zip(english).forEach { (name, en) -> org.junit.Assert.assertNotEquals("$code: ${app.resources.getResourceEntryName(name)}", en, words.getString(name)) }
            val groups = com.usesenko.app.decks.office.SlideKeys.helperGroups(words)
            org.junit.Assert.assertEquals(5, groups.size)
            org.junit.Assert.assertTrue("$code: localized group labels", groups.none { it.label.toString() in listOf("Clipboard", "Edit", "Slides") })
            // Ruling 24 (pre-flight D18): Ctrl+A's label is the framework's own Select All, which Android localizes.
            val selectAll = groups.flatMap { it.items }.single { it.keycode == android.view.KeyEvent.KEYCODE_A && it.modifiers == android.view.KeyEvent.META_CTRL_ON }
            org.junit.Assert.assertEquals("$code: Select All is the framework's word", words.getString(android.R.string.selectAll), selectAll.label.toString())
            org.junit.Assert.assertNotEquals("$code: Select All is localized", app.getString(android.R.string.selectAll), selectAll.label.toString())
        }
    }

    /**
     * S4 Task 9: the canvas tools' and the keyboard bar's tips wrap no button in a nameless long-click node of their own
     * (Material's TooltipBox input did; the audit found three on the canvas tools). A hold shows the tip and is not a tap;
     * a tap still is.
     */
    @Test fun tipsAddNoNamelessNodeAndAHoldIsNotATap() {
        val formats = mutableListOf<String>()
        rule.setContent {
            SenkoTheme(darkTheme = false) {
                Column {
                    com.usesenko.app.decks.office.SlidesCanvasTools(model, 1f, {})
                    com.usesenko.app.decks.office.SlidesKeyboardBar(model.selectionFormat, true, { formats += it }, {})
                }
            }
        }
        rule.waitForIdle()
        val actions = androidx.compose.ui.semantics.SemanticsActions
        val actionable = rule.onAllNodes(SemanticsMatcher.keyIsDefined(actions.OnClick) or SemanticsMatcher.keyIsDefined(actions.OnLongClick))
            .fetchSemanticsNodes()
        assertTrue("buttons on screen", actionable.size >= 8)
        for (node in actionable) {
            val name = listOfNotNull(node.config.getOrNull(SemanticsProperties.ContentDescription)?.joinToString(),
                node.config.getOrNull(SemanticsProperties.Text)?.joinToString()).joinToString()
            assertTrue("a button with no name: ${node.config}", name.isNotBlank())
        }
        // The keyboard bar: a hold on Bold shows its tip and leaves Bold alone; a tap toggles it.
        rule.onNodeWithTag("slides.keyboard.bold").performTouchInput { longClick() }
        rule.waitForIdle()
        assertTrue("a hold is not a tap: $formats", formats.isEmpty())
        rule.onNodeWithTag("slides.keyboard.bold").performClick()
        rule.waitForIdle()
        assertEquals(1, formats.size)
        // Draw: a hold shows its tip ("Draw"), not its menu; a tap opens the menu.
        val draw = app.getString(R.string.deck_canvas_draw)
        rule.waitUntil(5_000) { rule.onAllNodes(androidx.compose.ui.test.hasText(draw)).fetchSemanticsNodes().isEmpty() }
        rule.onNodeWithTag("slides.canvas.tool.draw").performTouchInput { longClick() }
        rule.waitUntil(3_000) { rule.onAllNodes(androidx.compose.ui.test.hasText(draw)).fetchSemanticsNodes().isNotEmpty() }
        rule.onAllNodesWithTag("slides.canvas.tool.draw.highlighter").assertCountEquals(0)
        rule.waitUntil(5_000) { rule.onAllNodes(androidx.compose.ui.test.hasText(draw)).fetchSemanticsNodes().isEmpty() }
        rule.onNodeWithTag("slides.canvas.tool.draw").performClick()
        rule.waitForIdle()
        rule.onNodeWithTag("slides.canvas.tool.draw.highlighter").assertExists()
    }

    /**
     * Review round 1: Select has no tip, and its own hold (Select Multiple's menu) still wins; a drag that starts on a
     * keyboard-bar button scrolls the bar, with no tip and no toggle; a pointer's hover shows a tip and leaving hides it.
     */
    @Test fun aHoldOnSelectOpensItsMenuADragScrollsTheBarAndHoverShowsATip() {
        val formats = mutableListOf<String>()
        rule.setContent {
            SenkoTheme(darkTheme = false) {
                Column {
                    com.usesenko.app.decks.office.SlidesCanvasTools(model, 1f, {})
                    // Narrow, so the bar's buttons scroll.
                    Box(Modifier.requiredWidth(200.dp)) { com.usesenko.app.decks.office.SlidesKeyboardBar(model.selectionFormat, true, { formats += it }, {}) }
                }
            }
        }
        rule.waitForIdle()
        val selectMultiple = app.getString(R.string.deck_canvas_select_multiple)
        val select = app.getString(R.string.deck_canvas_select)
        rule.onNodeWithTag("slides.canvas.tool.select").performTouchInput { longClick() }
        rule.waitUntil(5_000) { rule.onAllNodes(androidx.compose.ui.test.hasText(selectMultiple) and androidx.compose.ui.test.hasClickAction()).fetchSemanticsNodes().isNotEmpty() }
        assertTrue("Select has no tip", rule.onAllNodes(androidx.compose.ui.test.hasText(select)).fetchSemanticsNodes().isEmpty())
        androidx.test.espresso.Espresso.pressBack()
        rule.waitForIdle()
        // A drag from Bold to the left scrolls the bar: the bar's last toggle moves left, nothing toggles and no tip shows.
        val bold = app.getString(R.string.office_bold)
        val before = rule.onNodeWithTag("slides.keyboard.numbering").fetchSemanticsNode().positionInRoot.x
        rule.onNodeWithTag("slides.keyboard.bold").performTouchInput {
            down(center)
            repeat(10) { moveBy(androidx.compose.ui.geometry.Offset(-12f * density, 0f), delayMillis = 30) }
            up()
        }
        rule.waitForIdle()
        val after = rule.onNodeWithTag("slides.keyboard.numbering").fetchSemanticsNode().positionInRoot.x
        assertTrue("the bar scrolled: $before -> $after", after < before - 20 * app.resources.displayMetrics.density)
        assertTrue("a drag is not a tap: $formats", formats.isEmpty())
        assertTrue("a drag shows no tip", rule.onAllNodes(androidx.compose.ui.test.hasText(bold)).fetchSemanticsNodes().isEmpty())
        // Hover: a mouse over Zoom shows its tip, and leaving hides it.
        val zoom = app.getString(R.string.deck_canvas_zoom)
        rule.onNodeWithTag("slides.canvas.tool.zoom").performMouseInput { enter(center); moveTo(center) }
        rule.waitUntil(3_000) { rule.onAllNodes(androidx.compose.ui.test.hasText(zoom)).fetchSemanticsNodes().isNotEmpty() }
        rule.onNodeWithTag("slides.canvas.tool.zoom").performMouseInput { exit(androidx.compose.ui.geometry.Offset(-10f, -10f)) }
        rule.waitUntil(3_000) { rule.onAllNodes(androidx.compose.ui.test.hasText(zoom)).fetchSemanticsNodes().isEmpty() }
    }

    /**
     * S4 Task 9 (lessons (a) and (b) of iOS Task 8): the ribbon's labelled tiles in [languages] at font scale [scale], [width]
     * dp wide, on every tab. Each caption breaks only where a line may break (never inside a Russian or German word;
     * Japanese between characters), shows all its words in at most two lines inside its tile and the row, and keeps at
     * least 2 dp inside the tile, so neighbouring captions stay 8 dp apart or more (6 dp inside, 16 dp apart, when its
     * words allow: SlidesCaptionTest). Fix round 1: a labelled tile is 72 dp, or wider (to 96 dp) for a long word, and the
     * row still fits: every tool it shows lies inside it without overlapping the next, and when a tool of the tab is not
     * on the row, More is. [cases] are (ribbon width in dp, languages). Returns what failed.
     */
    private fun captionProblems(scale: Float, cases: List<Pair<Int, List<String>>>): List<String> {
        var language by mutableStateOf(cases.first().second.first())
        var tab by mutableStateOf(SlideRibbon.Tab.HOME)
        var width by mutableStateOf(cases.first().first)
        rule.setContent {
            val base = LocalContext.current
            val config = Configuration(LocalConfiguration.current).apply { setLocales(LocaleList.forLanguageTags(language)) }
            val localized = base.createConfigurationContext(config)
            val d = androidx.compose.ui.platform.LocalDensity.current
            CompositionLocalProvider(LocalContext provides localized, LocalConfiguration provides config,
                androidx.compose.ui.platform.LocalDensity provides androidx.compose.ui.unit.Density(d.density, scale)) {
                SenkoTheme(darkTheme = false) { Box(Modifier.requiredWidth(width.dp)) { SlidesRibbon(model, tab, { tab = it }) } }
            }
        }
        val density = app.resources.displayMetrics.density
        val problems = mutableListOf<String>()
        fun texts(n: SemanticsNode): List<SemanticsNode> =
            n.children.flatMap { c -> if (c.config.contains(androidx.compose.ui.semantics.SemanticsActions.GetTextLayoutResult)) listOf(c) else texts(c) }
        for ((w, languages) in cases) for (code in languages) {
            width = w
            language = code
            val locale = java.util.Locale.forLanguageTag(code)
            for (each in SlideRibbon.tabs(SlideSelectionFormat.Context.SHAPE)) {
                tab = each
                rule.waitForIdle()
                val row = rule.onNodeWithTag("slides.ribbon.tools", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
                var previous: Pair<String, Float>? = null
                var shown = 0
                // The row's fit: what it places lies inside it, in order, without overlap; what it does not is behind More.
                val tools = SlideRibbon.groups(each).flatten().distinct()
                val placed = tools.mapNotNull { tool ->
                    rule.onAllNodesWithTag(tool.testTag, useUnmergedTree = true).fetchSemanticsNodes().firstOrNull { it.layoutInfo.isPlaced }?.let { tool to it.boundsInRoot }
                }
                for ((tool, b) in placed) {
                    if (b.left < row.left - 0.5f || b.right > row.right + 0.5f) problems += "$scale/$w/$code/${each.tag}/${tool.tag}: $b is outside the row $row"
                }
                placed.sortedBy { it.second.left }.zipWithNext().forEach { (a, b) ->
                    if (b.second.left < a.second.right - 0.5f) problems += "$scale/$w/$code/${each.tag}: ${a.first.tag} overlaps ${b.first.tag}"
                }
                val missing = tools.map { it.tag } - placed.map { it.first.tag }.toSet()
                if (missing.isNotEmpty()) {
                    val more = rule.onAllNodesWithTag("slides.ribbon.more", useUnmergedTree = true).fetchSemanticsNodes().firstOrNull { it.layoutInfo.isPlaced }
                    if (more == null) problems += "$scale/$w/$code/${each.tag}: $missing are neither on the row nor behind More"
                    else if (more.boundsInRoot.right > row.right + 0.5f) problems += "$scale/$w/$code/${each.tag}: More ${more.boundsInRoot} is outside the row $row"
                }
                for (tool in tools) {
                    val tile = rule.onAllNodesWithTag(tool.testTag, useUnmergedTree = true).fetchSemanticsNodes().firstOrNull { it.layoutInfo.isPlaced }
                    if (tile == null || tool.width != SlideRibbon.LABELLED) { previous = null; continue }
                    shown++
                    val name = "$scale/$w/$code/${each.tag}/${tool.tag}"
                    val t = tile.boundsInRoot
                    val tileDp = t.width / density
                    // The size field grows with its text (not a labelled tile).
                    if (tool.action != SlideRibbon.Action.FIELD && (tileDp < SlideRibbon.LABELLED - 0.5 || tileDp > SlidesCaption.MAX_TILE + 0.5)) problems += "$name: the tile is $tileDp dp wide"
                    if (t.top < row.top - 0.5f || t.bottom > row.bottom + 0.5f) problems += "$name: the tile $t leaves the row $row"
                    val caption = texts(tile).singleOrNull() ?: run { problems += "$name: no caption"; null } ?: continue
                    val results = mutableListOf<androidx.compose.ui.text.TextLayoutResult>()
                    rule.runOnUiThread { caption.config[androidx.compose.ui.semantics.SemanticsActions.GetTextLayoutResult].action?.invoke(results) }
                    val layout = results.single()
                    val text = layout.layoutInput.text.text
                    val c = caption.boundsInRoot
                    if (layout.lineCount > 2) problems += "$name: ${layout.lineCount} lines"
                    if (layout.getLineEnd(layout.lineCount - 1, visibleEnd = true) < text.trimEnd().length) problems += "$name: \"$text\" is cut"
                    if (layout.didOverflowHeight || c.bottom > t.bottom + 0.5f) problems += "$name: \"$text\" overflows its tile ($c in $t; " +
                        "${layout.size} for ${layout.multiParagraph.height} px in ${layout.layoutInput.constraints}, ${layout.layoutInput.style.fontSize}/${layout.layoutInput.style.lineHeight})"
                    val breaks = java.text.BreakIterator.getLineInstance(locale).apply { setText(text) }
                    for (line in 0 until layout.lineCount - 1) {
                        val at = layout.getLineEnd(line)
                        if (!breaks.isBoundary(at)) problems += "$name: \"$text\" breaks inside a word at $at"
                    }
                    // The glyphs, line by line, inside the tile with 2 dp to spare.
                    val lefts = (0 until layout.lineCount).map { c.left + layout.getLineLeft(it) }
                    val rights = (0 until layout.lineCount).map { c.left + layout.getLineRight(it) }
                    val inset = 2 * density - 0.5f
                    if (lefts.min() < t.left + inset || rights.max() > t.right - inset) {
                        problems += "$name: \"$text\" ${lefts.min() - t.left}..${t.right - rights.max()} px from its tile's edges"
                    }
                    previous?.let { (other, right) ->
                        val gap = (lefts.min() - right) / density
                        if (gap < 8f - 0.1f) problems += "$name: %.1f dp from $other's caption".format(gap)
                    }
                    previous = tool.tag to rights.max()
                }
                if (w >= 1280 && shown == 0 && tools.any { it.width == SlideRibbon.LABELLED }) problems += "$scale/$w/$code/${each.tag}: no labelled tile shown"
            }
        }
        return problems
    }

    @Test fun ribbonCaptionsBreakBetweenWordsAndKeepClearInLongLanguages() {
        val problems = captionProblems(1f, listOf(1280 to listOf("de", "ru", "ja", "pl", "fr", "ro", "fil"),
            360 to listOf("de", "ru", "pl"), 600 to listOf("de", "ru", "pl")))
        assertTrue(problems.joinToString("\n"), problems.isEmpty())
    }

    /** Lesson (b): at font scale 2.0 the tiles, their icons and captions stay inside the fixed row, and the row still fits. */
    @Test fun ribbonCaptionsStayInTheRowAtTheLargestFontScale() {
        val problems = captionProblems(2f, listOf(360 to listOf("de", "ru", "pl"), 600 to listOf("de", "ru", "pl"), 1280 to listOf("de", "ru")))
        assertTrue(problems.joinToString("\n"), problems.isEmpty())
    }
}
