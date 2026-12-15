package com.usesenko.app.office.docs

import android.accessibilityservice.AccessibilityServiceInfo
import android.graphics.Bitmap
import android.os.SystemClock
import android.view.InputDevice
import android.view.MotionEvent
import android.view.View
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.accessibility.AccessibilityNodeInfo
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.docs.editor.DocsCanvasView
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.Dispatchers
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * The WordCraft editor prototype (D2b): today's Docs editor screen with the WordCraft canvas in place of the text,
 * opened only by the debug-only [DocsCanvasActivity]. iOS: DocsCanvasPrototypeUITests.swift.
 */
@RunWith(AndroidJUnit4::class)
class DocsCanvasPrototypeTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private var scenario: ActivityScenario<DocsCanvasActivity>? = null

    @After
    fun tearDown() {
        scenario?.close()
    }

    private fun launch(): DocsCanvasActivity {
        val target = instrumentation.targetContext
        val file = File(target.cacheDir, "d2b-rich.docx")
        instrumentation.context.assets.open("prototype/d2b-rich.docx").use { input -> file.outputStream().use { input.copyTo(it) } }
        val launched = ActivityScenario.launch<DocsCanvasActivity>(DocsCanvasActivity.intent(target, file))
        scenario = launched
        var activity: DocsCanvasActivity? = null
        launched.onActivity { activity = it }
        val opened = activity!!
        assertTrue("the document opens", waitFor(30_000) { onMain { opened.session.pages.isNotEmpty() && (canvas(opened)?.width ?: 0) > 0 } })
        return opened
    }

    private fun canvas(activity: DocsCanvasActivity): DocsCanvasView? =
        activity.window.decorView.findViewWithTag(DocsCanvasView.TAG)

    private fun <T> onMain(work: () -> T): T {
        var result: T? = null
        instrumentation.runOnMainSync { result = work() }
        @Suppress("UNCHECKED_CAST")
        return result as T
    }

    private fun waitFor(ms: Long, condition: () -> Boolean): Boolean {
        val deadline = SystemClock.uptimeMillis() + ms
        while (SystemClock.uptimeMillis() < deadline) {
            if (condition()) return true
            SystemClock.sleep(100)
        }
        return condition()
    }

    private fun idle(activity: DocsCanvasActivity) = runBlocking { withContext(Dispatchers.Main) { activity.session.idle() } }

    private fun text(activity: DocsCanvasActivity): String = runBlocking { withContext(Dispatchers.Main) { activity.session.text() } }

    /** A tap's caret, then the IME's connection to the canvas. */
    private fun typeAt(activity: DocsCanvasActivity, x: Float, y: Float): InputConnection = onMain {
        val view = canvas(activity)!!
        view.requestFocus()
        activity.session.tap(0, x, y)
        // The keyboard, as a tap on the page shows it.
        activity.getSystemService(android.view.inputmethod.InputMethodManager::class.java).showSoftInput(view, 0)
        view.onCreateInputConnection(EditorInfo())
    }

    /** Opens the fixture, places the caret, commits a word as the keyboard does, and reads WordCraft's text back. */
    @Test
    fun typingAWordReachesWordCraft() {
        val activity = launch()
        assertTrue(text(activity).contains("Seattle Coffee Culture"))
        val connection = typeAt(activity, 300f, 160f)
        idle(activity)
        onMain { connection.commitText("Zebra", 1) }
        idle(activity)
        assertTrue(text(activity), text(activity).contains("Zebra"))
        assertTrue(onMain { activity.session.canUndo })
    }

    /** Composing text stays on the host (WordCraft's text doesn't change) until the IME finishes it: one insert. */
    @Test
    fun composingTextIsCommittedOnce() {
        val activity = launch()
        val connection = typeAt(activity, 300f, 160f)
        idle(activity)
        val before = text(activity)
        onMain { connection.setComposingText("に", 1); connection.setComposingText("にほんご", 1) }
        idle(activity)
        assertEquals(before, text(activity))
        assertEquals("にほんご", onMain { canvas(activity)!!.composingText })
        onMain { connection.finishComposingText() }
        idle(activity)
        assertTrue(text(activity).contains("にほんご"))
        assertFalse(onMain { canvas(activity)!!.composingText != null })
    }

    // Screenshots for the user's U-8 decision: `-e d2bShots light|dark` only (the caller sets the emulator's night mode).

    private fun shot(name: String) {
        SystemClock.sleep(1500)
        val appearance = InstrumentationRegistry.getArguments().getString("d2bShots") ?: "light"
        val folder = File(instrumentation.targetContext.getExternalFilesDir(null), "d2b-shots").apply { mkdirs() }
        instrumentation.uiAutomation.takeScreenshot()?.let { bitmap ->
            File(folder, "android-phone-$appearance-$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        }
    }

    /** Clicks the Compose node with this test tag (the screen exposes tags as resource ids). */
    private fun click(tag: String, timeout: Long = 5_000): Boolean {
        var done = false
        // Compose test tags reach accessibility as view ids only when the service asks for them.
        val automation = instrumentation.uiAutomation
        automation.serviceInfo = automation.serviceInfo.apply { flags = flags or AccessibilityServiceInfo.FLAG_REPORT_VIEW_IDS }
        waitFor(timeout) {
            val nodes = instrumentation.uiAutomation.rootInActiveWindow?.findAccessibilityNodeInfosByViewId(tag).orEmpty()
            done = nodes.firstOrNull()?.let { node -> generateSequence(node) { it.parent }.firstOrNull { it.isClickable }?.performAction(AccessibilityNodeInfo.ACTION_CLICK) } == true
            done
        }
        return done
    }

    @Test
    fun screenshotsForTheUser() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("d2bShots") != null)
        val activity = launch()
        shot("1-top")
        // The second body paragraph (page points), as on iOS.
        val connection = typeAt(activity, 300f, 200f)
        idle(activity)
        shot("2-caret-keyboard")
        onMain { activity.session.selectWord(0, 150f, 184f) }
        idle(activity)
        shot("3-word-selected")
        // A new sentence after the paragraph, made Heading 1 from the format sheet's Styles; then a word made bold.
        onMain { activity.session.tap(0, 540f, 200f) }
        idle(activity)
        onMain { connection.commitText("\nA new sentence typed on WordCraft.", 1) }
        idle(activity)
        assertTrue(text(activity).contains("A new sentence typed on WordCraft."))
        if (click("office.editor.format")) {
            SystemClock.sleep(800)
            click("office.format.tab.styles")
            if (click("office.format.style.Heading1")) idle(activity)
            shot("5-format-sheet")
            click("office.format.close")
        }
        onMain { activity.session.selectWord(0, 150f, 184f) }
        idle(activity)
        if (!click("office.editor.bold")) onMain { activity.session.perform(com.usesenko.app.office.core.OfficeCommand.BOLD) }
        idle(activity)
        shot("4-typed-bold-heading1")
        // Japanese: the IME's composing text at the caret, as Gboard's Japanese keyboard sends it.
        onMain { activity.session.tap(0, 540f, 200f) }
        idle(activity)
        onMain { connection.setComposingText("にほんご", 1) }
        shot("6-japanese-marked")
        onMain { connection.finishComposingText() }
        idle(activity)
    }

    // Pinch to zoom

    /** Real touch input, as the screen sends it (through the window, Compose and the canvas). */
    private fun inject(action: Int, down: Long, at: Long, points: List<Pair<Float, Float>>) {
        val props = Array(points.size) { i -> MotionEvent.PointerProperties().apply { id = i; toolType = MotionEvent.TOOL_TYPE_FINGER } }
        val coords = Array(points.size) { i ->
            MotionEvent.PointerCoords().apply { x = points[i].first; y = points[i].second; pressure = 1f; size = 1f }
        }
        val event = MotionEvent.obtain(down, at, action, points.size, props, coords, 0, 0, 1f, 1f, 0, 0, InputDevice.SOURCE_TOUCHSCREEN, 0)
        instrumentation.uiAutomation.injectInputEvent(event, true)
        event.recycle()
    }

    /** [view]'s point ([x], [y]) on the screen. */
    private fun onScreen(view: View, x: Float, y: Float): Pair<Float, Float> {
        val location = IntArray(2)
        onMain { view.getLocationOnScreen(location) }
        return (location[0] + x) to (location[1] + y)
    }

    /**
     * Two fingers on [view] around ([x], [y]), [from] pixels apart, spread (or pinched) to [to] apart. Both spans must be
     * over ScaleGestureDetector's minimum span (about 27 mm), or the platform ignores the pinch.
     */
    private fun pinch(view: View, x: Float, y: Float, from: Float, to: Float, steps: Int = 24) {
        val (cx, cy) = onScreen(view, x, y)
        fun fingers(span: Float) = listOf((cx - span / 2) to cy, (cx + span / 2) to cy)
        val down = SystemClock.uptimeMillis()
        val second = MotionEvent.ACTION_POINTER_DOWN or (1 shl MotionEvent.ACTION_POINTER_INDEX_SHIFT)
        val lift = MotionEvent.ACTION_POINTER_UP or (1 shl MotionEvent.ACTION_POINTER_INDEX_SHIFT)
        inject(MotionEvent.ACTION_DOWN, down, down, fingers(from).take(1))
        inject(second, down, down + 8, fingers(from))
        for (i in 1..steps) inject(MotionEvent.ACTION_MOVE, down, down + 8 + i * 16L, fingers(from + (to - from) * i / steps))
        val end = down + 8 + (steps + 1) * 16L
        inject(lift, down, end, fingers(to))
        inject(MotionEvent.ACTION_UP, down, end + 8, fingers(to).take(1))
    }

    /** One two-finger tap at ([x], [y]) of [view]. */
    private fun twoFingerTap(view: View, x: Float, y: Float) {
        val (cx, cy) = onScreen(view, x, y)
        val fingers = listOf((cx - 60f) to cy, (cx + 60f) to cy)
        val down = SystemClock.uptimeMillis()
        inject(MotionEvent.ACTION_DOWN, down, down, fingers.take(1))
        inject(MotionEvent.ACTION_POINTER_DOWN or (1 shl MotionEvent.ACTION_POINTER_INDEX_SHIFT), down, down + 5, fingers)
        inject(MotionEvent.ACTION_POINTER_UP or (1 shl MotionEvent.ACTION_POINTER_INDEX_SHIFT), down, down + 60, fingers)
        inject(MotionEvent.ACTION_UP, down, down + 65, fingers.take(1))
    }

    private fun tap(view: View, x: Float, y: Float) {
        val (cx, cy) = onScreen(view, x, y)
        val down = SystemClock.uptimeMillis()
        inject(MotionEvent.ACTION_DOWN, down, down, listOf(cx to cy))
        inject(MotionEvent.ACTION_UP, down, down + 50, listOf(cx to cy))
    }

    /** A pinch out zooms the page in (sharp tiles at the new scale once it ends); a tap then places the caret and typing goes in. */
    @Test
    fun pinchingInThenTappingPlacesTheCaretAndTypes() {
        val activity = launch()
        val view = onMain { canvas(activity)!! }
        assertEquals("the fit at first", 1f, onMain { view.userScale }, 0.001f)
        assertTrue(waitFor(10_000) { onMain { view.cachedTileCount.first > 0 } })
        val fitPixels = onMain { view.tilePixelScale }
        val (w, h) = onMain { view.width.toFloat() to view.height.toFloat() }
        pinch(view, w / 2, h / 3, w * 0.45f, w * 0.9f)
        idle(activity)
        val zoom = onMain { view.userScale }
        assertTrue("zoomed in: $zoom", zoom > 1.5f)
        assertEquals("the session keeps it", zoom, onMain { activity.session.zoom }, 0.001f)
        assertEquals("tiles drawn again at the new scale", zoom * fitPixels, onMain { view.tilePixelScale }, 0.01f)
        assertTrue("the new tiles cover the view", waitFor(10_000) { onMain { view.cachedTileCount.let { it.first > 0 && it.second == 0 } } })
        assertTrue("zoomed in, the page scrolls sideways", onMain { view.canScrollHorizontally(1) || view.canScrollHorizontally(-1) })

        val before = onMain { activity.session.focus }
        tap(view, w * 0.4f, h / 2)
        idle(activity)
        val caret = onMain { activity.session.focusCaret!! }
        assertTrue("the tap moved the caret", onMain { activity.session.focus } != before)
        val (cx, cy) = onMain { view.viewPoint(caret.x, caret.top, caret.page) }
        // Between the bars (edge to edge, the page runs under them): never left under the top chrome or the keyboard bar.
        val insets = onMain { view.contentInsets }
        assertTrue("the caret is on screen between the bars ($cx, $cy; $insets)", cx in 0f..w && cy in insets.top..(h - insets.bottom))
        val connection = onMain { view.onCreateInputConnection(EditorInfo()) }
        onMain { connection.commitText("Zebra", 1) }
        idle(activity)
        assertTrue(text(activity), text(activity).contains("Zebra"))
        assertEquals("typing keeps the zoom", zoom, onMain { view.userScale }, 0.001f)

        // A two-finger double tap goes back to the fit.
        twoFingerTap(view, w / 2, h / 2)
        twoFingerTap(view, w / 2, h / 2)
        idle(activity)
        assertEquals(1f, onMain { view.userScale }, 0.001f)
        assertEquals(fitPixels, onMain { view.tilePixelScale }, 0.001f)
    }

    /** Pinch to zoom's screenshots: `-e zoomShots light|dark` only (the caller sets the emulator's night mode). */
    @Test
    fun zoomScreenshots() {
        val appearance = InstrumentationRegistry.getArguments().getString("zoomShots")
        assumeTrue(appearance != null)
        val folder = File(instrumentation.targetContext.getExternalFilesDir(null), "zoom-shots").apply { mkdirs() }
        fun zoomShot(name: String) {
            SystemClock.sleep(2000)
            instrumentation.uiAutomation.takeScreenshot()?.let { bitmap ->
                File(folder, "android-phone-$appearance-$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
            }
        }
        val activity = launch()
        val view = onMain { canvas(activity)!! }
        val (w, h) = onMain { view.width.toFloat() to view.height.toFloat() }
        assertTrue(waitFor(10_000) { onMain { view.cachedTileCount.first > 0 } })
        zoomShot("1-fit")
        pinch(view, w / 2, h / 3, w * 0.45f, w * 0.9f)
        idle(activity)
        assertTrue(waitFor(10_000) { onMain { view.cachedTileCount.let { it.first > 0 && it.second == 0 } } })
        zoomShot("2-zoom")
        tap(view, w * 0.4f, h / 3)
        idle(activity)
        val connection = onMain { view.onCreateInputConnection(EditorInfo()) }
        onMain { connection.commitText(" Zoomed in.", 1) }
        idle(activity)
        zoomShot("3-zoom-typed")
        File(folder, "android-phone-$appearance-zoom.txt").writeText("%.2f\n".format(onMain { view.userScale }))
    }
}
