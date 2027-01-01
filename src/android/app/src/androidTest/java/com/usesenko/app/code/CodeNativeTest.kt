package com.usesenko.app.code

import android.app.Application
import android.content.res.Configuration
import android.view.ContextThemeWrapper
import android.view.View
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.pinch
import androidx.compose.ui.test.swipeLeft
import androidx.compose.ui.test.swipeRight
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ApplicationProvider
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeStore
import com.usesenko.app.code.ui.CodeEditorFont
import com.usesenko.app.code.ui.CodeInputConnection
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.code.ui.CodeWorkspaceScreen
import com.usesenko.app.code.ui.renameEntry
import com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import java.util.Locale
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test

/**
 * The workspace for TalkBack, large fonts and other languages (Phase 2 Task 12): every button is labelled (an icon and
 * a visible label, but for the keyboard bar's keys and the compact circles), German at a large font size doesn't clip,
 * an Arabic interface mirrors its chrome while code stays left to right (and the Files row swipe opens toward the start),
 * the tree and the tabs say their state, the editor exposes the caret's line with Previous / Next line actions, and a
 * pinch sets the editor's size (kept per device) without touching a composition. iOS twin: SenkoUITests/CodeUITests.swift
 * (Task 12 tests) and SenkoTests/Code/CodeAccessibilityTests.swift.
 */
class CodeNativeTest {
    @get:Rule val compose = createComposeRule()

    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val base = File(app.filesDir, "code-native-test-${UUID.randomUUID()}")
    private val store = CodeStore(library = File(base, "Library"), appData = File(base, "AppData"), trash = File(base, "Trash"))
    private val coordinators = mutableListOf<CodeCoordinator>()
    private val models = mutableListOf<CodeWorkspaceModel>()

    @Before
    fun setUp() {
        OfficeHardwareKeyboardOverride.attached = false
        CodeEditorFont.save(app, 1f)
    }

    @After
    fun tearDown() = runBlocking(Dispatchers.Main) {
        if (::walkProject.isInitialized) runCatching { CodeCoordinator.shared(app).deleteProject(walkProject.id) }
        OfficeHardwareKeyboardOverride.attached = null
        CodeEditorFont.save(app, 1f)
        models.forEach { it.close() }
        coordinators.forEach { it.closeAll(); it.shutdown() }
        base.deleteRecursively()
        Unit
    }

    private fun <T> main(block: suspend CoroutineScope.() -> T): T = runBlocking(Dispatchers.Main) { block() }

