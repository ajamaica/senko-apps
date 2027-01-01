package com.usesenko.app.decks

import android.app.LocaleManager
import android.graphics.Rect
import android.os.LocaleList
import android.view.accessibility.AccessibilityNodeInfo
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.decks.office.SlideRibbon
import com.usesenko.app.decks.office.SlideSelectionFormat
import com.usesenko.app.office.core.OfficeRibbonFit
import com.usesenko.app.office.editor.OfficeRibbonProbe
import com.usesenko.app.office.editor.idle
import com.usesenko.app.office.editor.node
import com.usesenko.app.office.editor.resetWindow
import com.usesenko.app.office.editor.shell
import com.usesenko.app.office.editor.showWhole
import com.usesenko.app.office.editor.waitFor
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The Slides ribbon as the screen draws it on emulator-5590 (spec §7): each tab's fit at 1280/960/884/600 dp equals
 * the shared case's; in German, Russian and Japanese at 600 dp the context tab is reachable and no labelled tool
 * grows past 72 dp, and every tab is reached by scrolling the strip until it lies inside the visible strip, then
 * tapped there; at font scale 1.3 the fit is OfficeRibbonFit's on what was measured. Every fit is read fresh
 * (the probe is cleared first) and counts only once every tool of the tab was measured. iOS twin: SlidesRibbonViewTests.
 */
