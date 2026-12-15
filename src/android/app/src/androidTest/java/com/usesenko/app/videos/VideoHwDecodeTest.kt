package com.usesenko.app.videos

import android.graphics.BitmapFactory
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONObject
import org.junit.After
import org.junit.AfterClass
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.UUID

/**
 * MediaCodec source decoding (src/shared/core/videos/src/hwdec/mediacodec.rs) through the
 * production JNI: a 1280×720 H.264 clip made with the system encoder is imported and its first
 * 60 frames are previewed, which decodes them through the registered MediaCodec decoder. The
 * emulator's codecs may be software ones the engine declines by default, so the tests that need
 * MediaCodec to decode allow software codecs through the `hwDecodingTest` host op.
 */
@RunWith(AndroidJUnit4::class)
class VideoHwDecodeTest {
    private class Project(val root: File, width: Int, height: Int, name: String) {
        var session = 0L
        var revision = 0L
        init { call(1, JSONObject().put("root", root.path).put("params", JSONObject().put("name", name).put("width", width).put("height", height).put("fps", 24))) }
        fun call(action: Int, params: JSONObject = JSONObject()): ByteArray {
            val reply = NativeVideos.call(action, session, revision, params.toString().toByteArray())
            assertEquals(String(reply.bytes), 0, reply.status)
            if (reply.session != 0L) session = reply.session
            if (reply.revision != 0L) revision = reply.revision
            return reply.bytes
        }
        fun json(action: Int, params: JSONObject = JSONObject()) = JSONObject(String(call(action, params)))
        fun edit(id: String, params: JSONObject) = json(5, JSONObject().put("id", id).put("params", params))
        fun host(params: JSONObject) = json(17, params)
        fun close() { NativeVideos.call(10, session, 0, "{}".toByteArray()) }
    }

    private val folders = ArrayList<File>()
    private fun folder() = File(InstrumentationRegistry.getInstrumentation().targetContext.cacheDir, UUID.randomUUID().toString()).also { folders.add(it) }

    @After fun cleanUp() {
        folders.forEach { it.deleteRecursively() }
    }

    /** A fresh project (fresh sources and decoders) with the clip on V1. */
    private fun withClip(): Project {
        val project = Project(folder(), 1280, 720, "Hardware decoding")
        clip().copyTo(File(project.root, "assets/clip.mp4"), overwrite = true)
        val item = project.json(7, JSONObject().put("name", "clip.mp4")).getJSONObject("output").getJSONArray("items").getLong(0)
        project.edit("timeline.place", JSONObject().put("item", item).put("track", "V1").put("frame", 0).put("audio", false))
        return project
    }

    private fun stats(project: Project) = project.host(JSONObject().put("op", "gpu")).getJSONObject("hw")

    private fun overrides(project: Project, missingCodec: Boolean, softwareCodecs: Boolean?) =
        project.host(JSONObject().put("op", "hwDecodingTest").put("missingCodec", missingCodec).put("softwareCodecs", softwareCodecs ?: JSONObject.NULL))

    private fun hardware(project: Project, on: Boolean) =
        assertEquals(on, project.host(JSONObject().put("op", "hwDecoding").put("on", on)).getBoolean("on"))

    /** Frames 0 until [count] previewed at 640 px, as ARGB pixels. */
    private fun frames(project: Project, count: Int): List<IntArray> = (0 until count).map { frame ->
        val png = project.call(6, JSONObject().put("frame", frame).put("size", 640))
        val bitmap = BitmapFactory.decodeByteArray(png, 0, png.size)
        assertEquals(640, bitmap.width)
        IntArray(bitmap.width * bitmap.height).also { bitmap.getPixels(it, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height); bitmap.recycle() }
    }

    private fun assertClose(expected: IntArray, actual: IntArray, tolerance: Int) {
        assertEquals(expected.size, actual.size)
        var worst = 0
        for (i in expected.indices) for (shift in intArrayOf(0, 8, 16, 24)) {
            worst = maxOf(worst, kotlin.math.abs(((expected[i] ushr shift) and 255) - ((actual[i] ushr shift) and 255)))
        }
        assertTrue("pixels differ by up to $worst", worst <= tolerance)
    }

