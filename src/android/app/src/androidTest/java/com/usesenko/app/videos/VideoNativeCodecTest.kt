package com.usesenko.app.videos

import android.graphics.Bitmap
import android.graphics.Color
import android.media.MediaExtractor
import android.media.MediaMetadataRetriever
import android.media.MediaFormat
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import kotlin.math.sin

/** Exercises the production codec with real JNI-rendered pictures and mixed source audio. */
@RunWith(AndroidJUnit4::class)
class VideoNativeCodecTest {
    @Test fun encodeDecodeColorsTracksTimingAndCancellation() {
        val root = File(InstrumentationRegistry.getInstrumentation().targetContext.cacheDir, UUID.randomUUID().toString())
        var session = 0L
        var revision = 0L
        fun call(action: Int, params: JSONObject = JSONObject()): ByteArray {
            val reply = NativeVideos.call(action, session, revision, params.toString().toByteArray())
            assertEquals(String(reply.bytes), 0, reply.status)
            if (reply.session != 0L) session = reply.session
            if (reply.revision != 0L) revision = reply.revision
            return reply.bytes
        }
        fun edit(id: String, params: JSONObject): JSONObject = JSONObject(String(call(5, JSONObject().put("id", id).put("params", params))))
        try {
            call(1, JSONObject().put("root", root.path).put("params", JSONObject().put("name", "Codec fixture").put("width", 160).put("height", 96).put("fps", 24)))
            val picture = Bitmap.createBitmap(160, 96, Bitmap.Config.ARGB_8888)
            for (y in 0 until 96) for (x in 0 until 160) picture.setPixel(x, y, if (y < 48) Color.RED else Color.BLUE)
            File(root, "assets/picture.png").outputStream().use { assertTrue(picture.compress(Bitmap.CompressFormat.PNG, 100, it)) }
            picture.recycle()
            val samples = ByteBuffer.allocate(32000).order(ByteOrder.LITTLE_ENDIAN)
            for (sample in 0 until 16000) samples.putShort((sin(sample * 2 * Math.PI * 440 / 16000) * 12000).toInt().toShort())
            File(root, "assets/tone.wav").outputStream().use { it.write(VideoVoiceCapture.wavHeader(32000)); it.write(samples.array()) }
            val image = JSONObject(String(call(7, JSONObject().put("name", "picture.png")))).getJSONObject("output").getJSONArray("items").getLong(0)
            val audio = JSONObject(String(call(7, JSONObject().put("name", "tone.wav")))).getJSONObject("output").getJSONArray("items").getLong(0)
            edit("timeline.place", JSONObject().put("item", image).put("track", "V1").put("audio", false).put("duration", 254016000000L))
            edit("timeline.place", JSONObject().put("item", audio).put("track", "A1").put("video", false))
            val info = JSONObject(String(call(17, JSONObject().put("op", "renderInfo"))))
            val file = File(info.getString("path"))
            // Every run ends with renderEnd, which drops the run's media.
            var last: JSONObject? = null
            fun recording(action: Int, input: JSONObject): ByteArray = call(action, input).also { if (action == 17) last = input }
            VideoTransfer().use { VideoNativeEncoder.encode(file, info, false, it, ::recording, scale = 1.0) }
            assertEquals("renderEnd", last?.optString("op"))
            assertTrue(file.length() > 1000)
            val extractor = MediaExtractor()
            try {
                extractor.setDataSource(file.path)
                assertEquals(2, extractor.trackCount)
                val formats = (0 until extractor.trackCount).map { extractor.getTrackFormat(it) }
                assertTrue(formats.any { it.getString(MediaFormat.KEY_MIME) == "video/avc" })
                val sound = formats.first { it.getString(MediaFormat.KEY_MIME)!!.startsWith("audio/") }
                assertEquals(48000, sound.getInteger(MediaFormat.KEY_SAMPLE_RATE))
                assertEquals(2, sound.getInteger(MediaFormat.KEY_CHANNEL_COUNT))
                assertTrue("Audio/video ends must agree within AAC priming", kotlin.math.abs(sound.getLong(MediaFormat.KEY_DURATION) - 1_000_000L) < 65000)
                val video = formats.indexOfFirst { it.getString(MediaFormat.KEY_MIME)!!.startsWith("video/") }
                extractor.selectTrack(video)
                val times = ArrayList<Long>()
                while (extractor.sampleTime >= 0) { times.add(extractor.sampleTime); extractor.advance() }
                assertEquals(24, times.size)
                assertEquals(0L, times.first())
                assertTrue(kotlin.math.abs(times.last() - 23 * 1_000_000L / 24) <= 2)
                extractor.unselectTrack(video)
                extractor.selectTrack(formats.indexOf(sound)); extractor.seekTo(0, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
                val decoder = android.media.MediaCodec.createDecoderByType(sound.getString(MediaFormat.KEY_MIME)!!)
                var peak = 0; var sampleCount = 0
                try {
                    decoder.configure(sound, null, null, 0); decoder.start()
                    var sentEnd = false; var complete = false
                    val deadline = System.nanoTime() + 5_000_000_000L
                    val metadata = android.media.MediaCodec.BufferInfo()
                    while (!complete) {
                        if (!sentEnd) {
                            val inputIndex = decoder.dequeueInputBuffer(1000)
                            if (inputIndex >= 0) {
                                val input = decoder.getInputBuffer(inputIndex)!!; input.clear()
                                val size = extractor.readSampleData(input, 0)
                                if (size < 0) { decoder.queueInputBuffer(inputIndex, 0, 0, 0, android.media.MediaCodec.BUFFER_FLAG_END_OF_STREAM); sentEnd = true }
                                else { decoder.queueInputBuffer(inputIndex, 0, size, extractor.sampleTime, 0); extractor.advance() }
                            }
                        }
                        val index = decoder.dequeueOutputBuffer(metadata, 1000)
                        if (index >= 0) {
                            val pcm = decoder.getOutputBuffer(index)!!.order(ByteOrder.LITTLE_ENDIAN)
                            pcm.position(metadata.offset); pcm.limit(metadata.offset + metadata.size)
                            while (pcm.remaining() >= 2) { peak = maxOf(peak, kotlin.math.abs(pcm.short.toInt())); sampleCount++ }
                            complete = metadata.flags and android.media.MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                            decoder.releaseOutputBuffer(index, false)
                        }
                        assertTrue("Audio decoding must finish", System.nanoTime() < deadline)
                    }
                } finally { runCatching { decoder.stop() }; decoder.release() }
                assertTrue("Encoded audio must retain the source tone", peak > 500)
                // AAC adds encoder priming and whole 1024-frame packets. The
                // mixer feeds exactly 48000 stereo frames; allow three packets.
                assertTrue("Decoded PCM sample count: $sampleCount", sampleCount in (47000 * 2)..((48000 + 3072) * 2))
            } finally { extractor.release() }
            val reader = MediaMetadataRetriever()
            try {
                reader.setDataSource(file.path)
                val decoded = requireNotNull(reader.getFrameAtTime(0))
                val top = decoded.getPixel(decoded.width / 2, decoded.height / 4)
                val bottom = decoded.getPixel(decoded.width / 2, decoded.height * 3 / 4)
                assertTrue("Top must remain red", Color.red(top) > 220 && Color.blue(top) < 35)
                assertTrue("Bottom must remain blue", Color.blue(bottom) > 220 && Color.red(bottom) < 35)
                decoded.recycle()
            } finally { reader.release() }
            val cancelled = File(root, "exports/cancelled.mp4")
            VideoTransfer().use { transfer ->
                transfer.cancel(); last = null
                try { VideoNativeEncoder.encode(cancelled, info, false, transfer, ::recording, scale = 1.0); fail("Expected cancellation") }
                catch (_: kotlinx.coroutines.CancellationException) { assertFalse(cancelled.exists()) }
                assertEquals("renderEnd", last?.optString("op"))
            }
        } finally {
            if (session != 0L) NativeVideos.call(10, session, 0, "{}".toByteArray())
            root.deleteRecursively()
        }
    }
}
