package com.usesenko.app.videos

import android.app.Application
import android.graphics.Bitmap
import android.os.SystemClock
import android.view.View
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipe
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.lifecycle.ViewModelProvider
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import kotlin.math.abs

/**
 * The real VideosActivity (V4 final review M1, M2), on the "Transport fixture"-shaped project (1280×720 at 24 fps, a 6 s
 * matte under a 2 s "Senko" title, playhead at 12). The other device tests compose VideosScreen in the test activity, so
 * they never see the manifest's window settings nor a recreate.
 */
@RunWith(AndroidJUnit4::class)
class VideosActivityDeviceTest {
    @get:Rule val compose = createEmptyComposeRule()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as Application
    private val dp get() = instrumentation.targetContext.resources.displayMetrics.density

    private fun <T> main(block: () -> T): T {
        if (android.os.Looper.myLooper() == android.os.Looper.getMainLooper()) return block()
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

    private fun settle() { compose.waitForIdle(); Thread.sleep(500); compose.waitForIdle() }

    private fun shot(name: String) {
        settle()
        val dir = File(app.getExternalFilesDir(null), "shots").apply { mkdirs() }
        val file = File(dir, "${InstrumentationRegistry.getArguments().getString("videosShotPrefix").orEmpty()}$name.png")
        file.outputStream().use { instrumentation.uiAutomation.takeScreenshot().compress(Bitmap.CompressFormat.PNG, 100, it) }
        android.os.ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand("cp ${file.path} /data/local/tmp/videos-shots/")).use { it.readBytes() }
    }

