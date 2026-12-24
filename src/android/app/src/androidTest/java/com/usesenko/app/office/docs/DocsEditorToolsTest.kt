package com.usesenko.app.office.docs

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.core.OfficeCommand
import com.usesenko.app.office.docs.editor.DocsCanvasSession
import com.usesenko.app.office.docs.editor.DocsEditorContext
import com.usesenko.app.office.docs.editor.DocsEditorSetup
import com.usesenko.app.office.docs.editor.DocsEditorTool
import com.usesenko.app.office.docs.editor.DocsFindOptions
import com.usesenko.app.office.docs.editor.DocsToolGroup
import com.usesenko.app.office.docs.editor.DocsToolText
import com.usesenko.app.office.docs.editor.DocsTools
import com.usesenko.app.office.editor.OfficeEditorModel
import com.usesenko.app.office.editor.OfficeEditorTestSupport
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
 * The editor's tools on WordCraft (Review, Layout, View, the contextual tab, the extra inserts and the find options),
 * at the model: each runs its commands and the editor's context follows. iOS: DocsEditorToolsTests.swift.
 */
@RunWith(AndroidJUnit4::class)
class DocsEditorToolsTest {
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext
    private lateinit var support: OfficeEditorTestSupport
    private val opened = mutableListOf<OfficeEditorModel>()

    @Before
    fun setUp() {
        support = OfficeEditorTestSupport("docs-editor-tools-test")
    }

    @After
    fun tearDown() = runBlocking(Dispatchers.Main) { opened.forEach { it.release() } }

    private suspend fun open(): Pair<OfficeEditorModel, DocsCanvasSession> {
        val model = support.open("blank").also { opened += it }
        assertTrue("WordCraft opens it", DocsEditorSetup.attach(model))
        val canvas = model.wordcraft!!
        canvas.idle()
        assertNull(canvas.failure)
        return model to canvas
    }

    /** Runs the tool [id] (a menu's entry too), as its button does. */
    private suspend fun run(id: String, model: OfficeEditorModel) {
        val tool = DocsTools.tool(id, model.toolInput)
        assertNotNull("no tool $id", tool)
        model.run(tool!!)
        model.wordcraft?.idle()
    }

    /** Opens the form of the tool [id] and submits it with [values] over its own. */
    private suspend fun submit(id: String, model: OfficeEditorModel, vararg values: Pair<String, String>): Boolean {
        val tool = DocsTools.tool(id, model.toolInput)
        assertNotNull("no tool $id", tool)
        model.run(tool!!)
        val form = model.formRequest
        assertNotNull("$id opens no form", form)
        model.formRequest = null
        val all = form!!.fields.associate { it.key to it.value } + values
        val taken = model.submit(form, all)
        model.wordcraft?.idle()
        return taken
    }

    @Test
    fun everyToolHasATitleAndItsOwnId() {
        val all = DocsEditorContext(readMode = true, outline = DocsEditorContext.Outline())
        fun check(tools: List<DocsEditorTool>, seen: MutableSet<String>) {
            for (tool in tools) {
                assertTrue("${tool.id} twice", seen.add(tool.id))
                val title = tool.title.text ?: tool.title.arg?.let { context.getString(tool.title.res, it) } ?: context.getString(tool.title.res)
                assertTrue(tool.id, title.isNotEmpty())
                assertTrue("${tool.id} does something", tool.steps.isNotEmpty() || tool.menu.isNotEmpty() || tool.form != null)
                check(tool.menu, seen)
            }
        }
        val seen = mutableSetOf<String>()
        for (group in DocsToolGroup.entries) if (group != DocsToolGroup.CONTEXT) check(DocsTools.tools(group, DocsTools.Input(all, inTable = true)), seen)
        val subjects = listOf(
            DocsEditorContext(chart = DocsEditorContext.Chart()), DocsEditorContext(diagram = DocsEditorContext.Diagram()),
            DocsEditorContext(control = DocsEditorContext.Control("checkBox")), DocsEditorContext(control = DocsEditorContext.Control("dropDown", items = listOf("A"))),
            DocsEditorContext(control = DocsEditorContext.Control("date")), DocsEditorContext(control = DocsEditorContext.Control("text")),
            DocsEditorContext(story = DocsEditorContext.Story.HEADER), DocsEditorContext(story = DocsEditorContext.Story.TEXT_BOX),
        )
        for (subject in subjects) {
            assertTrue(DocsTools.contextTitle(subject) != 0)
            val tools = DocsTools.tools(DocsToolGroup.CONTEXT, DocsTools.Input(subject))
            assertTrue(tools.isNotEmpty())
            check(tools, mutableSetOf())
        }
        assertEquals(0, DocsTools.contextTitle(DocsEditorContext()))
        assertTrue("the table tools only in a table", DocsTools.tools(DocsToolGroup.TABLE, DocsTools.Input()).isEmpty())
    }

