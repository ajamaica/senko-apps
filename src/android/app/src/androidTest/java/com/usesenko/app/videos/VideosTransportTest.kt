package com.usesenko.app.videos

import android.app.Application
import android.content.ContextWrapper
import android.content.res.Configuration
import android.content.res.Resources
import android.os.SystemClock
import android.util.Log
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.foundation.layout.requiredHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.editor.EditorHeaderItem
import com.usesenko.app.ui.editor.EditorHeaderRules
import org.json.JSONArray
import org.json.JSONObject
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.assertContentDescriptionContains
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performSemanticsAction
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import kotlin.math.abs

/**
 * The editor's transport and ready band through the real VideosScreen on a "Transport fixture"
 * (1280×720 at 24 fps, a 6 s matte under a 2 s title, playhead at 12).
 * iOS twin: src/ios/SenkoUITests/VideosUITests.swift.
 */
@RunWith(AndroidJUnit4::class)
class VideosTransportTest {
    @get:Rule val compose = createComposeRule()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as Application
    private val store = ViewModelStore()
    private lateinit var model: VideosModel
    private lateinit var root: File
    private lateinit var scheme: ColorScheme
    private var dark by mutableStateOf(false)
    /** The editor's width and height in dp (null: the window's) and its language (null: the device's). */
    private var width by mutableStateOf<Int?>(null)
    private var height by mutableStateOf<Int?>(null)
    private var language by mutableStateOf<String?>(null)
    /** Done's word measured as the bar draws it (labelLarge, semibold), captured from the composition. */
    private lateinit var measurer: TextMeasurer
    private lateinit var doneStyle: TextStyle
    private var density = 1f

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

