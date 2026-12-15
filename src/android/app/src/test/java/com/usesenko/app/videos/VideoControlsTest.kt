package com.usesenko.app.videos

import androidx.compose.ui.graphics.Color
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Locale

/**
 * The Videos control language (Android): which control each value gets, the slider's range, typing and drag rules, colors,
 * timecode, the mixer's menus and the eyedropper's mapping. iOS twin: SenkoTests/Videos/VideoControlsTests.swift.
 */
class VideoControlsTest {
    @Test fun audioGainUsesSlider() {
        val db = VideoCommandLabels.param("clip.audioGain", "db")!!
        assertEquals(VideoParamControl.SLIDER, db.control)
        assertEquals(-96f, db.min); assertEquals(15f, db.max); assertEquals(0.5f, db.step); assertEquals("dB", db.unit)
        assertEquals(VideoParamControl.MENU, VideoCommandLabels.param("clip.audioGain", "mode")!!.control)
        // Shown with its unit, on the step's grid.
        assertEquals("-6.5 dB", VideoValueFormat.text(-6.5, 0.5, "dB", Locale.US))
        assertEquals(-6.5, VideoValueFormat.snapped(-6.4, -96.0..15.0, 0.5), 1e-9)
    }

    @Test fun effectFloatUsesParamInfoRange() {
        // FilmCraft's Motion Scale: soft 0…100 on a 0…10 000 hard range, one decimal.
        val scale = JSONObject("""{"id":"scale","label":"Scale","type":"float","min":0,"max":10000,"softMin":0,"softMax":100,"decimals":1,"unit":"%"}""")
        val control = VideoEffectControl.control(scale) as VideoEffectControl.Slider
        assertEquals(0.0..100.0, control.range)
        assertEquals(0.0..10_000.0, control.limit)
        assertEquals(0.1, control.step, 1e-12)
        assertEquals("%", control.unit)
        // No soft range: the slider covers the hard range, with a step from its span.
        val plain = VideoEffectControl.control(JSONObject("""{"type":"float","min":-1,"max":1}""")) as VideoEffectControl.Slider
        assertEquals(-1.0..1.0, plain.range); assertEquals(0.01, plain.step, 1e-12); assertNull(plain.unit)
        // A soft range outside the hard one is clamped into it.
        val clamped = VideoEffectControl.control(JSONObject("""{"type":"float","min":0,"max":50,"softMin":-10,"softMax":80}""")) as VideoEffectControl.Slider
        assertEquals(0.0..50.0, clamped.range)
        // Angles: −180…180° on the track, typed up to ±36 000°.
        val angle = VideoEffectControl.control(JSONObject("""{"type":"angle"}""")) as VideoEffectControl.Slider
        assertEquals(-180.0..180.0, angle.range); assertEquals(-36_000.0..36_000.0, angle.limit); assertEquals("°", angle.unit)
        assertEquals(VideoEffectControl.Toggle, VideoEffectControl.control(JSONObject("""{"type":"bool"}""")))
        assertEquals(VideoEffectControl.Menu(listOf("a", "b")), VideoEffectControl.control(JSONObject("""{"type":"choice","options":["a","b"]}""")))
        assertEquals(VideoEffectControl.Point, VideoEffectControl.control(JSONObject("""{"type":"point"}""")))
    }

    @Test fun effectColorUsesColorRow() {
        assertEquals(VideoEffectControl.Swatch, VideoEffectControl.control(JSONObject("""{"id":"black","type":"color","default":[0.08,0.04,0.02,1]}""")))
        // The table's colors are swatch rows (no hex field).
        assertEquals(VideoParamControl.SWATCH, VideoCommandLabels.param("file.newColorMatte", "color")!!.control)
        // rgba ⇄ color ⇄ hex.
        val color = VideoColor.color(JSONArray(listOf(1.0, 0.5, 0.0, 1.0)))
        assertEquals("#FF8000", VideoColor.hex(color))
        assertEquals(listOf(1.0, 0.502, 0.0, 1.0), VideoColor.rgba(color).let { a -> (0 until a.length()).map { Math.round(a.getDouble(it) * 1000) / 1000.0 } })
        assertTrue(VideoColor.isStandard(Color(0xFFAF451F)))
        assertTrue(!VideoColor.isStandard(color))
    }

    @Test fun defaultColorIsEmber() {
        assertEquals("#AA421D", VideoColor.DEFAULT_HEX)
        assertEquals("#AA421D", VideoColor.hex(VideoColor.color(null as String?)))
        // A raw color field with no default starts ember too.
        assertEquals("#AA421D", JSONObject("""{"name":"color","kind":"color","optional":false}""").initial())
    }

    @Test fun typingTrailingDecimalDoesNotCommit() {
        val slider = VideoSliderModel(0.0..100.0, 0.1, 0.0..10_000.0)
        assertNull("33. after 33.3 writes nothing", slider.typingCommit("33.", "33.3", 33.3, Locale.US))
        assertEquals(33.5, slider.typingCommit("33.5", "33.3", 33.3, Locale.US)!!, 1e-9)
        assertNull("a comma locale: 33, writes nothing", slider.typingCommit("33,", "33,3", 33.3, Locale.GERMANY))
        assertEquals(33.5, slider.typingCommit("33,5", "33,3", 33.3, Locale.GERMANY)!!, 1e-9)
        assertNull("a keyboard's other separator: 33. in German", slider.typingCommit("33.", "33,3", 33.3, Locale.GERMANY))
        assertNull("33, in English", slider.typingCommit("33,", "33.3", 33.3, Locale.US))
        // Leaving the field with 33. commits 33.0.
        assertEquals(33.0, slider.commit("33.", "33.3", 33.3, Locale.US)!!, 1e-9)
    }

