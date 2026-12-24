package com.usesenko.app.office.docs

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.docs.core.DocsEngine
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Replays src/shared/docs/senko-core-abi-cases.json (the root of the test APK's assets) through
 * [DocsEngine], so the Kotlin wrapper must give the Rust core's answers (spec ruling 16; iOS:
 * DocsConformanceTests.swift).
 */
@RunWith(AndroidJUnit4::class)
class DocsConformanceTest {
    private val assets get() = InstrumentationRegistry.getInstrumentation().context.assets

    private fun bytes(path: String): ByteArray = assets.open(path).use { it.readBytes() }

    @Test
    fun everyAbiCaseMatchesTheRustCore() = runBlocking {
        val file = JSONObject(bytes("senko-core-abi-cases.json").toString(Charsets.UTF_8))
        val request = file.getString("request")
        val cases = file.getJSONArray("cases")
        assertEquals(120, cases.length())
        val failures = mutableListOf<String>()
        for (i in 0 until cases.length()) {
            val case = cases.getJSONObject(i)
            val actual = answer(case, request)
            if (!same(case.get("expect"), actual)) failures += "${case.getString("name")}: expected ${case.get("expect")}, got $actual"
        }
        assertTrue(failures.joinToString("\n"), failures.isEmpty())
    }

    /**
     * The D3 cases (the `ai` list, written by docs/bridge/tests/ai_cases.rs): each opens a shared file
     * or a blank document (then `setup` Markdown), runs its steps at the current revision and must give
     * the recorded answers. `reopen` saves as .docx and opens the saved bytes again.
     */
    @Test
    fun everyAiCaseMatchesTheRustCore() = runBlocking {
        val file = JSONObject(bytes("senko-core-abi-cases.json").toString(Charsets.UTF_8))
        val cases = file.getJSONArray("ai")
        assertTrue(cases.length() > 150)
        val failures = mutableListOf<String>()
        for (i in 0 until cases.length()) {
            val case = cases.getJSONObject(i)
            val name = case.getString("name")
            var engine = if (case.has("open")) {
                val path = case.getString("open")
                DocsEngine.open(path.substringAfterLast('/'), bytes(path))
            } else {
                DocsEngine.create()
            }
            var revision = 1L
            if (case.has("setup")) revision = engine.setMarkdown(case.getString("setup"), revision).revision
            val closed = case.optBoolean("closed")
            if (closed) engine.close()
            val steps = case.getJSONArray("steps")
            for (s in 0 until steps.length()) {
                val step = steps.getJSONObject(s)
                val action = step.getString("action")
                val expected = step.getJSONObject("expect")
                val actual = if (action == "reopen") {
                    val saved = engine.save("docx")
                    engine.close()
                    engine = DocsEngine.open("document.docx", saved.bytes)
                    revision = 1
                    JSONObject().put("status", 0)
                } else {
                    val number = AI_ACTIONS.getValue(action)
                    val input = step.optString("input").toByteArray()
                    val sessionless = step.has("session") && !step.getBoolean("session")
                    try {
                        val output = if (sessionless) DocsEngine.raw(number, input) else engine.raw(number, step.optLong("revision", revision), input)
                        if (!sessionless) revision = output.revision
                        aiAnswer(action, output.bytes)
                    } catch (e: DocsEngine.BridgeException) {
                        val refused = JSONObject().put("status", e.status).put("error", e.code)
                        if (e.code.isNotEmpty()) refused.put("message", e.message.orEmpty())
                        if (e.ids.isNotEmpty()) refused.put("ids", JSONArray(e.ids))
                        refused
                    }
                }
                if (!same(expected, actual)) failures += "$name: $action: expected $expected, got $actual"
            }
            if (!closed) engine.close()
        }
        assertTrue(failures.joinToString("\n"), failures.isEmpty())
    }

