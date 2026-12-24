package com.usesenko.app.office.editor

import android.os.Bundle
import android.view.accessibility.AccessibilityNodeInfo
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.OfficeEnvironment
import com.usesenko.app.office.core.DocumentSession
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.docs.editor.DocsEditorContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * Docs' editor tools on the real editor screen, phone layout: the tool bar's More with Review, Layout and View, the
 * contextual tools of a chart, a diagram, a form field, a header and WordArt, their forms, and Find's options. Each
 * walk clicks the controls a person would (by tag, through accessibility) and checks what the editor shows next. A
 * screenshot of each state is left in /data/local/tmp/office-shots as `android-docs-tools-<state>.png`.
 * iOS mirror: OfficeDocsToolsUITests.
 */
@RunWith(AndroidJUnit4::class)
class OfficeDocsToolsScreenTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    /** The app's own Documents folder, so the editor saves what the tools make. */
    private lateinit var store: DocumentStore
    private val created = mutableListOf<File>()
    private var opened: OpenedEditor? = null

    @Before fun setUp() {
        resetWindow()
        store = OfficeEnvironment.store(instrumentation.targetContext)
        shell("mkdir -p $SHOTS")
    }

    @After fun tearDown() {
        resetWindow()
        opened?.close()
        opened = null
        created.forEach { runCatching { store.delete(it) } }
        created.clear()
    }

    // Helpers

    private fun open(text: String): OpenedEditor {
        val file = store.create("Tools", OfficeTestAssets.file("templates/blank.docx").readBytes()).also { created += it }
        val editor = openEditorScreen(file).also { opened = it }
        runBlocking(Dispatchers.Main) { editor.model.typeOnWordCraft(text) }
        editor.settle()
        return editor
    }

    private fun shot(name: String) {
        idle(500)
        shell("screencap -p $SHOTS/android-docs-tools-$name.png")
    }

    private fun context(editor: OpenedEditor): DocsEditorContext = onMain { editor.canvas.session.context }

    private fun text(editor: OpenedEditor): String = runBlocking(Dispatchers.Main) { editor.model.shownMarkdown() }

    private fun scrollable(node: AccessibilityNodeInfo): AccessibilityNodeInfo? {
        if (node.isScrollable) return node
        for (i in 0 until node.childCount) node.getChild(i)?.let { child -> scrollable(child)?.let { return it } }
        return null
    }

    /** Scrolls the format sheet until the node tagged [tag] is there: down its list, then back up it. */
    private fun reach(tag: String) {
        for (action in listOf(AccessibilityNodeInfo.ACTION_SCROLL_FORWARD, AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD)) {
            repeat(12) {
                if (node(tag) != null) return
                val list = node("office.format.sheet")?.let(::scrollable) ?: return
                if (!list.performAction(action)) return@repeat
                idle(250)
            }
        }
    }

    /** Clicks the tool [id] (a tile, or an open menu's entry), then waits for WordCraft. */
    private fun tool(editor: OpenedEditor, id: String) {
        reach("office.tool.$id")
        click("office.tool.$id")
        editor.settle()
    }

    /** Clicks the ribbon's tool [id] (and then its menu's [entry]): in its row, or in More when the row has no room for it. */
    private fun ribbonTool(editor: OpenedEditor, id: String, entry: String? = null) {
        if (waitFor(1_500) { node("office.tool.$id") } == null) click("office.ribbon.more")
        click("office.tool.$id")
        if (entry != null) click("office.tool.$entry")
        editor.settle()
        // More stays open after a choice, as it does for the format controls: Back closes it.
        if (node("office.ribbon.more.menu") != null) {
            instrumentation.sendKeyDownUpSync(android.view.KeyEvent.KEYCODE_BACK)
            idle(300)
        }
    }

    /** Opens the menu of the tool [menu] and clicks its entry [entry]. */
    private fun choose(editor: OpenedEditor, menu: String, entry: String, shotAs: String? = null) {
        reach("office.tool.$menu")
        click("office.tool.$menu")
        assertNotNull("office.tool.$entry is in the menu", waitFor { node("office.tool.$entry") })
        if (shotAs != null) shot(shotAs)
        tool(editor, entry)
    }

    /** The format sheet on its tab [tab] (home, insert, styles, more). */
    private fun sheet(tab: String) {
        if (node("office.format.sheet") == null) click(if (tab == "more") "office.tool.more" else "office.editor.format")
        assertNotNull("the format sheet", waitFor { node("office.format.sheet") })
        click("office.format.tab.$tab")
    }

    private fun closeSheet() {
        if (node("office.format.close") != null) click("office.format.close")
        waitFor { if (node("office.format.sheet") == null) true else null }
    }

    /** Sets the text field tagged [tag] to [value]. */
    private fun setText(tag: String, value: String) {
        val field = waitFor { node(tag) } ?: throw AssertionError("no $tag")
        val arguments = Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, value) }
        check(field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, arguments)) { "$tag refused the text" }
        idle(300)
    }

    /** Sets the open form's field [key] to [value]. */
    private fun fill(key: String, value: String) = setText("office.form.$key", value)

    private fun done(editor: OpenedEditor) {
        click("office.form.done")
        editor.settle()
    }

    /** The editor saved what the walk made (a chart, a form field, a header are written to the file). */
    private fun saved(editor: OpenedEditor) {
        editor.settle()
        assertNotNull("saved: ${onMain { editor.model.state }}",
            waitFor(15_000) { onMain { editor.model.state.takeIf { it == DocumentSession.SaveState.Saved } } })
    }

    private fun formClosed() = assertNotNull("the form closes", waitFor { if (node("office.form.done") == null) true else null })

    // Tests

    @Test fun reviewLayoutAndViewTools() {
        val editor = open("Plan\nWe meet on Friday.\n\nBring a laptop.")
        sheet("more")
        shot("more")
        tool(editor, "track")
        assertTrue("Track Changes is on", context(editor).trackChanges)
        assertNotNull(node("office.tool.acceptNext"))
        shot("review")
        tool(editor, "track")

        choose(editor, "clean", "clean.removeBlank", shotAs = "clean-up-menu")
        assertTrue("the blank paragraph is gone: ${text(editor)}", !text(editor).contains("Friday.\n\n\n"))
        choose(editor, "textDirection", "textDirection.horizontal", shotAs = "layout-menu")

        tool(editor, "reading")
        assertTrue(context(editor).readMode)
        reach("office.tool.readColor")
        assertNotNull("the reading view's own tools show", node("office.tool.readColor"))
        choose(editor, "readColor", "readColor.sepia")
        choose(editor, "readSize", "readSize.130")
        assertEquals("sepia", context(editor).readPageColor)
        shot("reading-tools")
        closeSheet()
        shot("reading-view")
        sheet("more")
        tool(editor, "reading")
        assertTrue(!context(editor).readMode)

        tool(editor, "outline")
        reach("office.tool.promote")
        assertNotNull("the outline's own tools show", node("office.tool.promote"))
        choose(editor, "outlineLevel", "outlineLevel.1")
        shot("outline-tools")
        closeSheet()
        shot("outline-view")
        sheet("more")
        tool(editor, "outline")
        assertNull(context(editor).outline)
        closeSheet()
        saved(editor)
    }

    @Test fun chartDiagramAndWordArt() {
        val editor = open("Sales\n")
        sheet("insert")
        shot("insert")
        choose(editor, "chart", "chart.column", shotAs = "chart-menu")
        assertEquals("the new chart is selected", "column", context(editor).chart?.type)
        sheet("more")
        assertNotNull("its tools show", waitFor { node("office.tool.chart.data") })
        shot("chart-tools")
        reach("office.tool.chart.data")
        click("office.tool.chart.data")
        assertNotNull(waitFor { node("office.form.done") })
        shot("chart-data-form")
        fill("data", "Only categories")
        done(editor)
        assertNotNull("the form stays up when its data can't be used", node("office.form.done"))
        shot("chart-data-problem")
        fill("data", "Q1, Q2, Q3\nNorth, 3, 5, 4\nSouth, 2, 4, 6")
        done(editor)
        formClosed()
        assertEquals(listOf("Q1", "Q2", "Q3"), context(editor).chart?.categories)
        sheet("more")
        choose(editor, "chart.type", "chart.type.line")
        assertEquals("line", context(editor).chart?.type)
        closeSheet()
        shot("chart")

        sheet("insert")
        choose(editor, "diagram", "diagram.process", shotAs = "diagram-menu")
        assertEquals("process", context(editor).diagram?.layout)
        sheet("more")
        assertNotNull(waitFor { node("office.tool.diagram.items") })
        shot("diagram-tools")
        reach("office.tool.diagram.items")
        click("office.tool.diagram.items")
        fill("items", "Plan\n- Scope\nBuild\nShip")
        shot("diagram-items-form")
        done(editor)
        formClosed()
        assertEquals(listOf("Plan", "Scope", "Build", "Ship"), context(editor).diagram?.items?.map { it.text })
        closeSheet()
        shot("diagram")

        sheet("insert")
        reach("office.tool.wordArt")
        click("office.tool.wordArt")
        fill("text", "Launch")
        shot("wordart-form")
        done(editor)
        formClosed()
        assertEquals(DocsEditorContext.Story.TEXT_BOX, context(editor).story)
        sheet("more")
        assertNotNull("the caret is in the WordArt: its tools show", waitFor { node("office.tool.art.transform") })
        choose(editor, "art.transform", "art.transform.textArchUp", shotAs = "wordart-menu")
        shot("wordart-tools")
        closeSheet()
        saved(editor)
        shot("wordart")
    }

    @Test fun formFieldsAndHeader() {
        val editor = open("Order\nSize: ")
        sheet("insert")
        choose(editor, "field", "field.dropDown", shotAs = "form-field-menu")
        fill("title", "Size")
        fill("items", "Small\nMedium\nLarge")
        shot("form-field-form")
        done(editor)
        formClosed()
        assertEquals(listOf("Small", "Medium", "Large"), context(editor).control?.items)
        sheet("more")
        assertNotNull("the caret is in the field: its tools show", waitFor { node("office.tool.field.choose") })
        choose(editor, "field.choose", "field.choose.2", shotAs = "form-field-choices")
        assertTrue("the choice is the field's text: ${text(editor)}", text(editor).contains("Large"))
        shot("form-field-tools")
        tool(editor, "field.remove")
        assertNull(context(editor).control)

        sheet("insert")
        choose(editor, "field", "field.checkBox")
        done(editor)
        formClosed()
        sheet("more")
        tool(editor, "field.checked")
        assertEquals(true, context(editor).control?.checked)
        shot("check-box-tools")

        sheet("insert")
        choose(editor, "field", "field.datePicker")
        done(editor)
        formClosed()
        assertEquals("date", context(editor).control?.type)
        sheet("more")
        reach("office.tool.field.date")
        click("office.tool.field.date")
        shot("date-form")
        instrumentation.sendKeyDownUpSync(android.view.KeyEvent.KEYCODE_BACK)
        idle(300)
        closeSheet()
        shot("form-fields")

        sheet("insert")
        tool(editor, "header")
        assertEquals(DocsEditorContext.Story.HEADER, context(editor).story)
        sheet("more")
        assertNotNull("editing the header: its tools show", waitFor { node("office.tool.hf.close") })
        tool(editor, "hf.pageNumber")
        shot("header-tools")
        closeSheet()
        shot("header")
        sheet("more")
        tool(editor, "hf.close")
        assertEquals("back in the body", DocsEditorContext.Story.BODY, context(editor).story)
        closeSheet()
        saved(editor)
    }

    /** The page view (an unfolded Fold: 2208 × 1840 at 420, about 841 dp wide): the ribbon's Layout, Review and View tabs and the contextual tab. */
    @Test fun ribbonTabsInThePageView() {
        val editor = open("Plan\nWe meet on Friday.")
        try {
            shell("wm size 2208x1840")
            shell("wm density 420")
            idle(1_500)
            assertNotNull("the page view's ribbon", waitFor { node("office.ribbon") })
            for (tab in listOf("layout", "review", "view")) {
                click("office.ribbon.tab.$tab")
                assertTrue(waitFor { node("office.ribbon.tab.$tab")?.takeIf { it.isSelected } } != null)
                shot("ribbon-$tab")
            }
            ribbonTool(editor, "reading")
            assertTrue(context(editor).readMode)
            shot("ribbon-reading-view")
            ribbonTool(editor, "reading")
            click("office.ribbon.tab.review")
            ribbonTool(editor, "track")
            assertTrue(context(editor).trackChanges)
            runBlocking(Dispatchers.Main) { editor.model.typeOnWordCraft(" Bring a laptop.") }
            editor.settle()
            shot("ribbon-track-changes")
            ribbonTool(editor, "acceptAll")
            shot("ribbon-accepted")
            ribbonTool(editor, "track")

            // A chart: its tab comes forward by itself.
            click("office.ribbon.tab.insert")
            shot("ribbon-insert")
            ribbonTool(editor, "chart", entry = "chart.pie")
            assertEquals("pie", context(editor).chart?.type)
            assertTrue("the Chart tab is chosen", waitFor { node("office.ribbon.tab.context")?.takeIf { it.isSelected } } != null)
            shot("ribbon-chart")
            ribbonTool(editor, "chart.title")
            fill("text", "Share by region")
            shot("ribbon-chart-title-form")
            done(editor)
            formClosed()
            assertEquals("Share by region", context(editor).chart?.title)

            // A header: Header & Footer takes the tab's place; closing it gives Home back.
            click("office.ribbon.tab.insert")
            ribbonTool(editor, "header")
            assertEquals(DocsEditorContext.Story.HEADER, context(editor).story)
            assertTrue(waitFor { node("office.ribbon.tab.context")?.takeIf { it.isSelected } } != null)
            shot("ribbon-header")
            ribbonTool(editor, "hf.close")
            assertTrue("Home is chosen again", waitFor { node("office.ribbon.tab.home")?.takeIf { it.isSelected } } != null)
            saved(editor)
        } finally {
            resetWindow()
        }
    }

    @Test fun findOptions() {
        val editor = open("Body body somebody")
        click("office.editor.find")
        setText("office.find.field", "body")
        // Return in the field starts the search.
        onMain { editor.model.findNext() }
        editor.settle()
        assertEquals(3, onMain { editor.model.findTotal })
        click("office.find.options")
        assertNotNull(waitFor { node("office.find.matchCase") })
        assertNotNull(node("office.find.wholeWord"))
        assertNotNull(node("office.find.wildcards"))
        shot("find-options")
        click("office.find.matchCase")
        editor.settle()
        assertEquals("the matches are counted again with the option", 2, onMain { editor.model.findTotal })
        instrumentation.sendKeyDownUpSync(android.view.KeyEvent.KEYCODE_BACK)
        shot("find-match-case")
    }

    private companion object {
        const val SHOTS = "/data/local/tmp/office-shots"
    }
}
