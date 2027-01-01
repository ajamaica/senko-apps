package com.usesenko.app.decks

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.AccessibilityServiceInfo
import android.graphics.Rect
import android.view.WindowManager
import android.view.accessibility.AccessibilityNodeInfo
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.decks.office.SlideRibbon
import com.usesenko.app.decks.office.SlideSelectionFormat
import com.usesenko.app.decks.office.formatTabs
import com.usesenko.app.office.editor.click
import com.usesenko.app.office.editor.idle
import com.usesenko.app.office.editor.node
import com.usesenko.app.office.editor.reach
import com.usesenko.app.office.editor.resetWindow
import com.usesenko.app.office.editor.screenDensity
import com.usesenko.app.office.editor.shell
import com.usesenko.app.office.editor.showWhole
import com.usesenko.app.office.editor.waitFor
import org.junit.After
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * S4 audits (spec §7; ruling 13), as Docs has them (OfficeAccessibilityAuditTest, OfficeLocalizationTest): every Slides
 * control a person can act on has a spoken label and 48 × 48 dp, at phone and tablet sizes in English and German, More
 * Tools included; and in German, Russian and Japanese every bar button stays on screen, whole and labelled, at 360 dp
 * and on the 600 dp ribbon (Review Focus 5). A UiAutomation tree walk, on emulator-5590 only. No screenshots (Task 10
 * takes them). iOS twin: OfficeSlidesQualityUITests.
 */
