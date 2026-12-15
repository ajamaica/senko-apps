package com.usesenko.app.decks

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.json.JSONArray
import org.json.JSONObject

@RunWith(AndroidJUnit4::class)
class DeckNativeTest {
    /** Every engine gallery label the ribbon shows has a generated catalog name (S4 Task 5). */
    @Test fun everyGalleryLabelHasACatalogName() {
        DeckSession.create("{}".toByteArray()).use { session ->
            val catalog = JSONObject(session.call(11, """{"id":"ui.catalog","params":{}}""".toByteArray()).toString(Charsets.UTF_8))
            val galleries = catalog.getJSONObject("galleries")
            val missing = mutableListOf<String>()
            for ((gallery, fields) in listOf("shapes" to listOf("label", "category"), "transitions" to listOf("label", "category"), "animations" to listOf("label"), "tableStyles" to listOf("label"))) {
                val entries = galleries.getJSONArray(gallery)
                for (i in 0 until entries.length()) for (field in fields) {
                    val text = entries.getJSONObject(i).optString(field)
                    if (text.isNotEmpty() && text !in com.usesenko.app.decks.office.SlideCatalogNameIds.ids) missing += "$gallery.$field: $text"
                }
            }
            // Each transition's and animation's own options (the forms' Options field).
            for (gallery in listOf("transitions", "animations")) {
                val entries = galleries.getJSONArray(gallery)
                for (i in 0 until entries.length()) {
                    val options = entries.getJSONObject(i).optJSONArray("options") ?: continue
                    for (j in 0 until options.length()) {
                        val token = options.getString(j)
                        if ("option:$token" !in com.usesenko.app.decks.office.SlideCatalogNameIds.ids) missing += "$gallery option: $token"
                    }
                }
            }
            assertTrue("missing: $missing", missing.isEmpty())
        }
    }

    /** Review Focus 3: the names follow the app's language (a German configuration gives German catalog words). */
    @Test fun theCatalogNamesFollowTheAppLanguage() {
        val app = androidx.test.platform.app.InstrumentationRegistry.getInstrumentation().targetContext
        val german = app.createConfigurationContext(android.content.res.Configuration(app.resources.configuration).apply { setLocales(android.os.LocaleList.forLanguageTags("de")) })
        val words = com.usesenko.app.decks.office.SlideCatalogWords.of(german.resources)
        assertNotEquals("Cut", words.word("Cut"))
        assertEquals("Cut", com.usesenko.app.decks.office.SlideCatalogWords.of(app.createConfigurationContext(android.content.res.Configuration(app.resources.configuration).apply { setLocales(android.os.LocaleList.forLanguageTags("en")) }).resources).word("Cut"))
    }

    @Test fun actualJniWrapperPreparesCommitsRendersAndReopensPowerPoint() {
        DeckSession.create("{}".toByteArray()).use { session ->
            val original = session.call(10)
            val version = session.revision
            val prepared = session.call(5,"[{\"id\":\"slide.notes\",\"params\":{\"text\":\"JNI notes\"}}]".toByteArray())
            assertEquals(version,session.revision)
            assertFalse(original.contentEquals(prepared))
            assertArrayEquals(original,session.call(10))
            session.call(6)
            assertTrue(session.revision > version)
            assertEquals("JNI notes",JSONObject(session.call(3).toString(Charsets.UTF_8)).getJSONObject("slide").getString("notes"))
            val preview = session.call(8,"{\"maxSide\":320}".toByteArray())
            assertArrayEquals(byteArrayOf(-119,80,78,71,13,10,26,10),preview.take(8).toByteArray())
            val pptx = session.call(9,"{\"format\":\"pptx\"}".toByteArray())
            DeckSession.open(pptx,"Presentation.pptx").use { reopened ->
                assertEquals("JNI notes",JSONObject(reopened.call(3).toString(Charsets.UTF_8)).getJSONObject("slide").getString("notes"))
            }
        }
    }

