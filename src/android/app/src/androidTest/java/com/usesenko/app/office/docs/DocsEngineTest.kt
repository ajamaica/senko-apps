package com.usesenko.app.office.docs

import android.os.Looper
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.docs.core.DocsEngine
import com.usesenko.app.office.docs.core.DocsFontFeed
import com.usesenko.app.office.docs.core.DocsNative
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith

/** The Kotlin wrapper over `wd_call` (iOS: DocsEngineTests.swift). No UI uses it in D1. */
@RunWith(AndroidJUnit4::class)
class DocsEngineTest {
    private val assets get() = InstrumentationRegistry.getInstrumentation().context.assets

    /** src/shared/docs is the root of the test APK's assets. */
    private fun shared(path: String): ByteArray = assets.open(path).use { it.readBytes() }

    private suspend fun failure(block: suspend () -> Unit): DocsEngine.BridgeException = try {
        block()
        fail("expected a BridgeException")
        error("unreachable")
    } catch (e: DocsEngine.BridgeException) {
        e
    }

    private fun insert(text: String) = JSONObject().put("id", "text.insert").put("params", JSONObject().put("text", text)).toString()

    private suspend fun text(engine: DocsEngine, revision: Long): String =
        engine.run("""{"id":"document.text","params":{}}""", revision).json().getJSONObject("result").getString("text")

    private fun startsWith(bytes: ByteArray, prefix: ByteArray) = bytes.size >= prefix.size && bytes.copyOfRange(0, prefix.size).contentEquals(prefix)

    @Test
    fun versionNamesThePinnedWordCraft() = runBlocking {
        assertEquals("e059dd7ec2d5477a367195d7789ad085a39a8368", DocsEngine.version().json().getString("wordcraft"))
    }

    /** Callers on the main thread just suspend: every `wd_call` runs on the one core thread. */
    @Test
    fun workRunsOnTheCoreThreadNeverTheMainThread() = runBlocking {
        assertFalse(DocsEngine.isOnCoreThread)
        val fromMain = withContext(Dispatchers.Main) {
            assertTrue(Looper.getMainLooper().isCurrentThread)
            DocsEngine.version()
            DocsEngine.onCore { Thread.currentThread() to DocsEngine.isOnCoreThread }
        }
        assertTrue(fromMain.second)
        assertFalse(fromMain.first == Looper.getMainLooper().thread)
        assertEquals("one thread for every call", fromMain.first, DocsEngine.onCore { Thread.currentThread() })
    }

    /** Empty input may be null or an empty array: with length 0 the core never reads the pointer. */
    @Test
    fun emptyInputIsNullOrAnEmptyArray() = runBlocking {
        val (fromNull, fromEmpty) = DocsEngine.onCore {
            DocsNative.call(DocsEngine.VERSION, 0, 0, null) to DocsNative.call(DocsEngine.VERSION, 0, 0, ByteArray(0))
        }
        assertEquals(DocsEngine.OK, fromNull!!.status)
        assertEquals(DocsEngine.OK, fromEmpty!!.status)
        assertArrayEquals(fromNull.bytes, fromEmpty.bytes)
    }

    /** Every fixture and edge package opens (the legacy Word 2003 XML one is refused as
     *  `unsupported`), answers a command and lays out a first page. */
    @Test
    fun everyFixtureAndEdgePackageOpens() = runBlocking {
        val paths = listOf("fixtures", "edge").flatMap { folder ->
            assets.list(folder).orEmpty().filter { it.endsWith(".docx") }.sorted().map { "$folder/$it" }
        }
        assertEquals(21, paths.size)
        for (path in paths) {
            val name = path.substringAfterLast('/')
            if (name == "19-legacy-word.docx") {
                assertEquals(path, "unsupported", failure { DocsEngine.open(name, shared(path)) }.code)
                continue
            }
            DocsEngine.open(name, shared(path)).use { engine ->
                assertFalse(path, engine.encrypted)
                text(engine, 1)
                val page = engine.page(0).json()
                assertTrue(path, page.getInt("pages") >= 1)
                assertNotNull(path, page.getJSONArray("items"))
            }
        }
    }