@RunWith(AndroidJUnit4::class)
class SlidesQualityTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context get() = instrumentation.targetContext
    private val model get() = DeckModel.get(context.applicationContext as android.app.Application)
    // The editor in its own launch, as OfficeAccessibilityAuditTest has it: UiAutomation reads its Compose nodes by id.
    private var scenario: ActivityScenario<DeckActivity>? = null
    private val created = mutableListOf<DeckModel.Project>()
    private val problems = mutableListOf<String>()

    @Before fun setUp() = resetWindow()

    @After fun tearDown() {
        closeDeck()
        setAppLanguage(null)
        resetWindow()
        created.forEach { project -> runCatching { model.office { officeDelete(project) } } }
    }

    private fun main(block: () -> Unit) = instrumentation.runOnMainSync(block)

    private fun until(timeoutMs: Long = 20_000, what: String, condition: () -> Boolean) {
        waitFor(timeoutMs) { if (condition()) true else null } ?: throw AssertionError("timed out waiting for $what")
    }

    private fun closeDeck() {
        until(what = "the model to settle") { !model.busy }
        if (model.opened) { main { model.back() }; until(what = "the deck to close") { !model.busy && !model.opened } }
        scenario?.close()
        scenario = null
        idle(500)
    }

    private fun setAppLanguage(tag: String?) {
        val manager = context.getSystemService(android.app.LocaleManager::class.java)
        manager.applicationLocales = if (tag == null) android.os.LocaleList.getEmptyLocaleList() else android.os.LocaleList.forLanguageTags(tag)
        idle(500)
    }

    /** The window at [size] / [density] in [language], with a new presentation open. */
    private fun open(language: String?, size: String, density: Int) {
        closeDeck()
        setAppLanguage(language)
        shell("wm size $size")
        shell("wm density $density")
        idle(1_500)
        val project = model.office { officeCreate() }
        created += project
        scenario = ActivityScenario.launch(DeckActivity.intent(context, project.id))
        until(what = "the deck to open") { model.opened && !model.busy }
        waitFor(20_000) { node("office.title") } ?: throw AssertionError("no editor: ${tags("")}")
        idle(800)
    }

    /** A text box, selected, so the Shape tab and the text tools are there. */
    private fun selectATextBox() {
        main { model.insertTextBox("Text") }
        until(what = "a selected text box") { !model.busy && model.selectionFormat.kind != SlideSelectionFormat.Kind.NONE }
        idle(600)
    }

    private fun back() {
        instrumentation.uiAutomation.performGlobalAction(AccessibilityService.GLOBAL_ACTION_BACK)
        idle(500)
    }

    /** The resource ids under [prefix] on screen now. */
    private fun tags(prefix: String): List<String> {
        val out = mutableListOf<String>()
        fun walk(n: AccessibilityNodeInfo) {
            n.viewIdResourceName?.takeIf { it.startsWith(prefix) }?.let(out::add)
            for (i in 0 until n.childCount) n.getChild(i)?.let(::walk)
        }
        instrumentation.uiAutomation.clearCache()
        instrumentation.uiAutomation.windows.mapNotNull { it.root }.filter { it.packageName == instrumentation.targetContext.packageName }.forEach(::walk)
        return out.distinct()
    }

    /** What TalkBack reads for [node]: its text, description or hint, else its unfocusable descendants'. */
    private fun label(node: AccessibilityNodeInfo): String {
        val own = listOfNotNull(node.text, node.contentDescription, node.hintText).joinToString(" ") { it.toString() }
        if (own.isNotBlank()) return own
        return (0 until node.childCount).mapNotNull(node::getChild).filter { !it.isFocusable && !it.isClickable }.joinToString(" ") { label(it) }
    }

    // The audit (OfficeAccessibilityAuditTest's walk): a clickable, long-clickable or checkable node needs a label and
    // 48 dp either way, except along the axis a scrolling container cuts it on.
    private class Scroller(val bounds: Rect, val horizontal: Boolean, val back: Boolean, val on: Boolean) {
        fun cuts(child: Rect): Boolean =
            if (horizontal) (back && child.left <= bounds.left) || (on && child.right >= bounds.right)
            else (back && child.top <= bounds.top) || (on && child.bottom >= bounds.bottom)
    }

    private fun scroller(node: AccessibilityNodeInfo, bounds: Rect): Scroller {
        val ids = node.actionList.map { it.id }
        val left = android.R.id.accessibilityActionScrollLeft in ids
        val right = android.R.id.accessibilityActionScrollRight in ids
        val horizontal = node.className?.toString()?.endsWith("HorizontalScrollView") == true || left || right
        val back = AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD in ids || if (horizontal) left else android.R.id.accessibilityActionScrollUp in ids
        val on = AccessibilityNodeInfo.ACTION_SCROLL_FORWARD in ids || if (horizontal) right else android.R.id.accessibilityActionScrollDown in ids
        return Scroller(bounds, horizontal, back, on)
    }

    /**
     * Compose reports a node's bounds less what a later sibling covers, so a rail thumbnail under the phone's Ask card
     * shows as the sliver the card leaves beside it. Only a rail thumbnail (`slides.rail.slide.*`) outside the card whose
     * bounds meet one of the card's edges is excused, and only along the axis that edge cuts (a thumbnail beside the
     * card's left or right edge: its width; above or below it: its height). Its label and the other axis are audited.
     * So is a tab of the tool panel over an Insert tile the list's top edge cuts: Compose gives the tile its 48 dp past
     * that edge, over the tab, while touches there still go to the tab.
     */
    private fun coveredAxes(id: String?, bounds: Rect, covers: List<Rect>): Pair<Boolean, Boolean> {
        if (id?.startsWith("slides.rail.slide.") != true && id?.startsWith("office.panel.") != true) return false to false
        var width = false
        var height = false
        for (cover in covers) {
            if (cover.contains(bounds) || !Rect(bounds).apply { inset(-2, -2) }.intersect(cover)) continue
            if (bounds.right <= cover.left + 2 || bounds.left >= cover.right - 2) width = true
            if (bounds.bottom <= cover.top + 2 || bounds.top >= cover.bottom - 2) height = true
        }
        return width to height
    }

    private fun walk(node: AccessibilityNodeInfo, state: String, minimum: Double, scrollers: List<Scroller>, covers: List<Rect>): Int {
        if (!node.isVisibleToUser) return 0
        val bounds = Rect().also(node::getBoundsInScreen)
        var checked = 0
        if (node.isClickable || node.isLongClickable || node.isCheckable) {
            checked++
            val describe = { "[$state] id=${node.viewIdResourceName} class=${node.className} bounds=$bounds text='${node.text}' desc='${node.contentDescription}'" }
            val (coveredWidth, coveredHeight) = coveredAxes(node.viewIdResourceName, bounds, covers)
            val cutWidth = coveredWidth || scrollers.any { it.horizontal && it.cuts(bounds) }
            val cutHeight = coveredHeight || scrollers.any { !it.horizontal && it.cuts(bounds) }
            // A cut control's words may be past the edge too: it is heard once it scrolls into view.
            if (!cutWidth && !cutHeight && label(node).isBlank()) problems += "no label: ${describe()}"
            if ((!cutWidth && bounds.width() < minimum) || (!cutHeight && bounds.height() < minimum)) problems += "under 48 dp: ${describe()}"
        }
        val inner = if (node.isScrollable) scrollers + scroller(node, bounds) else scrollers
        for (i in 0 until node.childCount) node.getChild(i)?.let { checked += walk(it, state, minimum, inner, covers) }
        return checked
    }

    private fun audit(state: String) {
        idle(500)
        val automation = instrumentation.uiAutomation
        automation.serviceInfo = automation.serviceInfo.apply { flags = flags or AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS }
        automation.clearCache()
        val roots = automation.windows.mapNotNull { it.root }.filter { it.packageName == instrumentation.targetContext.packageName }
        assertTrue("no window of the app in $state", roots.isNotEmpty())
        fun bounds(tag: String) = node(tag)?.let { found -> Rect().also(found::getBoundsInScreen) }
        val list = bounds("slides.insert")
        val covers = listOfNotNull(bounds("slides.ask.card")) +
            if (list == null) emptyList() else tags("slides.insert.").mapNotNull(::bounds).filter { it.top < list.top }
        val checked = roots.sumOf { walk(it, state, 48 * screenDensity() - 1, emptyList(), covers) }
        assertTrue("$state: nothing walked", checked > 0)
    }

    /** Fails at once when [tag] is not on screen: the fixed id lists name what must be there (preflight F9). */
    private fun require(tag: String, state: String): AccessibilityNodeInfo =
        waitFor(4_000) { node(tag)?.takeIf { it.isVisibleToUser } } ?: throw AssertionError("[$state] no $tag on screen")

    /** Insert's tiles, by their ids (it composes lazily, so the walk scrolls it), and nothing it does not know. */
    private val gridTags = SlideRibbon.INSERT_GRID.map { "slides.insert.${it.tag}" }

    /** Scrolls Insert back to its start. */
    private fun gridToStart() {
        for (i in 0 until 10) { if (node("slides.insert")?.performAction(AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD) != true) break; idle(300) }
    }

    /**
     * Walks Insert by its known tiles: from its start, a page at a time, [each] runs on every tile that has come
     * into view, and the walk fails on a tile it does not know or one it never reached (lesson (c) of the iOS walk).
     */
    private fun walkGrid(state: String, each: (String) -> Unit) {
        gridToStart()
        val seen = linkedSetOf<String>()
        val known = gridTags.toSet() + setOf("slides.insert")
        for (page in 0 until 10) {
            val now = tags("slides.insert").filter { tag -> node(tag)?.isVisibleToUser == true }
            now.filter { it !in known }.forEach { problems += "[$state] an unknown Insert tile: $it" }
            now.filter { it in gridTags && it !in seen }.forEach {
                // A tile the list's edge cuts has its words past it: it is brought whole into view first.
                node(it)?.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SHOW_ON_SCREEN.id)
                idle(250)
                seen += it
                each(it)
            }
            if (seen.size == gridTags.size) break
            if (node("slides.insert")?.performAction(AccessibilityNodeInfo.ACTION_SCROLL_FORWARD) != true) break
            idle(400)
        }
        (gridTags - seen).forEach { problems += "[$state] Insert never showed $it" }
    }

    private fun auditWalk(language: String?) {
        for ((size, density, tablet) in listOf(Triple("1080x2400", 420, false), Triple("2560x1600", 320, true))) {
            open(language, size, density)
            val state = "${language ?: "en"}-${if (tablet) "tablet" else "phone"}"
            audit("$state-editor")
            if (tablet) {
                for (tab in SlideRibbon.MAIN_TABS) {
                    click(tab.testTag)
                    audit("$state-tab-${tab.tag}")
                }
                click(SlideRibbon.Tab.HOME.testTag)
                // Home overflows at 1280 dp (ribbon-cases.json: Home at 1280 has More), so More must be there: it is audited open.
                require("slides.ribbon.more", "$state-tab-home")
                click("slides.ribbon.more")
                waitFor { node("slides.ribbon.more.menu") } ?: throw AssertionError("[$state] More did not open")
                audit("$state-more")
                back()
            } else {
                selectATextBox()
                click("office.dock.format")
                waitFor { node("slides.format.sheet") } ?: throw AssertionError("no tool panel")
                for (tab in model.selectionFormat.formatTabs) { click(tab.testTag); audit("$state-format-${tab.tag}") }
                for (group in listOf("design", "animate")) { click("office.panel.$group"); audit("$state-$group") }
                click("office.panel.insert")
                waitFor { node("slides.insert") } ?: throw AssertionError("no Insert")
                audit("$state-insert")
                // The tiles compose lazily: what scrolls into view is audited too.
                walkGrid("$state-insert") { }
                audit("$state-insert-end")
                // More Tools ends every panel.
                click("office.panel.format")
                waitFor { node("slides.format.sheet") } ?: throw AssertionError("no Format")
                reach("slides.format.moretools", inside = "slides.format.sheet") ?: throw AssertionError("no More Tools in Format")
                click("slides.format.moretools")
                waitFor { node("slides.moretools.search") } ?: throw AssertionError("no More Tools")
                audit("$state-moretools")
                click("slides.moretools.done")
                waitFor { if (node("slides.moretools") == null) true else null } ?: throw AssertionError("More Tools stayed open")
            }
            // The Document menu, from its top to its last row.
            click("office.title")
            waitFor { node("office.menu.share") } ?: throw AssertionError("no Document menu")
            audit("$state-menu")
            reach("office.menu.delete", inside = "office.menu") ?: throw AssertionError("no Delete in the Document menu")
            audit("$state-menu-end")
            back()
            click("office.ask")
            waitFor { node("slides.ask.field") } ?: throw AssertionError("no Ask Senko panel")
            audit("$state-ask")
            click("slides.ask.minimize")
            closeDeck()
        }
        assertTrue(problems.distinct().joinToString("\n"), problems.isEmpty())
    }

    @Test fun slidesScreensHaveLabelsAndTargets() = auditWalk(null)
    @Test fun slidesScreensHaveLabelsAndTargetsInGerman() = auditWalk("de")

    // The walks (Review Focus 5): every control is inside [area] (the screen unless given), labelled and not cut to a letter.
    private fun fits(node: AccessibilityNodeInfo, name: String, area: Rect? = null): List<String> {
        val screen = area ?: instrumentation.targetContext.getSystemService(WindowManager::class.java).maximumWindowMetrics.bounds
        val bounds = Rect().also(node::getBoundsInScreen)
        val text = label(node)
        return buildList {
            if (!node.isVisibleToUser || bounds.isEmpty) add("$name: not on screen ($bounds)")
            if (!screen.contains(bounds)) add("$name: $bounds is not inside $screen")
            if (text.isBlank()) add("$name: no label")
            if (Regex("""^\p{L}…$""").matches(text)) add("$name: cut to \"$text\"")
        }
    }

    /** Every control under [tag] (it must be on screen), or [tag] itself when it is the control. */
    private fun fits(tag: String, state: String, area: Rect? = null): List<String> {
        val top = require(tag, state)
        val controls = mutableListOf<AccessibilityNodeInfo>()
        fun collect(n: AccessibilityNodeInfo) { if (n.isClickable) controls += n else for (i in 0 until n.childCount) n.getChild(i)?.let(::collect) }
        collect(top)
        if (controls.isEmpty()) controls += top
        return controls.flatMap { fits(it, "[$state] $tag/${it.viewIdResourceName ?: label(it)}", area) }
    }

    private fun barWalk(language: String) {
        open(language, "1080x2400", 480)   // 360 dp wide
        var state = "$language-360"
        val english = instrumentation.targetContext.getString(R.string.common_close)
        assertNotEquals("the editor is in $language", english, node("office.close")?.let(::label))
        for (tag in listOf("office.close", "office.title", "office.undo", "office.redo", "office.ask", "office.dock.format", "office.dock.insert",
                "office.dock.design", "office.dock.animate", "office.action")) problems += fits(tag, state)
        // The Document menu: it is long enough to scroll, so each row is brought into view first.
        click("office.title")
        val menu = listOf("office.menu.name", "office.menu.share", "office.menu.export", "office.menu.print", "office.menu.copy",
            "office.menu.zoomOut", "office.menu.zoomIn", "slides.menu.normal", "slides.menu.outline", "slides.menu.sorter", "slides.menu.reading",
            "office.menu.find") + (SlideRibbon.PHONE_MENU - SlideRibbon.Tool.FIND).map { "slides.menu.${it.tag}" } +
            listOf("office.menu.info", "office.menu.preferences", "office.menu.about", "office.menu.delete")
        for (tag in menu) {
            if (reach(tag, inside = "office.menu") == null) problems += "[$state-menu] no $tag" else problems += fits(tag, "$state-menu")
        }
        back()
        // Format's tabs never scroll (they wrap), so each of the selection's tabs is on screen.
        selectATextBox()
        click("office.dock.format")
        waitFor { node("slides.format.sheet") } ?: throw AssertionError("no tool panel")
        for (tab in model.selectionFormat.formatTabs) problems += fits(tab.testTag, "$state-format")
        problems += fits("office.panel.close", "$state-format")
        // Insert: walked by its known tiles (it composes lazily).
        click("office.panel.insert")
        waitFor { node("slides.insert") } ?: throw AssertionError("no Insert")
        walkGrid("$state-insert") { tag -> problems += fits(tag, "$state-insert") }
        back()
        click("office.ask")
        waitFor { node("slides.ask.field") } ?: throw AssertionError("no Ask Senko panel")
        for (tag in listOf("slides.ask.field", "slides.ask.send", "slides.ask.minimize")) problems += fits(tag, "$state-ask")
        click("slides.ask.minimize")
        closeDeck()

        // The tablet ribbon at 600 dp (preflight F10): every tab is reached in its strip and opens, and every tool its row
        // shows lies whole inside the row and the screen.
        open(language, "1200x1920", 320)
        state = "$language-600"
        selectATextBox()
        for (tag in listOf("office.close", "office.title", "office.undo", "office.redo", "office.action", "office.ask")) problems += fits(tag, state)
        for (tab in SlideRibbon.tabs(model.selectionFormat.context)) {
            val shown = reach(tab, state) ?: continue
            if (!shown.performAction(AccessibilityNodeInfo.ACTION_CLICK)) { problems += "[$state] ${tab.testTag} refused the click"; continue }
            idle(600)
            if (node(tab.testTag)?.isSelected != true) problems += "[$state] ${tab.testTag} did not open"
            val row = Rect().also(require("slides.ribbon.tools", "$state-${tab.tag}")::getBoundsInScreen)
            val tools = SlideRibbon.groups(tab).flatten().map { it.testTag }.distinct()
            val onRow = tools.filter { node(it)?.isVisibleToUser == true }
            val overflow = tools - onRow.toSet()
            if (onRow.isEmpty()) problems += "[$state-${tab.tag}] no tool on the row"
            for (tag in onRow) problems += fits(node(tag)!!, "[$state-${tab.tag}] $tag", row)
            // What the row has no room for is behind More, never dropped: each of those tools is in More's menu.
            if (overflow.isNotEmpty()) {
                android.util.Log.i("SlidesQuality", "[$state-${tab.tag}] in More: $overflow")
                problems += fits("slides.ribbon.more", "$state-${tab.tag} (in More: $overflow)", row)
                click("slides.ribbon.more")
                val menu = waitFor { node("slides.ribbon.more.menu") }
                if (menu == null) problems += "[$state-${tab.tag}] More did not open (in More: $overflow)"
                else overflow.filter { find(menu, it) == null }.forEach { problems += "[$state-${tab.tag}] $it is neither on the row nor in More" }
                back()
            }
            problems += fits("office.ask", "$state-${tab.tag}")
        }
        assertTrue(problems.distinct().joinToString("\n"), problems.isEmpty())
    }

    /** The node tagged [tag] under [root], or null. */
    private fun find(root: AccessibilityNodeInfo, tag: String): AccessibilityNodeInfo? {
        if (root.viewIdResourceName == tag) return root
        for (i in 0 until root.childCount) root.getChild(i)?.let { child -> find(child, tag)?.let { return it } }
        return null
    }

    /** The strip's scroll container and its bounds. */
    private fun strip(): Pair<AccessibilityNodeInfo, Rect>? {
        val scroller = node("slides.ribbon.tabs")?.parent ?: return null
        return scroller to Rect().also(scroller::getBoundsInScreen)
    }

    /**
     * [tab] scrolled whole into the ribbon's strip (it scrolls, so it is the one set filtered: its first tab is checked
     * at the start, then the strip is paged forward until [tab] shows whole), or null with a problem noted.
     */
    private fun reach(tab: SlideRibbon.Tab, state: String): AccessibilityNodeInfo? {
        fun whole(): AccessibilityNodeInfo? {
            val (scroller, visible) = strip() ?: return null
            val n = node(tab.testTag)?.takeIf { it.isVisibleToUser } ?: return null
            val b = Rect().also(n::getBoundsInScreen)
            if (b.left < visible.left || b.right > visible.right || b.width() <= 0) return null
            val actions = scroller.actionList.map { it.id }
            if (b.left == visible.left && AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD in actions) return null
            if (b.right == visible.right && AccessibilityNodeInfo.ACTION_SCROLL_FORWARD in actions) return null
            return n
        }
        whole()?.let { return it }
        for (i in 0 until 12) { if (strip()?.first?.performAction(AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD) != true) break; idle(300) }
        for (i in 0 until 12) {
            whole()?.let { return it }
            // A page can cut a long tab at both of its ends: brought into view, it is whole.
            strip()?.let { showWhole(tab.testTag, it.second) }?.let { return it }
            if (strip()?.first?.performAction(AccessibilityNodeInfo.ACTION_SCROLL_FORWARD) != true) break
            idle(400)
        }
        return whole() ?: null.also { problems += "[$state] ${tab.testTag} never showed whole in the strip ${strip()?.second}" }
    }

    @Test fun everyBarButtonStaysOnScreenInGerman() = barWalk("de")
    @Test fun everyBarButtonStaysOnScreenInRussian() = barWalk("ru")
    @Test fun everyBarButtonStaysOnScreenInJapanese() = barWalk("ja")
}