    /** Opens the fixture in a launched VideosActivity and runs [body] with its model. */
    private fun shell(command: String) = android.os.ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).use { it.readBytes() }

    /** [widthDp]: the display's density set so the window is that many dp wide (the tour's 360 dp phone), reset after. */
    private fun withEditor(widthDp: Int? = null, body: (ActivityScenario<VideosActivity>, VideosModel) -> Unit) {
        val root = videoFixture(app, "Activity fixture", 12, width = 1280, height = 720, matteSeconds = 6)
        var model: VideosModel? = null
        if (widthDp != null) {
            val width = instrumentation.targetContext.resources.displayMetrics.widthPixels
            shell("wm density ${width * 160 / widthDp}"); Thread.sleep(1500)
        }
        try {
            ActivityScenario.launch(VideosActivity::class.java).use { scenario ->
                scenario.onActivity { model = ViewModelProvider(it)[VideosModel::class.java] }
                val videos = model!!
                main { videos.open(VideoProject(root, "Activity fixture", root.lastModified(), 6.0, File(root, "thumbnail.png"))) }
                assertTrue(videos.error ?: "open timed out", waitFor(30.0) { videos.open && !videos.busy })
                settle()
                body(scenario, videos)
                main { videos.playback.stop() }
                waitFor(10.0) { !videos.busy }
                main { videos.close() }
                waitFor(10.0) { !videos.open && !videos.busy }
            }
        } finally {
            if (widthDp != null) { shell("wm density reset"); Thread.sleep(1500) }
            root.deleteRecursively()
        }
    }

    /**
     * A recreated activity (process death, or a config change the manifest doesn't take) keeps the timeline's zoom and
     * leading frame. The fresh Timeline's first composition must not page along to the playhead: with the leading frame
     * past it, a first-emission follow wrote a frame from the unmeasured viewport (32 → 6). iOS has no twin: its follow is an
     * `onChange`, which never fires on appear.
     */
    @Test fun recreateKeepsZoomAndLeadingFrame() = withEditor { scenario, videos ->
        repeat(3) { compose.onNodeWithTag("videos.timeline.zoomIn", useUnmergedTree = true).performClick(); compose.waitForIdle() }
        assertEquals(8.0, main { videos.timelineZoom }, 0.0)
        // Pan (on the tracks, below the ruler, which scrubs) until the leading frame is well past the playhead (12).
        repeat(4) {
            if (main { videos.timelineLeadingFrame } >= 20) return@repeat
            val panel = compose.onNodeWithTag("videos.timeline.panel", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
            val ruler = compose.onNodeWithTag("videos.timeline.ruler", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
            val y = ruler.bottom + 30 * dp - panel.top
            compose.onNodeWithTag("videos.timeline.panel", useUnmergedTree = true).performTouchInput {
                swipe(Offset(width - 24 * dp, y), Offset(width - 24 * dp - 160 * dp, y), 400)
            }
            settle()
        }
        val leading = main { videos.timelineLeadingFrame }
        assertTrue("the pan passed the playhead: leading $leading", leading > 13)
        assertEquals(12L, main { videos.frame })

        scenario.recreate()
        scenario.onActivity { assertTrue("the model survives", ViewModelProvider(it)[VideosModel::class.java] === videos) }
        settle()
        assertEquals("the zoom", 8.0, main { videos.timelineZoom }, 0.0)
        val after = main { videos.timelineLeadingFrame }
        assertTrue("the leading frame $leading → $after", abs(after - leading) <= 1)
    }

    /**
     * Typing in the Title panel raises the soft keyboard without panning the window (adjustResize): the editor's bar stays
     * where it was, under the status bar, and the panel lifts itself (imePadding) instead.
     */
    @Test fun titleTypingKeepsWindowInPlace() = withEditor { scenario, videos ->
        // `-e videosLandscape true`: the same in landscape (instrumentation resets `wm user-rotation`, so the activity asks).
        if (InstrumentationRegistry.getArguments().getString("videosLandscape") == "true") {
            scenario.onActivity { it.requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE }
            assertTrue("landscape", waitFor(10.0) { videos.layoutMode == VideosLayoutMode.LANDSCAPE }); settle()
        }
        lateinit var content: View
        scenario.onActivity { content = it.findViewById(android.R.id.content) }
        fun screenTop() = main { IntArray(2).also { content.getLocationOnScreen(it) }[1] }
        fun barTop() = compose.onNodeWithTag("videos.editor.bar", useUnmergedTree = true).fetchSemanticsNode().boundsInWindow.top
        fun keyboardUp() = main { ViewCompat.getRootWindowInsets(content)?.isVisible(WindowInsetsCompat.Type.ime()) == true }
        val statusBottom = main { ViewCompat.getRootWindowInsets(content)!!.getInsets(WindowInsetsCompat.Type.statusBars()).top }
        val restTop = screenTop()
        val restBar = barTop()
        val title = main { VideoTitleModel.firstTitle(videos.sequence.optJSONArray("video")!!.optJSONObject(1)!!.optJSONArray("items")!!.optJSONObject(0)) }
        assertNotNull(title)
        main { videos.titles.openPanel(title!!) }
        assertTrue("the Title panel", waitFor(10.0) { videos.titlePanelOpen }); settle()
        compose.onNodeWithTag("videos.panel.title.text", useUnmergedTree = true).performScrollTo().performClick()
        assertTrue("the soft keyboard shows", waitFor(10.0) { keyboardUp() })
        settle()
        shot("m2-title-panel-typing")
        assertEquals("the window is not panned over the keyboard", restTop, screenTop())
        assertEquals("the bar stays put", restBar, barTop(), 0.5f)
        assertTrue("the bar (${barTop()}) under the status bar ($statusBottom)", barTop() + restTop >= statusBottom - 0.5f)
        main { videos.titles.end() }
    }

    /**
     * Ask Senko's panel on a phone (phase 4): its field takes the keyboard without panning the window; the sheet rides above
     * the keyboard (its own overlap, the editor isn't IME-padded), the bar stays under the status bar, and the sheet stays
     * under the bar.
     */
    @Test fun askTypingKeepsWindowInPlace() = withEditor { scenario, videos ->
        lateinit var content: View
        scenario.onActivity { content = it.findViewById(android.R.id.content) }
        fun screenTop() = main { IntArray(2).also { content.getLocationOnScreen(it) }[1] }
        fun window(tag: String) = compose.onNodeWithTag(tag, useUnmergedTree = true).fetchSemanticsNode().boundsInWindow
        fun keyboardUp() = main { ViewCompat.getRootWindowInsets(content)?.isVisible(WindowInsetsCompat.Type.ime()) == true }
        val restTop = screenTop()
        val restBar = window("videos.editor.bar").top
        val strip = window("videos.toolStrip")
        compose.onNodeWithTag("videos.ask", useUnmergedTree = true).performClick()
        assertTrue("the panel opens", waitFor(10.0) { videos.askOpen })
        val deadline = SystemClock.uptimeMillis() + 20_000
        while (compose.onAllNodes(androidx.compose.ui.test.hasTestTag("videos.ask.field"), useUnmergedTree = true).fetchSemanticsNodes().isEmpty() &&
            SystemClock.uptimeMillis() < deadline) { Thread.sleep(100); compose.waitForIdle() }
        compose.onNodeWithTag("videos.ask.field", useUnmergedTree = true).performClick()
        assertTrue("the soft keyboard shows", waitFor(10.0) { keyboardUp() })
        // The sheet rises over the keyboard (well above the strip's place).
        var panel = window("videos.ask.panel")
        val rise = SystemClock.uptimeMillis() + 10_000
        while (panel.bottom >= strip.top - 150 * dp && SystemClock.uptimeMillis() < rise) { Thread.sleep(100); compose.waitForIdle(); panel = window("videos.ask.panel") }
        assertTrue("the sheet rides above the keyboard: $panel strip $strip", panel.bottom < strip.top - 150 * dp)
        settle()
        shot("p4-ask-panel-compact-typing")
        assertEquals("the window is not panned over the keyboard", restTop, screenTop())
        assertEquals("the bar stays put", restBar, window("videos.editor.bar").top, 0.5f)
        assertTrue("the sheet under the bar", window("videos.ask.panel").top >= window("videos.editor.bar").bottom - 0.5f)
        main { videos.closeAsk() }
    }

    /**
     * The same in landscape (R10 round): the real activity turned to landscape, the panel's field takes the keyboard without
     * panning the window, and the composer (one row in this short window) stays whole above the keyboard.
     */
    @Test fun askTypingKeepsTheComposerAboveTheKeyboardInLandscape() = withEditor { scenario, videos ->
        scenario.onActivity { it.requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE }
        assertTrue("landscape", waitFor(10.0) { videos.layoutMode == VideosLayoutMode.LANDSCAPE }); settle()
        lateinit var content: View
        scenario.onActivity { content = it.findViewById(android.R.id.content) }
        fun screenTop() = main { IntArray(2).also { content.getLocationOnScreen(it) }[1] }
        fun window(tag: String) = compose.onNodeWithTag(tag, useUnmergedTree = true).fetchSemanticsNode().boundsInWindow
        fun imeTop() = main { content.rootView.height - (ViewCompat.getRootWindowInsets(content)?.getInsets(WindowInsetsCompat.Type.ime())?.bottom ?: 0) }
        fun keyboardUp() = main { ViewCompat.getRootWindowInsets(content)?.isVisible(WindowInsetsCompat.Type.ime()) == true }
        try {
            val restTop = screenTop()
            compose.onNodeWithTag("videos.ask", useUnmergedTree = true).performClick()
            assertTrue("the panel opens", waitFor(10.0) { videos.askOpen })
            val deadline = SystemClock.uptimeMillis() + 20_000
            while (compose.onAllNodes(androidx.compose.ui.test.hasTestTag("videos.ask.field"), useUnmergedTree = true).fetchSemanticsNodes().isEmpty() &&
                SystemClock.uptimeMillis() < deadline) { Thread.sleep(100); compose.waitForIdle() }
            compose.onNodeWithTag("videos.ask.field", useUnmergedTree = true).performClick()
            assertTrue("the soft keyboard shows", waitFor(10.0) { keyboardUp() })
            var composer = window("videos.ask.composer")
            val rise = SystemClock.uptimeMillis() + 10_000
            while (composer.bottom > imeTop() + 1 && SystemClock.uptimeMillis() < rise) { Thread.sleep(100); compose.waitForIdle(); composer = window("videos.ask.composer") }
            settle()
            composer = window("videos.ask.composer")
            shot("p4-ask-panel-landscape-typing")
            assertTrue("the composer above the keyboard: $composer, keyboard at ${imeTop()}", composer.bottom <= imeTop() + 1 && composer.top >= 0f)
            assertEquals("the window is not panned over the keyboard", restTop, screenTop())
            main { videos.closeAsk() }
        } finally {
            scenario.onActivity { it.requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED }
        }
    }

    /**
     * A chat-list row's intent (VideosActivity.intent with ask, as VideosEditorDocuments sends it): the project opens with
     * Ask Senko's panel at half, its chat on the DEBUG `videosAskFake` script.
     */
    @Test fun aChatListIntentOpensTheProjectWithThePanel() {
        val root = videoFixture(app, "Intent fixture", 12, width = 1280, height = 720, matteSeconds = 6)
        val script = org.json.JSONArray().put(org.json.JSONObject().put("tool", org.json.JSONObject().put("action", "outline")))
            .put(org.json.JSONObject().put("text", "I read the project."))
        val intent = VideosActivity.intent(instrumentation.targetContext, java.util.UUID.fromString(root.name), ask = true)
            .putExtra(VideosActivity.EXTRA_FAKE_ASK, script.toString())
        try {
            ActivityScenario.launch<VideosActivity>(intent).use { scenario ->
                var model: VideosModel? = null
                scenario.onActivity { model = ViewModelProvider(it)[VideosModel::class.java] }
                val videos = model!!
                assertTrue(videos.error ?: "the project opens", waitFor(30.0) { videos.open && videos.projectID?.toString() == root.name && !videos.busy })
                // The panel opens on the screen's next frames (its effect takes the request): let the compose clock run.
                val deadline = SystemClock.uptimeMillis() + 20_000
                while (!main { videos.askOpen && videos.askPanel.session?.vm?.value != null } && SystemClock.uptimeMillis() < deadline) {
                    compose.waitForIdle(); Thread.sleep(100)
                }
                assertTrue("with the panel", main { videos.askOpen && videos.askPanel.session?.vm?.value != null })
                assertTrue("on the fake script", main { videos.askProviderOverride } != null)
                assertEquals("the request was taken", null, main { videos.askWhenOpened })
                settle()
                assertTrue(compose.onAllNodes(androidx.compose.ui.test.hasTestTag("videos.ask.panel"), useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty())
                // The open by id knows only the folder: the editor and the panel's context line still show the real title.
                assertEquals("Intent fixture", main { videos.projectTitle })
                compose.onNodeWithTag("videos.editor.title", useUnmergedTree = true)
                    .assert(androidx.compose.ui.test.hasContentDescription("Intent fixture"))
                compose.onNodeWithTag("videos.ask.context", useUnmergedTree = true)
                    .assert(androidx.compose.ui.test.hasText("Intent fixture", substring = true))
                main { videos.closeAsk() }
                main { videos.close() }
                waitFor(20.0) { !videos.open && !videos.busy }
            }
        } finally {
            root.deleteRecursively()
        }
    }

    private fun exists(tag: String) = compose.onAllNodes(androidx.compose.ui.test.hasTestTag(tag), useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty()

    private fun modelOf(scenario: ActivityScenario<VideosActivity>): VideosModel {
        var model: VideosModel? = null
        scenario.onActivity { model = ViewModelProvider(it)[VideosModel::class.java] }
        return model!!
    }

    /** Waits for project [root]'s editor; the project list never shows on the way. */
    private fun waitForProject(videos: VideosModel, root: File) = compose.waitUntil(30_000) {
        org.junit.Assert.assertFalse("the project list never shows", exists("videos.add"))
        videos.open && videos.projectID?.toString() == root.name && !videos.busy && exists("videos.editor.done")
    }

    private fun waitUntilFinished(scenario: ActivityScenario<VideosActivity>) {
        // Through the rule: it owns the recomposition clock, so a plain sleep would never let the screen react.
        runCatching { compose.waitUntil(15_000) { scenario.state == androidx.lifecycle.Lifecycle.State.DESTROYED } }
        assertEquals("closing leaves the activity", androidx.lifecycle.Lifecycle.State.DESTROYED, scenario.state)
    }

    private fun projectIntent(root: File) = VideosActivity.intent(instrumentation.targetContext, java.util.UUID.fromString(root.name))

    /** A project asked for by itself (a chat-list row) has no list around it: closing it goes back, after a rotation too.
     *  iOS twin: VideosPresenterTests. */
    @Test fun closingAProjectOpenedFromAChatRowLeavesTheActivity() {
        val root = videoFixture(app, "Row fixture", 12)
        try {
            for (recreated in listOf(false, true)) ActivityScenario.launch<VideosActivity>(projectIntent(root)).use { scenario ->
                waitForProject(modelOf(scenario), root)
                if (recreated) { scenario.recreate(); waitForProject(modelOf(scenario), root) }
                compose.onNodeWithTag("videos.editor.done", useUnmergedTree = true).performClick()
                waitUntilFinished(scenario)
            }
        } finally { root.deleteRecursively() }
    }

    /** The other project closes first, which must not read as this one closing. */
    @Test fun anotherProjectAskedForReplacesTheOpenOne() {
        val first = videoFixture(app, "First fixture", 12)
        val second = videoFixture(app, "Second fixture", 12)
        try {
            ActivityScenario.launch<VideosActivity>(projectIntent(first)).use { scenario ->
                val videos = modelOf(scenario)
                waitForProject(videos, first)
                main { videos.openID(java.util.UUID.fromString(second.name)) }
                waitForProject(videos, second)
                assertEquals(androidx.lifecycle.Lifecycle.State.RESUMED, scenario.state)
                compose.onNodeWithTag("videos.editor.done", useUnmergedTree = true).performClick()
                waitUntilFinished(scenario)
            }
        } finally { first.deleteRecursively(); second.deleteRecursively() }
    }

    /** A project deleted since it was asked for leaves no empty screen behind. */
    @Test fun aMissingProjectLeavesTheActivity() {
        ActivityScenario.launch<VideosActivity>(VideosActivity.intent(instrumentation.targetContext, java.util.UUID.randomUUID())).use { waitUntilFinished(it) }
    }

    /**
     * History's sheet (⋯ › History) clears the navigation bar (V4 final review M3): with five steps (the tour's "5 edits")
     * on a 360 dp phone, the current (last) row's foot is at or above the navigation bar's top.
     */
    @Test fun historySheetLastRowClearsNavigationBar() = withEditor(widthDp = 360) { scenario, videos ->
        val tpf = main { videos.ticksPerFrame }
        for (k in 1..5) {
            val frame = 20L * k
            val clip = main { videos.sequence.optJSONArray("video")!!.optJSONObject(0)!!.optJSONArray("items").objects() }
                .filter { it.optLong("startFrame") <= frame }.maxBy { it.optLong("startFrame") }.getLong("clip")
            main { videos.run("timeline.razor", org.json.JSONObject().put("time", frame * tpf).put("clip", clip)) }
            assertTrue(videos.error ?: "split $k", waitFor(15.0) { !videos.busy })
        }
        settle()
        compose.onNodeWithTag("videos.more", useUnmergedTree = true).performClick(); settle()
        compose.onNodeWithTag("videos.menu.history", useUnmergedTree = true).performClick(); settle()
        Thread.sleep(600); compose.waitForIdle()
        var screen = 0; var navigation = 0
        scenario.onActivity {
            screen = it.windowManager.currentWindowMetrics.bounds.height()
            navigation = ViewCompat.getRootWindowInsets(it.window.decorView)!!.getInsets(WindowInsetsCompat.Type.navigationBars()).bottom
        }
        assertTrue("a navigation bar ($navigation px)", navigation > 0)
        val row = compose.onNodeWithTag("videos.history.row.5", useUnmergedTree = true).fetchSemanticsNode()
        assertTrue("the last split is the current step", row.config.getOrNull(androidx.compose.ui.semantics.SemanticsProperties.Selected) == true)
        val bottom = row.positionOnScreen.y + row.size.height
        shot("m3-phone360-history-5-edits")
        assertTrue("the last row's foot ($bottom px) clears the navigation bar (${screen - navigation} px)", bottom <= screen - navigation + 0.5f)
        compose.onNodeWithTag("videos.history.done", useUnmergedTree = true).performClick(); settle()
    }
}