    /** The revision goes up only when the document changes; a stale revision is refused; a batch is
     *  all or nothing, one undo step labelled "Senko Edit". */
    @Test
    fun runAndEditFollowTheRevisionRules() = runBlocking {
        DocsEngine.open("01-plain.docx", shared("fixtures/01-plain.docx")).use { engine ->
            val typed = engine.run(insert("Hello "), 1)
            assertEquals(2L, typed.revision)
            assertEquals(2, typed.json().getInt("revision"))
            assertEquals("a selection keeps the revision", 2L, engine.run("""{"id":"select.all","params":{}}""", 2).revision)
            assertEquals("stale", failure { engine.run(insert("late"), 1) }.code)
            engine.run("""{"id":"caret.docEnd","params":{}}""", 2)
            val edited = engine.edit("""[{"id":"text.insert","params":{"text":"a"}},{"id":"text.insert","params":{"text":"b"}}]""", 2)
            assertEquals(3L, edited.revision)
            assertEquals(2, edited.json().getJSONArray("results").length())
            val before = text(engine, 3)
            assertTrue(before, before.endsWith("ab"))
            val failing = """[{"id":"text.insert","params":{"text":"x"}},{"id":"no.such.command","params":{}}]"""
            assertEquals("invalid", failure { engine.edit(failing, 3) }.code)
            assertEquals("a failed batch changes nothing", before, text(engine, 3))
            val inspected = engine.inspect().json()
            assertEquals(3, inspected.getInt("revision"))
            assertEquals("Senko Edit", inspected.getString("undo"))
            val tooMany = JSONArray(List(257) { JSONObject().put("id", "select.all").put("params", JSONObject()) }).toString()
            assertEquals("invalid", failure { engine.edit(tooMany, 3) }.code)
        }
    }

    /** A prepared edit returns the .docx to persist and blocks other writes until it is kept or
     *  discarded; discarding puts the document back at the same revision. */
    @Test
    fun prepareCommitAndCancel() = runBlocking {
        DocsEngine.create().use { engine ->
            val prepared = engine.prepareEdit("""[{"id":"text.insert","params":{"text":"Agent text"}}]""", 1)
            assertTrue("a .docx package", startsWith(prepared.bytes, byteArrayOf(0x50, 0x4B)))
            assertEquals("stale", failure { engine.run(insert("user"), 1) }.code)
            assertTrue(engine.inspect().json().getBoolean("pending"))
            assertEquals(2L, engine.commitEdit(1).revision)
            assertEquals("Agent text", text(engine, 2))
            engine.prepareEdit("""[{"id":"text.insert","params":{"text":" more"}}]""", 2)
            engine.cancelEdit()
            assertEquals("Agent text", text(engine, 2))
            DocsEngine.open("prepared.docx", prepared.bytes).use { assertEquals("Agent text", text(it, 1)) }
        }
    }

    @Test
    fun pagesRastersAndHitTesting() = runBlocking {
        DocsEngine.open("01-plain.docx", shared("fixtures/01-plain.docx")).use { engine ->
            val page = engine.page(0).json()
            val width = page.getDouble("width")
            assertTrue(width > 0)
            assertTrue(page.getDouble("height") > width)
            val items = page.getJSONArray("items")
            assertTrue((0 until items.length()).any { items.getJSONObject(it).getString("t") == "glyphs" })
            assertEquals("invalid", failure { engine.page(99) }.code)

            val raster = engine.raster(0, 0.0, 0.0, 100.0, 50.0, 2.0)
            assertEquals(200, raster.width)
            assertEquals(100, raster.height)
            assertEquals(200 * 100 * 4, raster.pixels.size)
            assertTrue(raster.premultiplied)
            assertEquals(page.getInt("pages"), raster.pages)
            assertEquals("limit", failure { engine.raster(0, 0.0, 0.0, 600.0, 800.0, 16.0) }.code)

            assertTrue(engine.hit("""{"page":0,"x":100,"y":80}""").json().get("pos") is JSONObject)
            val caret = engine.hit("""{"pos":{"block":0,"off":0}}""").json().getJSONObject("caret")
            assertEquals(0, caret.getInt("page"))
            assertTrue(caret.getDouble("height") > 0)
        }
    }

