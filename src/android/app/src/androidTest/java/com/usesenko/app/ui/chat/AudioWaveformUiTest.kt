package com.usesenko.app.ui.chat

import androidx.activity.ComponentActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.io.File

class AudioWaveformUiTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()

    private fun metrics(): JSONObject {
        val pixels = ui.onNodeWithTag("waveform").captureToImage().toPixelMap()
        fun lit(x: Int, y: Int) = pixels[x, y].red > 0.5f && pixels[x, y].green > 0.5f && pixels[x, y].blue > 0.5f
        val bars = JSONArray()
        var left: Int? = null
        for (x in 0..pixels.width) {
            val on = x < pixels.width && lit(x, pixels.height / 2)
            if (on && left == null) left = x
            if (!on && left != null) {
                val middle = (left + x - 1) / 2
                val height = (0 until pixels.height).count { lit(middle, it) }
                bars.put(JSONObject(mapOf("x" to left, "width" to x - left, "height" to height)))
                left = null
            }
        }
        val rows = JSONArray((0 until pixels.height).map { y -> (0 until pixels.width).count { x -> lit(x, y) } })
        return JSONObject(mapOf("width" to pixels.width, "height" to pixels.height, "bars" to bars, "rowWidths" to rows))
    }

    @Test fun rendersEmptyQuietMiddleLoudAndAlternatingSamples() {
        val levels = mutableStateOf<List<Float>>(emptyList())
        val height = mutableStateOf(28)
        val spacing = mutableStateOf(2)
        ui.setContent {
            Box(Modifier.width(120.dp).background(Color.Black)) {
                AudioWaveformView(levels.value, modifier = Modifier.testTag("waveform"), barColor = Color.White,
                    heightDp = height.value, barSpacingDp = spacing.value)
            }
        }
        val results = JSONObject()
        for ((name, samples) in listOf("empty" to emptyList(), "quiet" to listOf(0f), "middle" to listOf(0.5f),
                "loud" to listOf(1f), "alternating" to listOf(0f, 1f),
                "tallQuiet" to listOf(0f), "tallMiddle" to listOf(0.5f), "tallSpaced" to listOf(0f, 1f))) {
            ui.runOnIdle {
                levels.value = samples
                height.value = if (name.startsWith("tall")) 56 else 28
                spacing.value = if (name == "tallSpaced") 4 else 2
            }
            ui.mainClock.advanceTimeBy(1500)
            val measured = metrics()
            val bars = measured.getJSONArray("bars")
            results.put(name, measured)
            android.util.Log.i("SenkoWaveformCheck", "$name ${results.getJSONObject(name)}")
            assertEquals("$name has one bar per sample", samples.size, bars.length())
            val expectedHeights = when (name) {
                "quiet", "tallQuiet" -> listOf(3f)
                "middle" -> listOf(15.5f)
                "tallMiddle" -> listOf(29.5f)
                "loud" -> listOf(28f)
                "alternating" -> listOf(3f, 28f)
                "tallSpaced" -> listOf(3f, 56f)
                else -> emptyList()
            }
            val density = ui.activity.resources.displayMetrics.density
            for (index in expectedHeights.indices) {
                assertEquals("$name height $index", expectedHeights[index], bars.getJSONObject(index).getInt("height") / density, 0.6f)
                val expectedWidth = if (samples.size == 1) 120f else if (name == "tallSpaced") 58f else 59f
                assertEquals("$name width $index", expectedWidth, bars.getJSONObject(index).getInt("width") / density, 0.6f)
            }
        }
        File(ui.activity.cacheDir, "senko-waveform-characterization.json").writeText(results.toString())
    }

    @Test fun animatesLevelChanges() {
        val levels = mutableStateOf(listOf(0f))
        ui.setContent { Box(Modifier.width(120.dp).background(Color.Black)) {
            AudioWaveformView(levels.value, modifier = Modifier.testTag("waveform"), barColor = Color.White)
        } }
        ui.mainClock.advanceTimeBy(1500)
        ui.mainClock.autoAdvance = false
        try {
            ui.runOnIdle { levels.value = listOf(1f) }
            val results = JSONObject()
            var last = 0L
            var previousHeight = 0
            for (time in listOf(16L, 32L, 64L, 96L, 128L, 160L, 192L, 256L, 400L)) {
                ui.mainClock.advanceTimeBy(time - last)
                val height = metrics().getJSONArray("bars").getJSONObject(0).getInt("height")
                results.put(time.toString(), height)
                assertTrue("rising levels must not shrink", height >= previousHeight)
                previousHeight = height; last = time
            }
            assertTrue(results.getInt("64") > results.getInt("16"))
            assertTrue(results.getInt("64") < results.getInt("400"))
            assertEquals(results.getInt("400").toFloat(), results.getInt("128").toFloat(), 1f)
            android.util.Log.i("SenkoWaveformMotion", results.toString())
        } finally { ui.mainClock.autoAdvance = true }
    }

    @Test fun invalidSamplesStayWithinTheVisibleAmplitudeRange() {
        ui.setContent { Box(Modifier.width(120.dp).background(Color.Black)) {
            AudioWaveformView(listOf(Float.NaN, Float.POSITIVE_INFINITY, -1f, 2f),
                modifier = Modifier.testTag("waveform"), barColor = Color.White)
        } }
        ui.mainClock.advanceTimeBy(1500)
        val bars = metrics().getJSONArray("bars")
        assertEquals(4, bars.length())
        val density = ui.activity.resources.displayMetrics.density
        for ((index, expected) in listOf(3f, 3f, 3f, 28f).withIndex()) {
            assertEquals(expected, bars.getJSONObject(index).getInt("height") / density, 0.6f)
        }
    }
}
