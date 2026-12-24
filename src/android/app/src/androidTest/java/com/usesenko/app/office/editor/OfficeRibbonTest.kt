package com.usesenko.app.office.editor

import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.ViewRootForTest
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.office.core.OfficeRibbonFit
import com.usesenko.app.office.docs.editor.DocsPos
import com.usesenko.app.ui.theme.SenkoTheme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The ribbon (SPEC "Wide layout, ribbon, shortcuts and pointer" 5; plan rulings 6–8): the format
 * sheet's own controls in one row per tab, trailing groups in More when they don't fit, a Table tab
 * only while WordCraft's caret is in a table, and the same commands as the sheet. Sized test-side: a
 * fixed-width box in the editor's Activity, with a model of its own on WordCraft. iOS mirror: OfficeRibbonTests.
 */
@RunWith(AndroidJUnit4::class)
class OfficeRibbonTest {
    private lateinit var support: OfficeEditorTestSupport
    private var host: OpenedEditor? = null

    @Before fun setUp() {
        support = OfficeEditorTestSupport("office-ribbon-test")
        OfficeRibbonProbe.last = null
        host = openEditorScreen(support.store.create("Host", OfficeTestAssets.file("templates/blank.docx").readBytes()))
    }

    @After fun tearDown() {
        host?.close()
        host = null
        support.release()
    }

    /** Shows [content] in a box [width] dp wide (wider than the phone's window if need be), tags exposed. */
    private fun show(width: Int, content: @Composable () -> Unit) {
        onMain {
            (host!!.activity as ComponentActivity).setContent {
                SenkoTheme(darkTheme = false) {
                    Box(Modifier.fillMaxSize().semantics { testTagsAsResourceId = true }) {
                        Box(Modifier.wrapContentWidth(Alignment.Start, unbounded = true).requiredWidth(width.dp)) { content() }
                    }
                }
            }
        }
        idle(500)
    }

    /**
     * The placed Compose node tagged [tag] in the Activity's windows, read from the semantics tree:
     * a box wider than the phone's window reaches past its edge, where UiAutomation reports nothing.
     * Nodes that are composed but not placed (the ribbon's items in More) don't count.
     */
    private fun placed(tag: String): SemanticsNode? = onMain {
        val roots = mutableListOf<ViewRootForTest>()
        fun find(view: android.view.View) {
            if (view is ViewRootForTest) roots += view
            if (view is android.view.ViewGroup) for (i in 0 until view.childCount) find(view.getChildAt(i))
        }
        find(host!!.activity.window.decorView)
        fun search(node: SemanticsNode): SemanticsNode? {
            if (!node.layoutInfo.isPlaced) return null
            if (node.config.getOrNull(SemanticsProperties.TestTag) == tag) return node
            for (child in node.children) search(child)?.let { return it }
            return null
        }
        roots.firstNotNullOfOrNull { search(it.semanticsOwner.unmergedRootSemanticsNode) }
    }

    /** Clicks [tag] through its semantics action, as TalkBack would (it may be past the window's edge). */
    private fun press(tag: String) {
        val target = waitFor { placed(tag) } ?: throw AssertionError("no placed node $tag")
        onMain { check(target.config[SemanticsActions.OnClick].action!!.invoke()) { "$tag refused the click" } }
        idle(300)
    }

    private fun ribbon(model: OfficeEditorModel, width: Int, start: RibbonTab = RibbonTab.HOME) = show(width) {
        var tab by remember { mutableStateOf(start) }
        OfficeRibbon(model, tab, { tab = it })
    }

    /** A model on WordCraft with "Hello world" selected. */
    private fun selected(): OfficeEditorModel = runBlocking(Dispatchers.Main) {
        support.openOnWordCraft("Hello world").apply { selectInBlock(0, 0, 11) }
    }

