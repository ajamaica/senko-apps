package com.usesenko.app.office.sheets

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.sheets.core.SheetWarning
import com.usesenko.app.office.sheets.core.SheetsEngine
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Replays src/shared/sheets/senko-core-abi-cases.json (in the test APK under assets/sheets/)
 * through [SheetsEngine], so the Kotlin wrapper must give the Rust core's answers
 * (iOS: SheetsConformanceTests.swift).
 */
@RunWith(AndroidJUnit4::class)
class SheetsConformanceTest {
    private val assets get() = InstrumentationRegistry.getInstrumentation().context.assets

    private fun bytes(path: String): ByteArray = assets.open("sheets/$path").use { it.readBytes() }

    @Test
    fun everyAbiCaseMatchesTheRustCore() = runBlocking {
        val file = JSONObject(bytes("senko-core-abi-cases.json").toString(Charsets.UTF_8))
        val view = file.getString("viewport")
        val cases = file.getJSONArray("cases")
        assertEquals(202, cases.length())
        val failures = mutableListOf<String>()
        for (i in 0 until cases.length()) {
            val case = cases.getJSONObject(i)
            val actual = answer(case, view)
            if (!same(case.get("expect"), actual)) failures += "${case.getString("name")}: expected ${case.get("expect")}, got $actual"
        }
        assertTrue(failures.joinToString("\n"), failures.isEmpty())
    }

    private suspend fun answer(case: JSONObject, view: String): JSONObject {
        when (case.getString("action")) {
            "format" -> return SheetsEngine.format(case.getString("request")).json()
            "open" -> {
                val engine = try {
                    open(case)
                } catch (e: SheetsEngine.BridgeException) {
                    return refusal(e)
                }
                return engine.use {
                    JSONObject().put("viewport", it.viewport(view).json()).put("warnings", JSONArray(it.openSheetWarnings.map(::json)))
                }
            }
            "view" -> return open(case).use { JSONObject().put("viewport", it.viewport(case.getString("request")).json()) }
            "layout" -> return open(case).use { engine ->
                val request = case.getString("request")
                try {
                    JSONObject().put("layout", summarized(engine.layoutJson(request.ifEmpty { null }).json()))
                } catch (e: SheetsEngine.BridgeException) {
                    refusal(e)
                }
            }
            "sheets" -> return open(case).use { engine ->
                val inspected = engine.inspect().json()
                JSONObject().put("sheets", inspected.get("sheets")).put("active", inspected.get("active"))
            }
            "save" -> return open(case).use { engine ->
                val ran = steps(engine, case)
                val saved = try {
                    val out = engine.save(case.getString("format"))
                    JSONObject().put("format", out.format).put("warnings", JSONArray(out.sheetWarnings.map(::json)))
                } catch (e: SheetsEngine.BridgeException) {
                    refusal(e)
                }
                JSONObject().put("steps", ran).put("save", saved)
            }
            "pdf" -> return open(case).use { engine ->
                // A PDF export: its metadata, first eight bytes and %%EOF, as the generator pins them.
                try {
                    val out = engine.save(case.getString("request"))
                    val meta = JSONObject().put("format", out.format).put("warnings", JSONArray(out.sheetWarnings.map(::json)))
                    out.pages?.let { meta.put("pages", it) }
                    val head = String(out.bytes.copyOfRange(0, minOf(8, out.bytes.size)), Charsets.UTF_8)
                    val tail = String(out.bytes.copyOfRange(maxOf(0, out.bytes.size - 16), out.bytes.size), Charsets.UTF_8).trimEnd()
                    JSONObject().put("save", meta).put("head", head).put("eof", tail.endsWith("%%EOF"))
                } catch (e: SheetsEngine.BridgeException) {
                    refusal(e)
                }
            }
            "resave" -> {
                var saved = open(case).use { it.save(case.getString("format")).bytes }
                case.optString("application").takeIf { it.isNotEmpty() }?.let { saved = replacingAppXml(saved, it) }
                val again = SheetsEngine.open(case.getString("file").substringAfterLast('/'), saved)
                return again.use { JSONObject().put("warnings", JSONArray(it.openSheetWarnings.map(::json))) }
            }
            "edit" -> return open(case).use { engine ->
                val answer = JSONObject().put("steps", steps(engine, case))
                case.optString("view").takeIf { it.isNotEmpty() }?.let { answer.put("viewport", engine.viewport(it).json()) }
                if (case.optBoolean("inspect")) {
                    val inspected = engine.inspect().json()
                    answer.put("sheets", inspected.get("sheets")).put("active", inspected.get("active"))
                }
                case.optJSONArray("commands")?.let { ids ->
                    val catalog = engine.commands().jsonArray()
                    val enabled = JSONObject()
                    for (i in 0 until ids.length()) {
                        val id = ids.getString(i)
                        val found = (0 until catalog.length()).map { catalog.getJSONObject(it) }.firstOrNull { it.getString("id") == id }
                        enabled.put(id, found?.get("enabled") ?: JSONObject.NULL)
                    }
                    answer.put("commands", enabled)
                }
                answer
            }
            else -> error("Unknown action in $case")
        }
    }

