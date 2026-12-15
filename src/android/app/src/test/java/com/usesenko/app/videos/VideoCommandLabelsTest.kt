package com.usesenko.app.videos

import com.usesenko.app.R
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * VideoCommandLabels mirrors src/shared/videos/ui/command-labels.json in full: every command and parameter, in order,
 * with its title, icon, label, control, range, unit, choices, choicesFrom and bound. iOS twin:
 * SenkoTests/Videos/VideoCommandLabelsTests.swift.
 */
class VideoCommandLabelsTest {
    private fun file(path: String): File {
        var dir: File? = File("").absoluteFile
        while (dir != null) {
            val candidate = File(dir, path)
            if (candidate.isFile) return candidate
            dir = dir.parentFile
        }
        throw AssertionError("$path not found above ${File("").absolutePath}")
    }

    /** English text of every `videos_label_*` string (res/values/strings_videos.xml). */
    private val english: Map<String, String> by lazy {
        val xml = file("src/android/app/src/main/res/values/strings_videos.xml").readText()
        Regex("<string name=\"([a-z0-9_]+)\">(.*?)</string>").findAll(xml).associate { it.groupValues[1] to it.groupValues[2].replace("\\'", "'").replace("&amp;", "&") }
    }
    private val names: Map<Int, String> by lazy { R.string::class.java.fields.associate { it.getInt(null) to it.name } }
    private fun text(id: Int): String = english[names[id] ?: error("no R.string for $id")] ?: error("${names[id]} has no English text")

    private val json: JSONObject by lazy { JSONObject(file("src/shared/videos/ui/command-labels.json").readText()).getJSONObject("commands") }

    /** The keys of the JSON object that opens at [open] (a '{'), in file order (org.json's maps don't keep it). */
    private fun topKeys(text: String, open: Int): List<String> {
        val keys = mutableListOf<String>()
        var depth = 0; var i = open
        while (i < text.length) {
            when (text[i]) {
                '{', '[' -> depth++
                '}', ']' -> { depth--; if (depth == 0) return keys }
                '"' -> {
                    val close = text.indexOf('"', i + 1)
                    if (depth == 1 && text.substring(close + 1).trimStart().startsWith(":")) keys += text.substring(i + 1, close)
                    i = close
                }
            }
            i++
        }
        return keys
    }

    @Test fun tableMatchesSharedJson() {
        val commands = json.keys().asSequence().toSet()
        assertEquals("the same commands", commands, VideoCommandLabels.table.keys)
        for (id in commands) {
            val expected = json.getJSONObject(id)
            val label = VideoCommandLabels.table.getValue(id)
            assertEquals("$id title", expected.getString("title"), text(label.title))
            assertEquals("$id icon", expected.getString("icon"), label.icon.name.substringAfterLast('.'))
            val params = expected.getJSONObject("params")
            assertEquals("$id params", params.keys().asSequence().toSet(), label.params.keys)
            for (name in params.keys()) {
                val p = params.getJSONObject(name)
                val actual = label.params.getValue(name)
                val where = "$id.$name"
                assertEquals("$where label", p.getString("label"), text(actual.label))
                assertEquals("$where control", p.getString("control").uppercase(), actual.control.name)
                for ((key, value) in listOf("min" to actual.min, "max" to actual.max, "step" to actual.step)) {
                    if (p.has(key)) assertEquals("$where $key", p.getDouble(key), value!!.toDouble(), 1e-6) else assertEquals("$where $key", null, value)
                }
                assertEquals("$where unit", if (p.has("unit")) p.getString("unit") else null, actual.unit)
                assertEquals("$where choicesFrom", if (p.has("choicesFrom")) p.getString("choicesFrom") else null, actual.choicesFrom)
                assertEquals("$where bound", if (p.has("bound")) p.getString("bound") else null, actual.bound)
                val choices = p.optJSONObject("choices")
                val expectedChoices = choices?.keys()?.asSequence()?.associateWith { choices.getString(it) }.orEmpty()
                assertEquals("$where choices", expectedChoices, actual.choices.mapValues { text(it.value) })
            }
        }
    }

    @Test fun orderMatchesSharedJson() {
        val source = file("src/shared/videos/ui/command-labels.json").readText()
        val commands = source.indexOf('{', source.indexOf("\"commands\""))
        assertEquals("command order", topKeys(source, commands), VideoCommandLabels.table.keys.toList())
        for ((id, label) in VideoCommandLabels.table) {
            val command = source.indexOf("\"$id\"", commands)
            val params = source.indexOf('{', source.indexOf("\"params\"", command))
            assertEquals("$id param order", topKeys(source, params), label.params.keys.toList())
        }
    }

    @Test fun everySliderHasARange() {
        for ((id, command) in VideoCommandLabels.table) for ((name, p) in command.params) {
            if (p.control != VideoParamControl.SLIDER) continue
            assertNotNull("$id.$name min", p.min)
            assertTrue("$id.$name has a max or a bound", p.max != null || p.bound in listOf("frame", "source"))
            assertTrue("$id.$name step", (p.step ?: 0f) > 0f)
        }
    }
}
