package com.usesenko.app.office

import android.app.LocaleManager
import android.content.Context
import android.content.res.Configuration
import android.graphics.Rect
import android.os.Bundle
import android.os.LocaleList
import android.view.WindowManager
import android.view.accessibility.AccessibilityNodeInfo
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Alignment
import androidx.compose.material3.Text
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.ViewRootForTest
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.docs.editor.DocsCanvasView
import com.usesenko.app.office.docs.editor.DocsPos
import com.usesenko.app.office.editor.FormatItem
import com.usesenko.app.office.editor.OfficeRibbon
import com.usesenko.app.office.editor.OfficeRibbonProbe
import com.usesenko.app.office.editor.RibbonTab
import com.usesenko.app.office.editor.TABLE_COMMANDS
import com.usesenko.app.office.editor.formatGroups
import com.usesenko.app.office.editor.OfficeEditorActivity
import com.usesenko.app.office.editor.OfficeMessages
import com.usesenko.app.office.editor.OfficeTestAssets
import com.usesenko.app.office.editor.findCanvas
import com.usesenko.app.office.editor.click
import com.usesenko.app.office.editor.idle
import com.usesenko.app.office.editor.node
import com.usesenko.app.office.editor.openTools
import com.usesenko.app.office.editor.putKeyboardAway
import com.usesenko.app.office.editor.resetWindow
import com.usesenko.app.office.editor.showDocsTab
import com.usesenko.app.office.editor.shell
import com.usesenko.app.office.editor.waitFor
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.Locale

/**
 * The Office strings in the app's 16 languages (plan Task 6, Review Focus 2 and 5):
 * every string and plural formats in every locale without a leftover specifier, and
 * German labels keep the keyboard row, the Table commands and Keep / Retry / Discard
 * on screen at 360 dp. iOS mirror: OfficeLocalizationTests and the German UI test.
 */