    @Test
    fun chartDataIsParsed() {
        val data = DocsToolText.parseChartData("Q1, Q2\nNorth, 1, 2.5\nSouth, , 4")!!
        assertEquals("Q1", data.getJSONArray("categories").getString(0))
        val series = data.getJSONArray("series")
        assertEquals("South", series.getJSONObject(1).getString("name"))
        assertEquals(2.5, series.getJSONObject(0).getJSONArray("values").getDouble(1), 0.0)
        assertTrue(series.getJSONObject(1).getJSONArray("values").isNull(0))
        assertNull("no series", DocsToolText.parseChartData("Q1, Q2"))
        assertNull("no number", DocsToolText.parseChartData("Q1\nNorth, x"))
    }

    @Test
    fun aChartIsInsertedSelectedAndChanged() = runBlocking(Dispatchers.Main) {
        val (model, canvas) = open()
        run("chart.pie", model)
        assertNull(model.errorMessage)
        assertEquals("the new chart is selected", "pie", canvas.context.chart?.type)
        assertTrue(model.contextTitle != 0)
        run("chart.type.bar", model)
        assertEquals("bar", canvas.context.chart?.type)
        run("chart.legend.none", model)
        assertNull(canvas.context.chart?.legend)
        run("chart.labels", model)
        assertEquals(true, canvas.context.chart?.dataLabels)
        assertTrue(submit("chart.title", model, "text" to "By quarter"))
        assertEquals("By quarter", canvas.context.chart?.title)
        assertFalse("the form stays up", submit("chart.data", model, "data" to "Only categories"))
        assertTrue(submit("chart.data", model, "data" to "A, B\nUnits, 3, 4"))
        assertEquals(listOf("A", "B"), canvas.context.chart?.categories)
        assertEquals(listOf(3.0, 4.0), canvas.context.chart?.series?.first()?.values)
        assertTrue(submit("chart.alt", model, "text" to "Units by region"))
        assertEquals("Units by region", canvas.context.objectAlt)
        assertNull(model.errorMessage)
    }

    @Test
    fun aDiagramIsInsertedAndItsItemsEdited() = runBlocking(Dispatchers.Main) {
        val (model, canvas) = open()
        // With a chart selected: the diagram goes after it, not over it.
        run("chart.column", model)
        run("diagram.process", model)
        assertEquals("process", canvas.context.diagram?.layout)
        val kept = canvas.queued { engine -> String(engine.inspect().bytes) }
        assertTrue("the chart is still in the document", kept.contains("\"chart\""))
        run("diagram.layout.cycle", model)
        assertEquals("cycle", canvas.context.diagram?.layout)
        run("diagram.colors.colorful", model)
        assertEquals("colorful", canvas.context.diagram?.colors)
        assertTrue(submit("diagram.items", model, "items" to "Plan\n- Scope\nBuild"))
        assertEquals(listOf(DocsEditorContext.DiagramItem("Plan", 0), DocsEditorContext.DiagramItem("Scope", 1), DocsEditorContext.DiagramItem("Build", 0)),
            canvas.context.diagram?.items)
        assertTrue(submit("diagram.add", model, "text" to "Ship"))
        assertEquals("Ship", canvas.context.diagram?.items?.last()?.text)
        assertNull(model.errorMessage)
    }

    @Test
    fun formFieldsAreInsertedAndFilledIn() = runBlocking(Dispatchers.Main) {
        val (model, canvas) = open()
        assertFalse("a list needs a choice", submit("field.dropDown", model, "title" to "Size", "items" to " "))
        assertTrue(submit("field.dropDown", model, "title" to "Size", "items" to "Small\nLarge"))
        assertEquals("dropDown", canvas.context.control?.type)
        assertEquals(listOf("Small", "Large"), canvas.context.control?.items)
        run("field.choose.1", model)
        assertEquals("Large", canvas.text())
        assertTrue(submit("field.properties", model, "title" to "Shirt", "items" to "S\nM\nL"))
        assertEquals("Shirt", canvas.context.control?.title)
        assertEquals(listOf("S", "M", "L"), canvas.context.control?.items)
        run("field.remove", model)
        assertNull(canvas.context.control)

        assertTrue(submit("field.checkBox", model, "title" to "Agree"))
        assertEquals(false, canvas.context.control?.checked)
        run("field.checked", model)
        assertEquals(true, canvas.context.control?.checked)
        assertNull(model.errorMessage)
    }

    @Test
    fun aDateFieldTakesItsDay() = runBlocking(Dispatchers.Main) {
        val (model, canvas) = open()
        assertTrue(submit("field.datePicker", model, "title" to "When"))
        assertEquals("date", canvas.context.control?.type)
        assertTrue(submit("field.date", model, "date" to "2026-12-24"))
        assertEquals("2026-12-24", canvas.context.control?.date)
        assertNull(model.errorMessage)
    }

    @Test
    fun aHeaderIsEditedAndClosed() = runBlocking(Dispatchers.Main) {
        val (model, canvas) = open()
        canvas.insert("Body")
        run("header", model)
        assertEquals(DocsEditorContext.Story.HEADER, canvas.context.story)
        canvas.insert("Running head")
        run("hf.pageNumber", model)
        run("hf.close", model)
        assertEquals(DocsEditorContext.Story.BODY, canvas.context.story)
        assertEquals(0, model.contextTitle)
        assertEquals("the header's text is not the body's", "Body", canvas.text())
        run("footer", model)
        assertEquals(DocsEditorContext.Story.FOOTER, canvas.context.story)
        assertNull(model.errorMessage)
    }