    /** A successful step's answer as ai_cases.rs records it: `text` for WD_MARKDOWN, the packet's `meta`
     *  and whether a .docx follows for WD_PREPARE_AGENT_EDIT, else the JSON (if any). */
    private fun aiAnswer(action: String, bytes: ByteArray): JSONObject {
        val answer = JSONObject().put("status", 0)
        when (action) {
            "WD_MARKDOWN" -> answer.put("text", bytes.toString(Charsets.UTF_8))
            "WD_PREPARE_AGENT_EDIT" -> {
                val length = (bytes[0].toInt() and 0xFF) or ((bytes[1].toInt() and 0xFF) shl 8) or
                    ((bytes[2].toInt() and 0xFF) shl 16) or ((bytes[3].toInt() and 0xFF) shl 24)
                answer.put("meta", JSONObject(String(bytes, 4, length, Charsets.UTF_8)))
                answer.put("docx", bytes.size >= 6 + length && bytes[4 + length] == 'P'.code.toByte() && bytes[5 + length] == 'K'.code.toByte())
            }
            else -> if (bytes.isNotEmpty()) answer.put("json", org.json.JSONTokener(bytes.toString(Charsets.UTF_8)).nextValue())
        }
        return answer
    }

    private companion object {
        /** The `ai` steps' action names, as in senko_docs.h. */
        val AI_ACTIONS = mapOf(
            "WD_COMMIT_EDIT" to DocsEngine.COMMIT_EDIT, "WD_CANCEL_EDIT" to DocsEngine.CANCEL_EDIT, "WD_INSPECT" to DocsEngine.INSPECT,
            "WD_READ_BLOCKS" to DocsEngine.READ_BLOCKS, "WD_OUTLINE" to DocsEngine.OUTLINE, "WD_AGENT_EDIT" to DocsEngine.AGENT_EDIT,
            "WD_PREPARE_AGENT_EDIT" to DocsEngine.PREPARE_AGENT_EDIT, "WD_MARKDOWN" to DocsEngine.MARKDOWN,
            "WD_SET_MARKDOWN" to DocsEngine.SET_MARKDOWN, "WD_PARSE_MARKDOWN" to DocsEngine.PARSE_MARKDOWN,
            "WD_DRAFT_REQUEST" to DocsEngine.DRAFT_REQUEST, "WD_DRAFT_KEEP" to DocsEngine.DRAFT_KEEP, "WD_DRAFT_TEXT" to DocsEngine.DRAFT_TEXT,
            "WD_FONT_NEEDS" to DocsEngine.FONT_NEEDS, "WD_SET_LANGUAGES" to DocsEngine.SET_LANGUAGES, "WD_HIT" to DocsEngine.HIT,
            "WD_HISTORY_MARK" to DocsEngine.HISTORY_MARK, "WD_HISTORY_SQUASH" to DocsEngine.HISTORY_SQUASH,
            "WD_HISTORY_UNMARK" to DocsEngine.HISTORY_UNMARK,
        )
    }