    @Test fun historyMarkAndSquashMakeOneSenkoEditStep() {
        DeckSession.create("{}".toByteArray()).use { session ->
            val before = session.call(10)
            val mark = JSONObject(session.call(DeckSession.HISTORY_MARK).toString(Charsets.UTF_8))
            assertEquals(session.revision, mark.getLong("revision"))
            session.call(5, """[{"id":"insert.textBox","params":{"text":"One","rect":[40,40,200,60]}}]""".toByteArray()); session.call(6)
            session.call(5, """[{"id":"insert.textBox","params":{"text":"Two","rect":[40,140,200,60]}}]""".toByteArray()); session.call(6)
            val last = session.revision
            val reply = JSONObject(session.callAt(DeckSession.HISTORY_SQUASH, last).toString(Charsets.UTF_8))
            assertTrue(reply.getBoolean("squashed"))
            assertEquals(last + 1, session.revision)
            val info = JSONObject(session.call(11, """{"id":"document.inspect"}""".toByteArray()).toString(Charsets.UTF_8))
            assertEquals("Senko edit", info.getString("undo"))
            session.call(5, """[{"id":"edit.undo","params":{}}]""".toByteArray()); session.call(6)
            assertArrayEquals(before, session.call(10))
        }
    }

    @Test fun aStaleSquashChangesNothing() {
        DeckSession.create("{}".toByteArray()).use { session ->
            session.call(DeckSession.HISTORY_MARK)
            session.call(5, """[{"id":"insert.textBox","params":{"text":"Senko","rect":[40,40,200,60]}}]""".toByteArray()); session.call(6)
            val senko = session.revision
            session.call(5, """[{"id":"insert.textBox","params":{"text":"Chat","rect":[40,140,200,60]}}]""".toByteArray()); session.call(6)
            val now = session.revision
            val failure = runCatching { session.callAt(DeckSession.HISTORY_SQUASH, senko) }.exceptionOrNull()
            assertTrue("${failure?.message}", failure?.message.orEmpty().contains("Presentation changed"))
            assertEquals(now, session.revision)
            val info = JSONObject(session.call(11, """{"id":"document.inspect"}""".toByteArray()).toString(Charsets.UTF_8))
            assertNotEquals("the steps stayed apart", "Senko edit", info.optString("undo"))
            session.call(5, """[{"id":"edit.undo","params":{}}]""".toByteArray()); session.call(6)
            val texts = JSONObject(session.call(3).toString(Charsets.UTF_8)).getJSONObject("slide").getJSONArray("shapes").let { shapes ->
                (0 until shapes.length()).map { shapes.getJSONObject(it).optString("text") }
            }
            assertTrue("Undo took back only the newest: $texts", "Senko" in texts && "Chat" !in texts)
        }
    }

    /** DeckModel's wrappers on the open deck: the squash refreshes the editor's state. */
    @Test fun theModelsHistoryCallsWrapTheBridge() {
        val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as android.app.Application
        val model = DeckModel.get(app)
        val project = model.office { officeCreate() }
        try {
            model.office { agentOpen(project.id) }
            val start = model.office { historyMark() }
            assertEquals(start, model.state.optLong("revision"))
            repeat(2) { i ->
                val head = model.office { agentRead(project.id, "inspect") as JSONObject }
                model.office { agentEdit(project.id, head.getLong("revision"), head.getString("version"),
                    JSONArray("""[{"id":"insert.textBox","params":{"text":"Box $i","rect":[40,${40 + i * 80},200,60]}}]""")) }
            }
            val last = model.state.optLong("revision")
            assertTrue(model.office { historySquash(last) })
            assertEquals(last + 1, model.state.optLong("revision"))
            assertEquals("Senko edit", (model.office { query("document.inspect") } as JSONObject).getString("undo"))
        } finally {
            InstrumentationRegistry.getInstrumentation().runOnMainSync { model.back() }
            val end = System.currentTimeMillis() + 20_000
            while (model.busy && System.currentTimeMillis() < end) Thread.sleep(50)
            model.office { officeDelete(project) }
        }
    }
}