    /** Every save format, with its signature; the .docx reopens with the same text. */
    @Test
    fun savesEveryFormatAndReopensTheDocx() = runBlocking {
        val signatures: Map<String, (ByteArray) -> Boolean> = mapOf(
            "docx" to { b -> startsWith(b, byteArrayOf(0x50, 0x4B)) },
            "odt" to { b -> startsWith(b, byteArrayOf(0x50, 0x4B)) },
            "pdf" to { b -> startsWith(b, "%PDF".toByteArray()) },
            "rtf" to { b -> startsWith(b, "{\\rtf".toByteArray()) },
            "html" to { b -> b.toString(Charsets.UTF_8).lowercase().contains("<html") },
            "md" to { b -> b.toString(Charsets.UTF_8).contains("Victrola") },
            "txt" to { b -> b.toString(Charsets.UTF_8).contains("Victrola") },
        )
        assertEquals(signatures.keys, DocsEngine.SAVE_FORMATS.toSet())
        val (original, docx) = DocsEngine.open("06-table.docx", shared("fixtures/06-table.docx")).use { engine ->
            val original = text(engine, 1)
            for (format in DocsEngine.SAVE_FORMATS) {
                val saved = engine.save(format)
                assertEquals(format, saved.format)
                assertFalse(saved.encrypted)
                assertEquals(emptyList<String>(), saved.warnings)
                assertTrue(format, signatures.getValue(format)(saved.bytes))
            }
            assertEquals("invalid", failure { engine.save("xlsx") }.code)
            original to engine.save("docx").bytes
        }
        DocsEngine.open("06-table.docx", docx).use { assertEquals(original, text(it, 1)) }
    }

    /** A Word document opened with its password says so, and saves encrypted as .docx. */
    @Test
    fun aPasswordProtectedDocumentOpensWithItsPassword() = runBlocking {
        val file = shared("wordcraft/d02-encrypted.docx")
        assertEquals("encrypted", failure { DocsEngine.open("d02-encrypted.docx", file) }.code)
        val saved = DocsEngine.open("d02-encrypted.docx", file, "Senko-D1a").use { engine ->
            assertTrue(engine.encrypted)
            assertEquals(
                listOf("This document is protected with a password. Saving it as a Word document keeps the password."),
                engine.openWarnings,
            )
            engine.save("docx")
        }
        assertTrue(saved.encrypted)
        assertEquals("encrypted", failure { DocsEngine.open("again.docx", saved.bytes) }.code)
    }

    @Test
    fun errorsCarryTheEngineCodeAndStatus() = runBlocking {
        val closed = DocsEngine.create().use { engine ->
            assertEquals("blocked", failure { engine.run("""{"id":"review.readAloud","params":{}}""", 1) }.code)
            assertEquals("blocked", failure { engine.run("""{"id":"insert.picture","params":{"path":"/etc/hosts"}}""", 1) }.code)
            assertEquals("invalid", failure { DocsEngine.open("a/b.docx", byteArrayOf(1)) }.code)
            assertEquals("invalid", failure { DocsEngine.open("", byteArrayOf(1)) }.code)
            assertEquals("broken", failure { DocsEngine.open("plain.docx", "not a zip".toByteArray()) }.code)
            val commands = engine.commands().jsonArray()
            val ids = (0 until commands.length()).map { commands.getJSONObject(it).getString("id") }.toSet()
            assertTrue(ids.contains("text.insert"))
            assertFalse(ids.contains("review.readAloud"))
            engine
        }
        // use {} closed it (WD_CLOSE is queued before this call).
        assertEquals(DocsEngine.HANDLE, failure { closed.inspect() }.status)
    }

    /** The core holds at most 4 documents; close() frees a slot (it queues WD_CLOSE in order). */
    @Test
    fun theSessionLimit() = runBlocking {
        repeat(2) {
            val engines = List(4) { DocsEngine.create() }
            assertEquals("the core holds 4 documents", "limit", failure { DocsEngine.create() }.code)
            engines.forEach { it.close() }
        }
    }

