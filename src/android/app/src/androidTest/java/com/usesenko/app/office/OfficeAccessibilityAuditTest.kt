package com.usesenko.app.office

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.AccessibilityServiceInfo
import android.app.Activity
import android.graphics.Rect
import android.os.Bundle
import android.view.View
import android.view.ViewGroup
import android.view.accessibility.AccessibilityNodeInfo
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.docs.ask.DocsDocumentId
import com.usesenko.app.office.docs.editor.DocsCanvasView
import com.usesenko.app.office.docs.editor.DocsPos
import com.usesenko.app.office.editor.OfficeEditorActivity
import com.usesenko.app.office.editor.OfficeTestAssets
import com.usesenko.app.office.editor.findCanvas
import com.usesenko.app.office.editor.selectPictureByTapping
import com.usesenko.app.office.editor.click
import com.usesenko.app.office.editor.clickInDocumentMenu
import com.usesenko.app.office.editor.closeTools
import com.usesenko.app.office.editor.idle
import com.usesenko.app.office.editor.node
import com.usesenko.app.office.editor.openTools
import com.usesenko.app.office.editor.reach
import com.usesenko.app.office.editor.resetWindow
import com.usesenko.app.office.editor.showDocsTab
import com.usesenko.app.office.editor.screenDensity
import com.usesenko.app.office.editor.shell
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.office.ui.OfficeDocumentsScreen
import com.usesenko.app.ui.theme.SenkoTheme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * Every Office screen, walked as TalkBack sees it (SPEC.md "Accessibility" 5;
 * plan ruling 16, Review Focus 4): each control a user can act on has a
 * spoken label and a touch target of at least 48 × 48 dp. A UiAutomation tree
 * walk, with no Compose test or ATF library. The WordCraft page's own nodes are
 * checked by OfficeEditorAccessibilityTest. iOS mirror: performAccessibilityAudit
 * in OfficeDocumentsUITests and OfficeWideUITests.
 */
