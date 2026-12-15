package com.usesenko.app.videos

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * A source scan of the Videos screens (every Kotlin file in videos, and the shared editor kit in ui/editor that Videos draws
 * with): no Material defaults leaking through (the olive secondary container, tonal buttons, default segmented buttons,
 * sliders without named colors), no sparkle, and no text-only buttons. iOS twin: VideoControlsTests.testNoTextOnlyButtons.
 */
class VideoColorsSourceTest {
    private fun kotlin(pkg: String): List<File> {
        var dir: File? = File("").absoluteFile
        while (dir != null) {
            val candidate = File(dir, "src/android/app/src/main/java/com/usesenko/app/$pkg")
            if (candidate.isDirectory) return candidate.listFiles { f -> f.extension == "kt" }!!.sortedBy { it.name }
            val inApp = File(dir, "src/main/java/com/usesenko/app/$pkg")
            if (inApp.isDirectory) return inApp.listFiles { f -> f.extension == "kt" }!!.sortedBy { it.name }
            dir = dir.parentFile
        }
        throw AssertionError("$pkg sources not found")
    }

    /** The Videos screens. */
    private val videos: List<File> by lazy { kotlin("videos") }
    /** The shared editor kit (Photos and Videos). */
    private val kit: List<File> by lazy { kotlin("ui/editor") }
    private val sources: List<File> by lazy { videos + kit }

    /** The source with comments removed (a comment may name what it avoids). */
    private fun code(file: File): String = file.readText().replace(Regex("/\\*.*?\\*/", RegexOption.DOT_MATCHES_ALL), "").replace(Regex("//[^\n]*"), "")

    @Test fun noOliveOrTonalInVideos() {
        assertTrue(videos.size >= 10)
        assertTrue("the kit's controls are scanned", kit.any { it.name == "EditorControls.kt" })
        val problems = mutableListOf<String>()
        for (file in sources) {
            val text = code(file)
            for (word in listOf("secondaryContainer", "SecondaryContainer", "FilledTonal", "AutoAwesome", "FilterChip")) {
                if (text.contains(word)) problems += "${file.name}: $word"
            }
            // A Material slider (it takes valueRange) must name its colors: the default inactive track is the olive
            // secondary container.
            Regex("(?<![A-Za-z])Slider\\s*\\(").findAll(text).forEach { match ->
                val args = call(text, match.range.last)
                if (args.contains("valueRange") && !args.contains("colors")) problems += "${file.name}: Slider without colors"
            }
            // A SegmentedButton must name its colors (never the default olive).
            Regex("(?<![A-Za-z])SegmentedButton\\s*\\(").findAll(text).forEach { match ->
                if (!call(text, match.range.last).contains("colors")) problems += "${file.name}: SegmentedButton without colors"
            }
        }
        assertEquals(emptyList<String>(), problems)
    }

    /** Videos chrome uses SenkoTheme's roles: a literal colour appears only on this allow-list. The clip content colours
     *  (video, plum title, olive audio, with the audio fill's waveform tint) are defined once, in VideoClipColors.kt, a
     *  light and a dark tone each; the preview's well ember predates them. */
    @Test fun literalColoursOnlyOnTheAllowList() {
        val allowed = mapOf(
            "VideoClipColors.kt" to setOf("FFB9CDD0", "FF3F5E63", "FFD9CCE2", "FF6B5876", "FFCDD8B6", "FF4C5A3A", "FF4E5E36", "FFC9D6A8"),
            "VideoPreviewOverlay.kt" to setOf("FFFFAB7D"),
        )
        val problems = mutableListOf<String>()
        val found = mutableMapOf<String, MutableSet<String>>()
        for (file in videos) {
            Regex("Color\\(0x([0-9A-Fa-f]{8})\\)").findAll(code(file)).forEach { match ->
                val hex = match.groupValues[1].uppercase()
                found.getOrPut(file.name) { mutableSetOf() } += hex
                if (hex !in allowed[file.name].orEmpty()) problems += "${file.name}: Color(0x$hex)"
            }
        }
        assertEquals(emptyList<String>(), problems)
        assertEquals("the clip colours are defined there", allowed["VideoClipColors.kt"], found["VideoClipColors.kt"])
    }

    /** The argument list of the call whose '(' is at [open], plus its trailing lambda when it has one. */
    private fun call(text: String, open: Int): String {
        var depth = 0; var i = open
        while (i < text.length) { if (text[i] == '(') depth++; if (text[i] == ')') { depth--; if (depth == 0) break }; i++ }
        var end = i + 1
        val rest = text.substring(end)
        if (rest.trimStart().startsWith("{")) {
            var j = end + rest.indexOf('{'); var braces = 0
            while (j < text.length) { if (text[j] == '{') braces++; if (text[j] == '}') { braces--; if (braces == 0) break }; j++ }
            end = j + 1
        }
        return text.substring(open, minOf(end, text.length))
    }

    /** The scans see qualified calls (material3.TextButton) and sliders without colors. */
    @Test fun scansCatchQualifiedAndDefaultCalls() {
        val sample = "androidx.compose.material3.TextButton(onClick = {}) { Text(\"Go\") }\nSlider(1f, {}, valueRange = 0f..1f)"
        assertTrue(Regex("(?<![A-Za-z])(TextButton|Button|OutlinedButton|ElevatedButton)\\s*\\(").containsMatchIn(sample))
        val slider = Regex("(?<![A-Za-z])Slider\\s*\\(").find(sample)!!
        val args = call(sample, slider.range.last)
        assertTrue(args.contains("valueRange") && !args.contains("colors"))
    }

    @Test fun noTextOnlyButtons() {
        val problems = mutableListOf<String>()
        var buttons = 0
        for (file in sources) {
            val text = code(file)
            Regex("(?<![A-Za-z])(TextButton|Button|OutlinedButton|ElevatedButton)\\s*\\(").findAll(text).forEach { match ->
                buttons++
                val body = call(text, match.range.last)
                val before = text.substring(maxOf(0, match.range.first - 40), match.range.first)
                // Only an alert's confirm/dismiss may be text (none is today).
                val alert = before.contains("confirmButton") || before.contains("dismissButton")
                if (!alert && !Regex("Icon\\(|EditorButtonLabel\\(").containsMatchIn(body)) {
                    problems += "${file.name}:${text.substring(0, match.range.first).count { it == '\n' } + 1} ${body.take(80)}"
                }
            }
        }
        // Style 1.0: Videos' buttons are SenkoActionButton, whose icon is a required parameter, so each one has an icon.
        buttons += Regex("(?<![A-Za-z])SenkoActionButton\\s*\\(").let { style -> sources.sumOf { style.findAll(code(it)).count() } }
        assertTrue("found the buttons ($buttons)", buttons >= 5)
        assertEquals(emptyList<String>(), problems)
    }
}
