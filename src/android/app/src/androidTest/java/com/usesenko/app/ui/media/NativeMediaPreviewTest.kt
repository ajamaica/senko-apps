package com.usesenko.app.ui.media

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Color
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.KeyEvent
import android.view.PixelCopy
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.core.content.FileProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.After
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

@RunWith(AndroidJUnit4::class)
class NativeMediaPreviewTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private val files by lazy { File(ui.activity.cacheDir, "shared/media-test-${UUID.randomUUID()}").apply { mkdirs() } }
    private val owners = mutableListOf<NativeMediaPlayback>()
    private val visible = mutableStateOf(true)
    private fun tag(name: String) = ui.onNodeWithTag("media.$name")
    private fun show(content: @Composable () -> Unit) = ui.setContent { SenkoTheme { if (visible.value) content() } }
    private fun waitFor(condition: () -> Boolean) = ui.waitUntil(15_000, condition)
    private fun audio(name: String = "silence.wav", seconds: Int = 4): File {
        val bytes = 16000 * seconds * 2
        val buffer = ByteBuffer.allocate(44 + bytes).order(ByteOrder.LITTLE_ENDIAN)
        buffer.put("RIFF".toByteArray()).putInt(36 + bytes).put("WAVEfmt ".toByteArray()).putInt(16)
            .putShort(1).putShort(1).putInt(16000).putInt(32000).putShort(2).putShort(16)
            .put("data".toByteArray()).putInt(bytes)
        return File(files, name).apply { writeBytes(buffer.array()) }
    }
    private fun video() = File(files, "red-blue.mp4").also { file ->
        InstrumentationRegistry.getInstrumentation().context.assets.open("native-media/red-blue.mp4").use { input ->
            file.outputStream().use { input.copyTo(it) }
        }
    }
    private fun owner(source: String, video: Boolean = false): NativeMediaPlayback {
        lateinit var result: NativeMediaPlayback
        ui.runOnUiThread { result = NativeMediaPlayback(ui.activity, source, video); owners += result }
        waitFor { result.phase != NativeMediaPlayback.Phase.Loading }
        return result
    }
    @After fun cleanup() {
        ui.runOnIdle { visible.value = false; owners.forEach(NativeMediaPlayback::close) }
        ui.waitForIdle()
        files.deleteRecursively()
    }

    @Test fun nativeAudioPreparesPlaysPausesSeeksStopsAndReplays() {
        val player = owner(audio().path)
        assertEquals(NativeMediaPlayback.Phase.Ready, player.phase)
        assertTrue(player.duration in 3900..4100)
        ui.runOnIdle { player.play() }
        waitFor { ui.runOnIdle { player.refresh(); player.position > 0 } }
        ui.runOnIdle { player.pause(); player.seek(2000) }
        waitFor { player.position in 1800..2200 }
        ui.runOnIdle { player.stop() }
        waitFor { player.position < 100 }
        ui.runOnIdle { player.seek(player.duration - 150); player.play() }
        waitFor { player.phase == NativeMediaPlayback.Phase.Ended }
        assertEquals(0, player.position)
        ui.runOnIdle { player.play() }
        assertTrue(player.playing)
        ui.runOnIdle { player.close(); player.close(); player.play(); player.seek(1); player.refresh() }
        assertEquals(NativeMediaPlayback.Phase.Closed, player.phase)
    }

    @Test fun contentUriAndPreparationCancellationUseSeparateNativeLifetimes() {
        val file = audio()
        val uri = FileProvider.getUriForFile(ui.activity, ui.activity.packageName + ".fileprovider", file)
        val player = owner(uri.toString())
        assertTrue(player.ready)
        lateinit var cancelled: NativeMediaPlayback
        ui.runOnIdle {
            cancelled = NativeMediaPlayback(ui.activity, file.path, false)
            cancelled.close()
        }
        ui.runOnIdle { assertEquals(NativeMediaPlayback.Phase.Closed, cancelled.phase); player.play() }
        assertTrue(player.playing)
    }

    @Test fun errorsAndBackgroundPauseDoNotLeaveActiveNativePlayback() {
        val bad = owner(File(files, "missing.wav").path)
        assertEquals(NativeMediaPlayback.Phase.Failed, bad.phase)
        assertNotNull(bad.error)
        ui.runOnIdle { bad.play(); bad.stop(); bad.attach(null) }
        val good = owner(audio().path)
        ui.runOnIdle { good.play(); good.setForeground(false); good.play() }
        assertFalse(good.playing)
        ui.runOnIdle { good.setForeground(true) }
        assertFalse(good.playing)
    }

    @Test fun inlineAudioControlsAndSourceReplacementRecoverFromErrors() {
        val source = mutableStateOf(audio().path)
        show { InlineAudioPlayer(source.value) }
        waitFor { ui.onAllNodesWithText("0:04").fetchSemanticsNodes().isNotEmpty() }
        tag("play").performClick().assertContentDescriptionEquals(ui.activity.getString(R.string.media_pause))
        tag("stop").performClick()
        tag("position").assertTextEquals("0:00")
        tag("play").assertContentDescriptionEquals(ui.activity.getString(R.string.quicktest_audio_play))
        ui.runOnIdle { source.value = File(files, "missing.wav").path }
        waitFor { ui.onAllNodesWithTag("media.error").fetchSemanticsNodes().isNotEmpty() }
        ui.runOnIdle { source.value = audio("replacement.wav", seconds = 2).path }
        waitFor { ui.onAllNodesWithText("0:02").fetchSemanticsNodes().isNotEmpty() }
        tag("error").assertDoesNotExist()
        tag("play").performClick().assertContentDescriptionEquals(ui.activity.getString(R.string.media_pause))
    }

    private fun surface(view: View): SurfaceView? {
        if (view is SurfaceView) return view
        if (view is ViewGroup) for (index in 0 until view.childCount) surface(view.getChildAt(index))?.let { return it }
        return null
    }
    private fun pixel(): Int {
        val bitmap = Bitmap.createBitmap(96, 64, Bitmap.Config.ARGB_8888)
        val done = CountDownLatch(1)
        var status = -1
        ui.runOnIdle { PixelCopy.request(surface(ui.activity.window.decorView)!!, bitmap, { status = it; done.countDown() }, Handler(Looper.getMainLooper())) }
        assertTrue(done.await(5, TimeUnit.SECONDS)); assertEquals(PixelCopy.SUCCESS, status)
        return bitmap.getPixel(48, 32).also { bitmap.recycle() }
    }

    @Test fun nativeSurfaceDecodesFramesAndSeekingChangesTheRenderedFrame() {
        val file = video()
        lateinit var player: NativeMediaPlayback
        show {
            player = rememberMediaPlayback(file.path, video = true)
            Box(Modifier.fillMaxSize()) { MediaSurface(player) }
        }
        waitFor { player.playing && player.position > 100 }
        ui.runOnIdle { player.pause() }
        val red = pixel()
        assertTrue("expected red frame: $red", Color.red(red) > 180 && Color.blue(red) < 70)
        ui.runOnIdle { player.seek(6000) }
        waitFor { player.position in 5900..6100 }
        waitFor { val blue = pixel(); Color.blue(blue) > 180 && Color.red(blue) < 70 }
        ui.runOnIdle { player.seek(player.duration - 150); player.play() }
        waitFor { player.phase == NativeMediaPlayback.Phase.Ended }
        assertEquals(player.duration, player.position)
        ui.runOnIdle { player.play() }
        waitFor { player.playing && player.position < 1000 }
        ui.runOnIdle { visible.value = false }
        ui.waitForIdle()
        assertEquals(NativeMediaPlayback.Phase.Closed, player.phase)
    }

    @Test fun fullscreenControlsHideDuringPlaybackButStayWhilePausedOrScrubbing() {
        val file = video()
        show { SenkoFullscreenVideoPlayer(file) {} }
        waitFor { ui.onAllNodesWithContentDescription(ui.activity.getString(R.string.media_pause)).fetchSemanticsNodes().isNotEmpty() }
        ui.mainClock.autoAdvance = false
        try {
            ui.mainClock.advanceTimeBy(3100)
            tag("close").assertDoesNotExist()
            tag("toggle-controls").performClick()
            ui.mainClock.advanceTimeByFrame()
            tag("play").performClick()
            ui.mainClock.advanceTimeBy(3100)
            tag("close").assertIsDisplayed()
            tag("play").performClick()
            ui.mainClock.advanceTimeByFrame()
            tag("seek").performTouchInput { down(center); moveTo(center.copy(x = centerX + 20)) }
            ui.mainClock.advanceTimeBy(3100)
            tag("close").assertIsDisplayed()
            tag("seek").performTouchInput { up() }
            ui.mainClock.advanceTimeBy(3100)
            tag("close").assertDoesNotExist()
        } finally { ui.mainClock.autoAdvance = true }
    }

    @Test fun inlineVideoAutoplaysAndExposesPauseAndSeekControls() {
        val file = video()
        show { InlineVideoPlayer(file.path) }
        waitFor { ui.onAllNodesWithContentDescription(ui.activity.getString(R.string.media_pause)).fetchSemanticsNodes().isNotEmpty() }
        tag("play").performClick()
        tag("play").assertContentDescriptionEquals(ui.activity.getString(R.string.quicktest_audio_play))
        tag("seek").performSemanticsAction(SemanticsActions.SetProgress) { it(6000f) }
        waitFor { ui.onAllNodesWithText("0:06").fetchSemanticsNodes().isNotEmpty() }
    }

    @Test fun fullscreenTapPauseCloseAndNativeBackKeepActionsReachable() {
        val file = video()
        var dismissals = 0
        val open = mutableStateOf(true)
        show { if (open.value) SenkoFullscreenVideoPlayer(file) { dismissals++; open.value = false } }
        waitFor { ui.onAllNodesWithContentDescription(ui.activity.getString(R.string.media_pause)).fetchSemanticsNodes().isNotEmpty() }
        tag("toggle-controls").performClick()
        tag("close").assertDoesNotExist()
        tag("toggle-controls").performClick()
        tag("play").performClick()
        tag("share").assertIsDisplayed()
        tag("close").performClick()
        ui.runOnIdle { assertEquals(1, dismissals); open.value = true }
        waitFor { ui.onAllNodesWithTag("media.fullscreen").fetchSemanticsNodes().isNotEmpty() }
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        ui.waitForIdle()
        waitFor { dismissals == 2 }
    }

    @Test fun fullscreenDragDismissesAndBadFileStillHasClose() {
        val current = mutableStateOf(video())
        var dismissals = 0
        show { SenkoFullscreenVideoPlayer(current.value) { dismissals++ } }
        tag("toggle-controls").performTouchInput { swipeDown(startY = centerY, endY = height * 0.85f, durationMillis = 300) }
        waitFor { dismissals == 1 }
        ui.runOnIdle { current.value = File(files, "missing.mp4") }
        waitFor { ui.onAllNodesWithTag("media.error").fetchSemanticsNodes().isNotEmpty() }
        tag("close").performClick()
        ui.runOnIdle { assertEquals(2, dismissals) }
    }

    /** The fullscreen player at rest with the clock stopped, handed to [check]. */
    private fun fullscreen(reduceMotion: Boolean = false, check: (dismissals: () -> Int) -> Unit) {
        val file = video()
        var dismissals = 0
        show {
            CompositionLocalProvider(LocalReduceMotion provides reduceMotion) { SenkoFullscreenVideoPlayer(file) { dismissals++ } }
        }
        waitFor { ui.onAllNodesWithTag("media.toggle-controls").fetchSemanticsNodes().isNotEmpty() }
        ui.mainClock.autoAdvance = false
        try { check { dismissals } } finally { ui.mainClock.autoAdvance = true }
    }

    /** How far down the video is drawn, in dp. */
    private fun videoOffset() = tag("toggle-controls").fetchSemanticsNode().positionInRoot.y / ui.density.density

    private fun pullVideo(dp: Float, moves: Int, millis: Long) = tag("fullscreen").performTouchInput {
        down(center)
        repeat(moves) { moveBy(Offset(0f, dp * ui.density.density / moves), delayMillis = millis) }
    }

    private fun videoSettling(): List<Float> = List((SenkoMotion.SETTLE_RESPONSE * 4_000 / 16).toInt()) {
        ui.mainClock.advanceTimeByFrame()
        videoOffset()
    }

    /** Let go short of closing, the video travels back instead of jumping, and never on past where it was let go. */
    @Test fun fullscreenVideoReturnsWithoutAJump() = fullscreen { dismissals ->
        pullVideo(60f, moves = 10, millis = 4)
        ui.mainClock.advanceTimeByFrame()
        val pulled = videoOffset()
        assertTrue("it follows the finger: $pulled", pulled in 40f..60f)
        tag("fullscreen").performTouchInput { up() }
        val back = videoSettling()
        assertTrue("jumped from $pulled to ${back.first()}", back.first() > pulled * 0.5f)
        assertTrue("went on to ${back.max()} from $pulled", back.max() <= pulled + 1f)
        assertTrue("passed its place: ${back.min()}", back.min() >= -1f)
        assertEquals(0f, back.last(), 0.5f)
        assertEquals(0, dismissals())
    }

    @Test fun fullscreenVideoPushedUpResistsAndReturns() = fullscreen { dismissals ->
        pullVideo(-100f, moves = 10, millis = 16)
        ui.mainClock.advanceTimeByFrame()
        val pushed = videoOffset()
        assertTrue("resisted: $pushed", pushed < -20f && pushed >= -100 * SenkoMotion.DRAG_RESISTANCE - 1f)
        tag("fullscreen").performTouchInput { up() }
        val back = videoSettling()
        assertTrue("went on to ${back.min()} from $pushed", back.min() >= pushed - 1f)
        assertEquals(0f, back.last(), 0.5f)
        assertEquals(0, dismissals())
    }

    @Test fun fullscreenVideoComesBackWhenItsDragIsCancelled() = fullscreen { dismissals ->
        pullVideo(120f, moves = 10, millis = 16)
        tag("fullscreen").performTouchInput { cancel() }
        assertEquals(0f, videoSettling().last(), 0.5f)
        assertEquals(0, dismissals())
    }

    /** The controls still answer a tap while the video travels back. */
    @Test fun fullscreenVideoTakesATapWhileItReturns() = fullscreen { _ ->
        pullVideo(60f, moves = 10, millis = 16)
        tag("fullscreen").performTouchInput { up() }
        repeat(2) { ui.mainClock.advanceTimeByFrame() }
        assertTrue("still on its way", videoOffset() > 5f)
        tag("close").assertExists()
        tag("toggle-controls").performTouchInput { down(center); up() }
        repeat(2) { ui.mainClock.advanceTimeByFrame() }
        tag("close").assertDoesNotExist()
        assertEquals(0f, videoSettling().last(), 0.5f)
    }

    @Test fun underReduceMotionFullscreenVideoIsBackAtOnce() = fullscreen(reduceMotion = true) { _ ->
        pullVideo(60f, moves = 10, millis = 16)
        ui.mainClock.advanceTimeByFrame()
        assertTrue(videoOffset() > 40f)
        tag("fullscreen").performTouchInput { up() }
        ui.mainClock.advanceTimeByFrame()
        assertEquals(0f, videoOffset(), 0.5f)
    }

    @Test fun shareIntentsGrantReadAccessForCoveredAndStagedFiles() {
        val covered = video()
        val outside = File(ui.activity.cacheDir, "outside-${UUID.randomUUID()}.mp4").apply { covered.copyTo(this) }
        try {
            for (file in listOf(covered, outside)) {
                val intent = mediaShareIntent(ui.activity, file)
                assertEquals(Intent.ACTION_SEND, intent.action); assertEquals("video/*", intent.type)
                @Suppress("DEPRECATION") val uri = intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)!!
                assertEquals("content", uri.scheme); assertEquals(uri, intent.clipData!!.getItemAt(0).uri)
                assertTrue(intent.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION != 0)
                assertArrayEquals(file.readBytes(), ui.activity.contentResolver.openInputStream(uri)!!.use { it.readBytes() })
                if (file == outside) ui.activity.contentResolver.delete(uri, null, null)
            }
        } finally { outside.delete() }
    }
}