    /** What a command left: WordCraft's Markdown, the selection's format and how many edits it made. */
    private fun outcome(model: OfficeEditorModel, revision: Long): Triple<String, OfficeEditorModel.SelectionFormat, Long> =
        runBlocking(Dispatchers.Main) {
            val markdown = model.shownMarkdown()
            Triple(markdown, model.format, model.wordcraft!!.revision - revision)
        }

    private val homeTags = listOf(
        "office.format.font", "office.format.size", "office.format.bold", "office.format.italic", "office.format.underline",
        "office.format.strike", "office.format.superscript", "office.format.subscript", "office.format.highlight", "office.format.color",
        "office.format.clear", "office.format.left", "office.format.center", "office.format.right", "office.format.justify",
        "office.format.bullets", "office.format.numbering", "office.format.outdent", "office.format.indent",
    )

    @Test fun ribbonShowsTheSheetsControlsInOneRow() {
        val model = selected()
        ribbon(model, 1194)
        assertNotNull(waitFor { node("office.ribbon") })
        assertEquals(OfficeRibbonFit.Fit(5, 0, false), waitFor { OfficeRibbonProbe.last })
        assertNull("nothing in More", placed("office.ribbon.more"))
        val nodes = homeTags.map { tag -> placed(tag) ?: throw AssertionError("$tag isn't in the row") }
        // One row: every control centered on the same line, left to right in the sheet's order.
        val centers = onMain { nodes.map { it.boundsInRoot.center } }
        assertTrue("one row: $centers", centers.maxOf { it.y } - centers.minOf { it.y } < 4f)
        assertEquals("in order", centers.map { it.x }.sorted(), centers.map { it.x })
        // Review I1: the size field is its full width and draws its value ("11 pt": WordCraft's size of the
        // selection), not only its ▾.
        val size = nodes[homeTags.indexOf("office.format.size")]
        val points = onMain { model.displayedPoints } ?: throw AssertionError("no size for the selection")
        val shown = "$points pt"
        onMain {
            val density = host!!.activity.resources.displayMetrics.density
            assertTrue("the size field is 88 dp: ${size.size.width / density}", size.size.width / density >= 87f)
            fun texts(node: SemanticsNode): List<SemanticsNode> =
                listOfNotNull(node.takeIf { it.config.getOrNull(SemanticsProperties.Text) != null }) + node.children.flatMap(::texts)
            val value = texts(size).firstOrNull { node -> node.config[SemanticsProperties.Text].any { it.text == shown } }
                ?: throw AssertionError("no \"$shown\" in the size field")
            assertTrue("the value is drawn: ${value.size}", value.size.width > 0)
        }
    }

    @Test fun overflowMovesTrailingGroupsToMore() {
        ribbon(selected(), 700)
        val fit = waitFor { OfficeRibbonProbe.last } ?: throw AssertionError("no fit")
        assertTrue("More shows: $fit", fit.more)
        assertTrue("whole groups first: $fit", fit.groups in 1..4)
        assertNotNull(placed("office.ribbon.more"))
        assertNotNull("the first group stays", placed("office.format.font"))
        assertNull("the last group is in More", placed("office.format.indent"))
        // Review M4: More says whether it is open.
        assertEquals("Collapsed", placed("office.ribbon.more")!!.let { more -> onMain { more.config.getOrNull(SemanticsProperties.StateDescription) } })
        press("office.ribbon.more")
        assertEquals("Expanded", placed("office.ribbon.more")!!.let { more -> onMain { more.config.getOrNull(SemanticsProperties.StateDescription) } })
        assertNotNull(waitFor { node("office.ribbon.more.menu") })
        assertNotNull("More holds it", waitFor { node("office.format.indent") })
    }