    /** The answer the Rust generator (docs/bridge/tests/abi_cases.rs) records for one case; its header
     *  describes each action. */
    private suspend fun answer(case: JSONObject, request: String): JSONObject = when (case.getString("action")) {
        "open" -> {
            val path = case.getString("file")
            val password = if (case.has("password")) case.getString("password") else null
            try {
                DocsEngine.open(case.optString("as").ifEmpty { path.substringAfterLast('/') }, bytes(path), password).use { engine ->
                    val text = engine.run(request, 1).json().getJSONObject("result").get("text")
                    JSONObject().put("text", text).put("encrypted", engine.encrypted).put("warnings", JSONArray(engine.openWarnings))
                }
            } catch (e: DocsEngine.BridgeException) {
                refusal(e)
            }
        }
        "run" -> blank { engine ->
            JSONObject().put("revision", engine.run(case.getString("request"), case.optLong("revision", 1)).json().get("revision"))
        }
        "closed" -> {
            val engine = DocsEngine.create()
            engine.close()
            try {
                engine.run(case.getString("request"), 1)
                JSONObject().put("error", "answered")
            } catch (e: DocsEngine.BridgeException) {
                refusal(e)
            }
        }
        "page" -> {
            val asked = JSONObject(case.getString("request"))
            val page = asked.getInt("page")
            blank { engine ->
                val area = asked.optJSONObject("raster")
                if (area != null) {
                    val raster = engine.raster(
                        page, area.getDouble("x"), area.getDouble("y"), area.getDouble("width"), area.getDouble("height"), area.getDouble("scale"),
                    )
                    // `raster` refuses any format but rgba8.
                    JSONObject().put("width", raster.width).put("height", raster.height).put("format", "rgba8")
                        .put("premultiplied", raster.premultiplied)
                } else {
                    val shown = engine.page(page).json()
                    JSONObject().put("pages", shown.get("pages")).put("width", shown.get("width")).put("height", shown.get("height"))
                }
            }
        }
        "save" -> blank { engine ->
            val saved = engine.save(case.getString("format"))
            JSONObject().put("format", saved.format).put("warnings", JSONArray(saved.warnings)).put("encrypted", saved.encrypted)
        }
        "sessions" -> {
            val taken = List(4) { DocsEngine.create() }
            try {
                DocsEngine.create().use { JSONObject().put("error", "answered") }
            } catch (e: DocsEngine.BridgeException) {
                refusal(e)
            } finally {
                taken.forEach { it.close() }
            }
        }
        "font" -> try {
            JSONObject().put("faces", DocsEngine.addFont(case.getString("request").toByteArray()))
        } catch (e: DocsEngine.BridgeException) {
            refusal(e)
        }
        "languages" -> {
            // Sessionless and process-wide: the user's own languages go back afterwards (DocsEngine's feed).
            val answer = try {
                DocsEngine.raw(DocsEngine.SET_LANGUAGES, case.getString("request").toByteArray()).json()
            } catch (e: DocsEngine.BridgeException) {
                refusal(e)
            }
            val own = android.os.LocaleList.getDefault().let { list -> (0 until minOf(list.size(), 32)).map { list[it].toLanguageTag() } }
            DocsEngine.raw(DocsEngine.SET_LANGUAGES, JSONArray(own).toString().toByteArray())
            answer
        }
        "needs" -> blank { engine ->
            engine.run(case.getString("request"), 1)
            engine.fontNeeds().json()
        }
        "selection" -> blank { engine ->
            engine.run("""{"id":"text.insert","params":{"text":"Hello world"}}""", 1)
            val rects = engine.hit(case.getString("request")).json().optJSONArray("rects") ?: JSONArray()
            val pages = JSONArray()
            for (i in 0 until rects.length()) {
                val page = rects.getJSONObject(i).getInt("page")
                if (pages.length() == 0 || pages.getInt(pages.length() - 1) != page) pages.put(page)
            }
            JSONObject().put("rects", rects.length()).put("pages", pages)
        }
        else -> error("unknown action in $case")
    }

    /** Runs [work] on a blank document, closed afterwards; a refusal becomes `{error, status}`. */
    private suspend fun blank(work: suspend (DocsEngine) -> JSONObject): JSONObject = DocsEngine.create().use { engine ->
        try {
            work(engine)
        } catch (e: DocsEngine.BridgeException) {
            refusal(e)
        }
    }

    private fun refusal(e: DocsEngine.BridgeException) = JSONObject().put("error", e.code).put("status", e.status)

    private fun same(a: Any?, b: Any?): Boolean = when {
        a is JSONObject && b is JSONObject -> a.length() == b.length() && a.keys().asSequence().all { b.has(it) && same(a.get(it), b.get(it)) }
        a is JSONArray && b is JSONArray -> a.length() == b.length() && (0 until a.length()).all { same(a.get(it), b.get(it)) }
        a is Number && b is Number -> a.toDouble() == b.toDouble()
        else -> a == b
    }
}