    /** A blank workbook when the case names no file. */
    private suspend fun open(case: JSONObject): SheetsEngine {
        val path = case.optString("file").ifEmpty { return SheetsEngine.create() }
        return SheetsEngine.open(path.substringAfterLast('/'), bytes(path))
    }

    /** Runs a case's steps from revision 1, as the Rust generator does: `edit` for a step that is a
     *  JSON array, a layout for the step `layout`, `charts` or `outline`, `agent`, `prepareEdit`,
     *  `commitEdit`, `setLocale` or `chartRender` for a step `agent {…}`, `prepare […]`,
     *  `commit`, `locale {…}`, `chart {…}` or `chart-summary {…}`, else `run`. Each answer is
     *  `{status, body}`, `{status, truncated, capped, items}`, `{status, rowHeights}`,
     *  `{status, charts}`, `{status, outline}`, `{status, xlsx}`, `{status}` or `{status, error, reason?}`. */
    private suspend fun steps(engine: SheetsEngine, case: JSONObject): JSONArray {
        var revision = 1L
        val out = JSONArray()
        val steps = case.optJSONArray("steps") ?: JSONArray()
        for (i in 0 until steps.length()) {
            val step = steps.getString(i)
            val kind = listOf("agent ", "prepare ", "locale ", "chart ", "chart-summary ", "commit").firstOrNull { step.startsWith(it) }
            if (kind != null) {
                val input = step.substring(kind.length)
                try {
                    when (kind) {
                        "agent " -> out.put(JSONObject().put("status", 0).put("body", engine.agent(input).json()))
                        "prepare " -> {
                            val prepared = engine.prepareEdit(input, revision)
                            revision = prepared.revision
                            val pk = prepared.bytes.size >= 4 && prepared.bytes[0] == 0x50.toByte() && prepared.bytes[1] == 0x4B.toByte() &&
                                prepared.bytes[2] == 0x03.toByte() && prepared.bytes[3] == 0x04.toByte()
                            out.put(JSONObject().put("status", 0).put("xlsx", pk))
                        }
                        "locale " -> {
                            engine.setLocale(input)
                            out.put(JSONObject().put("status", 0))
                        }
                        "chart " -> out.put(JSONObject().put("status", 0).put("body", engine.chartRender(input).json()))
                        "chart-summary " -> {
                            // A capped chart: what was cut and how many items, as the generator pins it.
                            val drawn = engine.chartRender(input).json()
                            out.put(JSONObject().put("status", 0).put("truncated", drawn.get("truncated")).put("capped", drawn.get("capped"))
                                .put("items", drawn.getJSONArray("items").length()))
                        }
                        else -> {
                            val committed = engine.commitEdit(revision)
                            revision = committed.revision
                            out.put(JSONObject().put("status", 0).put("body", committed.json()))
                        }
                    }
                } catch (e: SheetsEngine.BridgeException) {
                    val refused = JSONObject().put("status", e.status).put("error", e.code)
                    e.reason?.let { refused.put("reason", it) }
                    out.put(refused)
                }
                continue
            }
            if (step == "layout" || step == "charts" || step == "outline") {
                // `outline` is null for a sheet without grouped rows or columns (the layout has no such key).
                val key = if (step == "layout") "rowHeights" else step
                out.put(JSONObject().put("status", 0).put(key, engine.layoutJson().json().opt(key) ?: JSONObject.NULL))
                continue
            }
            try {
                val ran = if (step.startsWith("[")) engine.edit(step, revision) else engine.run(step, revision)
                revision = ran.revision
                out.put(JSONObject().put("status", 0).put("body", JSONObject(ran.text())))
            } catch (e: SheetsEngine.BridgeException) {
                val refused = JSONObject().put("status", e.status).put("error", e.code)
                e.reason?.let { refused.put("reason", it) }
                out.put(refused)
            }
        }
        return out
    }