    /** Opens 4 documents and drops them without close(). A separate frame, so nothing keeps them. */
    private suspend fun dropFourEngines() {
        List(4) { DocsEngine.create() }
    }

    /** An engine dropped without close() is closed on the core thread once the GC reclaims it. */
    @Test
    fun droppedEnginesFreeTheirSlots() = runBlocking {
        dropFourEngines()
        var tracked = DocsEngine.trackedEngines()
        for (attempt in 0 until 100) {
            if (tracked == 0) break
            System.gc()
            Runtime.getRuntime().runFinalization()
            Thread.sleep(50)
            tracked = DocsEngine.trackedEngines()
        }
        assertEquals("every dropped engine was reclaimed and closed", 0, tracked)
        List(4) { DocsEngine.create() }.forEach { it.close() }
    }

    /** The font feed ran before the first document (once per process) and fed /system/fonts. With
     *  it, text set in a font a document names uses it, and the scripts of Senko's languages have
     *  glyphs (glyph ids, not pixels). Logs the measurements for the report. */
    @Test
    fun theFontFeedMakesTheScriptsOfSenkosLanguagesRender() = runBlocking {
        DocsEngine.create().use { engine ->
            val feed = DocsEngine.fontFeed()
            assertTrue(feed.files > 0)
            assertTrue(feed.faces > 0)
            assertTrue(feed.bytes > 0)
            Log.i("SENKO-FONTS", "android feed: ${feed.summary}")
            assertEquals("fed once per process", feed.files, DocsEngine.fontFeed().files)

            val samples = DocsFontFeed.SCRIPT_SAMPLES
            val steps = JSONArray()
            samples.forEachIndexed { index, sample ->
                if (index > 0) steps.put(JSONObject().put("id", "text.newParagraph").put("params", JSONObject()))
                steps.put(JSONObject().put("id", "text.insert").put("params", JSONObject().put("text", sample.text)))
            }
            steps.put(JSONObject().put("id", "select.all").put("params", JSONObject()))
            steps.put(JSONObject().put("id", "format.font").put("params", JSONObject().put("name", DocsFontFeed.DOCUMENT_FONT_PROBE)))
            engine.edit(steps.toString(), 1)
            // CJK is fed at startup only for a CJK user; otherwise on demand (D2 gate a).
            val onDemand = engine.feedMissingFonts()
            Log.i("SENKO-FONTS", "android on demand: ${onDemand?.summary ?: "none"}")
            val left = engine.fontNeeds().json().getJSONArray("scripts")
            assertEquals("every script of Senko's languages is covered after the on-demand feed: $left", 0, left.length())
            val items = engine.page(0).json().getJSONArray("items")
            val runs = (0 until items.length()).map { items.getJSONObject(it) }.filter { it.getString("t") == "glyphs" }
            val report = mutableListOf<String>()
            for (sample in samples) {
                val mine = runs.filter { run ->
                    val shown = run.optString("text").trim()
                    shown.isNotEmpty() && sample.text.contains(shown)
                }
                val glyphs = mine.flatMap { run -> run.getJSONArray("glyphs").let { g -> (0 until g.length()).map { g.getJSONArray(it).getLong(0) } } }
                val families = mine.map { it.getJSONObject("font").getString("family") }.toSortedSet()
                val missing = glyphs.count { it == 0L }
                report += "${sample.script}=${families.joinToString("+")}(${glyphs.size - missing}/${glyphs.size})"
                assertTrue(sample.script, glyphs.isNotEmpty())
                assertEquals("${sample.script} has glyphs missing in $families", 0, missing)
            }
            Log.i("SENKO-FONTS", "android scripts: ${report.joinToString(" ")}")
            val latin = runs.first { it.optString("text").contains(samples[0].text.take(5)) }
            assertEquals("a font the document names comes from the feed", DocsFontFeed.DOCUMENT_FONT_PROBE, latin.getJSONObject("font").getString("family"))
        }
    }

    @Test
    fun addFontRefusesEmptyBytesAndAddsNoFaceForGarbage() = runBlocking {
        assertEquals("invalid", failure { DocsEngine.addFont(ByteArray(0)) }.code)
        assertEquals(0, DocsEngine.addFont("not a font".toByteArray()))
    }
}