    private fun software(): IntArray {
        val project = withClip()
        try {
            hardware(project, false)
            return frames(project, 31)[30]
        } finally {
            hardware(project, true)
            project.close()
        }
    }

    @Test fun decodesWithMediaCodec() {
        val project = withClip()
        try {
            overrides(project, missingCodec = false, softwareCodecs = true)
            val before = stats(project)
            val pictures = frames(project, 60)
            val after = stats(project)
            val decoded = (after.getLong("frames") + after.getLong("softwareFrames")) - (before.getLong("frames") + before.getLong("softwareFrames"))
            assertTrue("MediaCodec decoded nothing: $before $after", decoded >= 60)
            assertEquals("$before $after", before.getLong("fallbacks"), after.getLong("fallbacks"))
            assertTrue("the clip should change over time", pictures.zipWithNext().any { (a, b) -> !a.contentEquals(b) })
        } finally {
            overrides(project, missingCodec = false, softwareCodecs = null)
            project.close()
        }
    }

    @Test fun matchesSoftwareDecode() {
        val reference = software()
        val project = withClip()
        try {
            overrides(project, missingCodec = false, softwareCodecs = true)
            val before = stats(project)
            val picture = frames(project, 31)[30]
            val after = stats(project)
            assertTrue("$before $after", after.getLong("frames") + after.getLong("softwareFrames") > before.getLong("frames") + before.getLong("softwareFrames"))
            assertClose(reference, picture, 4)
        } finally {
            overrides(project, missingCodec = false, softwareCodecs = null)
            project.close()
        }
    }

    @Test fun fallsBackWhenCodecMissing() {
        val reference = software()
        val project = withClip()
        try {
            overrides(project, missingCodec = true, softwareCodecs = true)
            val before = stats(project)
            val picture = frames(project, 31)[30]
            val after = stats(project)
            assertTrue("$before $after", after.getLong("declined") > before.getLong("declined"))
            assertEquals("$before $after", before.getLong("sessions"), after.getLong("sessions"))
            assertEquals("$before $after", before.getLong("software"), after.getLong("software"))
            assertClose(reference, picture, 4)
        } finally {
            overrides(project, missingCodec = false, softwareCodecs = null)
            project.close()
        }
    }

    companion object {
        private var clipFile: File? = null

        /** The 3-second 1280×720 test clip (counting leader at half opacity over colour bars), made
         *  once with the system H.264 encoder. */
        @Synchronized fun clip(): File = clipFile ?: run {
            val root = File(InstrumentationRegistry.getInstrumentation().targetContext.cacheDir, "hwdec-" + UUID.randomUUID())
            val source = Project(root, 1280, 720, "Hardware decoding clip")
            try {
                val bars = source.edit("file.newBarsAndTone", JSONObject().put("seconds", 3)).getJSONObject("output").getLong("item")
                source.edit("timeline.place", JSONObject().put("item", bars).put("track", "V1").put("time", 0).put("audio", false))
                val leader = source.edit("file.newCountingLeader", JSONObject()).getJSONObject("output").getLong("item")
                source.edit("timeline.place", JSONObject().put("item", leader).put("track", "V2").put("time", 0).put("audio", false))
                val top = source.json(3).getJSONObject("sequence").getJSONArray("video").getJSONObject(1).getJSONArray("items").getJSONObject(0)
                val effects = top.getJSONArray("effects")
                val opacity = (0 until effects.length()).first { effects.getJSONObject(it).getString("effect") == "opacity" }
                source.edit("effects.setParam", JSONObject().put("clip", top.get("clip")).put("effect", opacity).put("param", "opacity").put("value", 50))
                source.edit("timeline.trim", JSONObject().put("clip", top.get("clip")).put("edge", "out").put("deltaFrames", -(8 * 24 - 72)))
                val info = source.host(JSONObject().put("op", "renderInfo"))
                val file = File(info.getString("path"))
                VideoTransfer().use { VideoNativeEncoder.encode(file, info, false, it, source::call, scale = 1.0) }
                assertTrue(file.length() > 1000)
                File(root.parentFile, root.name + ".mp4").also { file.copyTo(it, overwrite = true); clipFile = it }
            } finally {
                source.close()
                root.deleteRecursively()
            }
        }

        @AfterClass @JvmStatic fun deleteClip() {
            clipFile?.delete()
            clipFile = null
        }
    }
}