    /**
     * The ribbon's tabs are text tabs, as Word's ribbon (coordinator item from the Fold check): no pill,
     * border or fill; the selected one has an accent underline; each is a 48 dp target; they start at the
     * page's left edge. Still tabs for TalkBack: role Tab, selected, and their place in the group.
     */
    @Test fun ribbonTabsAreTextTabs() {
        ribbon(selected(), 841)
        val density = screenDensity().toFloat()
        val tags = listOf("office.ribbon.tab.home", "office.ribbon.tab.insert", "office.ribbon.tab.styles")
        val nodes = tags.map { waitFor { node(it) } ?: throw AssertionError("no $it") }
        assertTrue("Home is selected", nodes[0].isSelected)
        assertFalse(nodes[1].isSelected)
        for ((index, tab) in nodes.withIndex()) {
            assertEquals("tab $index's place", index, tab.collectionItemInfo?.columnIndex)
            assertTrue("${tags[index]} is a 48 dp target", widthDp(tab) >= 47.5 && boundsDp(tab).height() >= 47.5)
        }
        assertEquals("a group of six tabs", 6, node("office.ribbon.tab")?.collectionInfo?.columnCount)
        val bounds = nodes.map { android.graphics.Rect().also(it::getBoundsInScreen) }
        assertTrue("left-aligned from the page's edge", bounds[0].left <= 16 * density)
        val shot = androidx.test.platform.app.InstrumentationRegistry.getInstrumentation().uiAutomation.takeScreenshot()
        try {
            fun isAccent(pixel: Int) = Math.abs(android.graphics.Color.red(pixel) - 0xAF) < 24 &&
                Math.abs(android.graphics.Color.green(pixel) - 0x45) < 24 && Math.abs(android.graphics.Color.blue(pixel) - 0x1F) < 24
            fun isWhite(pixel: Int) = android.graphics.Color.red(pixel) > 245 && android.graphics.Color.green(pixel) > 245 && android.graphics.Color.blue(pixel) > 245
            val home = bounds[0]
            val underline = home.bottom - (1.5f * density).toInt()
            assertTrue("an accent underline under the selected tab", isAccent(shot.getPixel(home.centerX(), underline)))
            assertTrue("no fill behind the selected tab", isWhite(shot.getPixel(home.left + (3 * density).toInt(), home.top + (4 * density).toInt())))
            val insert = bounds[1]
            assertTrue("no underline under the others", isWhite(shot.getPixel(insert.centerX(), insert.bottom - (1.5f * density).toInt())))
            assertTrue("no border between tabs", isWhite(shot.getPixel(home.right, home.top + (4 * density).toInt())))
        } finally {
            shot.recycle()
        }
    }

    @Test fun tableTabOnlyInATable() {
        val model = runBlocking(Dispatchers.Main) {
            support.openOnWordCraft("Before\n\n| A | B |\n|---|---|\n| C | D |\n\nAfter").apply { selectInBlock(0, 0, 0) }
        }
        ribbon(model, 1194)
        assertNotNull(waitFor { node("office.ribbon.tab.home") })
        assertNull("no Table tab outside a table", node("office.ribbon.tab.table"))
        val cell = DocsPos(listOf(1, 0, 0, 0), 0)
        runBlocking(Dispatchers.Main) { model.wordcraft!!.select(cell, cell); model.wordcraft!!.idle() }
        // Through its semantics: after six tabs, Table is past a phone screen's edge in this 1194 dp host.
        press("office.ribbon.tab.table")
        assertEquals(true, placed("office.ribbon.tab.table")?.let { onMain { it.config.getOrNull(SemanticsProperties.Selected) } })
        for (tag in listOf("rowAbove", "rowBelow", "columnLeft", "columnRight", "deleteRow", "deleteColumn", "deleteTable")) {
            assertNotNull("office.ribbon.table.$tag", placed("office.ribbon.table.$tag"))
        }
        press("office.ribbon.table.rowBelow")
        val markdown = runBlocking(Dispatchers.Main) { model.shownMarkdown() }
        assertEquals("three rows: $markdown", 3, markdown.lines().count { it.trimStart().startsWith("|") && !it.contains("---") })
        // The caret leaves the table: so does the tab, and Home is selected.
        runBlocking(Dispatchers.Main) { model.selectInBlock(0, 0, 0) }
        idle(300)
        assertNull(placed("office.ribbon.tab.table"))
        assertTrue(waitFor { node("office.ribbon.tab.home")?.takeIf { it.isSelected } } != null)
    }

