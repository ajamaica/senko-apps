package com.usesenko.app.videos

import android.app.Application
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import java.io.File
import java.util.UUID

/** A saved project in the app's Videos library: a color matte on V1 under a title, at [fps], with
 *  the playhead at [frame]. No media decode, so playback starts as soon as frames render. [videoTracks] and [audioTracks]:
 *  the sequence's lanes (a many-track project scrolls its tracks). [linkedTone]: a [matteSeconds] 440 Hz tone (a WAV the
 *  test writes, imported as the app imports media) on A1 under the matte, linked to it (`clip.link`), so the matte has
 *  sound as a video with an audio track does. */
internal fun videoFixture(app: Application, name: String, frame: Long, width: Int = 320, height: Int = 180, fps: Int = 24, matteSeconds: Int = 4, titleSeconds: Int = 2,
                           placed: Boolean = true, videoTracks: Int = 2, audioTracks: Int = 1, linkedTone: Boolean = false): File {
    val folder = File(File(app.filesDir, "Videos").apply { mkdirs() }, UUID.randomUUID().toString())
    var session = 0L
    var revision = 0L
    fun call(action: Int, input: JSONObject): JSONObject {
        val reply = NativeVideos.call(action, session, revision, input.toString().toByteArray())
        assertEquals(String(reply.bytes), 0, reply.status)
        if (reply.session != 0L) session = reply.session
        if (reply.revision != 0L) revision = reply.revision
        return if (reply.bytes.isEmpty()) JSONObject() else JSONObject(String(reply.bytes))
    }
    fun edit(id: String, params: JSONObject) = call(5, JSONObject().put("id", id).put("params", params))
    call(1, JSONObject().put("root", folder.path).put("params", JSONObject().put("name", name).put("width", width).put("height", height).put("fps", fps).put("video", videoTracks).put("audio", audioTracks)))
    val matte = edit("file.newColorMatte", JSONObject().put("color", "#c03020").put("seconds", matteSeconds)).getJSONObject("output").getLong("item")
    // [placed] false: the matte stays in the project's media, the sequence has no frames.
    if (placed) {
        edit("timeline.place", JSONObject().put("item", matte).put("track", "V1").put("audio", false))
        if (linkedTone) {
            val rate = 8000
            val samples = rate * matteSeconds
            val wav = java.io.ByteArrayOutputStream()
            fun le(value: Int, bytes: Int) { for (i in 0 until bytes) wav.write((value shr (8 * i)) and 0xff) }
            wav.write("RIFF".toByteArray()); le(36 + samples * 2, 4); wav.write("WAVEfmt ".toByteArray())
            le(16, 4); le(1, 2); le(1, 2); le(rate, 4); le(rate * 2, 4); le(2, 2); le(16, 2)
            wav.write("data".toByteArray()); le(samples * 2, 4)
            for (i in 0 until samples) le((8000 * kotlin.math.sin(i * 440.0 / rate * 2 * Math.PI)).toInt(), 2)
            File(File(folder, "assets").apply { mkdirs() }, "tone.wav").writeBytes(wav.toByteArray())
            val tone = call(7, JSONObject().put("name", "tone.wav")).getJSONObject("output").getJSONArray("items").getLong(0)
            edit("timeline.place", JSONObject().put("item", tone).put("track", "A1").put("time", 0).put("video", false).put("audio", true))
            val sequence = call(3, JSONObject()).getJSONObject("sequence")
            val v1 = sequence.getJSONArray("video").getJSONObject(0).getJSONArray("items").getJSONObject(0).getLong("clip")
            val a1 = sequence.getJSONArray("audio").getJSONObject(0).getJSONArray("items").getJSONObject(0).getLong("clip")
            edit("timeline.select", JSONObject().put("clips", JSONArray(listOf(v1, a1))))
            edit("clip.link", JSONObject().put("clips", JSONArray(listOf(v1, a1))))
        }
        edit("playhead.set", JSONObject().put("frame", 0))
        edit("graphics.newText", JSONObject().put("text", "Senko").put("size", height / 10).put("seconds", titleSeconds).put("position", JSONArray(listOf(width / 2, height / 2))))
        edit("playhead.set", JSONObject().put("frame", frame))
    }
    call(13, JSONObject())
    NativeVideos.call(10, session, 0, "{}".toByteArray())
    return folder
}