    @Before fun setUp() {
        root = videoFixture(app, "Transport fixture", 12, width = 1280, height = 720, matteSeconds = 6)
        model = main { ViewModelProvider(store, ViewModelProvider.AndroidViewModelFactory.getInstance(app))[VideosModel::class.java] }
        main { model.open(VideoProject(root, "Transport fixture", root.lastModified(), 6.0, File(root, "thumbnail.png"))) }
        assertTrue(model.error ?: "open timed out", waitFor(20.0) { model.open && !model.busy })
        compose.setContent {
            val base = LocalContext.current
            val baseConfiguration = LocalConfiguration.current
            val configuration = remember(baseConfiguration, language) { Configuration(baseConfiguration).apply { language?.let { setLocale(java.util.Locale.forLanguageTag(it)) } } }
            val localized = remember(base, configuration) { base.createConfigurationContext(configuration) }
            val context = remember(base, localized) { object : ContextWrapper(base) { override fun getResources(): Resources = localized.resources } }
            CompositionLocalProvider(LocalContext provides context, LocalConfiguration provides configuration, LocalResources provides localized.resources) {
                SenkoTheme(darkTheme = dark) {
                    scheme = MaterialTheme.colorScheme
                    measurer = rememberTextMeasurer()
                    doneStyle = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold)
                    density = androidx.compose.ui.platform.LocalDensity.current.density
                    val size = Modifier.then(width?.let { Modifier.requiredWidth(it.dp) } ?: Modifier.fillMaxWidth())
                        .then(height?.let { Modifier.requiredHeight(it.dp) } ?: Modifier.fillMaxHeight())
                    Box(size) { VideosScreen(onClose = {}, model = model) }
                }
            }
        }
        compose.waitForIdle()
        assertTrue(waitFor(10.0) { !model.busy })
    }

    @After fun tearDown() {
        VideoPlayback.slowStart = false
        main { model.senkoBannerMillis = VideosChrome.SENKO_BANNER_MILLIS }
        main { model.playback.stop() }
        waitFor(10.0) { !model.busy }
        main { model.close() }
        waitFor(10.0) { !model.open && !model.busy }
        main { store.clear() }
        root.deleteRecursively()
        // A rename test renames the fixture; nothing of it stays behind.
        File(app.filesDir, "Videos").listFiles().orEmpty().filter { it.name.startsWith(".deleting-") }.forEach { it.deleteRecursively() }
    }

    private val play: SemanticsNodeInteraction get() = compose.onNodeWithTag("videos.transport.play", useUnmergedTree = true)
    private fun label(node: SemanticsNodeInteraction) = node.fetchSemanticsNode().config.getOrNull(SemanticsProperties.ContentDescription)?.joinToString().orEmpty()
    private fun value(node: SemanticsNodeInteraction) = node.fetchSemanticsNode().config.getOrNull(SemanticsProperties.StateDescription).orEmpty()
    private fun exists(tag: String) = compose.onAllNodesWithTagCount(tag) > 0
    private fun waitUntil(seconds: Double, done: () -> Boolean) = runCatching { compose.waitUntil((seconds * 1000).toLong()) { done() }; true }.getOrDefault(false)

    @Test fun transportShowsRingWhilePreparing() {
        VideoPlayback.slowStart = true
        assertEquals("Play preview", label(play))
        assertFalse(exists("videos.status"))
        play.performClick()
        assertTrue("label ${label(play)}", waitUntil(5.0) { label(play) == "Cancel preview" })
        val percent = Regex("Preparing preview, (\\d+)%")
        assertTrue("value ${value(play)}", waitUntil(5.0) { percent.matches(value(play)) })
        val first = percent.find(value(play))!!.groupValues[1].toInt()
        assertTrue("the caption shows while waiting", exists("videos.status"))
        // Everything else stays usable while preparing.
        compose.onNodeWithTag("videos.transport.previous", useUnmergedTree = true).assertIsEnabled()
        assertTrue("progress rises from $first", waitUntil(5.0) { (percent.find(value(play))?.groupValues?.get(1)?.toInt() ?: 0) > first })
        assertEquals("Cancel preview", label(play))
        play.performClick()
        compose.waitForIdle()
        assertEquals("Play preview", label(play))
        assertEquals("", value(play))
        assertFalse("the caption goes away", exists("videos.status"))
        assertFalse(main { model.isPlaying })
    }

    @Test fun readyBandAppearsAfterPause() {
        play.performClick()
        assertTrue("value ${value(play)}", waitUntil(10.0) { value(play) == "Playing" })
        // TalkBack hears it through the status row's polite live region.
        val live = compose.onNodeWithTag("videos.status.live", useUnmergedTree = true)
        assertTrue("announcement ${label(live)}", waitUntil(3.0) { label(live) == "Playing" })
        assertEquals(androidx.compose.ui.semantics.LiveRegionMode.Polite, live.fetchSemanticsNode().config.getOrNull(SemanticsProperties.LiveRegion))
        assertEquals("Pause preview", label(play))
        assertTrue("the live band shows while playing", waitUntil(3.0) { exists("videos.timeline.ready") })
        Thread.sleep(500)
        play.performClick()
        assertTrue(waitFor(10.0) { !model.busy && model.readyRanges.isNotEmpty() })
        compose.waitForIdle()
        assertEquals("Play preview", label(play))
        val band = compose.onNodeWithTag("videos.timeline.ready", useUnmergedTree = true).fetchSemanticsNode()
        assertTrue("band ${band.boundsInRoot}", band.boundsInRoot.width > 0 && band.boundsInRoot.height > 0)
        assertEquals("Ready to play", band.config.getOrNull(SemanticsProperties.ContentDescription)?.joinToString())
    }

    /** Ember (theme primary) on Play, never Material's olive secondaryContainer; ink frame steps. */
    @Test fun transportUsesEmberNotSecondaryContainer() = checkEmber()

    /** The dark scheme's ember (FFAB7D) and olive (464A36): a dark-only leak fails here. */
    @Test fun transportUsesEmberInDarkTheme() {
        main { dark = true }
        compose.waitForIdle()
        assertEquals("the dark scheme is showing", 0xFFFFAB7D.toInt(), scheme.primary.toArgb())
        checkEmber()
    }

    private fun checkEmber() {
        compose.waitForIdle()
        val primary = scheme.primary
        val olive = scheme.secondaryContainer
        assertNotEquals(primary, olive)
        // Play: a 38 dp ember disc in its 48 dp target (sampled inside the circle, away from the glyph), the bar's surface
        // around it.
        val playImage = play.captureToImage()
        val disc = playImage.pixel(playImage.width / 2, playImage.height / 6)
        assertTrue("play disc $disc vs primary $primary", disc.near(primary))
        val corner = playImage.pixel(1, 1)
        assertTrue("outside the disc: the bar's surface ($corner)", corner.near(scheme.surfaceContainer, EXACT))
        for (tag in listOf("videos.transport.previous", "videos.transport.next")) {
            val image = compose.onNodeWithTag(tag, useUnmergedTree = true).captureToImage()
            val pixels = image.toPixelMap()
            var ink = 0
            var tonal = 0
            for (x in 0 until image.width) for (y in 0 until image.height) {
                val c = pixels[x, y]
                if (c.near(scheme.onSurface)) ink++
                if (c.near(olive, EXACT)) tonal++
            }
            assertTrue("$tag draws its glyph in ink ($ink px)", ink > 10)
            assertEquals("$tag has no olive secondaryContainer pixels", 0, tonal)
            // No disc: between the glyph and the edge is the bar's surface.
            val container = image.pixel(image.width / 2, image.height / 2 - (image.height * 0.32f).toInt())
            assertTrue("$tag container $container", container.near(scheme.surfaceContainer, EXACT))
        }
    }


    /** The viewer panel: the picture with its 48 dp bar joined under it, the playhead's timecode leading (ember, "Frame n of
     *  total" to TalkBack), the three 48 dp buttons centred and the sequence's length trailing; the timeline's header no
     *  longer has a timecode. A narrow bar drops the length first. iOS twin: VideoViewerBar. */
    @Test fun viewerBarHoldsTimecodesAndTransport() {
        // The emulator's own width (a 412 dp Pixel 7).
        compose.waitForIdle()
        val bar = bounds("videos.viewer.bar")
        assertEquals("the bar is 48 dp", 48f, bar.height, 0.6f)
        assertEquals("joined to the picture", bounds("videos.monitor").bottom, bar.top, 0.6f)
        assertEquals("00:00:12", text("videos.timecode"))
        assertTrue("the length shows in a $bar bar (timecode ${bounds("videos.timecode")})", exists("videos.timecode.length"))
        assertEquals("00:06:00", text("videos.timecode.length"))
        assertEquals("Frame 12 of 144", label(compose.onNodeWithTag("videos.timecode", useUnmergedTree = true)))
        val previous = bounds("videos.transport.previous"); val playFrame = bounds("videos.transport.play"); val next = bounds("videos.transport.next")
        for (frame in listOf(previous, playFrame, next)) { assertEquals(48f, frame.width, 0.6f); assertEquals(48f, frame.height, 0.6f) }
        assertEquals("Play centred in the bar", (bar.left + bar.right) / 2, (playFrame.left + playFrame.right) / 2, 1f)
        assertTrue("the playhead leads", bounds("videos.timecode").right <= previous.left)
        assertTrue("the length trails", bounds("videos.timecode.length").left >= next.right)
        assertTrue("the length ends in the bar's 12 dp padding", bounds("videos.timecode.length").right <= bar.right - 12f + 0.6f)
        assertFalse("no timecode in the timeline's header", compose.onAllNodes(hasTestTag("videos.timecode") and hasAnyAncestor(hasTestTag("videos.timeline.panel")), useUnmergedTree = true)
            .fetchSemanticsNodes().isNotEmpty())
        // A 324 dp editor (a 300 dp bar): the length goes, the transport stays centred.
        main { width = 324 }
        compose.waitForIdle()
        assertFalse("no length in a 300 bar", exists("videos.timecode.length"))
        bounds("videos.viewer.bar").let { b -> assertEquals("Play still centred", (b.left + b.right) / 2, bounds("videos.transport.play").let { (it.left + it.right) / 2 }, 1f) }
        // A 273 dp editor: a 249 dp bar, the narrowest a real arrangement makes (VideosChromeTest
        // .viewerBarPlayheadRoomAtTheNarrowestArrangement): the playhead's timecode stays whole, the transport moved only
        // as far as it needs.
        main { width = 273 }
        compose.waitForIdle()
        val narrowBar = bounds("videos.viewer.bar")
        assertEquals(249f, narrowBar.width, 0.6f)
        assertTrue("the playhead leads", bounds("videos.timecode").right <= bounds("videos.transport.previous").left + 0.6f)
        val layout = mutableListOf<androidx.compose.ui.text.TextLayoutResult>()
        compose.onNodeWithTag("videos.timecode", useUnmergedTree = true).performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.GetTextLayoutResult) { it(layout) }
        assertFalse("the playhead's timecode is whole", layout.single().didOverflowWidth)
        assertEquals("00:00:12", text("videos.timecode"))
        // A 260 dp editor: the length goes, the playhead's timecode and the buttons stay.
        main { width = 260 }
        compose.waitForIdle()
        assertFalse("the length drops first", exists("videos.timecode.length"))
        assertTrue(exists("videos.timecode"))
        assertTrue(bounds("videos.timecode").width > 0f)
        for (tag in listOf("videos.transport.previous", "videos.transport.play", "videos.transport.next")) assertEquals(tag, 48f, bounds(tag).width, 0.6f)
        assertTrue("the buttons stay in the bar", bounds("videos.transport.next").right <= bounds("videos.viewer.bar").right + 0.6f)
    }

    /** B8: a playhead tick recomposes the timecode leaf only, never the bar or the monitor; the timecode follows. */
    @Test fun frameTickRecomposesOnlyTheTimecode() {
        compose.waitForIdle()
        val bar = main { VideoViewerProbe.barBuilds }
        val monitor = main { VideoViewerProbe.monitorBuilds }
        val leaf = main { VideoViewerProbe.timecodeBuilds }
        for (frame in 13L..42L) {
            main { model.showFrameForTest(frame) }
            compose.waitForIdle()
        }
        assertEquals("00:01:18", text("videos.timecode"))
        assertTrue("the timecode recomposed", main { VideoViewerProbe.timecodeBuilds } - leaf >= 30)
        assertEquals("the bar recomposes on no frame tick", 0, main { VideoViewerProbe.barBuilds } - bar)
        assertEquals("the monitor recomposes on no frame tick", 0, main { VideoViewerProbe.monitorBuilds } - monitor)
    }

    /** A sequence with no frames (the project holds a matte, nothing placed): the picture shows only the quiet film glyph,
     *  heard as "Preview is empty"; Play and the frame steps are disabled; the timecodes read 00:00:00. */
    @Test fun emptySequenceShowsTheFilmGlyph() {
        val empty = videoFixture(app, "Empty fixture", 0, width = 1280, height = 720, placed = false)
        try {
            main { model.close() }
            assertTrue(waitFor(10.0) { !model.open && !model.busy })
            main { model.open(VideoProject(empty, "Empty fixture", empty.lastModified(), 0.0, File(empty, "thumbnail.png"))) }
            assertTrue(model.error ?: "open timed out", waitFor(20.0) { model.open && !model.busy })
            compose.waitForIdle()
            assertTrue("the media is there", main { model.media.isNotEmpty() })
            assertEquals(0L, main { model.sequence.optLong("durationFrames") })
            assertTrue(waitUntil(5.0) { exists("videos.monitor.empty") })
            assertEquals("Preview is empty", label(compose.onNodeWithTag("videos.monitor.empty", useUnmergedTree = true)))
            for (tag in listOf("videos.transport.previous", "videos.transport.play", "videos.transport.next"))
                compose.onNodeWithTag(tag, useUnmergedTree = true).assertIsNotEnabled()
            assertEquals("00:00:00", text("videos.timecode"))
        } finally { empty.deleteRecursively() }
    }

    // V2 chrome: the suite header, the title row, Share, ⋯, the banners and the tool strip.

    private fun bounds(tag: String): Rect = compose.onNodeWithTag(tag, useUnmergedTree = true).fetchSemanticsNode().boundsInRoot.let { r ->
        Rect(r.left / density, r.top / density, r.right / density, r.bottom / density)
    }
    private fun text(tag: String) = compose.onNodeWithTag(tag, useUnmergedTree = true).fetchSemanticsNode().config.getOrNull(SemanticsProperties.Text)?.joinToString { it.text }.orEmpty()
    private fun stringOf(language: String, id: Int): String =
        app.createConfigurationContext(Configuration(app.resources.configuration).apply { setLocale(java.util.Locale.forLanguageTag(language)) }).getString(id)
    private fun cases(name: String): List<JSONObject> = instrumentation.context.assets.open("videos-ui/$name").use { stream ->
        JSONArray(stream.readBytes().toString(Charsets.UTF_8)).let { array -> (0 until array.length()).map { array.getJSONObject(it) } }
    }

    /**
     * Done, Undo, Redo, Share and ⋯ with the title row; then every Android case of header-cases.json measured here: the
     * localized "Done" in the bar's font must agree with the table's labelWidth, the rule with the measured width must give
     * the table's expectations, and the bar drawn at that width must show exactly that (FITREPORT in logcat).
     */
    @Test fun headerShowsDoneShareAndMore() {
        for (tag in listOf("videos.editor.done", "videos.undo", "videos.redo", "videos.ask", "videos.share", "videos.more", "videos.editor.title", "videos.editor.saveState",
            "videos.editor.detail", "videos.monitor", "videos.tools")) assertTrue(tag, exists(tag))
        assertFalse("Export moved into Share", exists("videos.export"))
        assertEquals("Saved", text("videos.editor.saveState"))
        assertEquals("0:06 · 1280 × 720 · 24 fps", text("videos.editor.detail"))
        // Share: every format and the project bundle; a format then offers Share or Save to Files.
        compose.onNodeWithTag("videos.share").performClick(); compose.waitForIdle()
        for (format in VideoShareFormat.entries) compose.onNodeWithTag(format.tag, useUnmergedTree = true).assertIsEnabled()
        compose.onNodeWithTag("videos.share.gif").performClick(); compose.waitForIdle()
        assertTrue(exists("videos.share.send")); assertTrue(exists("videos.share.save"))
        back(); compose.waitForIdle()
        assertFalse("choosing nothing exports nothing", main { model.busy || model.progress != null })
        // ⋯: Rename, Project settings, Audio mixer, Editing tools, Delete; Redo only when it folds.
        compose.onNodeWithTag("videos.more").performClick(); compose.waitForIdle()
        for (tag in listOf("videos.menu.rename", "videos.menu.settings", "videos.menu.mixer", "videos.menu.tools", "videos.menu.deleteVideo")) assertTrue(tag, exists(tag))
        assertFalse(exists("videos.menu.redo"))
        back(); compose.waitForIdle()

        val report = StringBuilder()
        val cases = cases("header-cases.json").filter { it.getString("platform") == "android" }
        assertTrue(cases.size >= 10)
        for (c in cases) {
            val name = c.getString("name")
            val lang = if (c.getString("doneLabel") == "Done") "en" else "de"
            assertEquals(name, c.getString("doneLabel"), stringOf(lang, R.string.editor_done))
            val measured = main { measurer.measure(c.getString("doneLabel"), doneStyle).size.width / density }
            assertEquals("$name: measured $measured", c.getDouble("labelWidth").toFloat(), measured, 1f)
            val w = c.getInt("width")
            val items = EditorHeaderRules.items(VideosChrome.headerItems, w)
            val expectItems = (0 until c.getJSONArray("expectItems").length()).map { EditorHeaderItem.valueOf(c.getJSONArray("expectItems").getString(it).uppercase()) }
            assertEquals(name, expectItems, items)
            val labelled = EditorHeaderRules.doneShowsLabel(w, measured, VideosChrome.headerItems.size)
            assertEquals("$name (measured $measured)", c.getBoolean("expectDoneLabel"), labelled)
            // The bar drawn at that width and language.
            main { language = lang; width = w }
            compose.waitForIdle()
            val tags = items.map { when (it) { EditorHeaderItem.UNDO -> "videos.undo"; EditorHeaderItem.REDO -> "videos.redo"; EditorHeaderItem.ASK -> "videos.ask"; EditorHeaderItem.SHARE -> "videos.share"; else -> "videos.more" } }
            assertEquals(name, EditorHeaderItem.REDO in expectItems, exists("videos.redo"))
            val frames = tags.map { bounds(it) }
            frames.forEachIndexed { i, f ->
                assertEquals("${tags[i]} is a 48dp target ($name)", 48f, f.width, 0.6f)
                if (i > 0) assertEquals("${tags[i]} follows ${tags[i - 1]} ($name)", frames[i - 1].right, f.left, 0.6f)
            }
            val area = bounds("videos.editor.bar")
            assertTrue("the buttons end inside the margin ($name)", frames.last().right <= area.right + 0.6f)
            // The kit's capsule holds them, its inset at each end (the rules count it).
            val capsule = bounds("videos.editor.capsule")
            assertEquals("capsule start inset ($name)", EditorHeaderRules.CAPSULE_INSET_DP.toFloat(), frames.first().left - capsule.left, 0.6f)
            assertEquals("capsule end inset ($name)", EditorHeaderRules.CAPSULE_INSET_DP.toFloat(), capsule.right - frames.last().right, 0.6f)
            val done = bounds("videos.editor.done")
            // The bar draws the suite's circle X whatever the label rule says: one 48dp target, described "Close".
            assertEquals("close X ($name)", 48f, done.width, 0.6f)
            compose.onNodeWithTag("videos.editor.done").assertContentDescriptionContains(stringOf(lang, R.string.common_close))
            assertTrue("the X ends before the buttons ($name)", frames.first().left - done.right >= EditorHeaderRules.GAP_DP - 0.6f)
            report.append("$name: label=${"%.1f".format(measured)} labelled=$labelled items=$items done=${done.width} spare=${"%.1f".format(frames.first().left - done.right)}\n")
        }
        Log.i("FITREPORT", report.toString())
    }

    /** Rename from the title row: playback keeps going and no still renders; the same name and a blank one change nothing;
     *  a rename while the model is busy is queued, not dropped. Never asserts revision + 1. */
    @Test fun renameKeepsPlaying() {
        play.performClick()
        assertTrue("value ${value(play)}", waitUntil(10.0) { value(play) == "Playing" })
        val revision = main { model.snapshot.optString("revision") }
        val stills = main { model.previewLog.count { it.second == null } }
        compose.onNodeWithTag("videos.editor.title").performClick(); compose.waitForIdle()
        compose.onNodeWithTag("videos.rename.field").performTextReplacement("Transport fixture 2")
        compose.onNodeWithTag("videos.rename.confirm").performClick()
        assertTrue(waitFor(10.0) { model.projectTitle == "Transport fixture 2" && !model.busy })
        assertTrue("still playing after the rename", main { model.isPlaying })
        assertEquals("no still rendered", stills, main { model.previewLog.count { it.second == null } })
        assertNotEquals(revision, main { model.snapshot.optString("revision") })
        compose.waitForIdle()
        assertTrue(compose.onNodeWithTag("videos.editor.title", useUnmergedTree = true).fetchSemanticsNode().config
            .getOrNull(SemanticsProperties.ContentDescription).orEmpty().contains("Transport fixture 2"))
        main { model.pausePlayback() }
        assertTrue(waitFor(10.0) { !model.busy })
        // Same name, blank: nothing changes, nothing is called.
        val after = main { model.snapshot.optString("revision") }
        main { model.rename("Transport fixture 2") }?.let { job -> assertTrue(waitFor(10.0) { !job.isActive }) }
        assertNull(main { model.rename("   ") })
        assertEquals(after, main { model.snapshot.optString("revision") })
        assertEquals("Transport fixture 2", main { model.projectTitle })
        // Busy (a frame step running): queued, then applied.
        main { model.run("playhead.step", JSONObject().put("frames", 1)); assertTrue(model.busy); model.rename("Queued name") }
        assertTrue(waitFor(10.0) { model.projectTitle == "Queued name" && !model.busy })
    }

    /** A 360 × 800 phone with "Updated by Senko" up: the banner floats over the monitor, and the first clip is inside the
     *  timeline panel (I1). */
    @Test fun timelineShowsTracksOnAPhoneWithTheBanner() {
        main { model.senkoBannerMillis = 600_000; width = 360; height = 800; model.showSenkoUpdate() }
        compose.waitForIdle()
        assertTrue(exists("videos.editor.senkoBanner"))
        val panel = bounds("videos.timeline.panel")
        val clip = compose.onNode(androidx.compose.ui.test.hasContentDescription("Color Matte", substring = true), useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
            .let { Rect(it.left / density, it.top / density, it.right / density, it.bottom / density) }
        assertTrue("clip $clip inside panel $panel", clip.top >= panel.top - 0.5f && clip.bottom <= panel.bottom + 0.5f)
        // The banner covers the monitor, not the timeline, and moves nothing: the panel is where it is without it.
        assertTrue(bounds("videos.editor.senkoBanner").bottom <= bounds("videos.monitor").bottom)
        main { model.dismissSenkoUpdate() }
        compose.waitForIdle()
        assertEquals("the banner pushes nothing", panel.top, bounds("videos.timeline.panel").top, 0.5f)
        // The monitor's 16:9 frame fits the 336 dp column (no letterbox bars from the full width).
        assertTrue(bounds("videos.monitor").height <= 336f * 9 / 16 + 0.6f)
    }

    /** "Editing…" only while the project changes (M2): a frame step keeps "Saved". */
    @Test fun saveStateIgnoresPlayheadMoves() {
        main { model.run("playhead.step", JSONObject().put("frames", 1)); assertTrue(model.busy); assertFalse("a frame step is not an edit", model.saveState.first) }
        assertTrue(waitFor(10.0) { !model.busy })
        main { model.run("file.newColorMatte", JSONObject().put("color", "#AF451F").put("seconds", 1)); assertTrue("an edit is", model.saveState.first) }
        assertTrue(waitFor(10.0) { !model.busy })
        compose.waitForIdle()
        assertEquals("Saved", text("videos.editor.saveState"))
    }

    /** Tool icons are ink; ember only for the selected tool (over its 12 % ember fill). */
    @Test fun toolStripInkWithEmberSelection() {
        compose.waitForIdle()
        fun count(tag: String, color: Color): Int {
            val image = compose.onNodeWithTag(tag, useUnmergedTree = true).captureToImage()
            val pixels = image.toPixelMap()
            var n = 0
            for (x in 0 until image.width) for (y in 0 until image.height) if (pixels[x, y].near(color)) n++
            return n
        }
        // Unselected and enabled: ink, no ember.
        assertTrue("audio draws in ink", count("videos.tool.audio", scheme.onSurface) > 10)
        assertEquals("an unselected tool has no ember", 0, count("videos.tool.audio", scheme.primary))
        assertEquals("an unselected tool has no ember", 0, count("videos.tool.media", scheme.primary))
        compose.onNodeWithTag("videos.tool.media").performClick()
        assertTrue(waitUntil(5.0) { exists("videos.panel.header") })
        compose.waitForIdle()
        assertTrue("the selected tool is ember", count("videos.tool.media", scheme.primary) > 10)
        assertEquals("the selected tool has no ink", 0, count("videos.tool.media", scheme.onSurface))
        assertTrue("other tools stay ink", count("videos.tool.audio", scheme.onSurface) > 10)
        compose.onNodeWithTag("videos.panel.close").performClick()
        assertTrue(waitUntil(5.0) { !exists("videos.panel.header") })
    }

    /** The Effects tool shows a filter, never a sparkle (Senko's mark is for Senko's own features). */
    @Test fun effectsIconIsNotSparkle() {
        val icons = compose.onAllNodes(SemanticsMatcher.keyIsDefined(VideoToolIconKey), useUnmergedTree = true).fetchSemanticsNodes().map { it.config[VideoToolIconKey] }
        assertEquals(6, icons.size)
        assertTrue(icons.toString(), icons.none { "AutoAwesome" in it })
        // The Style stacked tool carries the key on its own tagged node (it was a child of the tagged button before).
        val effects = compose.onNode(SemanticsMatcher.keyIsDefined(VideoToolIconKey) and hasTestTag("videos.tool.effects"), useUnmergedTree = true)
            .fetchSemanticsNode().config[VideoToolIconKey]
        assertEquals("Outlined.Tonality", effects)
        assertEquals("Effects does not look like Media", 6, icons.toSet().size)
    }

    /** "Updated by Senko": picture-neutral moves keep it (it steps aside while a selected clip's preview handles show, and
     *  comes back when they go: VideosModel.showsSenkoNotice); the person's own edit ends it and a stale Undo does nothing;
     *  the banner's Undo takes back the change that raised it. */
    @Test fun senkoBannerUndoOnlyForTheAgentsChange() {
        main { model.senkoBannerMillis = 600_000 }
        main { model.showSenkoUpdate() }
        compose.waitForIdle()
        assertTrue(exists("videos.editor.senkoBanner"))
        val clip = main { model.tracks.flatMap { it.optJSONArray("items").objects() }.first().getLong("clip") }
        main { model.run("timeline.select", JSONObject().put("clips", JSONArray().put(clip))) }
        assertTrue(waitFor(10.0) { !model.busy })
        compose.waitForIdle()
        // The selection puts the clip's handles on the preview: the banner would sit on them, so it steps aside.
        assertTrue("the preview's handles show", waitFor(10.0) { model.previewToolActive })
        compose.waitForIdle()
        assertFalse("hidden while the preview's handles show", exists("videos.editor.senkoBanner"))
        assertTrue("still raised", main { model.senkoUpdate })
        // Deselecting takes the handles away: the banner is back (a selection is not an own edit).
        main { model.run("timeline.select", JSONObject().put("clips", JSONArray())) }
        assertTrue(waitFor(10.0) { !model.busy && !model.previewToolActive })
        compose.waitForIdle()
        assertTrue("back once the handles go", exists("videos.editor.senkoBanner"))
        val media = main { model.media.size }
        main { model.run("file.newColorMatte", JSONObject().put("color", "#AF451F").put("seconds", 2)) }
        assertTrue(waitFor(10.0) { !model.busy && model.media.size == media + 1 })
        compose.waitForIdle()
        assertFalse("an own edit ends the banner", exists("videos.editor.senkoBanner"))
        main { model.undoSenkoUpdate() }
        assertTrue(waitFor(10.0) { !model.busy })
        assertEquals("a stale Undo does nothing", media + 1, main { model.media.size })
        // Raised for the matte (as if the agent had added it): its Undo takes the matte back.
        main { model.showSenkoUpdate() }
        compose.waitForIdle()
        compose.onNodeWithTag("videos.editor.senkoBanner.undo").performClick()
        assertTrue(waitFor(10.0) { !model.busy && model.media.size == media })
        compose.waitForIdle()
        assertFalse(exists("videos.editor.senkoBanner"))
    }

    // Banner Undo for a whole agent run (V5 Task 9). iOS twins: VideosChromeTests and VideosUITests testBannerUndo*.

    private fun history(key: String) = main { model.snapshot.optJSONObject("history")?.optJSONArray(key)?.length() ?: 0 }
    /** V1's clip count, read on the main thread ([waitFor]'s condition already is). */
    private fun v1ClipsNow() = model.sequence.optJSONArray("video")!!.optJSONObject(0)!!.optJSONArray("items")!!.length()
    private fun v1Clips() = main { v1ClipsNow() }

    /** The agent (senko-videos, action 16) cuts V1 at [frame], as its tool does, and posts the change; the banner shows. */
    private fun agentCut(frame: Long) {
        val library = File(app.filesDir, "Videos").path
        fun agent(vararg args: String): JSONObject {
            val reply = NativeVideos.call(16, 0, 0, JSONObject().put("library", library).put("args", JSONArray(args.toList())).toString().toByteArray())
            assertEquals(String(reply.bytes), 0, reply.status)
            return JSONObject(String(reply.bytes))
        }
        val before = main { model.snapshot.optLong("revision") }
        val inspected = agent("inspect", root.name)
        val version = inspected.optString("version").ifEmpty { inspected.optJSONObject("output")?.optString("version").orEmpty() }
        val ticks = main { model.ticksPerFrame }
        agent("run", root.name, JSONObject().put("version", version).put("id", "timeline.razor").put("params", JSONObject().put("time", frame * ticks).put("track", "V1")).toString())
        VideoUpdates.changed()
        assertTrue("the banner shows after the agent's cut", waitFor(10.0) { model.senkoUpdate && !model.busy && model.snapshot.optLong("revision") != before })
    }

    /** Three agent steps while the banner is up: its Undo takes all three back in one History jump. */
    @Test fun bannerUndoRevertsWholeAgentRun() {
        main { model.senkoBannerMillis = 600_000 }
        val clips = v1Clips(); val start = history("past")
        for (frame in listOf(24L, 48L, 72L)) agentCut(frame)
        assertEquals(clips + 3, v1Clips())
        assertEquals(start + 3, history("past"))
        compose.waitForIdle()
        compose.onNodeWithTag("videos.editor.senkoBanner.undo").performClick()
        assertTrue("clips ${v1Clips()}, was $clips", waitFor(10.0) { !model.busy && v1ClipsNow() == clips })
        assertEquals("History is back where the run started", start, history("past"))
        assertEquals("the run's steps are redo steps", 3, history("redo"))
        assertNull(main { model.error })
        compose.waitForIdle()
        assertFalse(exists("videos.editor.senkoBanner"))
    }

    /** An own edit between agent steps ends the run: the banner that comes back takes back only the agent step after it. */
    @Test fun bannerUndoAfterOwnEditOnlyLastStep() {
        main { model.senkoBannerMillis = 600_000 }
        val clips = v1Clips()
        agentCut(24); agentCut(48)
        main { model.run("timeline.razor", JSONObject().put("time", 72 * model.ticksPerFrame).put("track", "V1")) }
        assertTrue(waitFor(10.0) { !model.busy })
        assertFalse("an own edit dismisses the banner", main { model.senkoUpdate })
        val beforeLast = history("past")
        agentCut(96)
        assertEquals(clips + 4, v1Clips())
        compose.waitForIdle()
        compose.onNodeWithTag("videos.editor.senkoBanner.undo").performClick()
        assertTrue("clips ${v1Clips()}, want ${clips + 3}", waitFor(10.0) { !model.busy && v1ClipsNow() == clips + 3 })
        assertEquals("only the agent's last step is undone", beforeLast, history("past"))
        assertNull(main { model.error })
    }

    /** A full History (50 steps): `past` stops growing, so the run is counted by `history.serial`; the jump still lands
     *  right before the run. */
    @Test fun bannerUndoOnAFullHistory() {
        main { model.senkoBannerMillis = 600_000 }
        val fill = (0 until 49).map { "file.newColorMatte" to JSONObject().put("color", "#AF451F").put("seconds", 1) }
        main { model.runAll(fill) }
        assertTrue(waitFor(60.0) { !model.busy })
        assertEquals(49, history("past"))
        val clips = v1Clips()
        for (frame in listOf(24L, 48L, 72L)) agentCut(frame)
        assertEquals("History is full", VideoSenkoRun.HISTORY_LIMIT, history("past"))
        main { model.undoSenkoUpdate() }
        assertTrue("clips ${v1Clips()}, was $clips", waitFor(10.0) { !model.busy && v1ClipsNow() == clips })
        assertEquals(VideoSenkoRun.HISTORY_LIMIT - 3, history("past"))
        assertNull(main { model.error })
    }

    /** ⋯ › Delete Video… › Delete: the folder goes first, then the editor closes to the library. */
    @Test fun deleteOpenProjectFromMore() {
        compose.onNodeWithTag("videos.more").performClick(); compose.waitForIdle()
        compose.onNodeWithTag("videos.menu.deleteVideo").performClick(); compose.waitForIdle()
        compose.onNodeWithTag("videos.delete.confirm").performClick()
        assertTrue(waitFor(10.0) { !model.open && !model.busy })
        assertFalse("the folder is gone", root.exists())
        assertTrue(main { model.projects.none { it.root.name == root.name } })
        assertTrue("nothing left behind", File(app.filesDir, "Videos").listFiles().orEmpty().none { it.name.startsWith(".deleting-") })
        compose.waitForIdle()
        assertTrue(exists("videos.add"))
    }

    /**
     * Screenshots for review (run with -Pandroid.testInstrumentationRunnerArguments.videosShots=1): header, title row, Share,
     * ⋯ and the banner, in English and German, saved to /data/local/tmp/videos-v2-*.png.
     */
    @Test fun chromeTour() {
        org.junit.Assume.assumeTrue(InstrumentationRegistry.getArguments().getString("videosShots") == "1")
        main { model.senkoBannerMillis = 600_000 }
        val prefix = InstrumentationRegistry.getArguments().getString("videosShotsPrefix") ?: "phone"
        for (lang in listOf("en", "de")) {
            main { language = lang; model.showSenkoUpdate() }
            compose.waitForIdle(); Thread.sleep(800)
            shot("$prefix-$lang-editor")
            compose.onNodeWithTag("videos.share").performClick(); compose.waitForIdle(); Thread.sleep(500)
            shot("$prefix-$lang-share")
            compose.onNodeWithTag("videos.share.h264").performClick(); compose.waitForIdle(); Thread.sleep(500)
            shot("$prefix-$lang-share-action")
            back(); compose.waitForIdle()
            compose.onNodeWithTag("videos.more").performClick(); compose.waitForIdle(); Thread.sleep(500)
            shot("$prefix-$lang-more")
            back(); compose.waitForIdle()
            compose.onNodeWithTag("videos.editor.title").performClick(); compose.waitForIdle(); Thread.sleep(800)
            shot("$prefix-$lang-rename")
            compose.onNodeWithTag("videos.rename.cancel").performClick(); compose.waitForIdle()
            // The strip's far end (it scrolls when a label would not fit whole).
            if (runCatching { compose.onNodeWithTag("videos.tool.tools").performScrollTo() }.isSuccess) {
                compose.waitForIdle(); Thread.sleep(500)
                shot("$prefix-$lang-strip-end")
                compose.onNodeWithTag("videos.tool.media").performScrollTo(); compose.waitForIdle()
            }; compose.waitForIdle()
            main { model.dismissSenkoUpdate() }
        }
    }

    /** Back closes the open menu or dialog (with none open it would close the editor). */
    private fun back() { instrumentation.sendKeyDownUpSync(android.view.KeyEvent.KEYCODE_BACK); compose.waitForIdle() }

    private fun shot(name: String) {
        instrumentation.uiAutomation.executeShellCommand("screencap -p /data/local/tmp/videos-v2-$name.png").close()
        Thread.sleep(1500)
    }

    private fun ImageBitmap.pixel(x: Int, y: Int) = toPixelMap(x, y, 1, 1)[0, 0]
    /** Antialiased glyph edges need some slack; the container must match within a few levels,
     *  since the quiet surface (F0EADF) and the olive (E6E8D7) are close. */
    private fun Color.near(other: Color, tolerance: Float = 0.04f) = abs(red - other.red) < tolerance && abs(green - other.green) < tolerance && abs(blue - other.blue) < tolerance && alpha > 0.95f
    private companion object { const val EXACT = 0.015f }
}

private fun androidx.compose.ui.test.junit4.ComposeContentTestRule.onAllNodesWithTagCount(tag: String) =
    onAllNodes(androidx.compose.ui.test.hasTestTag(tag), useUnmergedTree = true).fetchSemanticsNodes().size