    @Test fun ribbonButtonsCallTheSameCommandsAsTheSheet() {
        for ((tag, tab) in listOf(
            "office.format.bold" to RibbonTab.HOME, "office.format.center" to RibbonTab.HOME,
            "office.format.bullets" to RibbonTab.HOME, "office.format.style.Heading1" to RibbonTab.STYLES,
        )) {
            val byRibbon = selected()
            val ribbonStart = onMain { byRibbon.wordcraft!!.revision }
            ribbon(byRibbon, 1194, tab)
            press(tag)
            val bySheet = selected()
            val sheetStart = onMain { bySheet.wordcraft!!.revision }
            // The sheet's content, as the side panel lays it out (the modal sheet is the same content in a window of its own).
            show(400) { OfficeFormatPanel(bySheet, onDismiss = {}, tab = tab.ordinal) }
            press(tag)
            val ribbonOutcome = outcome(byRibbon, ribbonStart)
            assertTrue("$tag changed something", ribbonOutcome.third > 0)
            assertEquals(tag, outcome(bySheet, sheetStart), ribbonOutcome)
            support.release()
        }
    }

    /**
     * Task 6 fix round 1 (F2): a document's font name is data of any length. At the narrowest page width (668 dp)
     * a 60-character name is cut at its tail ("…") inside a field at most 200 dp wide, its ▾ still shows, the
     * ribbon fits, Home isn't emptied into More (its first group stays in the row; before, the field took the
     * whole row and every item went to More), and TalkBack still reads the whole name.
     */
    @Test fun aLongFontNameIsCutAtItsTailAndKeepsHomeInTheRow() {
        val name = List(4) { "Wide Font Name" }.joinToString(" ") + " Bold"
        assertTrue(name.length >= 60)
        val model = selected().also { m -> runBlocking(Dispatchers.Main) { m.setFont(name); m.wordcraft!!.idle() } }
        assertEquals(name, onMain { model.format.font })
        ribbon(model, 668)
        val fit = waitFor { OfficeRibbonProbe.last } ?: throw AssertionError("no fit")
        assertTrue("Home isn't emptied into More: $fit", fit.groups >= 1)
        val density = onMain { host!!.activity.resources.displayMetrics.density }
        val font = waitFor { placed("office.format.font") } ?: throw AssertionError("the font field isn't in the row")
        val ribbonNode = placed("office.ribbon") ?: throw AssertionError("no ribbon")
        val firstGroup = listOf("office.format.font", "office.format.size").map { placed(it) ?: throw AssertionError("$it left the row") }
        onMain {
            val width = font.size.width / density
            assertTrue("the field is 120 to 200 dp: $width", width in 119.5f..200.5f)
            assertTrue("TalkBack reads the whole name", font.config[SemanticsProperties.ContentDescription].single().endsWith(name))
            val ribbonBounds = ribbonNode.boundsInRoot
            for (node in firstGroup) {
                val bounds = node.boundsInRoot
                assertTrue("$bounds inside $ribbonBounds", bounds.right <= ribbonBounds.right + 1 && bounds.left >= ribbonBounds.left - 1)
            }
            // The name is cut at its tail with an ellipsis, inside the field, and the ▾ keeps its room.
            fun texts(node: SemanticsNode): List<SemanticsNode> =
                listOfNotNull(node.takeIf { it.config.getOrNull(SemanticsActions.GetTextLayoutResult) != null }) + node.children.flatMap(::texts)
            val text = texts(font).single()
            val layouts = mutableListOf<androidx.compose.ui.text.TextLayoutResult>()
            text.config[SemanticsActions.GetTextLayoutResult].action!!.invoke(layouts)
            assertTrue("the name ends in an ellipsis", layouts.single().isLineEllipsized(0))
            assertTrue("the text ends before the ▾", text.boundsInRoot.right <= font.boundsInRoot.right - 20 * density)
        }
    }
}