    @Test fun sliderTrackWidensAndTypingRules() {
        val slider = VideoSliderModel(0.0..100.0, 0.1, 0.0..10_000.0)
        assertEquals(0.0..100.0, slider.track(40.0))
        assertEquals("a 250 % value widens the track", 0.0..250.0, slider.track(250.0))
        assertEquals("beyond the hard range: clamped", 0.0..10_000.0, slider.track(20_000.0))
        // Leaving the field with the text it showed writes nothing (it must not enable Apply).
        assertNull(slider.commit("12.3", "12.3", 12.34))
        assertNull(slider.commit(" 12.3 ", "12.3", 12.34))
        // A typed number lands on the grid within the hard range.
        assertEquals(250.0, slider.commit("250", "12.3", 12.3)!!, 1e-9)
        assertEquals(10_000.0, slider.commit("99999", "12.3", 12.3)!!, 1e-9)
        assertEquals(12.5, slider.commit("12.46", "12.3", 12.3)!!, 1e-9)
        assertNull("not a number", slider.commit("abc", "12.3", 12.3))
        assertNull("the same value", slider.commit("12.30", "12.3", 12.3))
        // A comma locale types 1,5.
        assertEquals(1.5, slider.commit("1,5", "1,0", 1.0, Locale.GERMANY)!!, 1e-9)
        assertEquals("1,5", VideoValueFormat.number(1.5, 0.1, Locale.GERMANY))
        assertEquals(-3.0, VideoValueFormat.parse("−3")!!, 1e-9)
        assertEquals(250.0, VideoValueFormat.parse("250 %")!!, 1e-9)
        // A drag lands on the frozen track's grid.
        assertEquals(50.0, slider.dragged(50.04, 0.0..250.0), 1e-9)
    }

    /** Tour item 3: a row stacks only when the label and the choice can't sit side by side whole. */
    @Test fun menuRowStacksWhenTheChoiceDoesNotFit() {
        assertFalse(VideoMenuLayout.stacks(60f, 80f, 312f))
        assertTrue(VideoMenuLayout.stacks(80f, 230f, 312f))
        assertFalse(VideoMenuLayout.stacks(100f, 100f, 232f))
        assertTrue(VideoMenuLayout.stacks(100f, 100f, 231.9f))
    }

    @Test fun timecode() {
        assertEquals("00:00:01:06", VideoTimecode.text(30, 24))
        assertEquals("+00:00:00:05", VideoTimecode.text(5, 24, signed = true))
        assertEquals("−00:00:01:00", VideoTimecode.text(-24, 24, signed = true))
        assertEquals(30L, VideoTimecode.frames("00:00:01:06", 24))
        assertEquals(30L, VideoTimecode.frames("1:06", 24))
        assertEquals(-24L, VideoTimecode.frames("−1:00", 24))
        assertEquals(17L, VideoTimecode.frames("17", 24))
        assertNull(VideoTimecode.frames("1:x", 24))
        assertNull(VideoTimecode.frames("", 24))
    }

    @Test fun mixerChoices() {
        val strips = listOf(
            JSONObject("""{"ref":"A1","name":"Dialogue","kind":"audio"}"""),
            JSONObject("""{"ref":"S1","name":"Music bus","kind":"submix"}"""),
            JSONObject("""{"ref":"S2","name":"","kind":"submix"}"""),
            JSONObject("""{"ref":"Mix","name":"Mix","kind":"mix"}"""),
        )
        assertEquals(listOf("A1" to "Dialogue", "S1" to "Music bus", "S2" to "S2", "Mix" to "Mix"), VideoMixerChoices.strips(strips))
        // Output: Mix, then the submixes other than the strip being edited (the name, else the ref).
        assertEquals(listOf("Mix" to "Mix", "S2" to "S2"), VideoMixerChoices.outputs(strips, "S1"))
        assertEquals(listOf("Mix" to "Mix", "S1" to "Music bus", "S2" to "S2"), VideoMixerChoices.outputs(strips, "A1"))
        assertEquals("Center", VideoValueFormat.pan(0.2)); assertEquals("30 L", VideoValueFormat.pan(-30.0)); assertEquals("30 R", VideoValueFormat.pan(30.0))
    }

    @Test fun speechLanguagesAreCurated() {
        val languages = VideosChrome.speechLanguages("en-US", "en-US")
        assertEquals(23, languages.size)
        assertTrue(languages.containsAll(listOf("ar-SA", "de-DE", "hi-IN", "it-IT", "ja-JP", "nl-NL", "pt-BR", "uk-UA", "vi-VN", "zh-TW")))
        assertEquals(24, VideosChrome.speechLanguages("nl-NL", "sv-SE").size)
    }

    @Test fun eyedropperMapsTheTapToThePicture() {
        // A 1280 × 720 picture fit into a 336 × 252 monitor: 336 × 189 shown, 31.5 above and below.
        assertEquals(0 to 0, VideosChrome.imagePixel(0f, 31.6f, 336f, 252f, 1280, 720))
        assertEquals(640 to 360, VideosChrome.imagePixel(168f, 126f, 336f, 252f, 1280, 720))
        assertNull("the surround above", VideosChrome.imagePixel(100f, 20f, 336f, 252f, 1280, 720))
        assertNull("the surround below", VideosChrome.imagePixel(100f, 230f, 336f, 252f, 1280, 720))
        // Pillarboxed: a portrait picture in a wide monitor.
        assertNull("the surround left", VideosChrome.imagePixel(10f, 50f, 400f, 100f, 1080, 1920))
        assertEquals(1079 to 1919, VideosChrome.imagePixel(200f + 28.1f, 99.99f, 400f, 100f, 1080, 1920))
        assertNull("no picture", VideosChrome.imagePixel(1f, 1f, 100f, 100f, 0, 0))
    }
}