@RunWith(AndroidJUnit4::class)
class OfficeLocalizationTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context: Context get() = instrumentation.targetContext
    private var scenario: ActivityScenario<OfficeEditorActivity>? = null
    private lateinit var root: File
    private val realDocuments = mutableListOf<File>()
    /** What the walk's Ask Senko entries (the keyboard bar's, the top bar's) are read as. */
    private var askLabels: List<String> = emptyList()
    /** The font scale before a test changed it, put back in @After as well as in its finally. */
    private var savedFontScale: String? = null

    @Before fun setUp() {
        resetWindow()
        showDocsTab()
        root = File(context.cacheDir, "office-localization-test").apply { deleteRecursively() }
    }

    @After fun tearDown() {
        scenario?.close()
        scenario = null
        setAppLanguage(null)
        savedFontScale?.let(::restoreFontScale)
        savedFontScale = null
        resetWindow()
        val real = OfficeEnvironment.store(context)
        realDocuments.forEach { runCatching { real.delete(it) } }
        realDocuments.clear()
        root.deleteRecursively()
    }

    @Test fun everyOfficeStringFormatsInEveryLocale() {
        val english = localized(Locale.ENGLISH)
        val strings = R.string::class.java.fields.filter { it.name.startsWith("office_") || it.name.startsWith("home_office_") }
        val plurals = R.plurals::class.java.fields.filter { it.name.startsWith("office_") }
        assertTrue("no Office strings found", strings.size > 100 && plurals.isNotEmpty())
        val problems = mutableListOf<String>()
        for (tag in LOCALES) {
            val local = localized(Locale.forLanguageTag(tag))
            for (field in strings) {
                val id = field.getInt(null)
                val args = arguments(english.getString(id))
                val label = "$tag ${field.name}"
                runCatching { local.getString(id, *args) }
                    .onSuccess { if (SPECIFIER.containsMatchIn(it)) problems += "$label: a specifier is left in \"$it\"" }
                    .onFailure { problems += "$label: ${it.javaClass.simpleName} ${it.message}" }
            }
            for (field in plurals) {
                val id = field.getInt(null)
                for (quantity in listOf(1, 2, 5, 21)) {
                    val args = arguments(english.resources.getQuantityString(id, quantity)).map { if (it is Int) quantity else it }
                    val label = "$tag ${field.name}($quantity)"
                    runCatching { local.resources.getQuantityString(id, quantity, *args.toTypedArray()) }
                        .onSuccess { if (SPECIFIER.containsMatchIn(it)) problems += "$label: a specifier is left in \"$it\"" }
                        .onFailure { problems += "$label: ${it.javaClass.simpleName} ${it.message}" }
                }
            }
        }
        assertTrue(problems.joinToString("\n"), problems.isEmpty())
    }

    /**
     * Final review M3: an export that fails shows its message in the user's language
     * with the system's detail kept (iOS: the key "Couldn't export: %@").
     */
    @Test fun exportFailuresAreShownInTheAppLanguage() {
        val failed = "Couldn't export: disk full"
        assertEquals("Export nicht möglich: disk full", OfficeMessages.display(localized(Locale.GERMAN), failed))
        for (tag in LOCALES) {
            val shown = OfficeMessages.display(localized(Locale.forLanguageTag(tag)), failed)
            assertTrue("$tag: \"$shown\"", shown.endsWith("disk full") && !shown.startsWith("Couldn't"))
        }
    }

    @Test fun germanKeyboardRowAndTableCommandsFitAt360dp() {
        val problems = walk("de")
        assertEquals(listOf("Senko fragen"), askLabels)
        assertTrue(problems.joinToString("\n"), problems.isEmpty())
    }

    /** The same walk in Russian: long words and Ask Senko's panel at 360 dp (Task 4 ruling 4). */
    @Test fun russianKeyboardRowAndTableCommandsFitAt360dp() {
        val problems = walk("ru")
        assertEquals(localized(Locale.forLanguageTag("ru")).getString(R.string.office_ask), askLabels.first())
        assertTrue(problems.joinToString("\n"), problems.isEmpty())
    }

    /** The same walk in Japanese (no spaces to wrap at, CJK fonts). */
    @Test fun japaneseKeyboardRowAndTableCommandsFitAt360dp() {
        val problems = walk("ja")
        assertEquals(localized(Locale.forLanguageTag("ja")).getString(R.string.office_ask), askLabels.first())
        assertTrue(problems.joinToString("\n"), problems.isEmpty())
    }

    /**
     * The editor in [language] at 360 dp: the dock and the tool panel, the caret in a table with the keyboard row and
     * Insert's Table commands, and Ask Senko's panel from the bar. Returns what doesn't fit. Screenshots go to /data/local/tmp/office-shots.
     */
    private fun walk(language: String): List<String> {
        setAppLanguage(language)
        shell("wm density 480")   // 1080 px wide: 360 dp
        idle(1_000)
        val canvas = openEditor(document())
        val done = localized(Locale.forLanguageTag(language)).getString(R.string.common_close)
        assertEquals("the editor is in $language", done, node("office.close")?.let(::label))
        val problems = mutableListOf<String>()

        // The dock, then the tool panel's four groups.
        putKeyboardAway()
        for (group in listOf("format", "insert", "styles", "review")) problems += fits("office.dock.$group")
        screenshot("t6-android-$language-dock")
        for (group in listOf("format", "insert", "styles", "review")) {
            openTools(group)
            problems += fits("office.panel.$group")
            screenshot("t6-android-$language-tools-$group")
        }
        // TalkBack hears a group of four tabs, "Tab, 2 of 4" (fix round 1, M6).
        assertEquals(4, node("office.panel.tabs")?.collectionInfo?.columnCount)
        assertEquals(1, node("office.panel.insert")?.collectionItemInfo?.columnIndex)
        instrumentation.uiAutomation.performGlobalAction(android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_BACK)
        idle(500)

        // The caret in a table: the keyboard row, then Insert's seven Table commands.
        caretInTable(canvas)
        idle(500)
        screenshot("t6-android-$language-table-keyboard-row")
        problems += fits("office.editor.keyboardButtons").map { "in a table: $it" }
        openTools("insert")
        waitFor { node("office.ribbon.table.rowBelow") } ?: throw AssertionError("no Table commands")
        idle(300)
        screenshot("t6-android-$language-table-commands")
        for (tag in listOf("office.ribbon.table.rowAbove", "office.ribbon.table.rowBelow", "office.ribbon.table.columnLeft",
                "office.ribbon.table.columnRight", "office.ribbon.table.deleteRow", "office.ribbon.table.deleteColumn",
                "office.ribbon.table.deleteTable")) {
            // The sheet scrolls: each command is brought on screen first, then must show whole.
            node(tag)?.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SHOW_ON_SCREEN.id)
            idle(200)
            problems += fits(tag)
        }
        instrumentation.uiAutomation.performGlobalAction(android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_BACK)
        idle(500)
        runBlocking(Dispatchers.Main) { canvas.session.placeCaret(0); canvas.session.idle() }

        // Ask Senko's panel from the bar: its field, Send and Close, each whole and labelled; the bar's own label is the
        // language's "Ask Senko".
        askLabels = listOf(node("office.ask")?.let(::label).orEmpty())
        click("office.ask")
        waitFor(15_000) { node("docs.ask.field") } ?: throw AssertionError("no Ask Senko panel")
        idle(500)
        screenshot("t6-android-$language-ask-panel")
        for (tag in listOf("docs.ask.field", "docs.ask.send", "docs.ask.minimize")) problems += fits(tag)
        val decisions = problems.toList()
        click("docs.ask.minimize")

        // The Documents screen, with a document in the list (as the audit shows it).
        realDocuments += OfficeEnvironment.store(context).create("Plan", OfficeTestAssets.file("templates/blank.docx").readBytes())
        main {
            scenario!!.onActivity { activity ->
                (activity as androidx.activity.ComponentActivity).setContent {
                    com.usesenko.app.ui.theme.SenkoTheme(darkTheme = false) { com.usesenko.app.office.ui.OfficeDocumentsScreen {} }
                }
            }
        }
        waitFor { node("office.documents.list") } ?: throw AssertionError("no Documents list")
        idle(500)
        screenshot("t6-android-$language-documents")
        return decisions
    }

    /**
     * Review Focus 4: at 668 dp (a Letter page at the minimum zoom 0.75, plan ruling 2), in English and the
     * 16 languages, every tab's controls are in the row or More, none cut, and the tabs readable.
     * iOS mirror: OfficeLocalizedLayoutTests.testTheRibbonFitsInEveryLanguageAtTheNarrowestPageWidth.
     */
    @Test fun ribbonFitsInEveryLanguageAtTheNarrowestPageWidth() {
        val problems = (listOf("en") + LOCALES).flatMap { ribbonProblems(it) }
        assertTrue(problems.joinToString("\n"), problems.isEmpty())
    }

    /** The same in German and Russian at font scale 1.3: the ribbon's labels are in sp (the page isn't). */
    @Test fun germanAndRussianRibbonFitAtFontScale13() {
        val scale = shell("settings get system font_scale").trim()
        savedFontScale = scale
        try {
            shell("settings put system font_scale 1.3")
            idle(1_000)
            val problems = listOf("de", "ru").flatMap { ribbonProblems(it) }
            assertTrue(problems.joinToString("\n"), problems.isEmpty())
        } finally {
            restoreFontScale(scale)
        }
    }

    /**
     * The page view's new strings are translated, none left as the English (Phase 6 Task 6): the Meta+/
     * helper's groups and the titles no button has, the ribbon's tabs and More with its state. In Russian all
     * of them; in German all but "Text", which German writes the same. iOS mirror: testThePageViewStringsAreTranslated.
     */
    @Test fun pageViewStringsAreTranslated() {
        val english = localized(Locale.ENGLISH)
        val ids = listOf(
            R.string.office_shortcuts_text, R.string.office_shortcuts_paragraph, R.string.office_shortcuts_edit,
            R.string.office_find_and_replace, R.string.office_next_cell, R.string.office_previous_cell,
            R.string.office_format_home, R.string.office_format_insert, R.string.office_format_styles, R.string.office_table,
            R.string.office_more, R.string.office_expanded, R.string.office_collapsed,
        )
        val problems = mutableListOf<String>()
        for (tag in listOf("de", "ru")) {
            val local = localized(Locale.forLanguageTag(tag))
            for (id in ids) {
                if (tag == "de" && id == R.string.office_shortcuts_text) continue
                val text = local.getString(id)
                if (text == english.getString(id)) problems += "$tag ${context.resources.getResourceEntryName(id)}: \"$text\" is the English"
            }
        }
        assertTrue(problems.joinToString("\n"), problems.isEmpty())
    }

    /** The clip check can fail: a one-line text cut without an ellipsis, and a wrapped-out word (fix round 1, M7). */
    @Test fun theClipCheckSeesCutText() {
        openEditor(document())
        main {
            scenario!!.onActivity { activity ->
                // In the app's theme, as every Office text is (a Text with no theme has no font size).
                (activity as androidx.activity.ComponentActivity).setContent { com.usesenko.app.ui.theme.SenkoTheme(darkTheme = false) {
                    androidx.compose.foundation.layout.Column(
                        Modifier.semantics { testTagsAsResourceId = true },
                    ) {
                        androidx.compose.foundation.layout.Box(Modifier.width(40.dp).testTag("probe.clip")) {
                            Text("Wiederholen", softWrap = false, maxLines = 1)
                        }
                        androidx.compose.foundation.layout.Box(Modifier.width(40.dp).testTag("probe.wrap")) {
                            Text("Wiederholen Verwerfen", maxLines = 1)
                        }
                        androidx.compose.foundation.layout.Box(Modifier.width(300.dp).testTag("probe.fits")) {
                            Text("Wiederholen", softWrap = false, maxLines = 1)
                        }
                    }
                } }
            }
        }
        waitFor { node("probe.fits") } ?: throw AssertionError("no probes")
        assertEquals(listOf("Wiederholen"), clippedTexts("probe.clip"))
        assertEquals(listOf("Wiederholen Verwerfen"), clippedTexts("probe.wrap"))
        assertEquals(emptyList<String>(), clippedTexts("probe.fits"))
    }

    /** Ask Senko's panel at the largest font scale in German: its field, Send and Close stay whole and labelled. */
    @Test fun askPanelFitsAtTheLargestFontScale() {
        val scale = shell("settings get system font_scale").trim()
        try {
            setAppLanguage("de")
            shell("wm density 480")
            shell("settings put system font_scale 2.0")
            idle(1_000)
            openEditor(document())
            click("office.ask")
            waitFor(15_000) { node("docs.ask.field") } ?: throw AssertionError("no Ask Senko panel")
            idle(500)
            screenshot("t6-android-de-ask-font-2x")
            val problems = listOf("docs.ask.field", "docs.ask.send", "docs.ask.minimize").flatMap { fits(it) }
            assertTrue(problems.joinToString("\n"), problems.isEmpty())
        } finally {
            shell(if (scale == "null" || scale.isEmpty()) "settings delete system font_scale" else "settings put system font_scale $scale")
            resetWindow()
        }
    }

    // Helpers

    private fun <T> main(block: () -> T): T {
        var result: Result<T>? = null
        instrumentation.runOnMainSync { result = runCatching(block) }
        return result!!.getOrThrow()
    }

    private fun localized(locale: Locale): Context =
        context.createConfigurationContext(Configuration(context.resources.configuration).apply { setLocale(locale) })

    /** Arguments for [format]'s specifiers: 3 for a number, "x" for text, in argument order. */
    private fun arguments(format: String): Array<Any> {
        val kinds = sortedMapOf<Int, Char>()
        var next = 1
        for (match in Regex("""%(?:(\d+)\$)?([sd])""").findAll(format)) {
            val number = match.groupValues[1].toIntOrNull() ?: next++
            kinds[number] = match.groupValues[2][0]
        }
        return kinds.values.map { if (it == 'd') 3 else "x" }.toTypedArray()
    }

    /** The app's own language (as Settings › Language sets it); null follows the device again. */
    private fun setAppLanguage(tag: String?) {
        val manager = context.getSystemService(LocaleManager::class.java)
        manager.applicationLocales = if (tag == null) LocaleList.getEmptyLocaleList() else LocaleList.forLanguageTags(tag)
        idle(500)
    }

    /** A paragraph, a 2 × 2 table and a paragraph, imported by WordCraft. */
    private fun document(): File = DocumentStore(root).create(
        "Lokalisierung", OfficeTestAssets.docx("Vor der Tabelle\n\n| A | B |\n|---|---|\n| C | D |\n\nNach der Tabelle"),
    )

    private fun openEditor(file: File): DocsCanvasView {
        // Ask Senko's chat answers from the built-in script (DEBUG docsAskFake; no model call), though nothing is sent.
        val intent = OfficeEditorActivity.intent(context, file).putExtra(OfficeEditorActivity.EXTRA_FAKE_ASK, "YES")
        scenario = ActivityScenario.launch(intent)
        return waitFor(15_000) {
            var canvas: DocsCanvasView? = null
            scenario!!.onActivity { activity -> canvas = findCanvas(activity.window.decorView) }
            canvas?.takeIf { main { it.session.isOpen && it.session.pages.isNotEmpty() } }
        } ?: throw AssertionError("the editor never showed the document")
    }

    /** Puts WordCraft's caret in the table's first cell (body block 1) and waits for it. */
    private fun caretInTable(canvas: DocsCanvasView) {
        val cell = DocsPos(listOf(1, 0, 0, 0), 0)
        runBlocking(Dispatchers.Main) {
            canvas.session.select(cell, cell)
            canvas.session.idle()
            // The keyboard row shows while the page is typed in.
            canvas.focusAndShowKeyboard()
        }
        waitFor { node("office.editor.keyboardButtons") }
        idle(300)
    }

    /** What TalkBack reads for [node]: its text or description, else its children's. */
    private fun label(node: AccessibilityNodeInfo): String {
        val own = listOfNotNull(node.text, node.contentDescription).joinToString(" ") { it.toString() }.trim()
        if (own.isNotEmpty()) return own
        return (0 until node.childCount).mapNotNull { node.getChild(it) }.joinToString(" ", transform = ::label).trim()
    }

    /**
     * Problems with the controls under [tag] (or [tag] itself when it is one): each is
     * shown in full inside the screen, and its label is not cut to a letter and "…".
     */
    private fun fits(tag: String): List<String> {
        val top = node(tag) ?: return listOf("$tag: not on screen")
        val screen = context.getSystemService(WindowManager::class.java).maximumWindowMetrics.bounds
        val controls = mutableListOf<AccessibilityNodeInfo>()
        fun collect(node: AccessibilityNodeInfo) {
            if (node.isClickable) controls += node else for (i in 0 until node.childCount) node.getChild(i)?.let(::collect)
        }
        collect(top)
        if (controls.isEmpty()) controls += top   // a tab or label tagged below its clickable parent
        val scrolls = top.actionList.any {
            it == AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_FORWARD || it == AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_BACKWARD
        }
        val overflow = clippedTexts(tag)
        val whole = buildList {
            if (scrolls) add("$tag: scrolls, so not every control is on screen at once")
            overflow.forEach { add("$tag: \"$it\" doesn't fit its line") }
        }
        return whole + controls.flatMap { control ->
            val bounds = Rect().also(control::getBoundsInScreen)
            val text = label(control)
            val name = "$tag/${control.viewIdResourceName ?: text}"
            buildList {
                if (!control.isVisibleToUser || !screen.contains(bounds)) add("$name: $bounds is not inside the screen $screen")
                if (text.isEmpty()) add("$name: no label")
                if (Regex("""^\p{L}…$""").matches(text)) add("$name: cut to \"$text\"")
            }
        }
    }

    /**
     * The texts under [tag] that Compose had to cut (wider than their line, or cut at the last line):
     * TalkBack reads a cut label whole, so this reads each Text's own layout.
     */
    private fun clippedTexts(tag: String): List<String> = main {
        val roots = composeRoots()
        val clipped = mutableListOf<String>()
        for (root in roots) {
            val tagged = mutableListOf<SemanticsNode>()
            fun collect(node: SemanticsNode) {
                if (node.config.getOrNull(SemanticsProperties.TestTag) == tag) tagged += node
                node.children.forEach(::collect)
            }
            collect(root.semanticsOwner.unmergedRootSemanticsNode)
            fun walk(node: SemanticsNode) {
                // A node composed but not placed (a ribbon item that went to More) isn't drawn there.
                if (!node.layoutInfo.isPlaced) return
                node.config.getOrNull(SemanticsActions.GetTextLayoutResult)?.action?.let { action ->
                    val layouts = mutableListOf<TextLayoutResult>()
                    action(layouts)
                    layouts.firstOrNull()?.let { layout ->
                        // Characters past the last line shown were cut (a word wrapped out of a one-line label).
                        val shown = layout.getLineEnd(layout.lineCount - 1, visibleEnd = true)
                        val text = layout.layoutInput.text.text
                        // Also a one-line text wider than the room it was given (softWrap = false, TextOverflow.Clip):
                        // its natural width against the Text node's laid-out width (fix round 1, M7). The layout's
                        // own didOverflowWidth is not the node's here: it misses this and flags text that fits.
                        val natural = layout.multiParagraph.intrinsics.maxIntrinsicWidth
                        val cutOnOneLine = layout.lineCount == 1 && natural > node.size.width + 1f
                        if (shown < text.trimEnd().length || layout.isLineEllipsized(layout.lineCount - 1) || cutOnOneLine) {
                            clipped += text
                        }
                    }
                }
                node.children.forEach(::walk)
            }
            tagged.forEach(::walk)
        }
        clipped
    }

    /** The Compose roots of every window of the app's process: the Activity's and its popups' (More's menu). Main thread. */
    private fun composeRoots(): List<ViewRootForTest> {
        val roots = mutableListOf<ViewRootForTest>()
        fun find(view: android.view.View) {
            if (view is ViewRootForTest) roots += view
            if (view is android.view.ViewGroup) for (i in 0 until view.childCount) find(view.getChildAt(i))
        }
        android.view.inspector.WindowInspector.getGlobalWindowViews().forEach(::find)
        return roots
    }

    /** The placed semantics nodes tagged [tag], in every window. Main thread. */
    private fun placedNodes(tag: String): List<SemanticsNode> = composeRoots().flatMap { root ->
        val found = mutableListOf<SemanticsNode>()
        fun search(node: SemanticsNode) {
            if (!node.layoutInfo.isPlaced) return
            if (node.config.getOrNull(SemanticsProperties.TestTag) == tag) found += node
            node.children.forEach(::search)
        }
        search(root.semanticsOwner.unmergedRootSemanticsNode)
        found
    }

    /** The tags of the placed nodes under [node]. */
    private fun tagsUnder(node: SemanticsNode): Set<String> = buildSet {
        fun walk(n: SemanticsNode) {
            if (!n.layoutInfo.isPlaced) return
            n.config.getOrNull(SemanticsProperties.TestTag)?.let(::add)
            n.children.forEach(::walk)
        }
        walk(node)
    }

    /** A ribbon item's test tag, as FormatItemContent sets it. */
    private fun tag(item: FormatItem): String = when (item) {
        FormatItem.Font -> "office.format.font"
        FormatItem.Size -> "office.format.size"
        FormatItem.Bold -> "office.format.bold"
        FormatItem.Italic -> "office.format.italic"
        FormatItem.Underline -> "office.format.underline"
        FormatItem.Strike -> "office.format.strike"
        FormatItem.Superscript -> "office.format.superscript"
        FormatItem.Subscript -> "office.format.subscript"
        FormatItem.Highlight -> "office.format.highlight"
        FormatItem.Color -> "office.format.color"
        FormatItem.Clear -> "office.format.clear"
        FormatItem.AlignLeft -> "office.format.left"
        FormatItem.AlignCenter -> "office.format.center"
        FormatItem.AlignRight -> "office.format.right"
        FormatItem.Justify -> "office.format.justify"
        FormatItem.Bullets -> "office.format.bullets"
        FormatItem.Numbering -> "office.format.numbering"
        FormatItem.Outdent -> "office.format.outdent"
        FormatItem.Indent -> "office.format.indent"
        FormatItem.InsertTable -> "office.insert.table"
        FormatItem.Photo -> "office.insert.photo"
        FormatItem.Camera -> "office.insert.camera"
        FormatItem.Files -> "office.insert.files"
        FormatItem.PageBreak -> "office.insert.pagebreak"
        is FormatItem.Style -> "office.format.style.${item.id ?: "Normal"}"
        is FormatItem.Tool -> "office.tool.${item.id}"
        is FormatItem.Table -> "office.ribbon.table." + TABLE_COMMANDS.first { it.command == item.command }.tag.removePrefix("office.table.")
    }

    /**
     * Problems with the ribbon in [language] (Review Focus 4), hosted test-side [width] dp wide over an open
     * document with the caret in a table, so every tab but the contextual one shows. On each tab: an item or tab outside the ribbon,
     * a cut, ellipsized or wrapped-out text (the Phase 5 clip check: the drawn layout, not TalkBack's
     * text), and an item in neither the row nor More (or in both).
     */
    private fun ribbonProblems(language: String, width: Int = NARROWEST_PAGE_DP): List<String> {
        setAppLanguage(language)
        val canvas = openEditor(document())
        val model = main { var found: OfficeEditorActivity? = null; scenario!!.onActivity { found = it }; found!!.shortcutModel!! }
        caretInTable(canvas)
        check(main { model.tableTabAvailable }) { "$language: the caret isn't in the table" }
        // Starts on Table, so each tab of the walk below is a change the ribbon lays out (and probes) anew.
        val tab = mutableStateOf(RibbonTab.TABLE)
        main {
            scenario!!.onActivity { activity ->
                (activity as androidx.activity.ComponentActivity).setContent { com.usesenko.app.ui.theme.SenkoTheme(darkTheme = false) {
                    Box(Modifier.fillMaxSize().semantics { testTagsAsResourceId = true }) {
                        Box(Modifier.wrapContentWidth(Alignment.Start, unbounded = true).requiredWidth(width.dp)) {
                            OfficeRibbon(model, tab.value, { tab.value = it })
                        }
                    }
                } }
            }
        }
        // Condition waits with a timeout, not fixed ones (fix round 1, F8).
        waitFor { main { placedNodes("office.ribbon.tab.table").singleOrNull() } } ?: throw AssertionError("$language: no ribbon with its Table tab")
        val problems = mutableListOf<String>()
        // Every tab but the contextual one, which shows only with its subject (a chart, a header).
        for (shown in RibbonTab.entries.filter { it != RibbonTab.CONTEXT }) {
            val name = "$language ${shown.name.lowercase()}"
            OfficeRibbonProbe.last = null
            main { tab.value = shown }
            val tabTag = "office.ribbon.tab.${shown.name.lowercase()}"
            waitFor {
                OfficeRibbonProbe.last?.takeIf { main { placedNodes(tabTag).singleOrNull()?.config?.getOrNull(SemanticsProperties.Selected) == true } }
            } ?: throw AssertionError("$name: the tab wasn't chosen and fitted")
            val all = main { formatGroups(shown, model, camera = context.packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_CAMERA_ANY)) }
                .flatten().map(::tag)
            val ribbon = main { placedNodes("office.ribbon").single().boundsInRoot }
            fun inside(bounds: androidx.compose.ui.geometry.Rect, outer: androidx.compose.ui.geometry.Rect) =
                bounds.left >= outer.left - 1 && bounds.top >= outer.top - 1 && bounds.right <= outer.right + 1 && bounds.bottom <= outer.bottom + 1
            // The tabs: all seven (their texts are in the clip check below). They scroll: the chosen one is inside the ribbon.
            val tabs = listOf("home", "insert", "styles", "layout", "review", "view", "table").map { "office.ribbon.tab.$it" }
            for (t in tabs) {
                val node = main { placedNodes(t).singleOrNull() } ?: run { problems += "$name: no $t"; null } ?: continue
                if (t != tabTag) continue
                val bounds = waitFor { main { node.boundsInRoot }.takeIf { inside(it, ribbon) } } ?: main { node.boundsInRoot }
                if (!inside(bounds, ribbon)) problems += "$name $t: $bounds outside the ribbon $ribbon"
            }
            // The row: inside the ribbon.
            val row = all.filter { main { placedNodes(it).isNotEmpty() } }
            for (t in row) {
                val bounds = main { placedNodes(t).first().boundsInRoot }
                if (!inside(bounds, ribbon)) problems += "$name $t: $bounds outside the ribbon $ribbon"
            }
            problems += clippedTexts("office.ribbon").map { "$name: \"$it\" doesn't fit its line" }
            // More: the rest, inside its menu, none cut.
            var inMore = emptyList<String>()
            val more = main { placedNodes("office.ribbon.more").singleOrNull() }
            if (more != null) {
                if (!inside(main { more.boundsInRoot }, ribbon)) problems += "$name: More outside the ribbon"
                main { check(more.config[SemanticsActions.OnClick].action!!.invoke()) }
                val expected = all.filter { it !in row }
                // The menu is open with every item that isn't in the row, and has finished opening: its bounds are
                // the same on two reads in a row (its open animation scales it).
                var lastBounds: androidx.compose.ui.geometry.Rect? = null
                val menu = waitFor {
                    main {
                        placedNodes("office.ribbon.more.menu").singleOrNull()?.takeIf { m -> tagsUnder(m).containsAll(expected) }
                            ?.takeIf { m -> (m.boundsInRoot == lastBounds).also { lastBounds = m.boundsInRoot } }
                    }
                } ?: throw AssertionError("$name: More's menu didn't open with ${expected.size} items")
                val tags = main { tagsUnder(menu) }
                inMore = all.filter { it in tags }
                val bounds = main { menu.boundsInRoot }
                for (t in inMore) {
                    val item = main { placedNodes(t).first { n -> generateSequence(n) { it.parent }.any { it.id == menu.id } }.boundsInRoot }
                    if (!inside(item, bounds)) problems += "$name $t: $item outside More's $bounds"
                }
                problems += clippedTexts("office.ribbon.more.menu").map { "$name More: \"$it\" doesn't fit its line" }
                instrumentation.sendKeyDownUpSync(android.view.KeyEvent.KEYCODE_BACK)
                waitFor { if (main { placedNodes("office.ribbon.more.menu").isEmpty() }) true else null }
                    ?: throw AssertionError("$name: More's menu didn't close")
            }
            val both = row.toSet() intersect inMore.toSet()
            if (both.isNotEmpty()) problems += "$name: $both both in the row and More"
            val missing = all.toSet() - row.toSet() - inMore.toSet()
            if (missing.isNotEmpty()) problems += "$name: ${missing.sorted()} in neither the row nor More"
        }
        scenario?.close()
        scenario = null
        return problems
    }

    private fun restoreFontScale(scale: String) {
        shell(if (scale == "null" || scale.isEmpty()) "settings delete system font_scale" else "settings put system font_scale $scale")
    }

    /** A screenshot for review (Task 6 Step 8), kept in /data/local/tmp/office-shots after the app is uninstalled. */
    private fun screenshot(name: String) {
        shell("mkdir -p /data/local/tmp/office-shots")
        shell("screencap -p /data/local/tmp/office-shots/$name.png")
    }

    private companion object {
        /** The app's 22 locales (plan ruling 1), as Android resolves values-xx. */
        val LOCALES = listOf("ar", "de", "es", "fil", "fr", "hi", "id", "it", "ja", "ko", "ms", "nl", "pl", "pt-BR", "ro", "ru", "th", "tr", "uk", "vi", "zh-CN", "zh-TW")
        val SPECIFIER = Regex("""%(\d+\$)?[sdf]""")
        /** The page view's narrowest window: a Letter page at the minimum zoom (plan ruling 2). */
        const val NARROWEST_PAGE_DP = 668
        /** The largest chat input text size Settings › Appearance offers (fontScaleForLevel: 1.21). */
        const val LARGEST_CHAT_INPUT_LEVEL = 3
    }
}
