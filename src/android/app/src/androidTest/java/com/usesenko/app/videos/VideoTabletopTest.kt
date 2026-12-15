package com.usesenko.app.videos

import android.app.Application
import android.graphics.Bitmap
import android.os.SystemClock
import android.view.View
import androidx.activity.ComponentActivity
import androidx.activity.enableEdgeToEdge
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.unit.Density
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.click
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.swipe
import androidx.compose.ui.unit.dp
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * Tabletop (V4, Android twin of VideosUITests' tabletop tests) through the real VideosScreen on the "Tabletop fixture"
 * (1280×720 at 24 fps, a 6 s matte under a 2 s "Senko" title, playhead at 12). The debug seam
 * (`VideosLayout.debugTabletopAnyWindow`) puts the crease across the middle of the editor area (under the 56 dp bar), so
 * any device lays tabletop out: the preview above crease − 8, the transport, timeline, context bar and tool strip from
 * crease + 8 (VideosLayout.tabletopSplit; layout-cases.json).
 */
@RunWith(AndroidJUnit4::class)
class VideoTabletopTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as Application
    private val store = ViewModelStore()
    private lateinit var model: VideosModel
    private lateinit var root: File
    private lateinit var view: View

    private fun <T> main(block: () -> T): T {
        var result: Result<T>? = null
        instrumentation.runOnMainSync { result = runCatching(block) }
        return result!!.getOrThrow()
    }
    private fun waitFor(seconds: Double, done: () -> Boolean): Boolean {
        val deadline = SystemClock.uptimeMillis() + (seconds * 1000).toLong()
        while (!main(done)) {
            if (SystemClock.uptimeMillis() > deadline) return false
            Thread.sleep(20)
        }
        return true
    }
    private fun poll(seconds: Double, done: () -> Boolean): Boolean {
        val deadline = SystemClock.uptimeMillis() + (seconds * 1000).toLong()
        while (true) {
            compose.waitForIdle()
            if (runCatching(done).getOrDefault(false)) return true
            if (SystemClock.uptimeMillis() > deadline) return false
            Thread.sleep(50)
        }
    }
    private fun idle() { compose.waitForIdle(); assertTrue(model.error ?: "busy", waitFor(20.0) { !model.busy }); compose.waitForIdle() }
    private fun exists(tag: String) = compose.onAllNodes(hasTestTag(tag), useUnmergedTree = true).fetchSemanticsNodes().size
    private fun bounds(tag: String): Rect = compose.onNodeWithTag(tag, useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
    /** [tag]'s bounds in dp. */
    private fun dp(tag: String): Rect = bounds(tag).let { val d = density; Rect(it.left / d, it.top / d, it.right / d, it.bottom / d) }
    /** The dp the editor lays out in: the display's, times [scale] (a test may lay the editor out denser, so a phone's
     *  window reads as a smaller one). */
    private val density get() = instrumentation.targetContext.resources.displayMetrics.density * scale
    private var scale = 1f
    private val monitor get() = compose.onNodeWithTag("videos.monitor", useUnmergedTree = true)
    private fun label(tag: String) = compose.onNodeWithTag(tag, useUnmergedTree = true).fetchSemanticsNode().config.getOrNull(SemanticsProperties.ContentDescription)?.joinToString().orEmpty()

    /** The debug crease in dp from the root's top: the middle of the editor area under the 56 dp bar, at rest. */
    private fun crease(): Float { val editor = dp("videos.editor"); return editor.top + 56f + (editor.height - 56f) / 2 }
    private fun keyboardUp() = ViewCompat.getRootWindowInsets(view)?.isVisible(WindowInsetsCompat.Type.ime()) == true
    /** The soft keyboard's top in dp from the root's top (the root's bottom when none). */
    private fun keyboardTop(): Float {
        val ime = ViewCompat.getRootWindowInsets(view)!!.getInsets(WindowInsetsCompat.Type.ime()).bottom
        return (view.rootView.height - ime) / density
    }

    @Before fun setUp() {
        root = videoFixture(app, "Tabletop fixture", 12, width = 1280, height = 720, matteSeconds = 6)
        model = main { ViewModelProvider(store, ViewModelProvider.AndroidViewModelFactory.getInstance(app))[VideosModel::class.java] }
        main { model.open(VideoProject(root, "Tabletop fixture", root.lastModified(), 6.0, File(root, "thumbnail.png"))) }
        assertTrue(model.error ?: "open timed out", waitFor(30.0) { model.open && !model.busy })
        main { VideosLayout.debugTabletopAnyWindow = true }
    }

    /** The editor, edge to edge as VideosActivity is (the editor reads the keyboard's insets itself), at [fontScale]. */
    private fun show(fontScale: Float? = null, densityScale: Float = 1f) {
        scale = densityScale
        compose.runOnUiThread { compose.activity.enableEdgeToEdge() }
        compose.setContent {
            view = LocalView.current
            val density = LocalDensity.current
            CompositionLocalProvider(LocalDensity provides Density(density.density * densityScale, fontScale ?: density.fontScale)) {
                SenkoTheme(darkTheme = false) { VideosScreen(onClose = {}, model = model) }
            }
        }
        idle()
        assertTrue("overlays", waitFor(20.0) { !model.busy && model.previewTool.overlays.any { it.isLayer } })
        assertEquals(VideosLayoutMode.TABLETOP, main { model.layoutMode })
        Thread.sleep(300)
    }

    @After fun tearDown() {
        main { VideosLayout.debugTabletopAnyWindow = false; VideosLayout.wideMinWidthOverride = null; model.endSampling() }
        waitFor(10.0) { !model.busy }
        main { model.close() }
        waitFor(10.0) { !model.open && !model.busy }
        main { store.clear() }
        root.deleteRecursively()
    }

    private fun shot(name: String) {
        compose.waitForIdle(); Thread.sleep(400)
        val dir = File(app.getExternalFilesDir(null), "shots").apply { mkdirs() }
        val file = File(dir, "${InstrumentationRegistry.getArguments().getString("videosShotPrefix").orEmpty()}$name.png")
        file.outputStream().use { instrumentation.uiAutomation.takeScreenshot().compress(Bitmap.CompressFormat.PNG, 100, it) }
        android.os.ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand("cp ${file.path} /data/local/tmp/videos-shots/")).use { it.readBytes() }
    }

    /** A point on the monitor's picture, in the fixture's 1280 × 720 sequence pixels, as monitor-local px. */
    private fun picturePoint(x: Float, y: Float): Offset {
        val size = monitor.fetchSemanticsNode().size
        val s = minOf(size.width / 1280f, size.height / 720f)
        return Offset((size.width - 1280 * s) / 2 + x * s, (size.height - 720 * s) / 2 + y * s)
    }
    private fun tapTitle() {
        monitor.performTouchInput { click(picturePoint(746f, 334f)) }; compose.waitForIdle()
        assertTrue("tapping the title selects it", waitFor(5.0) { model.previewToolActive })
        compose.waitForIdle()
        assertEquals("Senko", label("videos.preview.box"))
        Thread.sleep(600)
    }

    /** The preview fills the upright half (to crease − 8) with every handle of the selected title on it; the transport, the
     *  timeline panel and the tool strip start at crease + 8 on the flat half; the title line sits in the bar. */
    @Test fun tabletopKeepsHandlesOffTheCrease() {
        show()
        val crease = crease()
        tapTitle()
        val handles = listOf("topLeft", "topRight", "bottomRight", "bottomLeft", "rotate")
        for (handle in handles) assertEquals(handle, 1, exists("videos.preview.handle.$handle"))
        val monitor = dp("videos.monitor")
        assertTrue("the monitor ends 8 above the crease (${monitor.bottom} > ${crease - 8})", monitor.bottom <= crease - 8 + 0.5f)
        assertTrue("the monitor fills the upright half (${monitor.bottom} < ${crease - 8})", monitor.bottom >= crease - 8 - 1.5f)
        assertTrue("the monitor keeps room (${monitor.height})", monitor.height >= 120f)
        for (handle in handles) {
            val box = dp("videos.preview.handle.$handle")
            assertTrue("$handle (${box.bottom}) above crease − 8 ($crease)", box.bottom <= crease - 8 + 0.5f)
        }
        for (tag in listOf("videos.transport.previous", "videos.timeline.panel", "videos.tools")) {
            assertTrue("$tag (${dp(tag).top}) on the flat half (crease $crease)", dp(tag).top >= crease + 8 - 0.5f)
        }
        // A window under 560 dp wide (this phone) keeps the title row under the bar, over the monitor (the bar's inline
        // title would be squeezed to nothing).
        val title = dp("videos.editor.title")
        assertTrue("the title ($title) is a row under the bar (${dp("videos.editor.bar")})", title.top >= dp("videos.editor.bar").bottom - 0.5f)
        assertTrue("the title ($title) is above the monitor ($monitor)", title.bottom <= monitor.top + 0.5f)
        shot("v4-tabletop-title-selected")
    }

    /** Typing a title on the preview raises the soft keyboard; the mode stays tabletop, the field stays above the keyboard
     *  on the monitor, the monitor ends above the (squeezed) line and the transport sits above the keyboard below it. */
    @Test fun tabletopImeKeepsMode() {
        show()
        val crease = crease()
        tapTitle()
        monitor.performTouchInput { click(picturePoint(746f, 334f)) }
        assertTrue("the title is typed on the preview", poll(10.0) { exists("videos.preview.titleField") == 1 })
        assertTrue("the soft keyboard comes up", poll(8.0) { keyboardUp() })
        Thread.sleep(800); compose.waitForIdle()
        assertEquals("typing keeps tabletop", VideosLayoutMode.TABLETOP, main { model.layoutMode })
        assertTrue("still typing", exists("videos.preview.titleField") == 1)
        val keyboard = keyboardTop()
        val field = dp("videos.preview.titleField")
        val monitor = dp("videos.monitor")
        assertTrue("the field (${field.bottom}) above the keyboard ($keyboard)", field.bottom <= keyboard + 0.5f)
        assertTrue("the field ($field) on the monitor ($monitor)", field.top >= monitor.top - 0.5f && field.bottom <= monitor.bottom + 0.5f)
        assertTrue("the monitor ends above the crease − 8 (${monitor.bottom}, $crease)", monitor.bottom <= crease - 8 + 0.5f)
        assertTrue("the monitor keeps 160 − 8 − 12 at least (${monitor.height})", monitor.height >= 140f - 0.5f)
        // The split's line (VideosLayout.tabletopSplit): the flat half keeps 220 above the keyboard, the line never under 160.
        val area = dp("videos.editor").top + 56f
        val line = area + minOf(crease - area, maxOf(160f, keyboard - area - 220f - 8f))
        assertTrue("the monitor fills the squeezed upright half (${monitor.bottom}, line $line)", monitor.bottom in (line - 8 - 1.5f)..(line - 8 + 0.5f))
        val transport = dp("videos.transport.previous")
        assertTrue("the transport (${transport.top}) on the flat half (line $line)", transport.top >= line + 8 - 0.5f)
        assertTrue("the transport (${transport.top}) below the monitor (${monitor.bottom})", transport.top >= monitor.bottom + 8f)
        assertTrue("the transport (${transport.bottom}) above the keyboard ($keyboard)", transport.bottom <= keyboard + 0.5f)
        shot("v4-tabletop-typing")
    }

    /** A form (Audio's mixer) opens as the bottom panel no taller than the flat half: its top at crease + 8 or below, the
     *  whole monitor in sight above it, the mode still tabletop. Editing tools' sheet keeps to the flat half too. */
    @Test fun tabletopFormStaysBelowCrease() {
        show()
        val crease = crease()
        compose.onNodeWithTag("videos.tool.audio").performClick(); idle()
        assertTrue("the Audio form opens", poll(10.0) { exists("videos.panel") == 1 && exists("videos.panel.header") == 1 })
        Thread.sleep(600); compose.waitForIdle()
        val panel = dp("videos.panel")
        val monitor = dp("videos.monitor")
        val area = dp("videos.editor").top + 56f
        assertTrue("the panel's top (${panel.top}) at crease + 8 ($crease) or below", panel.top >= crease + 8 - 0.5f)
        // The mixer is taller than the flat half: the panel takes all of it, its top on flatTop (the cap measured in the
        // panel's own space, the editor's foot).
        assertTrue("the panel's top (${panel.top}) on crease + 8 ($crease)", panel.top <= crease + 8 + 1.5f)
        assertTrue("the panel keeps some room (${panel.height})", panel.height >= 100f)
        assertTrue("the monitor ($monitor) wholly above the panel (${panel.top})", monitor.bottom <= panel.top + 0.5f)
        assertTrue("the monitor ($monitor) under the bar ($area)", monitor.top >= area - 0.5f)
        assertEquals(VideosLayoutMode.TABLETOP, main { model.layoutMode })
        shot("v4-tabletop-form")
        compose.onNodeWithTag("videos.panel.close", useUnmergedTree = true).performClick(); idle()
        assertTrue("closed", poll(5.0) { exists("videos.panel") == 0 })
        // Editing tools: their sheet's header (Done) on the flat half.
        compose.onNodeWithTag("videos.tool.tools").performClick(); idle()
        assertTrue("Editing tools open", poll(10.0) { exists("videos.tools.done") == 1 })
        Thread.sleep(800); compose.waitForIdle()
        // The sheet's top is its drag handle's (the handle's box is the sheet's first 48 dp): on crease + 8, so a cap off by
        // the handle's height either way fails.
        val handle = dp("videos.sheet.handle")
        assertTrue("the tools sheet's top (${handle.top}) on crease + 8 ($crease)", handle.top in (crease + 8 - 0.5f)..(crease + 8 + 1.5f))
        assertTrue("the tools sheet's header (${dp("videos.tools.done").top}) under its handle", dp("videos.tools.done").top >= handle.bottom - 0.5f)
        shot("v4-tabletop-tools")
    }

    /** Tabletop's Clip sheet is the shared Clip list (header, the Speed slider) on the flat half. Then a fold and unfold
     *  with a clip selected and a form open (wide, Audio gain from the Clip list): tabletop shows the form in its bottom
     *  panel, and back in wide the selection, the form and the inspector's Properties tab are all kept (the initial tab
     *  rule never runs again). */
    @Test fun tabletopFoldKeepsSelectionFormAndTab() {
        show()
        val crease = crease()
        val matte = main { model.sequence.optJSONArray("video")!!.optJSONObject(0)!!.optJSONArray("items")!!.optJSONObject(0)!!.getLong("clip") }
        main { model.run("timeline.select", org.json.JSONObject().put("clips", org.json.JSONArray().put(matte))) }; idle()
        compose.onNodeWithTag("videos.tool.clip").performClick(); idle()
        assertTrue("the Clip sheet", poll(10.0) { exists("videos.clip.header") == 1 && exists("videos.clip.speed") == 1 })
        Thread.sleep(800); compose.waitForIdle()
        assertTrue("the sheet on the flat half", dp("videos.sheet.handle").top >= crease + 8 - 0.5f)
        shot("t9-tabletop-clip-sheet")
        compose.onNodeWithTag("videos.panel.close", useUnmergedTree = true).performClick(); idle()
        // Unfold: wide.
        main { VideosLayout.debugTabletopAnyWindow = false; VideosLayout.wideMinWidthOverride = 300f }; idle()
        assertTrue("wide", poll(10.0) { exists("videos.inspector") == 1 })
        compose.onNodeWithTag("videos.inspector.tab.properties").performClick(); idle()
        compose.onNodeWithTag("videos.clip.audioGain", useUnmergedTree = true).performScrollTo().performClick(); idle()
        assertTrue("the form in the inspector", poll(10.0) { main { model.selectedCommand?.optString("id") } == "clip.audioGain" && exists("videos.panel.header") == 1 })
        // Fold to tabletop and back.
        main { VideosLayout.wideMinWidthOverride = null; VideosLayout.debugTabletopAnyWindow = true }; idle()
        assertTrue("tabletop", poll(10.0) { main { model.layoutMode } == VideosLayoutMode.TABLETOP && exists("videos.inspector") == 0 })
        assertTrue("the form in the bottom panel", poll(10.0) { exists("videos.panel") == 1 && exists("videos.panel.header") == 1 })
        assertEquals("clip.audioGain", main { model.selectedCommand?.optString("id") })
        assertEquals("the selection is kept", matte, main { model.selected?.optLong("clip") })
        main { VideosLayout.debugTabletopAnyWindow = false; VideosLayout.wideMinWidthOverride = 300f }; idle()
        assertTrue("wide again", poll(10.0) { exists("videos.inspector") == 1 && exists("videos.panel.header") == 1 })
        assertEquals("the form is kept", "clip.audioGain", main { model.selectedCommand?.optString("id") })
        assertEquals("the selection is kept", matte, main { model.selected?.optLong("clip") })
        assertEquals("the tab is kept", VideoInspectorTab.PROPERTIES, main { model.inspectorTab })
        main { model.closeCommand(); VideosLayout.wideMinWidthOverride = null }
    }

    /** Cuts V1's matte [count] times (one revision each), so History lists more steps than the flat half holds. */
    private fun splits(count: Int) {
        val tpf = main { model.ticksPerFrame }
        for (k in 1..count) {
            val frame = 12L * k
            val clip = main { model.sequence.optJSONArray("video")!!.optJSONObject(0)!!.optJSONArray("items").objects() }
                .filter { it.optLong("startFrame") <= frame }.maxBy { it.optLong("startFrame") }.getLong("clip")
            main { model.run("timeline.razor", org.json.JSONObject().put("time", frame * tpf).put("clip", clip)) }
            idle()
        }
    }

    /** History (⋯ › History) opens as a sheet no taller than the flat half (V4 final review M3): its top at crease + 8 or
     *  below with more steps than fit, the list scrolling inside it. */
    @Test fun tabletopHistorySheetStaysOnFlatHalf() {
        show()
        splits(8)
        val crease = crease()
        assertTrue("⋯ enabled", poll(15.0) { exists("videos.more") == 1 })
        compose.onNodeWithTag("videos.more", useUnmergedTree = true).performClick()
        assertTrue("History in ⋯", poll(5.0) { exists("videos.menu.history") == 1 })
        compose.onNodeWithTag("videos.menu.history", useUnmergedTree = true).performClick()
        assertTrue("the History sheet", poll(5.0) { exists("videos.history.done") == 1 })
        Thread.sleep(800); compose.waitForIdle()
        // The sheet's top is its drag handle's (the handle's box is the sheet's first 48 dp).
        val sheet = dp("videos.history.handle")
        assertTrue("the History sheet's top (${sheet.top}) at crease + 8 ($crease) or below", sheet.top >= crease + 8 - 0.5f)
        assertTrue("the History sheet takes the flat half (${sheet.top}, crease $crease)", sheet.top <= crease + 8 + 1.5f)
        assertEquals("the mode stays tabletop", VideosLayoutMode.TABLETOP, main { model.layoutMode })
        shot("v4-tabletop-history-sheet")
        compose.onNodeWithTag("videos.history.done", useUnmergedTree = true).performClick()
        assertTrue("closed", poll(5.0) { exists("videos.history.done") == 0 })
    }

    /** Large text: the monitor keeps the upright half, the transport and the timeline scroll on the flat half, the tool strip
     *  stays pinned at the editor's foot, and the notices sit in the scroll (no floating card over the monitor). */
    @Test fun tabletopLargeTextScrollsTheFlatHalf() {
        show(fontScale = 2f)
        assertEquals(VideosLayoutMode.TABLETOP, main { model.layoutMode })
        val crease = crease()
        val monitor = dp("videos.monitor")
        assertTrue("the monitor ends 8 above the crease (${monitor.bottom}, $crease)", monitor.bottom in (crease - 8 - 1.5f)..(crease - 8 + 0.5f))
        assertTrue("the transport (${dp("videos.transport.previous").top}) on the flat half ($crease)", dp("videos.transport.previous").top >= crease + 8 - 0.5f)
        val editor = dp("videos.editor")
        assertTrue("the strip pinned at the foot (${dp("videos.tools").bottom}, ${editor.bottom})", dp("videos.tools").bottom >= editor.bottom - 1.5f)
        assertEquals("the bare timeline scrolls (no panel)", 0, exists("videos.timeline.panel"))
        assertFlatHalfScrolls(crease)
        shot("v4-tabletop-large-text")
    }

    /** The flat half is a scroll (a scroll action, and a swipe up moves the transport up, never over the crease − 8 line's
     *  monitor). */
    private fun assertFlatHalfScrolls(crease: Float) {
        val flat = compose.onNodeWithTag("videos.tabletop.flat", useUnmergedTree = true)
        assertTrue("the flat half is scrollable", flat.fetchSemanticsNode().config.contains(SemanticsActions.ScrollBy))
        val before = dp("videos.transport.previous").top
        // In the flat half's 12 dp side padding: its middle can hold the playhead's head (the toolbar put the ruler at the
        // half's foot), which drags the playhead whichever way the finger goes.
        flat.performTouchInput {
            val x = 6.dp.toPx()
            swipe(androidx.compose.ui.geometry.Offset(x, bottom - 10f), androidx.compose.ui.geometry.Offset(x, top + 10f), 400)
        }
        compose.waitForIdle()
        assertTrue("a swipe scrolls the flat half (${dp("videos.transport.previous").top} < $before)", dp("videos.transport.previous").top < before - 8f)
        assertTrue("the flat half starts at crease + 8 (${dp("videos.tabletop.flat").top}, $crease)", dp("videos.tabletop.flat").top in (crease + 8 - 0.5f)..(crease + 8 + 1.5f))
        assertTrue("the monitor stays put (${dp("videos.monitor").bottom})", dp("videos.monitor").bottom in (crease - 8 - 1.5f)..(crease - 8 + 0.5f))
    }

    /** A flat half under 236 (VideosLayout.TABLETOP_FLAT_MIN) at font scale 1 (the editor laid out 1.8× denser: about 230 × 480 dp) scrolls too, the strip
     *  pinned at the foot. */
    @Test fun tabletopShortFlatHalfScrolls() {
        show(fontScale = 1f, densityScale = 1.8f)
        assertEquals(VideosLayoutMode.TABLETOP, main { model.layoutMode })
        val crease = crease()
        val editor = dp("videos.editor")
        assertTrue("a short flat half (${editor.bottom - crease - 8})", editor.bottom - crease - 8 < VideosLayout.TABLETOP_FLAT_MIN)
        assertEquals("the bare timeline scrolls (no panel)", 0, exists("videos.timeline.panel"))
        assertTrue("the strip pinned at the foot (${dp("videos.tools").bottom}, ${editor.bottom})", dp("videos.tools").bottom >= editor.bottom - 1.5f)
        assertFlatHalfScrolls(crease)
        shot("v4-tabletop-short-flat")
    }

    /** Typing in a form's field lifts the panel over the keyboard: it shrinks (its content scrolls) so its top stays on the
     *  squeezed flat half and the monitor stays uncovered; the mode stays tabletop. */
    @Test fun tabletopTypingFormStaysBelowCrease() {
        show()
        val crease = crease()
        compose.onNodeWithTag("videos.tool.audio").performClick(); idle()
        assertTrue("the Audio form opens", poll(10.0) { exists("videos.panel") == 1 && exists("videos.panel.header") == 1 })
        val fields = compose.onAllNodes(SemanticsMatcher("a number field") { node ->
            node.config.getOrNull(SemanticsProperties.TestTag)?.let { it.startsWith("videos.form.") && it.endsWith(".value") } == true
        }, useUnmergedTree = true).fetchSemanticsNodes()
        assertTrue("the mixer has a number field", fields.isNotEmpty())
        val tag = fields.first().config[SemanticsProperties.TestTag]
        compose.onNodeWithTag(tag, useUnmergedTree = true).performScrollTo().performClick()
        assertTrue("the soft keyboard comes up", poll(8.0) { keyboardUp() })
        Thread.sleep(800); compose.waitForIdle()
        assertEquals("typing keeps tabletop", VideosLayoutMode.TABLETOP, main { model.layoutMode })
        val keyboard = keyboardTop()
        val area = dp("videos.editor").top + 56f
        val flatTop = area + minOf(crease - area, maxOf(160f, keyboard - area - 220f - 8f)) + 8f
        val panel = dp("videos.panel")
        val monitor = dp("videos.monitor")
        assertTrue("the panel's top (${panel.top}) on the squeezed flat half ($flatTop; keyboard $keyboard)", panel.top >= flatTop - 0.5f)
        assertTrue("the monitor ($monitor) uncovered by the panel (${panel.top})", monitor.bottom <= panel.top + 0.5f)
        assertTrue("the panel keeps some room (${panel.height})", panel.height >= 100f)
        assertTrue("the panel's foot (${panel.bottom}) at the keyboard ($keyboard)", panel.bottom <= keyboard + 0.5f)
        shot("v4-tabletop-typing-form")
    }
}