    @Test
    fun wordArtGoesInAndTakesAStyle() = runBlocking(Dispatchers.Main) {
        val (model, canvas) = open()
        assertFalse(submit("wordArt", model, "text" to " "))
        assertTrue(submit("wordArt", model, "text" to "Launch", "style" to "sunset"))
        assertEquals(DocsEditorContext.Story.TEXT_BOX, canvas.context.story)
        run("art.style.outlined", model)
        run("art.transform.textArchUp", model)
        run("art.fill.C00000", model)
        run("art.outline.none", model)
        assertNull(model.errorMessage)
    }

    @Test
    fun readingViewAndOutlineViewResizeThePage() = runBlocking(Dispatchers.Main) {
        val (model, canvas) = open()
        canvas.insert("Title\nText")
        canvas.idle()
        val print = canvas.pages.first()
        run("reading", model)
        assertTrue(canvas.context.readMode)
        assertTrue("a narrow reading page", canvas.pages.first().first < print.first)
        run("readSize.150", model)
        assertEquals(150, canvas.context.readTextSize)
        run("readColor.sepia", model)
        assertEquals("sepia", canvas.context.readPageColor)
        run("readSpacing.2.0", model)
        assertEquals(2.0, canvas.context.readLineSpacing)
        run("reading", model)
        assertFalse(canvas.context.readMode)
        assertEquals(print, canvas.pages.first())

        assertNull("the outline tools only in outline view", DocsTools.tool("promote", model.toolInput))
        run("outline", model)
        assertNotNull(canvas.context.outline)
        run("outlineLevel.1", model)
        run("demote", model)
        run("promote", model)
        run("showLevel.1", model)
        assertEquals(1, canvas.context.outline?.showLevel)
        run("firstLine", model)
        assertEquals(true, canvas.context.outline?.firstLineOnly)
        run("outline", model)
        assertNull(canvas.context.outline)
        assertEquals(print, canvas.pages.first())
        assertNull(model.errorMessage)
    }

    @Test
    fun trackedChangesAreAcceptedAndRejected() = runBlocking(Dispatchers.Main) {
        val (model, canvas) = open()
        canvas.insert("Base.")
        run("track", model)
        assertTrue(canvas.context.trackChanges)
        assertEquals(true, DocsTools.tool("track", model.toolInput)?.on)
        canvas.insert(" Added.")
        run("rejectAll", model)
        assertEquals("Base.", canvas.text())
        canvas.insert(" Kept.")
        run("previousChange", model)
        run("acceptNext", model)
        run("track", model)
        assertFalse(canvas.context.trackChanges)
        assertEquals("Base. Kept.", canvas.text())
    }

    @Test
    fun layoutToolsRunAndARefusalIsShown() = runBlocking(Dispatchers.Main) {
        val (model, canvas) = open()
        canvas.insert("One\n\n  Two")
        run("clean.removeBlank", model)
        run("clean.trimLeadingSpaces", model)
        assertEquals("One\nTwo", canvas.text())
        run("fontsLarger", model)
        assertTrue("every size grew", (canvas.halfPoints ?: 0) > 22)
        run("headingNumbers.headings", model)
        run("textDirection.down", model)
        run("textDirection.horizontal", model)
        assertNull(model.errorMessage)
        run("fitOnePage", model)
        assertNotNull("WordCraft says it already fits", model.errorMessage)
        assertNull("a refused tool is not a broken document", canvas.failure)
    }

    @Test
    fun textEffectsAndTableTools() = runBlocking(Dispatchers.Main) {
        val (model, canvas) = open()
        canvas.insert("Sale")
        model.perform(OfficeCommand.SELECT_ALL)
        run("effects.outlined", model)
        run("underlineColor.C00000", model)
        run("emphasis.dot", model)
        run("effects.none", model)
        model.insertTable(2, 2)
        canvas.idle()
        assertTrue(model.toolInput.inTable)
        run("table.selectColumn", model)
        assertFalse(canvas.isCollapsed)
        assertTrue(submit("table.altText", model, "title" to "Totals", "text" to "By month"))
        assertNull(model.errorMessage)
    }

    @Test
    fun findTakesItsOptions() = runBlocking(Dispatchers.Main) {
        val (model, canvas) = open()
        canvas.insert("Body body somebody")
        canvas.idle()
        suspend fun count(): Int {
            model.findNext()
            canvas.idle()
            return model.findTotal
        }
        model.findQuery = "body"
        assertEquals(3, count())
        model.changeFindOptions(DocsFindOptions(matchCase = true))
        assertEquals(2, count())
        model.changeFindOptions(DocsFindOptions(matchCase = true, wholeWord = true))
        assertEquals(1, count())
        model.changeFindOptions(DocsFindOptions(matchCase = true))
        model.findQuery = "Body"
        model.replaceAll("Text")
        canvas.idle()
        assertEquals("Text body somebody", canvas.text())
    }
}
