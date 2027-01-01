package com.usesenko.app.videos

import android.app.Application
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.SystemClock
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.click
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.performTouchInput
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import kotlin.math.abs
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The tool forms in the control language through the real VideosScreen on a fixture (1280×720 at 24 fps, a matte under a
 * title): the eyedropper's round trip (arm, pick from the paused preview, Apply; Cancel; a tap on the surround), and,
 * with the `videosFormShots` instrumentation argument, a screenshot of every form (iOS: VideosUITests.testFormsTour).
 */
@RunWith(AndroidJUnit4::class)
class VideoFormsTest {
    @get:Rule val compose = createComposeRule()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as Application
    private val store = ViewModelStore()
    private lateinit var model: VideosModel
    private lateinit var root: File
    private var clip = 0L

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
    private fun idle() { compose.waitForIdle(); assertTrue(model.error ?: "busy", waitFor(20.0) { !model.busy }); compose.waitForIdle() }
    private fun exists(tag: String) = compose.onAllNodesWithTag(tag, useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty()
    private fun run(id: String, params: JSONObject) { main { model.run(id, params) }; idle() }

    @Before fun setUp() {
        root = videoFixture(app, "Forms fixture", 12, width = 1280, height = 720, matteSeconds = 6)
        model = main { ViewModelProvider(store, ViewModelProvider.AndroidViewModelFactory.getInstance(app))[VideosModel::class.java] }
        main { model.open(VideoProject(root, "Forms fixture", root.lastModified(), 6.0, File(root, "thumbnail.png"))) }
        assertTrue(model.error ?: "open timed out", waitFor(20.0) { model.open && !model.busy })
        compose.setContent { SenkoTheme(darkTheme = false) { Box(Modifier.fillMaxSize()) { VideosScreen(onClose = {}, model = model) } } }
        idle()
        clip = main { model.sequence.optJSONArray("video")!!.optJSONObject(0)!!.optJSONArray("items")!!.optJSONObject(0)!!.getLong("clip") }
        run("timeline.select", JSONObject().put("clips", JSONArray().put(clip)))
    }

    @After fun tearDown() {
        main { model.endSampling() }
        waitFor(10.0) { !model.busy }
        main { model.close() }
        waitFor(10.0) { !model.open && !model.busy }
        main { store.clear() }
        root.deleteRecursively()
    }

    /** Clip › [row]: the Clip panel, then one of its rows (by its string resource, so the tours run in any language). */
    private fun clipRow(row: Int) {
        val text = app.getString(row)
        // A form that closed went back to the Clip panel: it is already up.
        if (!exists("videos.clip.header")) { compose.onNodeWithTag("videos.tool.clip").performClick(); idle() }
        compose.onNode(hasText(text), useUnmergedTree = true).performScrollTo().performClick(); idle()
        assertTrue("$text opened", exists("videos.form"))
    }
    /** The panel's Cancel (a form) or Close. */
    private fun close() { compose.onNodeWithTag(listOf("studio.panel.cancel", "studio.panel.close").first(::exists)).performClick(); idle() }

    @Test fun eyedropperPicksFromThePreviewAndCancels() {
        run("effects.apply", JSONObject().put("clips", JSONArray().put(clip)).put("effect", "tint"))
        clipRow(R.string.videos_form_effect_controls)
        val row = "videos.form.effects.setParam.black"
        compose.onNodeWithTag("studio.panel.apply").assertIsNotEnabled()
        // Cancel: armed, then Cancel on the monitor's prompt picks nothing.
        compose.onNodeWithTag("$row.eyedropper").performScrollTo().performClick(); idle()
        assertEquals(row, main { model.samplingId })
        assertTrue("the monitor shows the crosshair state", exists("videos.preview.sampling"))
        compose.onNodeWithTag("videos.preview.sampling.cancel").performClick(); idle()
        assertNull(main { model.samplingId })
        assertFalse(exists("videos.preview.sampling"))
        compose.onNodeWithTag("studio.panel.apply").assertIsNotEnabled()
        // Pick: a tap on the picture (left of the title) takes the paused still's color there.
        compose.onNodeWithTag("$row.eyedropper").performScrollTo().performClick(); idle()
        val monitor = compose.onNodeWithTag("videos.preview.sampling", useUnmergedTree = true).fetchSemanticsNode().size
        val tap = Offset(monitor.width * 0.12f, monitor.height * 0.5f)
        val expected = main {
            val still = BitmapFactory.decodeByteArray(model.preview, 0, model.preview.size)
            val (x, y) = VideosChrome.imagePixel(tap.x, tap.y, monitor.width.toFloat(), monitor.height.toFloat(), still.width, still.height)!!
            still.getPixel(x, y)
        }
        compose.onNodeWithTag("videos.preview.sampling", useUnmergedTree = true).performTouchInput { click(tap) }
        idle()
        assertNull("a pick disarms", main { model.samplingId })
        compose.onNodeWithTag("studio.panel.apply").assertIsEnabled().performClick(); idle()
        assertFalse("Apply closes the form", exists("videos.form"))
        val black = main { model.selected!!.optJSONArray("effects").objects().first { it.optString("effect") == "tint" }.optJSONObject("params")!!.optJSONObject("black")!!.opt("value") }
        val rgba = black as JSONArray
        for ((index, shift) in listOf(16, 8, 0).withIndex()) {
            val want = ((expected shr shift) and 0xFF) / 255.0
            assertTrue("channel $index: ${rgba.getDouble(index)} vs $want", abs(rgba.getDouble(index) - want) < 0.01)
        }
    }

    // Effect Apply is one step (V5 Task 9). iOS twin: VideoControlsTests.testEffectApply*.

    private fun past() = main { model.snapshot.optJSONObject("history")!!.optJSONArray("past")!! }
    private fun tintIndexNow() = model.selected!!.optJSONArray("effects").objects().indexOfLast { it.optString("effect") == "tint" }
    private fun tintIndex() = main { tintIndexNow() }
    private fun tint(param: String) = main { model.selected!!.optJSONArray("effects").objects()[tintIndexNow()].optJSONObject("params")!!.optJSONObject(param)!!.opt("value").toString() }

    /** Three changed parameters, Apply: one History step "Edit Tint" (adding an effect is "Apply …"), and one Undo puts all three back. */
    @Test fun effectApplyIsOneUndoStep() {
        run("effects.apply", JSONObject().put("clips", JSONArray().put(clip)).put("effect", "tint"))
        val index = tintIndex()
        val start = past().length()
        val before = listOf("black", "white", "amount").map { tint(it) }
        var applied = false
        main {
            model.applyEffectParams(mapOf("black" to JSONArray(listOf(0.1, 0.2, 0.3, 1.0)), "white" to JSONArray(listOf(0.9, 0.8, 0.7, 1.0)), "amount" to 42.0),
                index, keyframe = false) { applied = true }
        }
        assertTrue(model.error ?: "apply timed out", waitFor(10.0) { applied && !model.busy })
        assertEquals("one step", start + 1, past().length())
        assertEquals("Edit Tint", past().optString(start))
        assertEquals(42.0, tint("amount").toDouble(), 0.001)
        assertNotEquals(before[0], tint("black"))
        assertNotEquals(before[1], tint("white"))
        run("edit.undo", JSONObject())
        assertEquals(start, past().length())
        assertEquals("one Undo restores all three", before, listOf("black", "white", "amount").map { tint(it) })
    }

    /** Through the form: Brightness and Contrast typed in Effect controls, then Apply (`studio.panel.apply`): one History
     *  step "Edit Brightness & Contrast", and one Undo puts both back. */
    @Test fun effectFormApplyIsOneUndoStep() {
        run("effects.apply", JSONObject().put("clips", JSONArray().put(clip)).put("effect", "brightness_contrast"))
        val start = past().length()
        fun value(param: String) = main {
            model.selected!!.optJSONArray("effects").objects().last { it.optString("effect") == "brightness_contrast" }
                .optJSONObject("params")?.optJSONObject(param)?.opt("value")?.toString()
        }
        val before = listOf(value("brightness"), value("contrast"))
        clipRow(R.string.videos_form_effect_controls)
        for ((param, typed) in listOf("brightness" to "20", "contrast" to "15")) {
            val field = compose.onNodeWithTag("videos.form.effects.setParam.$param.value", useUnmergedTree = true).performScrollTo()
            field.performClick(); field.performTextReplacement(typed); field.performImeAction(); compose.waitForIdle()
        }
        compose.onNodeWithTag("studio.panel.apply").assertIsEnabled().performClick(); idle()
        assertFalse("Apply closes the form", exists("videos.form"))
        assertEquals("one step", start + 1, past().length())
        assertEquals("Edit Brightness & Contrast", past().optString(start))
        assertEquals(20.0, value("brightness")!!.toDouble(), 0.001)
        assertEquals(15.0, value("contrast")!!.toDouble(), 0.001)
        run("edit.undo", JSONObject())
        assertEquals(start, past().length())
        assertEquals("one Undo restores both", before, listOf(value("brightness"), value("contrast")))
    }

    /** One changed parameter keeps the label; none sends nothing; a failing parameter applies nothing (all or nothing). */
    @Test fun effectApplyOneNoneAndFailure() {
        run("effects.apply", JSONObject().put("clips", JSONArray().put(clip)).put("effect", "tint"))
        val index = tintIndex()
        val start = past().length()
        main { model.applyEffectParams(mapOf("amount" to 30.0), index, keyframe = false) }; idle()
        assertEquals(start + 1, past().length())
        assertEquals("Edit Tint", past().optString(start))
        val revision = main { model.snapshot.optLong("revision") }
        var dismissed = false
        assertNull("no changes: nothing is sent", main { model.applyEffectParams(emptyMap(), index, keyframe = false) { dismissed = true } })
        assertTrue(dismissed)
        assertEquals(revision, main { model.snapshot.optLong("revision") })
        val black = tint("black")
        // Black goes first (paramInfo order) and is fine; Amount fails.
        main { model.applyEffectParams(mapOf("black" to JSONArray(listOf(0.5, 0.5, 0.5, 1.0)), "amount" to "bogus"), index, keyframe = false) }
        assertTrue(waitFor(10.0) { !model.busy })
        assertNotNull("the failure shows", main { model.error })
        assertEquals("nothing applied", start + 1, past().length())
        assertEquals("the good parameter didn't land either", black, tint("black"))
    }

    /** While sampling, a tap outside the monitor and the form (here Play) ends sampling and does nothing else. */
    @Test fun tapOutsideTheMonitorEndsSampling() {
        run("effects.apply", JSONObject().put("clips", JSONArray().put(clip)).put("effect", "tint"))
        clipRow(R.string.videos_form_effect_controls)
        compose.onNodeWithTag("videos.form.effects.setParam.black.eyedropper").performScrollTo().performClick(); idle()
        assertNotNull(main { model.samplingId })
        compose.onNodeWithTag("videos.transport.play", useUnmergedTree = true).performClick(); idle()
        assertNull("the tap ended sampling", main { model.samplingId })
        assertFalse("and did not start playback", main { model.isPlaying })
        assertTrue("the form stays open", exists("videos.form"))
    }

    /** Wide windows (an unfolded Fold): the form is a column beside the workspace; while sampling, the monitor and its
     *  Cancel are fully visible and the picture's centre can be picked. Skipped on a narrow screen. */
    @Test fun wideFormSitsBesideTheMonitor() {
        val metrics = app.resources.displayMetrics
        if (metrics.widthPixels / metrics.density < 700) return
        run("effects.apply", JSONObject().put("clips", JSONArray().put(clip)).put("effect", "tint"))
        clipRow(R.string.videos_form_effect_controls)
        compose.onNodeWithTag("videos.form.effects.setParam.black.eyedropper").performScrollTo().performClick(); idle()
        val panel = compose.onNodeWithTag("videos.form", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        val monitor = compose.onNodeWithTag("videos.monitor", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        val cancel = compose.onNodeWithTag("videos.preview.sampling.cancel", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        assertTrue("monitor $monitor beside panel $panel", monitor.right <= panel.left + 0.5f)
        assertTrue("Cancel $cancel inside the monitor $monitor", cancel.left >= monitor.left && cancel.right <= monitor.right && cancel.top >= monitor.top)
        compose.onNodeWithTag("videos.preview.sampling.cancel").assertIsDisplayed()
        compose.onNodeWithTag("videos.preview.sampling", useUnmergedTree = true).performTouchInput { click(center) }; idle()
        assertNull("the centre picks", main { model.samplingId })
        compose.onNodeWithTag("studio.panel.apply").assertIsEnabled()
    }

    @Test fun surroundTapKeepsTheEyedropperArmed() {
        var picked: Int? = null
        main { model.beginSampling("probe") { picked = it } }
        // A tall monitor letterboxes the 16:9 still: its top is the surround.
        assertFalse(main { model.sample(10f, 5f, 320f, 1000f) })
        assertEquals("probe", main { model.samplingId })
        assertNull(picked)
        assertTrue(main { model.sample(160f, 500f, 320f, 1000f) })
        assertNull(main { model.samplingId })
        assertNotNull(picked)
    }

    /** Runs a shell command and waits for it to finish. */
    private fun shell(command: String) {
        android.os.ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).use { it.readBytes() }
    }

    /** One screenshot to /data/local/tmp/videos-shots (out of the app's folder, which goes with the app when the run
     *  uninstalls it), named with the `videosShotPrefix` argument. */
    private fun shot(name: String) {
        compose.waitForIdle(); Thread.sleep(400)
        val dir = File(app.getExternalFilesDir(null), "shots").apply { mkdirs() }
        val prefix = InstrumentationRegistry.getArguments().getString("videosShotPrefix").orEmpty()
        val file = File(dir, "$prefix$name.png")
        file.outputStream().use { instrumentation.uiAutomation.takeScreenshot().compress(Bitmap.CompressFormat.PNG, 100, it) }
        shell("cp ${file.path} /data/local/tmp/videos-shots/")
    }

    /** `-e videosFormShots true`: the effect form and the armed eyedropper, at whatever size the device is (Fold open or
     *  closed, a phone in landscape). */
    @Test fun samplingTour() {
        if (InstrumentationRegistry.getArguments().getString("videosFormShots") != "true") return
        shell("mkdir -p /data/local/tmp/videos-shots")
        run("effects.apply", JSONObject().put("clips", JSONArray().put(clip)).put("effect", "tint"))
        clipRow(R.string.videos_form_effect_controls); shot("form-effects.setParam")
        compose.onNodeWithTag("videos.form.effects.setParam.black.eyedropper").performScrollTo().performClick(); idle(); shot("form-effects-eyedropper")
    }

    /** `-e videosFormShots true`: every form, to the app's external files (shots/), for the review. */
    @Test fun formsTour() {
        if (InstrumentationRegistry.getArguments().getString("videosFormShots") != "true") return
        shell("mkdir -p /data/local/tmp/videos-shots")
        run("effects.apply", JSONObject().put("clips", JSONArray().put(clip)).put("effect", "tint"))
        compose.onNodeWithTag("videos.tool.media").performClick(); idle(); shot("form-media")
        compose.onNodeWithTag("videos.media.colorClip").performScrollTo().performClick(); idle(); shot("form-file.newColorMatte"); close()
        compose.onNodeWithTag("videos.tool.media").performClick(); idle()
        // Media ▸ Title adds a title and types it on the preview with the Title panel open; then it is taken back.
        compose.onNodeWithTag("videos.media.title").performScrollTo().performClick(); idle()
        assertTrue("the new title is typed", waitFor(10.0) { model.titles.editing != null }); idle(); shot("form-title")
        main { model.titles.end() }; close(); main { model.undo() }; idle()
        run("timeline.select", JSONObject().put("clips", JSONArray().put(clip)))
        compose.onNodeWithTag("videos.tool.clip").performClick(); idle(); shot("form-clip")
        clipRow(R.string.videos_form_effect_controls); shot("form-effects.setParam")
        compose.onNodeWithTag("videos.form.effects.setParam.black.eyedropper").performScrollTo().performClick(); idle(); shot("form-effects-eyedropper")
        val monitor = compose.onNodeWithTag("videos.preview.sampling", useUnmergedTree = true).fetchSemanticsNode().size
        compose.onNodeWithTag("videos.preview.sampling", useUnmergedTree = true).performTouchInput { click(Offset(monitor.width * 0.12f, monitor.height * 0.5f)) }; idle()
        shot("form-effects-picked"); close()
        clipRow(R.string.videos_label_create_mask); shot("form-masks.add"); close()
        run("masks.add", JSONObject().put("clip", clip).put("shape", "ellipse").put("center", JSONArray(listOf(640, 360))).put("size", JSONArray(listOf(400, 300))))
        clipRow(R.string.videos_label_mask_controls); shot("form-masks.set"); close()
        clipRow(R.string.videos_label_audio_gain); shot("form-clip.audioGain"); close()
        clipRow(R.string.videos_label_trim); shot("form-timeline.trim"); close()
        clipRow(R.string.videos_label_move); shot("form-timeline.move"); close()
        compose.onNodeWithTag("videos.tool.audio").performClick(); idle(); shot("form-mixer.setStrip"); close()
        compose.onNodeWithTag("videos.tool.tools").performClick(); idle(); shot("form-tools")
        close()
        main { model.close() }; assertTrue(waitFor(10.0) { !model.open && !model.busy }); compose.waitForIdle()
        compose.onNodeWithTag("videos.add").performClick(); idle()
        compose.onNodeWithTag("videos.add.new").performClick(); idle(); shot("form-new")
    }
}