    /** A loaded workspace over a project holding [files], with [open] open (if any) on the Code tab. */
    private fun workspace(files: Map<String, String>, open: String? = null): CodeWorkspaceModel = main {
        val coordinator = CodeCoordinator(store).also { coordinators += it }
        val recent = coordinator.create("demo")
        for ((rel, text) in files) File(File(store.library, "demo"), rel).apply { parentFile?.mkdirs(); writeText(text) }
        CodeWorkspaceModel(recent.id, coordinator, CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)).also { model ->
            models += model
            model.load()
            open?.let { model.open(it) }
            model.choose(CodePhoneTab.CODE)
        }
    }

    /** The workspace screen at [size] in [locale], [direction] and [fontScale] (a configuration of its own). */
    private fun show(model: CodeWorkspaceModel, locale: Locale = Locale.ENGLISH, direction: LayoutDirection = LayoutDirection.Ltr,
                     fontScale: Float = 1f, size: () -> DpSize = { DpSize(411.dp, 797.dp) }) {
        compose.setContent {
            val outer = LocalContext.current
            val config = Configuration(LocalConfiguration.current).apply {
                setLocale(locale)
                setLayoutDirection(locale)
                this.fontScale = fontScale
            }
            val context = ContextThemeWrapper(outer, 0).apply { applyOverrideConfiguration(config) }
            val density = Density(LocalDensity.current.density, fontScale)
            CompositionLocalProvider(LocalContext provides context, LocalConfiguration provides config, LocalDensity provides density,
                LocalLayoutDirection provides direction) {
                SenkoTheme { Box(Modifier.requiredSize(size())) { CodeWorkspaceScreen(model, "demo", onClosed = {}) } }
            }
        }
    }

    private fun waitFor(tag: String) = compose.waitUntil(10_000) { compose.onAllNodesWithTag(tag).fetchSemanticsNodes().isNotEmpty() }

    private fun waitGone(tag: String) = compose.waitUntil(10_000) { compose.onAllNodesWithTag(tag).fetchSemanticsNodes().isEmpty() }

    private fun tap(tag: String) {
        waitFor(tag)
        // A bar key may be scrolled out of sight: bring it in first.
        if (tag.startsWith("code.keys.") && tag != "code.keys.hideKeyboard") compose.onNodeWithTag(tag).performScrollTo()
        compose.onNodeWithTag(tag).performClick()
        compose.waitForIdle()
    }

    private fun node(tag: String, unmerged: Boolean = false): SemanticsNode =
        compose.onNodeWithTag(tag, useUnmergedTree = unmerged).fetchSemanticsNode()

    private fun SemanticsNode.text(): String = config.getOrNull(SemanticsProperties.Text)?.joinToString(" ") { it.text }.orEmpty()
    private fun SemanticsNode.description(): String = config.getOrNull(SemanticsProperties.ContentDescription)?.joinToString(" ").orEmpty()
    private fun SemanticsNode.state(): String = config.getOrNull(SemanticsProperties.StateDescription).orEmpty()

    // Icon and label

    /** Buttons that show only their icon (always with a label for TalkBack): the keyboard bar's keys and the compact
     *  circles (SenkoCircleButton / SenkoCloseButton: rail, sheet ✕, book-posture circles), plus the active tab's ✕. */
    private fun iconOnly(tag: String) = tag.startsWith("code.keys.") || tag in CIRCLES ||
        (tag.startsWith("code.project.") && tag.endsWith(".more"))

    /** Checks every clickable `code.*` node on screen (every window, dialogs and menus included); returns the tags. */
    private fun checkButtons(): Set<String> {
        val clickable = SemanticsMatcher("a clickable code.* control") { node ->
            val tag = node.config.getOrNull(SemanticsProperties.TestTag).orEmpty()
            (tag.startsWith("code.") || tag == "production.close") && node.config.contains(SemanticsActions.OnClick) &&
                !node.config.contains(SemanticsActions.SetText)
        }
        val circle = with(compose.density) { 49.dp.toPx() }
        val seen = mutableSetOf<String>()
        for (node in compose.onAllNodes(clickable).fetchSemanticsNodes()) {
            val tag = node.config[SemanticsProperties.TestTag]
            seen += tag
            val label = node.description().ifEmpty { node.text() }
            assertTrue("$tag has no label", label.isNotBlank())
            when {
                iconOnly(tag) -> {}
                // List rows (a file, a result, a command, a project) read their visible name as one description.
                ROWS.any { tag.startsWith(it) } -> assertTrue("$tag row has no name", node.description().isNotBlank() || node.text().isNotBlank())
                // The Files tools become compact circles in a narrow Files pane (and only there).
                tag in COLLAPSIBLE && node.text().isBlank() ->
                    assertTrue("$tag is icon-only without being a compact circle", node.size.width <= circle)
                else -> assertTrue("$tag shows no label beside its icon (\"$label\")", node.text().isNotBlank())
            }
        }
        return seen
    }

    private fun longPress(tag: String) {
        waitFor(tag)
        compose.onNodeWithTag(tag).performTouchInput { longClick() }
        compose.waitForIdle()
    }

    /**
     * Walks every Code surface a test can reach: the library with its + menu and the New project and Clone sheets; the
     * workspace's editor with the keyboard bar and the find bar, quick open, the Project menu and the command palette; Files
     * with a row's hold menu, its swipe actions and the name, move and delete dialogs; project search with its options,
     * Preview replace and the replace preview; Senko, Git and Run; and the wide panes with Files shown and hidden. Not
     * reached: notices that need a failure (save failed, changed or deleted on disk, restore notice, clone failures) —
     * their buttons are SenkoBannerAction / SenkoActionButton with an icon and a label by construction.
     */
    @Test
    fun everyButtonHasAnIconAndLabel() {
        val seen = mutableSetOf<String>()
        // A project in the app's own library, so the library shows a row; deleted at the end.
        val shared = CodeCoordinator.shared(app)
        walkProject = runBlocking { shared.create("t12-walk-${UUID.randomUUID().toString().take(6)}") }
        // The library (the app's own store), its + menu, New project and Clone.
        val model = workspace(mapOf("README.md" to "# demo\nneedle\n", "src/a.kt" to "val a = 1\n"), open = "README.md")
        var library by mutableStateOf(true)
        var size by mutableStateOf(DpSize(411.dp, 797.dp))
        compose.setContent {
            SenkoTheme {
                if (library) com.usesenko.app.code.ui.CodeLibraryScreen(switcher = {}, onClose = {})
                else Box(Modifier.requiredSize(size)) { CodeWorkspaceScreen(model, "demo", onClosed = {}) }
            }
        }
        waitFor("code.library.add")
        seen += checkButtons()
        tap("code.library.add"); waitFor("code.library.new"); seen += checkButtons()
        tap("code.library.new"); waitFor("code.create.confirm"); seen += checkButtons(); tap("code.create.close")
        tap("code.library.add"); tap("code.library.clone"); waitFor("code.clone.start"); seen += checkButtons(); tap("code.clone.close")
        // A library row's hold menu (Android rows have no swipe actions; the hold menu is the ⋯ menu's).
        waitFor("code.project.${walkProject.title}")
        longPress("code.project.${walkProject.title}")
        waitFor("code.project.menu.rename"); seen += checkButtons()
        androidx.test.espresso.Espresso.pressBack()
        compose.waitForIdle()

        library = false
        // Phone: the editor with its keyboard bar, the find bar.
        waitFor("code.editor.text")
        tap("code.editor.text")
        waitFor("code.keys.find")
        seen += checkButtons()
        tap("code.keys.find")
        waitFor("code.find.close")
        seen += checkButtons()
        tap("code.find.close")
        tap("code.keys.hideKeyboard")
        // Quick open, the Project menu, the palette.
        tap("code.workspace.quickOpen"); waitFor("code.quickOpen.close"); seen += checkButtons(); tap("code.quickOpen.close")
        tap("code.workspace.title"); waitFor("code.workspace.more.palette"); seen += checkButtons()
        tap("code.workspace.more.palette"); waitFor("code.palette.close"); seen += checkButtons(); tap("code.palette.close")
        // Files: the tools, a row's hold menu, rename / move / delete dialogs, the swipe actions.
        tap("code.tab.files")
        waitFor("code.files.row.README.md")
        seen += checkButtons()
        longPress("code.files.row.README.md"); waitFor("code.files.rename"); seen += checkButtons()
        tap("code.files.rename"); waitFor("code.files.name.confirm"); seen += checkButtons(); tap("code.files.name.cancel")
        longPress("code.files.row.README.md"); tap("code.files.move"); waitFor("code.move.here"); seen += checkButtons(); tap("code.move.close")
        longPress("code.files.row.README.md"); tap("code.files.delete"); waitFor("code.files.delete.cancel"); seen += checkButtons()
        tap("code.files.delete.cancel")
        compose.onNodeWithTag("code.files.row.README.md").performTouchInput { swipeLeft() }
        waitFor("code.files.swipe.rename"); seen += checkButtons()
        tap("code.files.row.README.md")
        // Project search: its options, Preview replace, the replace preview.
        tap("code.files.search")
        waitFor("code.search.query")
        compose.onNodeWithTag("code.search.query").performTextInput("needle")
        compose.waitUntil(10_000) { compose.onAllNodesWithTag("code.search.summary").fetchSemanticsNodes().isNotEmpty() }
        if (compose.onAllNodesWithTag("code.search.replace").fetchSemanticsNodes().isNotEmpty()) {
            compose.onNodeWithTag("code.search.replace").performTextInput("pin")
        }
        seen += checkButtons()
        tap("code.search.previewReplace"); waitFor("code.replace.apply"); seen += checkButtons()
        tap("code.replace.back")
        tap("code.search.close")
        for (tab in listOf("code.tab.git", "code.tab.run", "code.workspace.ask")) {
            tap(tab)
            seen += checkButtons()
        }
        // Wide (an unfolded Pixel Fold): three panes.
        size = DpSize(841.dp, 701.dp)
        waitFor("code.pane.divider.files")
        tap("code.tab.code")
        seen += checkButtons()
        // Files away: its divider goes, and Search is in the mode column.
        tap("code.tab.files")
        waitGone("code.pane.divider.files")
        seen += checkButtons()
        for (tag in listOf("code.library.add", "code.library.new", "code.library.clone", "code.create.close", "code.create.confirm",
            "code.clone.close", "code.clone.start", "code.workspace.close", "code.workspace.quickOpen", "code.quickOpen.close",
            "code.workspace.title", "code.workspace.ask", "code.workspace.more.palette", "code.palette.close", "code.tab.files", "code.keys.tab",
            "code.keys.hideKeyboard", "code.find.close", "code.files.newFile", "code.files.search", "code.files.rename",
            "code.files.name.confirm", "code.files.name.cancel", "code.move.here", "code.move.close", "code.files.delete.cancel",
            "code.files.swipe.rename", "code.search.case", "code.search.previewReplace", "code.replace.apply", "code.replace.back",
            "code.search.close", "code.terminal.open")) {
            assertTrue("the walk reached $tag (saw $seen)", tag in seen)
        }
        assertTrue("the walk reached the library row's hold menu", "code.project.menu.rename" in seen)
    }

    private lateinit var walkProject: com.usesenko.app.code.core.CodeRecent

    /** Files at its narrowest (200 dp) in German and Japanese: every tool is reachable, on screen and labelled; the
     *  status line in a narrow editor column loses nothing. */
    @Test
    fun filesToolbarAndStatusLineFitAt200dp() {
        val model = workspace(mapOf("README.md" to "# demo\n"), open = "README.md")
        main { model.choose(CodePhoneTab.FILES) }
        var locale by mutableStateOf(Locale.GERMAN)
        compose.setContent {
            val outer = LocalContext.current
            val config = Configuration(LocalConfiguration.current).apply { setLocale(locale) }
            val context = ContextThemeWrapper(outer, 0).apply { applyOverrideConfiguration(config) }
            CompositionLocalProvider(LocalContext provides context, LocalConfiguration provides config) {
                SenkoTheme {
                    androidx.compose.foundation.layout.Column {
                        Box(Modifier.requiredSize(DpSize(200.dp, 400.dp))) {
                            com.usesenko.app.code.ui.CodeFileActions(model, onSearch = {})
                        }
                        Box(Modifier.requiredSize(DpSize(200.dp, 120.dp))) {
                            com.usesenko.app.code.ui.CodeStatusLine("Markdown", CodePos(1234, 56), readOnly = true, path = "docs/README.md")
                        }
                    }
                }
            }
        }
        for (each in listOf(Locale.GERMAN, Locale.JAPANESE)) {
            locale = each
            compose.waitForIdle()
            waitFor("code.files.newFolder")
            val width = with(compose.density) { 200.dp.toPx() }
            for (tag in listOf("code.files.search", "code.files.newFile", "code.files.newFolder")) {
                val n = node(tag)
                assertTrue("$tag can be tapped", n.config.contains(SemanticsActions.OnClick))
                assertTrue("$tag has a label", n.description().ifEmpty { n.text() }.isNotBlank())
                assertTrue("$tag is on screen at 200 dp [$each]: ${n.boundsInRoot}", n.boundsInRoot.left >= -1f && n.boundsInRoot.right <= width + 1f)
                assertEquals("$tag is cut short", emptyList<String>(), overflows(tag))
            }
            waitFor("code.editor.status")
            // The path alone gives way, cut at its start.
            assertEquals("the status line is cut short [$each]", emptyList<String>(),
                overflows("code.editor.status").filterNot { it.startsWith("docs/README.md") })
        }
    }

    // German at a large font size

    private fun overflows(tag: String): List<String> {
        val out = mutableListOf<String>()
        for (node in compose.onAllNodesWithTag(tag, useUnmergedTree = true).fetchSemanticsNodes()) {
            collectTexts(node, out)
        }
        return out
    }

    /** The texts under [node] that are cut short (an ellipsis or an overflow). */
    private fun collectTexts(node: SemanticsNode, out: MutableList<String>) {
        node.config.getOrNull(SemanticsActions.GetTextLayoutResult)?.action?.let { get ->
            val results = mutableListOf<TextLayoutResult>()
            get(results)
            results.firstOrNull()?.let { layout ->
                val text = layout.layoutInput.text.text
                // Cut short: an ellipsis, a line taller than its box allows, a line wider than its box, or a word broken
                // across two lines. (didOverflowWidth alone also flags centred text narrower than its box.)
                val reason = (0 until layout.lineCount).firstNotNullOfOrNull { line ->
                    val end = layout.getLineEnd(line, visibleEnd = true)
                    when {
                        layout.isLineEllipsized(line) -> "ellipsis on line $line"
                        layout.getLineRight(line) - layout.getLineLeft(line) > layout.size.width + 1f -> "line $line is wider than its box"
                        line < layout.lineCount - 1 && end in 1 until text.length && text[end - 1].isLetter() && text[end].isLetter() ->
                            "a word broken after line $line"
                        else -> null
                    }
                } ?: if (layout.didOverflowHeight) "taller than its box" else null
                if (reason != null) out += "$text ($reason; ${layout.size}, ${layout.layoutInput.constraints})"
            }
        }
        node.children.forEach { collectTexts(it, out) }
    }

    @Test
    fun longTranslationsDontClip() {
        val model = workspace(mapOf("README.md" to "# demo\nnote demo\n"), open = "README.md")
        show(model, locale = Locale.GERMAN, fontScale = 2f)
        waitFor("code.tab.files")
        // The phone tabs: German labels, none cut short, none overlapping.
        assertEquals("Dateien", node("code.tab.files").text())
        val tabs = listOf("code.tab.files", "code.tab.code", "code.tab.git", "code.tab.run")
        for (tab in tabs) assertEquals("$tab is cut short", emptyList<String>(), overflows(tab))
        val bounds = tabs.map { node(it).boundsInRoot }
        for (i in bounds.indices) for (j in i + 1 until bounds.size) {
            assertFalse("${tabs[i]} overlaps ${tabs[j]}", bounds[i].deflate(1f).overlaps(bounds[j].deflate(1f)))
        }

        // The keyboard bar: German labels for TalkBack, every key a 48 dp target.
        tap("code.editor.text")
        waitFor("code.keys.hideKeyboard")
        assertEquals("Tastatur ausblenden", node("code.keys.hideKeyboard").description())
        assertEquals("Tabulator", node("code.keys.tab").description())
        for (n in compose.onAllNodes(SemanticsMatcher("a bar key") {
            it.config.getOrNull(SemanticsProperties.TestTag)?.startsWith("code.keys.") == true }).fetchSemanticsNodes()) {
            assertTrue("${n.config[SemanticsProperties.TestTag]} is under 48 dp", n.size.width >= with(compose.density) { 48.dp.roundToPx() } - 1)
        }
        tap("code.keys.hideKeyboard")

        // The replace preview: its summary and Replace button aren't cut short.
        tap("code.tab.files")
        tap("code.files.search")
        waitFor("code.search.query")
        compose.onNodeWithTag("code.search.query").performTextInput("demo")
        compose.waitUntil(10_000) { compose.onAllNodesWithTag("code.search.summary").fetchSemanticsNodes().isNotEmpty() }
        if (compose.onAllNodesWithTag("code.search.replace").fetchSemanticsNodes().isNotEmpty()) {
            compose.onNodeWithTag("code.search.replace").performTextInput("probe")
        }
        tap("code.search.previewReplace")
        waitFor("code.replace.apply")
        assertTrue(node("code.replace.apply").text().contains("Datei"))
        for (tag in listOf("code.replace.apply", "code.replace.summary")) assertEquals("$tag is cut short", emptyList<String>(), overflows(tag))
    }

    // Arabic

    @Test
    fun rightToLeftChromeAndLeftToRightCode() {
        val model = workspace(mapOf("a.kt" to "(1 + 2)\nمرحبا = 1\n"), open = "a.kt")
        show(model, locale = Locale.forLanguageTag("ar"), direction = LayoutDirection.Rtl)
        waitFor("code.tab.files")
        assertEquals("الملفات", node("code.tab.files").text())
        // The chrome mirrors: Files, the first tab, is on the right.
        assertTrue(node("code.tab.files").boundsInRoot.left > node("code.tab.run").boundsInRoot.left)
        waitFor("code.editor.text")
        compose.waitForIdle()
        main {
            val editor = model.editor
            assertEquals(TextDirection.Ltr, editor.style.textDirection)
            // A line with no letters reads left to right from the gutter: column 0 is left of column 3.
            assertTrue(editor.xOf(0, 0) < editor.xOf(0, 3))
            // A line that starts in Arabic starts at the left too, and "= 1" after it reads left to right.
            assertTrue(editor.xOf(1, 6) < editor.xOf(1, 9))
            assertTrue(minOf(editor.xOf(1, 0), editor.xOf(1, 5)) < editor.charWidth)
        }
        // The keyboard bar keeps its order.
        tap("code.editor.text")
        waitFor("code.keys.hideKeyboard")
        assertTrue(node("code.keys.tab").boundsInRoot.left < node("code.keys.hideKeyboard").boundsInRoot.left)
        assertEquals("مفتاح Tab", node("code.keys.tab").description())
    }

    @Test
    fun swipeActionsOpenTowardTheStartInRightToLeftAndHideWhenClosed() {
        val model = workspace(mapOf("README.md" to "# demo\n"))
        main { model.choose(CodePhoneTab.FILES) }
        show(model, locale = Locale.forLanguageTag("ar"), direction = LayoutDirection.Rtl)
        waitFor("code.files.row.README.md")
        // Closed, the actions behind the row are not in the semantics tree (TalkBack can't reach hidden buttons).
        assertTrue(compose.onAllNodesWithTag("code.files.swipe.rename").fetchSemanticsNodes().isEmpty())
        // Toward the start, which is to the right in Arabic: the actions show at the start (left) edge, uncovered.
        compose.onNodeWithTag("code.files.row.README.md").performTouchInput { swipeRight() }
        waitFor("code.files.swipe.rename")
        compose.waitForIdle()
        val row = node("code.files.row.README.md").boundsInRoot
        val rename = node("code.files.swipe.rename").boundsInRoot
        val delete = node("code.files.swipe.delete").boundsInRoot
        assertTrue("the actions are on screen: $rename $delete", minOf(rename.left, delete.left) >= -1f)
        assertFalse("the row no longer covers Rename: row $row, rename $rename", row.deflate(1f).overlaps(rename.deflate(1f)))
        tap("code.files.swipe.rename")
        waitFor("code.files.name")
    }

    @Test
    fun swipeActionsOpenTowardTheStartInLeftToRight() {
        val model = workspace(mapOf("README.md" to "# demo\n"))
        main { model.choose(CodePhoneTab.FILES) }
        show(model)
        waitFor("code.files.row.README.md")
        assertTrue(compose.onAllNodesWithTag("code.files.swipe.delete").fetchSemanticsNodes().isEmpty())
        compose.onNodeWithTag("code.files.row.README.md").performTouchInput { swipeLeft() }
        waitFor("code.files.swipe.delete")
        compose.waitForIdle()
        val row = node("code.files.row.README.md").boundsInRoot
        val delete = node("code.files.swipe.delete").boundsInRoot
        assertFalse(row.deflate(1f).overlaps(delete.deflate(1f)))
    }

    // States

    @Test
    fun folderRowsAndTabsSayTheirState() {
        val model = workspace(mapOf("README.md" to "# demo\n", "src/a.kt" to "val a = 1\n"), open = "README.md")
        main { model.choose(CodePhoneTab.FILES) }
        show(model)
        waitFor("code.files.row.src")
        assertEquals("Collapsed", node("code.files.row.src").state())
        assertTrue("a collapsed folder offers Expand", node("code.files.row.src").config.contains(SemanticsActions.Expand))
        compose.onNodeWithTag("code.files.row.src").performSemanticsAction(SemanticsActions.Expand)
        compose.waitUntil(5_000) { node("code.files.row.src").state() == "Expanded" }
        assertTrue(node("code.files.row.src").config.contains(SemanticsActions.Collapse))
        assertTrue(node("code.files.row.README.md").state().isEmpty())

        // An edited tab says Unsaved after its name.
        tap("code.tab.code")
        waitFor("code.tabs.tab.README.md")
        assertEquals("README.md", node("code.tabs.tab.README.md").description())
        assertTrue(node("code.tabs.tab.README.md").state().isEmpty())
        main { assertTrue(CodeInputConnection(View(app), model.editor, model::perform).commitText("x", 1)) }
        compose.waitUntil(5_000) { node("code.tabs.tab.README.md").state() == "Unsaved" }
        // Renamed, the editor names the file by its new name at once.
        assertEquals("README.md", node("code.editor.text").description())
        main { assertTrue(model.renameEntry("README.md", "NOTES.md")) }
        compose.waitUntil(5_000) { compose.onAllNodesWithTag("code.tabs.tab.NOTES.md").fetchSemanticsNodes().isNotEmpty() }
        assertEquals("NOTES.md", node("code.editor.text").description())
    }

    // The editor for TalkBack

    @Test
    fun editorExposesTheCaretLineAndMovesByLine() {
        val model = workspace(mapOf("a.kt" to "val a = 1\nval b = 2\nval c = 3"), open = "a.kt")
        show(model)
        waitFor("code.editor.text")
        assertEquals("a.kt", node("code.editor.text").description())
        assertEquals("val a = 1", node("code.editor.text").text())
        main { model.editor.select(listOf(CodeSel.caret(CodePos(1, 4)))) }
        compose.waitUntil(5_000) { node("code.editor.text").text() == "val b = 2" }
        assertEquals(4, node("code.editor.text").config[SemanticsProperties.TextSelectionRange].start)
        val actions = node("code.editor.text").config[SemanticsActions.CustomActions]
        assertEquals(listOf("Previous line", "Next line"), actions.map { it.label })
        main { assertTrue(actions[1].action()) }
        compose.waitUntil(5_000) { node("code.editor.text").text() == "val c = 3" }
        val last = node("code.editor.text").config[SemanticsActions.CustomActions][1]
        main { assertFalse("nothing past the last line", last.action()) }
        // The input connection serves the document's text to the IME and braille keyboards.
        main { assertNotNull(CodeInputConnection(View(app), model.editor, model::perform).getExtractedText(null, 0)) }
    }

    @Test
    fun pinchSetsTheFontSizeKeepsTheCompositionAndIsSavedPerDevice() {
        val model = workspace(mapOf("a.kt" to "abc"), open = "a.kt")
        show(model)
        waitFor("code.editor.text")
        compose.waitForIdle()
        val before = main { model.editor.fontSize }
        assertEquals(14f, before, 0.01f)
        val ime = main {
            model.editor.select(listOf(CodeSel.caret(CodePos(0, 3))))
            CodeInputConnection(View(app), model.editor, model::perform).also { model.editor.input = it; assertTrue(it.setComposingText("にほ", 1)) }
        }
        compose.onNodeWithTag("code.editor.text").performTouchInput {
            pinch(center - androidx.compose.ui.geometry.Offset(40f, 0f), center - androidx.compose.ui.geometry.Offset(160f, 0f),
                center + androidx.compose.ui.geometry.Offset(40f, 0f), center + androidx.compose.ui.geometry.Offset(160f, 0f))
        }
        compose.waitForIdle()
        main {
            val after = model.editor.fontSize
            assertTrue("a pinch out grows the font: $before -> $after", after > before)
            assertTrue("never above 28", after <= CodeEditorFont.MAX)
            assertEquals("the composition stays", "にほ", model.editor.composing)
            assertEquals("abc", model.editor.engineText(0))
            assertEquals("kept for this device", model.editor.fontZoom, CodeEditorFont.savedZoom(app), 0.0001f)
            assertTrue(ime.commitText("にほ", 1))
            assertEquals("the composition commits once, whole", "abcにほ", model.editor.engineText(0))
        }
    }

    private fun Rect.deflate(by: Float) = Rect(left + by, top + by, right - by, bottom - by)

    companion object {
        /** Icon and label while they fit; compact circles in a narrow Files pane. */
        private val ROWS = listOf("code.quickOpen.result", "code.palette.row.", "code.search.file.", "code.search.match",
            "code.files.row.", "code.tabs.tab.", "code.replace.include.", "code.move.folder.")
        private val COLLAPSIBLE = setOf("code.files.search", "code.files.newFile", "code.files.newFolder")
        private val CIRCLES = setOf(
            "code.library.add", "production.close", "code.workspace.close", "code.workspace.quickOpen", "code.workspace.ask",
            "code.workspace.undo", "code.workspace.redo", "code.status.path", "code.workspace.menu.close", "code.find.previous", "code.find.next", "code.find.close", "code.search.close",
            "code.replace.back", "code.create.close",
            "code.clone.close", "code.quickOpen.close", "code.palette.close", "code.move.close", "code.tabs.close",
        )
    }
}
