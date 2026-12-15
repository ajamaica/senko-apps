package com.usesenko.app.ui

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RenderNode
import androidx.core.graphics.drawable.toBitmap
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.filters.SdkSuppress
import androidx.test.platform.app.InstrumentationRegistry
import coil.ImageLoader
import coil.request.ImageRequest
import coil.request.SuccessResult
import coil.size.Size
import com.usesenko.app.ui.DisplayBitmapLimits.limitDisplaySize
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * A very tall image decoded at full size crashes the hardware canvas; decoded with the display cap it
 * draws. Both arms decode a real PNG through Coil and draw into a RenderNode recording canvas.
 */
@RunWith(AndroidJUnit4::class)
@SdkSuppress(minSdkVersion = 29)
class DisplayBitmapLimitsInstrumentedTest {

    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val image = File(context.cacheDir, "display-limits-tall.png")

    /** 3000 × 17 920: as ARGB_8888 this is the 215 MB bitmap from the crash report. */
    private val imageWidth = 3000
    private val imageHeight = 17_920

    @Before
    fun writeTallImage() {
        if (image.exists()) return
        val source = Bitmap.createBitmap(imageWidth, imageHeight, Bitmap.Config.RGB_565)
        val canvas = Canvas(source)
        canvas.drawColor(Color.WHITE)
        val band = Paint().apply { color = Color.rgb(30, 110, 220) }
        for (top in 0 until imageHeight step 400) {
            canvas.drawRect(0f, top.toFloat(), imageWidth.toFloat(), (top + 200).toFloat(), band)
        }
        image.outputStream().use { source.compress(Bitmap.CompressFormat.PNG, 100, it) }
        source.recycle()
    }

    @After
    fun deleteImage() {
        image.delete()
    }

    private fun decode(capped: Boolean): Bitmap {
        val loader = ImageLoader.Builder(context).build()
        val builder = ImageRequest.Builder(context).data(image).allowHardware(false)
        // Without an explicit size Coil picks a screen-sized default, which would make the uncapped arm vacuous.
        val request = if (capped) builder.limitDisplaySize().build() else builder.size(Size.ORIGINAL).build()
        val result = runBlocking { loader.execute(request) }
        if (result !is SuccessResult) fail("decode failed: $result")
        return (result as SuccessResult).drawable.toBitmap()
    }

    /** The throwable a hardware recording canvas raises for [bitmap], or null when it draws. */
    private fun drawFailure(bitmap: Bitmap): Throwable? {
        val node = RenderNode("display-limits").apply { setPosition(0, 0, 1080, 2400) }
        return try {
            val canvas = node.beginRecording(1080, 2400)
            try {
                canvas.drawBitmap(bitmap, 0f, 0f, null)
            } finally {
                node.endRecording()
            }
            null
        } catch (t: Throwable) {
            t
        }
    }

    private fun Bitmap.longestEdge() = maxOf(width, height)

    @Test
    fun uncappedDecodeIsTooLargeToDraw() {
        val bitmap = decode(capped = false)
        assertTrue("longest edge ${bitmap.longestEdge()}", bitmap.longestEdge() > DisplayBitmapLimits.MAX_DISPLAY_EDGE_PX)
        assertTrue("expected the recording canvas to refuse the bitmap", drawFailure(bitmap) != null)
    }

    @Test
    fun cappedDecodeDraws() {
        val bitmap = decode(capped = true)
        assertTrue("longest edge ${bitmap.longestEdge()}", bitmap.longestEdge() <= DisplayBitmapLimits.MAX_DISPLAY_EDGE_PX)
        assertNull(drawFailure(bitmap))
    }
}