    /** The package with `docProps/app.xml` replaced by the text the Rust generator writes
     *  (`app_xml` in abi_cases.rs); every other entry is copied as it is. */
    private fun replacingAppXml(saved: ByteArray, application: String): ByteArray {
        val appXml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
            "<Properties xmlns=\"http://schemas.openxmlformats.org/officeDocument/2006/extended-properties\">" +
            "<Application>$application</Application></Properties>"
        val out = java.io.ByteArrayOutputStream()
        var replaced = false
        java.util.zip.ZipInputStream(saved.inputStream()).use { input ->
            java.util.zip.ZipOutputStream(out).use { zip ->
                while (true) {
                    val entry = input.nextEntry ?: break
                    zip.putNextEntry(java.util.zip.ZipEntry(entry.name))
                    if (entry.name == "docProps/app.xml") {
                        zip.write(appXml.toByteArray())
                        replaced = true
                    } else {
                        input.copyTo(zip)
                    }
                    zip.closeEntry()
                }
            }
        }
        assertTrue("the saved package has a docProps/app.xml", replaced)
        return out.toByteArray()
    }

    /** A typed warning back as the engine's JSON object. */
    private fun json(w: SheetWarning): JSONObject {
        val effect = when (w.effect) {
            SheetWarning.Effect.KEPT -> "kept"
            SheetWarning.Effect.DROPPED -> "dropped"
            SheetWarning.Effect.CHANGED -> "changed"
        }
        val out = JSONObject().put("code", w.code).put("message", w.message).put("effect", effect)
        w.part?.let { out.put("part", it) }
        w.summary?.let { out.put("summary", it) }
        return out
    }

    private fun refusal(e: SheetsEngine.BridgeException) = JSONObject().put("error", e.code).put("status", e.status)

    /** A layout with each axis's runs as `{count, first, last}`, as the golden file pins it. */
    private fun summarized(layout: JSONObject): JSONObject {
        for (key in listOf("rowHeights", "colWidths")) {
            val runs = layout.getJSONArray(key)
            val n = runs.length()
            layout.put(key, JSONObject().put("count", n)
                .put("first", if (n > 0) runs.get(0) else JSONObject.NULL)
                .put("last", if (n > 0) runs.get(n - 1) else JSONObject.NULL))
        }
        return layout
    }

    /** Structural JSON equality: key order is ignored and numbers compare by value. */
    private fun same(a: Any?, b: Any?): Boolean = when {
        a is JSONObject && b is JSONObject -> a.length() == b.length() && a.keys().asSequence().all { b.has(it) && same(a.get(it), b.get(it)) }
        a is JSONArray && b is JSONArray -> a.length() == b.length() && (0 until a.length()).all { same(a.get(it), b.get(it)) }
        a is Number && b is Number -> a.toDouble() == b.toDouble()
        else -> a == b
    }
}