@RunWith(AndroidJUnit4::class)
class OfficeAccessibilityAuditTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private lateinit var store: DocumentStore
    private lateinit var root: File
    private var scenario: ActivityScenario<OfficeEditorActivity>? = null
    private val realDocuments = mutableListOf<File>()
    /** The documents the editor opened: their Ask Senko chats go at the end. */
    private val askDocuments = mutableListOf<String>()
    private val problems = mutableListOf<String>()
    private val visited = mutableListOf<String>()
    /** The view ids of the controls each audit checked, so a test can prove a control was walked. */
    private val checkedIds = mutableSetOf<String>()

    @Before fun setUp() {
        resetWindow()
        showDocsTab()
        root = File(instrumentation.targetContext.cacheDir, "office-accessibility-audit").apply { deleteRecursively() }
        store = DocumentStore(root)
    }

    @After fun tearDown() {
        resetWindow()
        scenario?.close()
        scenario = null
        setAppLanguage(null)
        val real = OfficeEnvironment.store(instrumentation.targetContext)
        realDocuments.forEach { runCatching { real.delete(it) } }
        realDocuments.clear()
        // The Ask Senko chats the audit sent from.
        val chats = (instrumentation.targetContext.applicationContext as com.usesenko.app.SenkoApp).chatRepositoryOrNull
        if (chats != null) runBlocking {
            for (id in askDocuments) {
                while (true) {
                    val row = chats.newestSessionForDocument("docs", id) ?: break
                    chats.deleteSession(row.id)
                    main { com.usesenko.app.ui.chat.ChatViewModelStore.release(row.id) }
                }
            }
        }
        root.deleteRecursively()
    }

    // Helpers

    private fun <T> main(block: () -> T): T {
        var result: Result<T>? = null
        instrumentation.runOnMainSync { result = runCatching(block) }
        return result!!.getOrThrow()
    }

    private fun activity(): Activity {
        var found: Activity? = null
        scenario!!.onActivity { found = it }
        return found!!
    }

    /**
     * A paragraph, a 2 × 2 table and a paragraph, imported by WordCraft. [landscape]: on a landscape Letter page (the DEBUG
     * seed), so the unfolded Fold (841 dp) keeps the phone layout and its side panel (Phase 6, plan ruling 19).
     */
    private fun document(landscape: Boolean = false): File = store.create(
        "Audit", OfficeTestAssets.docx("Before the table\n\n| A | B |\n|---|---|\n| C | D |\n\nAfter the table", landscape = landscape),
    )

    private fun openEditor(file: File): DocsCanvasView {
        // Ask Senko's chat answers from a script (DEBUG docsAskFake; no model call) that keeps answering until it is
        // stopped, so its Stop can be walked.
        askDocuments += DocsDocumentId.id(file)
        val intent = OfficeEditorActivity.intent(instrumentation.targetContext, file)
            .putExtra(OfficeEditorActivity.EXTRA_FAKE_ASK, ANSWERING)
        scenario = ActivityScenario.launch(intent)
        return waitFor(15_000) {
            main { findCanvas(activity().window.decorView)?.takeIf { it.session.isOpen && it.session.pages.isNotEmpty() } }
        } ?: throw AssertionError("the editor never showed the document")
    }

    /** Puts WordCraft's caret in the table's first cell (body block 1) and waits for it. */
    private fun caretInTable(canvas: DocsCanvasView) {
        val cell = DocsPos(listOf(1, 0, 0, 0), 0)
        runBlocking(Dispatchers.Main) {
            canvas.session.select(cell, cell)
            canvas.session.idle()
        }
        idle(300)
    }

    private fun back() {
        instrumentation.uiAutomation.performGlobalAction(AccessibilityService.GLOBAL_ACTION_BACK)
        idle(500)
    }

    /**
     * Walks every window of the app on screen, depth first, and records each
     * visible node a user can act on (click, long click, check) that has no
     * spoken label, or whose bounds are under 48 dp either way. A node cut by
     * the edge of a scrolling container is only partly on screen: its size is
     * not checked along the axis that container scrolls and cuts it on (a
     * button at the end of a horizontally scrolled row keeps its height check).
     */
    private fun audit(state: String): Set<String> {
        checkedIds.clear()
        idle(500)
        val automation = instrumentation.uiAutomation
        automation.serviceInfo = automation.serviceInfo.apply { flags = flags or AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS }
        automation.clearCache()
        val minimum = 48 * screenDensity() - 1
        val ours = instrumentation.targetContext.packageName
        val roots = automation.windows.mapNotNull { it.root }.filter { it.packageName == ours }
        assertTrue("no window of the app in state $state", roots.isNotEmpty())
        var checked = 0
        for (window in roots) checked += walk(window, state, minimum, emptyList())
        visited += "$state: $checked controls"
        return checkedIds.toSet()
    }

    /** Fails unless the last walk checked every one of [ids] (a control that was gone, or disabled, isn't checked). */
    /** Ask Senko's panel opened from [entry]: open, a message typed, the message answering (Stop), then stopped and closed. */
    private fun askPanelAudit(entry: String, state: String) {
        click(entry)
        val field = waitFor(15_000) { node("docs.ask.field") } ?: throw AssertionError("[$state] no Ask Senko panel")
        audit(state)
        field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, "Next steps")
        })
        waitFor { node("docs.ask.send")?.takeIf { it.isEnabled } } ?: throw AssertionError("[$state] Send never enabled")
        assertWalked("$state typed", audit("$state typed"), "docs.ask.field", "docs.ask.send", "docs.ask.minimize")
        click("docs.ask.send")
        waitFor { node("docs.ask.stop") } ?: throw AssertionError("[$state] not answering")
        assertWalked("$state answering", audit("$state answering"), "docs.ask.stop")
        click("docs.ask.stop")
        click("docs.ask.minimize")
        waitFor { true.takeIf { node("docs.ask.panel") == null } } ?: throw AssertionError("[$state] the panel stayed")
    }

    private fun assertWalked(state: String, walked: Set<String>, vararg ids: String) {
        val missing = ids.filter { it !in walked }
        assertTrue("[$state] not walked: $missing (walked: ${walked.sorted()})", missing.isEmpty())
    }

    /**
     * A scrolling container: its bounds, whether it scrolls sideways (else up
     * and down), and whether it can scroll back (left, up) or on (right, down),
     * that is, whether content is hidden past that edge.
     */
    private class Scroller(val bounds: Rect, val horizontal: Boolean, val back: Boolean, val on: Boolean) {
        /** True when [child] is cut by this container: it reaches an edge with content hidden past it. */
        fun cuts(child: Rect): Boolean =
            if (horizontal) (back && child.left <= bounds.left) || (on && child.right >= bounds.right)
            else (back && child.top <= bounds.top) || (on && child.bottom >= bounds.bottom)
    }

    private fun scroller(node: AccessibilityNodeInfo, bounds: Rect): Scroller {
        val ids = node.actionList.map { it.id }
        val left = android.R.id.accessibilityActionScrollLeft in ids
        val right = android.R.id.accessibilityActionScrollRight in ids
        val horizontal = node.className?.toString()?.endsWith("HorizontalScrollView") == true || left || right
        val backward = AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD in ids
        val forward = AccessibilityNodeInfo.ACTION_SCROLL_FORWARD in ids
        val back = backward || if (horizontal) left else android.R.id.accessibilityActionScrollUp in ids
        val on = forward || if (horizontal) right else android.R.id.accessibilityActionScrollDown in ids
        return Scroller(bounds, horizontal, back, on)
    }

    private fun walk(node: AccessibilityNodeInfo, state: String, minimum: Double, scrollers: List<Scroller>): Int {
        if (!node.isVisibleToUser) return 0
        val bounds = Rect().also(node::getBoundsInScreen)
        var checked = 0
        if (node.isClickable || node.isLongClickable || node.isCheckable) {
            checked++
            if (node.isEnabled) node.viewIdResourceName?.let(checkedIds::add)
            val describe = { "[$state] id=${node.viewIdResourceName} class=${node.className} bounds=$bounds text='${node.text}' desc='${node.contentDescription}'" }
            // Cut sideways by a horizontal scroller, or at the top or bottom by a vertical one: that axis only, and
            // only at an edge with content hidden past it (a fully shown first or last child is still checked).
            val cutWidth = scrollers.any { it.horizontal && it.cuts(bounds) }
            val cutHeight = scrollers.any { !it.horizontal && it.cuts(bounds) }
            // A cut control's words may be past the edge too: it is heard once it scrolls into view.
            if (!cutWidth && !cutHeight && label(node).isBlank()) problems += "no label: ${describe()}"
            if ((!cutWidth && bounds.width() < minimum) || (!cutHeight && bounds.height() < minimum)) problems += "under 48 dp: ${describe()}"
        }
        val inner = if (node.isScrollable) scrollers + scroller(node, bounds) else scrollers
        for (i in 0 until node.childCount) node.getChild(i)?.let { checked += walk(it, state, minimum, inner) }
        return checked
    }

    /** What TalkBack reads for [node]: its text, description or hint, else its unfocusable descendants' (merged). */
    private fun label(node: AccessibilityNodeInfo): String {
        val own = listOfNotNull(node.text, node.contentDescription, node.hintText).joinToString(" ") { it.toString() }
        if (own.isNotBlank()) return own
        return (0 until node.childCount).mapNotNull(node::getChild)
            .filter { !it.isFocusable && !it.isClickable }
            .joinToString(" ") { label(it) }
    }

    // The walk

    @OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
    @Test fun officeScreensHaveLabelsAndTargets() {
        val canvas = openEditor(document(landscape = true))
        val model = main { (activity() as OfficeEditorActivity).shortcutModel!! }

        // 2. The editor, then with a picture selected (its actions over the page).
        audit("editor")
        main { runBlocking { model.insertImage(OfficeTestAssets.png(300, 150)) } }
        idle()
        check(runBlocking(Dispatchers.Main) { canvas.session.selectPictureByTapping() }) { "no picture on page 0" }
        waitFor { node("office.picture.actions") } ?: throw AssertionError("no picture actions")
        audit("picture selected")
        runBlocking(Dispatchers.Main) { canvas.session.tap(0, 560f, 760f); canvas.session.idle() }
        idle(300)

        // 3. The tool panel on each group, and the Document menu.
        for (group in listOf("format", "insert", "styles", "review")) {
            openTools(group)
            audit("tool panel, $group")
        }
        closeTools()
        click("office.title")
        waitFor { node("office.menu") } ?: throw AssertionError("no Document menu")
        assertWalked("Document menu", audit("Document menu"), "office.menu.share", "office.menu.export", "office.menu.print", "office.menu.copy")
        back()

        // 6. The find bar.
        clickInDocumentMenu("office.menu.find")
        waitFor { node("office.find.field") } ?: throw AssertionError("no find bar")
        audit("find bar")
        click("office.find.toggleReplace")
        audit("find and replace")
        click("office.find.done")

        // 5. The caret in a table: Insert's Table commands.
        caretInTable(canvas)
        openTools("insert")
        waitFor { node("office.ribbon.table.rowAbove") } ?: throw AssertionError("no Table commands")
        assertWalked("Table commands", audit("Table commands"), "office.ribbon.table.rowAbove")
        reach("office.ribbon.table.deleteTable", inside = "office.docs.panel") ?: throw AssertionError("no Delete Table")
        assertWalked("Table commands, below", audit("Table commands, below"), "office.ribbon.table.deleteTable")
        closeTools()
        runBlocking(Dispatchers.Main) { canvas.session.placeCaret(0); canvas.session.idle() }

        // 4. The side panel, on the unfolded size.
        try {
            shell("wm size 2208x1840")
            shell("wm density 420")
            idle(1_000)
            for (group in listOf("format", "insert", "styles", "review")) {
                openTools(group)
                audit("side panel, $group")
            }
            closeTools()
        } finally {
            resetWindow()
            idle(1_000)
        }

        // 7. Ask Senko's panel, from the bar (DEBUG docsAskFake: a script, no model call): open, typed, answering.
        askPanelAudit("office.ask", "Ask Senko")

        // 1. Documents, with a document in the list.
        realDocuments += OfficeEnvironment.store(instrumentation.targetContext)
            .create("Audit list", OfficeTestAssets.file("templates/blank.docx").readBytes())
        main { (activity() as ComponentActivity).setContent { SenkoTheme(darkTheme = false) { OfficeDocumentsScreen {} } } }
        waitFor { node("office.documents.list") } ?: throw AssertionError("no Documents list")
        audit("Documents")

        assertTrue("checked: $visited\n" + problems.distinct().joinToString("\n"), problems.isEmpty())
    }

    /**
     * Review Focus 5 (Phase 6): the page view on the unfolded Fold (841 × 701 dp, a Letter page at 0.95), its
     * ribbon on every tab, More open, the caret in a table with the Table tab, and the find bar.
     */
    @Test fun pageViewHasLabelsAndTargets() = pageViewAudit(null)

    /** Review Focus 5 in German (Phase 6 Task 6): the same walk with the app in German. */
    @Test fun pageViewHasLabelsAndTargetsInGerman() = pageViewAudit("de")

    /** Review Focus 5 in Russian (Phase 6 Task 6). */
    @Test fun pageViewHasLabelsAndTargetsInRussian() = pageViewAudit("ru")

    /**
     * The page-view walk with the app in [language] (null: the device's). Everything is found by tag, so the
     * walk is the same in every language. Its ribbon states are the report's screenshots (`t6-android-…`).
     */
    private fun pageViewAudit(language: String?) {
        setAppLanguage(language)
        val shots = "t6-android-${language ?: "en"}-841x701"
        val canvas = openEditor(document())
        try {
            shell("wm size 2208x1840")
            shell("wm density 420")
            idle(1_000)
            waitFor { node("office.ribbon") } ?: throw AssertionError("no ribbon")
            assertWalked("page view", audit("page view"), "office.close", "office.title",
                "office.ask", "office.ribbon.tab.insert", "office.ribbon.more")
            for (tab in listOf("home", "insert", "styles")) {
                click("office.ribbon.tab.$tab")
                audit("ribbon, $tab")
                screenshot("$shots-$tab")
            }
            click("office.ribbon.tab.home")
            click("office.ribbon.more")
            waitFor { node("office.ribbon.more.menu") } ?: throw AssertionError("More didn't open")
            assertWalked("ribbon More", audit("ribbon More"), "office.format.indent")
            screenshot("$shots-more")
            back()

            caretInTable(canvas)
            waitFor { node("office.ribbon.tab.table") } ?: throw AssertionError("no Table tab")
            click("office.ribbon.tab.table")
            assertWalked("table, Table tab", audit("table, Table tab"), "office.ribbon.tab.home", "office.ribbon.table.rowAbove",
                "office.ribbon.table.deleteTable")
            assertTrue("the Table tab is selected", node("office.ribbon.tab.table")!!.isSelected)
            screenshot("$shots-table")
            runBlocking(Dispatchers.Main) { canvas.session.placeCaret(0); canvas.session.idle() }

            clickInDocumentMenu("office.menu.find")
            waitFor { node("office.find.field") } ?: throw AssertionError("no find bar")
            audit("page view, find bar")
            click("office.find.done")

            // Ask Senko's panel in the page view, from the ribbon: the side column, typed, answering.
            askPanelAudit("office.ask", "page view, Ask Senko")
            screenshot("t7-android-${language ?: "en"}-page-ask")
        } finally {
            resetWindow()
            idle(1_000)
        }
        assertTrue("checked: $visited\n" + problems.distinct().joinToString("\n"), problems.isEmpty())
    }

    /** The app's own language, as Settings › Language sets it; null follows the device again. */
    private fun setAppLanguage(tag: String?) {
        val manager = instrumentation.targetContext.getSystemService(android.app.LocaleManager::class.java)
        manager.applicationLocales = if (tag == null) android.os.LocaleList.getEmptyLocaleList() else android.os.LocaleList.forLanguageTags(tag)
        idle(500)
    }

    /** A screenshot for the report, kept in /data/local/tmp/office-shots after the app is uninstalled. */
    private fun screenshot(name: String) {
        idle(300)
        shell("mkdir -p /data/local/tmp/office-shots")
        shell("screencap -p /data/local/tmp/office-shots/$name.png")
    }

    private companion object {
        /** Ask Senko's scripted reply (ScriptedEditorTurns.parse): a few words, then it keeps answering until Stop. */
        const val ANSWERING = """[{"text":"Working on the next steps. ","wait":true}]"""
    }
}