@RunWith(AndroidJUnit4::class)
class SlidesRibbonFitTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val model get() = DeckModel.get(context.applicationContext as android.app.Application)
    private var fontScale = "1.0"
    private val cases = JSONObject(
        // The cases ship in the test APK (copyDecksTestAssets), so they are read from the instrumentation's context.
        InstrumentationRegistry.getInstrumentation().context.assets.open("decks-ui/ribbon-cases.json").bufferedReader().readText(),
    )

    @Before fun setUp() { fontScale = shell("settings get system font_scale").trim().ifEmpty { "1.0" } }

    @After fun tearDown() {
        shell("settings put system font_scale $fontScale")
        context.getSystemService(LocaleManager::class.java).applicationLocales = LocaleList.getEmptyLocaleList()
        resetWindow()
        idle(1_000)
    }

    private fun window(dp: Int) {
        shell("wm size ${dp * 2}x1600")
        shell("wm density 320")
        idle(1_500)
    }

    private fun expected(tab: SlideRibbon.Tab, width: Int): OfficeRibbonFit.Fit {
        val tabs = cases.getJSONArray("tabs")
        val e = (0 until tabs.length()).map { tabs.getJSONObject(it) }.single { it.getString("tab") == tab.tag }.getJSONObject("fits").getJSONArray("$width")
        return OfficeRibbonFit.Fit(e.getInt(0), e.getInt(1), e.getBoolean(2))
    }

    /**
     * The fit the ribbon measures when [tab] opens: another tab is opened first (a tap on the open tab measures
     * nothing), the probe cleared, then [tab]'s fit waited for with every tool measured. Both tabs are reached by
     * scrolling the strip and tapped where they show, as a finger would ([tap]).
     */
    private fun openFresh(tab: SlideRibbon.Tab): OfficeRibbonFit.Fit {
        val other = if (tab == SlideRibbon.Tab.HOME) SlideRibbon.Tab.INSERT else SlideRibbon.Tab.HOME
        tap(other)
        idle(600)
        return freshFit(tab) { tap(tab) }
    }

    /** The strip's scroll container (the tab group's parent) and its visible bounds on screen. */
    private fun strip(): Pair<AccessibilityNodeInfo, Rect> {
        val group = waitFor { node("slides.ribbon.tabs") } ?: throw AssertionError("no slides.ribbon.tabs")
        val scroller = group.parent ?: throw AssertionError("slides.ribbon.tabs has no scroll container")
        return scroller to Rect().also(scroller::getBoundsInScreen)
    }

    private fun AccessibilityNodeInfo.can(action: AccessibilityNodeInfo.AccessibilityAction) = actionList.any { it.id == action.id }

    /** [tab]'s bounds when the whole tab lies inside the strip's visible bounds (not cut by either edge), else null. */
    private fun whollyShown(tab: SlideRibbon.Tab): Rect? {
        val (scroller, visible) = strip()
        val n = node(tab.testTag) ?: return null
        val b = Rect().also(n::getBoundsInScreen)
        if (b.width() <= 0 || b.left < visible.left || b.right > visible.right) return null
        // Bounds are clipped to the strip: a tab touching an edge is whole only when the strip can't scroll that way.
        if (b.left == visible.left && scroller.can(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_BACKWARD)) return null
        if (b.right == visible.right && scroller.can(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_FORWARD)) return null
        return b
    }

    /**
     * Reachability (Review Focus 3): scrolls the strip from its start, a page at a time, until [tab] shows whole
     * inside the strip's visible bounds, and returns those bounds; fails if the strip runs out first.
     */
    private fun reach(tab: SlideRibbon.Tab): Rect {
        whollyShown(tab)?.let { return it }
        for (i in 0 until 12) {
            if (!strip().first.performAction(AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD)) break
            idle(300)
        }
        idle(300)
        for (i in 0 until 12) {
            whollyShown(tab)?.let { return it }
            // A page can cut a long tab at both of its ends: brought into view, it is whole.
            showWhole(tab.testTag, strip().second)?.let { return Rect().also(it::getBoundsInScreen) }
            if (!strip().first.performAction(AccessibilityNodeInfo.ACTION_SCROLL_FORWARD)) break
            idle(400)
        }
        idle(300)
        return whollyShown(tab) ?: throw AssertionError("$tab is not reachable in the strip ${strip().second}")
    }

    /**
     * A main tab that the strip's right edge cuts (part of it shows, the rest is past the edge), with the bounds of the
     * part that shows: from the strip's start, nudged a little at a time by a short swipe until one is cut.
     */
    private fun clippedAtTheEnd(language: String): Pair<SlideRibbon.Tab, Rect> {
        for (i in 0 until 12) { if (!strip().first.performAction(AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD)) break; idle(300) }
        idle(300)
        val dp = context.resources.displayMetrics.density
        for (attempt in 0 until 10) {
            val (scroller, visible) = strip()
            if (scroller.can(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_FORWARD)) {
                for (tab in SlideRibbon.MAIN_TABS) {
                    val n = node(tab.testTag) ?: continue
                    val b = Rect().also(n::getBoundsInScreen)
                    if (b.right == visible.right && b.width() >= 16 * dp && b.left > visible.left) return tab to b
                }
            }
            // Starts well inside the strip: a swipe from within ~24 dp of the screen's edge is the system Back gesture.
            val y = visible.centerY()
            val start = visible.right - (48 * dp).toInt()
            shell("input swipe $start $y ${start - 37} $y 400")
            idle(500)
        }
        throw AssertionError("$language: no tab is cut by the strip's edge: ${strip().second}")
    }

    /** Reaches [tab] and taps the middle of it on screen (a real touch, not an accessibility click). */
    private fun tap(tab: SlideRibbon.Tab) {
        val b = reach(tab)
        shell("input tap ${b.centerX()} ${b.centerY()}")
        idle(400)
    }

    /** The fit the ribbon measures after [action] on [tab]: cleared first, then waited for with every tool measured. */
    private fun freshFit(tab: SlideRibbon.Tab, action: () -> Unit): OfficeRibbonFit.Fit {
        OfficeRibbonProbe.last = null
        OfficeRibbonProbe.widths = emptyList()
        action()
        val sizes = SlideRibbon.groups(tab).map { it.size }
        waitFor(8_000) { OfficeRibbonProbe.last?.takeIf { OfficeRibbonProbe.widths.map { it.size } == sizes } }
            ?: throw AssertionError("$tab: no fresh fit with every tool measured: ${OfficeRibbonProbe.widths}")
        idle(400)
        return OfficeRibbonProbe.last!!
    }

    /** Opens a new deck with a selected text box (so the Shape tab exists) and runs [block]; cleans up after. */
    private fun withDeck(block: () -> Unit) {
        val project = model.office { officeCreate() }
        val scenario = ActivityScenario.launch<DeckActivity>(DeckActivity.intent(context, project.id))
        try {
            waitFor(25_000) { node("slides.ribbon") } ?: throw AssertionError("no ribbon")
            InstrumentationRegistry.getInstrumentation().runOnMainSync { model.insertTextBox("Text") }
            waitFor(20_000) { node(SlideRibbon.Tab.SHAPE.testTag) } ?: throw AssertionError("no Shape tab")
            block()
        } finally {
            scenario.close()
            idle(500)
            runCatching { model.office { officeDelete(project) } }
        }
    }

    @Test fun eachTabFitsAsTheSharedCases() {
        for (width in listOf(1280, 960, 884, 600)) {
            window(width)
            withDeck {
                for (tab in SlideRibbon.tabs(SlideSelectionFormat.Context.SHAPE)) {
                    val fit = openFresh(tab)
                    assertEquals("$tab at $width dp", expected(tab, width), fit)
                    assertEquals("$tab at $width dp: More", expected(tab, width).more, node("slides.ribbon.more") != null)
                }
            }
        }
    }

    @Test fun longLabelsAt600AndLargeText() {
        window(600)
        for (language in listOf("de", "ru", "ja")) {
            context.getSystemService(LocaleManager::class.java).applicationLocales = LocaleList.forLanguageTags(language)
            idle(800)
            withDeck {
                // Every main tab is reachable: scrolled into the strip's visible bounds, tapped there, and opened.
                for (tab in SlideRibbon.MAIN_TABS) {
                    if (tab == SlideRibbon.Tab.HOME) { tap(SlideRibbon.Tab.INSERT); idle(600) }
                    val b = reach(tab)
                    val visible = strip().second
                    assertTrue("$language: $tab inside the strip: $b in $visible", visible.contains(b))
                    freshFit(tab) { shell("input tap ${b.centerX()} ${b.centerY()}"); idle(400) }
                    // A tapped tab never scrolls out from under the finger (the strip stays where it was).
                    idle(400)
                    assertTrue("$language: $tab left the strip after its tap: ${strip().second}", whollyShown(tab) != null)
                }
                // Review m5: a tab cut by the strip's right edge, tapped on the part that shows, scrolls wholly into view.
                val (cut, part) = clippedAtTheEnd(language)
                shell("input tap ${(part.left + part.right) / 2} ${part.centerY()}")
                idle(800)
                assertTrue("$language: $cut stayed cut after its tap: ${node(cut.testTag)?.let { n -> Rect().also(n::getBoundsInScreen) }} in ${strip().second}", whollyShown(cut) != null)
                // The selected context tab is scrolled into view by itself: with the strip at its start and overflowing
                // (so a tab added at its end starts out of view), a new selection opens Shape at the strip's end.
                InstrumentationRegistry.getInstrumentation().runOnMainSync { model.command("edit.deselect") }
                waitFor(10_000) { if (node(SlideRibbon.Tab.SHAPE.testTag) == null && !model.busy) true else null }
                    ?: throw AssertionError("$language: the Shape tab stayed without a selection")
                tap(SlideRibbon.Tab.HOME)
                idle(600)
                val (scroller, _) = strip()
                assertTrue("$language: the strip is at its start", !scroller.can(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_BACKWARD))
                assertTrue("$language: the strip overflows, so Shape would start out of view", scroller.can(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_FORWARD))
                freshFit(SlideRibbon.Tab.SHAPE) { InstrumentationRegistry.getInstrumentation().runOnMainSync { model.insertTextBox("Text") } }
                idle(800)
                val shape = waitFor(4_000) { whollyShown(SlideRibbon.Tab.SHAPE) }
                assertTrue("$language: the Shape tab came into view: ${node(SlideRibbon.Tab.SHAPE.testTag)?.let { n -> Rect().also(n::getBoundsInScreen) }} in ${strip().second}", shape != null)
                for (tool in SlideRibbon.groups(SlideRibbon.Tab.SHAPE).flatten().filter { it.width == SlideRibbon.LABELLED }) {
                    val n = node(tool.testTag) ?: continue
                    val r = Rect().also { n.getBoundsInScreen(it) }
                    // 72 dp, or wider (to 96 dp) for a word that needs it (S4 Task 9 fix round 1: width, not font size).
                    val dp = r.width() / context.resources.displayMetrics.density.toDouble()
                    assertTrue("$language ${tool.tag}: $dp dp", dp >= 72.0 - 1.5 && dp <= com.usesenko.app.decks.office.SlidesCaption.MAX_TILE + 1.5)
                }
            }
        }
        context.getSystemService(LocaleManager::class.java).applicationLocales = LocaleList.getEmptyLocaleList()
        shell("settings put system font_scale 1.3")
        window(960)
        withDeck {
            // A long font name, so the font field has to grow past its 100 dp floor at 1.3.
            InstrumentationRegistry.getInstrumentation().runOnMainSync { model.command("format.font", JSONObject().put("family", "Bookman Old Style")) }
            waitFor(10_000) { if (!model.busy && model.selectionFormat.font == "Bookman Old Style") true else null }
                ?: throw AssertionError("the text box did not take the font: ${model.selectionFormat.font}")
            val fit = openFresh(SlideRibbon.Tab.HOME)
            assertEquals("font 1.3: the screen's fit is the model's", OfficeRibbonFit.fit(OfficeRibbonProbe.widths, 960 - SlideRibbon.ROW_PADDING), fit)
            assertTrue("the font field grew: ${OfficeRibbonProbe.widths}", OfficeRibbonProbe.widths[0][0] > SlideRibbon.FONT_FIELD)
            assertTrue("the size field grew: ${OfficeRibbonProbe.widths}", OfficeRibbonProbe.widths[0][1] > SlideRibbon.SIZE_FIELD)
        }
    }
}
