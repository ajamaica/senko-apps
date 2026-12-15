package com.usesenko.app.videos

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.UUID

/**
 * Drives the production Videos JNI entry through libsenko_core_jni.so, the library every Rust
 * engine links into (scripts/tests/filmcraft/NativeVideos.java runs the same steps on the Mac;
 * iOS: VideosEngineTests).
 */
@RunWith(AndroidJUnit4::class)
class NativeVideosTest {
    private fun native(action: Int, session: Long, revision: Long, json: String) =
        NativeVideos.call(action, session, revision, json.toByteArray())

    /** One open project, keeping the latest revision the way VideosModel and the Swift wrapper do. */
    private inner class Project(open: VideoReply) {
        val session = open.session
        var revision = open.revision
        init { assertEquals(0, open.status); assertTrue(session > 0) }
        fun call(action: Int, json: String = "{}"): VideoReply =
            native(action, session, revision, json).also { if (it.revision != 0L) revision = it.revision }
    }

    @Test fun createEditPreviewReopenAndAgentHelpThroughSenkoCore() {
        val library = File(InstrumentationRegistry.getInstrumentation().targetContext.cacheDir, UUID.randomUUID().toString())
        val root = File(library, UUID.randomUUID().toString())
        library.mkdirs()
        try {
            val params = JSONObject().put("name", "Senko core").put("width", 160).put("height", 90).put("fps", 24)
            val project = Project(native(1, 0, 0, JSONObject().put("root", root.path).put("params", params).toString()))
            val matte = JSONObject().put("id", "file.newColorMatte")
                .put("params", JSONObject().put("color", "#af451f").put("seconds", 1))
            val added = project.call(5, matte.toString())
            assertEquals(0, added.status)
            val item = JSONObject(String(added.bytes)).getJSONObject("output").getLong("item")
            val place = JSONObject().put("id", "timeline.place")
                .put("params", JSONObject().put("item", item).put("track", "V1").put("audio", false))
            assertEquals(0, project.call(5, place.toString()).status)
            val image = project.call(6, """{"frame":0}""")
            assertEquals(0, image.status)
            assertArrayEquals(byteArrayOf(137.toByte(), 80, 78, 71, 13, 10, 26, 10), image.bytes.copyOf(8))
            assertEquals(1, project.call(5, """{"id":"file.open"}""").status)
            assertEquals(0, project.call(13).status)
            assertEquals(0, native(10, project.session, 0, "{}").status)

            val reopened = Project(native(2, 0, 0, JSONObject().put("root", root.path).toString()))
            val snapshot = JSONObject(String(reopened.call(3).bytes))
            assertEquals(24, snapshot.getJSONObject("sequence").getInt("durationFrames"))
            assertArrayEquals(image.bytes, reopened.call(6, """{"frame":0}""").bytes)
            assertEquals(0, native(10, reopened.session, 0, "{}").status)

            val help = native(16, 0, 0, JSONObject().put("library", library.path).put("args", JSONArray(listOf("--help"))).toString())
            assertEquals(0, help.status)
            assertTrue(String(help.bytes).contains("senko-videos"))
        } finally {
            library.deleteRecursively()
        }
    }
}
