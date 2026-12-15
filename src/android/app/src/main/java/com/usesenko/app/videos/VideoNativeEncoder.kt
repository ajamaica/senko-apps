package com.usesenko.app.videos

import android.media.*
import android.graphics.ImageFormat
import android.os.Build
import com.usesenko.app.R
import org.json.JSONObject
import java.io.File
import java.nio.ByteBuffer

/** System AVC/AAC encoders consume revision-checked FilmCraft pictures and mix. */
internal object VideoNativeEncoder {
    private data class Packet(val track: Int, val bytes: ByteArray, val time: Long, val flags: Int)
    /** One native export run (started by host op `renderInfo`, which gave `info`). However it
     *  ends, host op `renderEnd` then drops the run's media (decoded stills, whole audio files). */
    fun encode(file: File, info: JSONObject, gpu: Boolean, transfer: VideoTransfer, call: (Int, JSONObject) -> ByteArray, hdr: Boolean = false, scale: Double = 0.5) {
        try { encodeRun(file, info, gpu, transfer, call, hdr, scale) }
        finally { runCatching { call(17, JSONObject().put("op", "renderEnd")) } }
    }
    private fun encodeRun(file: File, info: JSONObject, gpu: Boolean, transfer: VideoTransfer, call: (Int, JSONObject) -> ByteArray, hdr: Boolean, scale: Double) {
        videoCheck(!hdr || Build.VERSION.SDK_INT >= 33, R.string.videos_err_hdr_android)
        val width = (info.getInt("width") * scale).toInt(); val height = (info.getInt("height") * scale).toInt()
        val frames = info.getLong("frames"); val num = info.getLong("rateNum"); val den = info.getLong("rateDen").coerceAtLeast(1); val sampleRate = info.getInt("sampleRate")
        videoCheck(width > 0 && height > 0 && width % 2 == 0 && height % 2 == 0 && frames > 0 && num > 0, R.string.videos_err_codec_settings)
        val mime = if (hdr) "video/hevc" else "video/avc"
        val color = if (hdr && Build.VERSION.SDK_INT >= 33) MediaCodecInfo.CodecCapabilities.COLOR_FormatYUVP010 else MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible
        val encoder = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.filter { it.isEncoder && it.supportedTypes.any { type -> type.equals(mime, true) } }
            .sortedBy { if (Build.VERSION.SDK_INT >= 29 && it.isHardwareAccelerated) 0 else 1 }
            .firstOrNull { color in it.getCapabilitiesForType(mime).colorFormats && (!hdr || it.getCapabilitiesForType(mime).profileLevels.any { profile -> profile.profile == MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10 || profile.profile == MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10HDR10 }) }
            ?: videoFail(if (hdr) R.string.videos_err_no_hevc else R.string.videos_err_no_avc)
        val video = MediaCodec.createByCodecName(encoder.name)
        val audio = try { MediaCodec.createEncoderByType("audio/mp4a-latm") } catch (error: Exception) { video.release(); throw error }
        var muxer: MediaMuxer? = null
        var muxing = false
        try {
            val format = MediaFormat.createVideoFormat(mime, width, height).apply {
                setInteger(MediaFormat.KEY_COLOR_FORMAT, color)
                setInteger(MediaFormat.KEY_BIT_RATE, maxOf(1_000_000, width * height * 5)); setFloat(MediaFormat.KEY_FRAME_RATE, num.toFloat() / den); setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
                setInteger(MediaFormat.KEY_COLOR_STANDARD, if (hdr) MediaFormat.COLOR_STANDARD_BT2020 else MediaFormat.COLOR_STANDARD_BT709); setInteger(MediaFormat.KEY_COLOR_RANGE, MediaFormat.COLOR_RANGE_LIMITED); setInteger(MediaFormat.KEY_COLOR_TRANSFER, if (hdr) MediaFormat.COLOR_TRANSFER_ST2084 else MediaFormat.COLOR_TRANSFER_SDR_VIDEO)
                if (hdr) setInteger(MediaFormat.KEY_PROFILE, MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10)
            }
            video.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE); video.start()
            audio.configure(MediaFormat.createAudioFormat("audio/mp4a-latm", sampleRate, 2).apply { setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC); setInteger(MediaFormat.KEY_BIT_RATE, 128000); setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16384) }, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE); audio.start()
            val output = MediaMuxer(file.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4); muxer = output
            val tracks = intArrayOf(-1, -1); val ended = booleanArrayOf(false, false); val pending = ArrayList<Packet>()
            fun write(packet: Packet) {
                if (muxing) { val metadata = MediaCodec.BufferInfo().apply { set(0, packet.bytes.size, packet.time, packet.flags) }; output.writeSampleData(tracks[packet.track], ByteBuffer.wrap(packet.bytes), metadata) }
                else { videoCheck(pending.sumOf { it.bytes.size } + packet.bytes.size <= 2 * 1024 * 1024, R.string.videos_err_track_metadata); pending.add(packet) }
            }
            fun drain(codec: MediaCodec, kind: Int) {
                val metadata = MediaCodec.BufferInfo()
                while (true) {
                    when (val index = codec.dequeueOutputBuffer(metadata, 0)) {
                        MediaCodec.INFO_TRY_AGAIN_LATER -> return
                        MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                            tracks[kind] = output.addTrack(codec.outputFormat)
                            if (!muxing && tracks.all { it >= 0 }) { output.start(); muxing = true; val buffered = pending.toList(); pending.clear(); buffered.forEach(::write) }
                        }
                        else -> if (index >= 0) {
                            try {
                                if (metadata.size > 0 && metadata.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
                                    val buffer = checkNotNull(codec.getOutputBuffer(index)); buffer.position(metadata.offset); buffer.limit(metadata.offset + metadata.size)
                                    val bytes = ByteArray(metadata.size); buffer.get(bytes); write(Packet(kind, bytes, metadata.presentationTimeUs, metadata.flags))
                                }
                                if (metadata.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) ended[kind] = true
                            } finally { codec.releaseOutputBuffer(index, false) }
                        } else return
                    }
                }
            }
            fun drainBoth() { drain(video, 0); drain(audio, 1) }
            fun input(codec: MediaCodec): Int {
                val deadline = System.nanoTime() + 10_000_000_000
                while (true) {
                    transfer.check(); drainBoth()
                    val index = codec.dequeueInputBuffer(1000)
                    if (index >= 0) return index
                    videoCheck(System.nanoTime() < deadline, R.string.videos_err_codec_stalled)
                }
            }
            var audioStart = 0L
            for (frame in 0 until frames) {
                transfer.check()
                val picture = call(18, JSONObject().put("frame", frame).put("scale", scale).put("gpu", gpu).put("hdr", hdr).put("expected", info.getLong("revision")))
                videoCheck(picture.size == 8 + width * height * (if (hdr) 8 else 4), R.string.videos_err_picture)
                val index = input(video)
                val image = video.getInputImage(index) ?: videoFail(R.string.videos_err_picture_buffer)
                try { if (hdr && Build.VERSION.SDK_INT >= 33) fillHDR(image, picture, width, height) else fill(image, picture, width, height) } finally { image.close() }
                video.queueInputBuffer(index, 0, width * height * 3 / (if (hdr) 1 else 2), frame * den * 1_000_000 / num, 0)
                val audioEnd = ((frame + 1).toDouble() * den / num * sampleRate).toLong()
                while (audioStart < audioEnd) {
                    val count = minOf(1024, audioEnd - audioStart).toInt()
                    val block = call(19, JSONObject().put("expected", info.getLong("revision")).put("start", audioStart).put("frames", count))
                    videoCheck(block.size == 8 + count * 4, R.string.videos_err_mixer_block)
                    val audioIndex = input(audio); val buffer = checkNotNull(audio.getInputBuffer(audioIndex)); buffer.clear(); buffer.put(block, 8, block.size - 8)
                    audio.queueInputBuffer(audioIndex, 0, block.size - 8, audioStart * 1_000_000 / sampleRate, 0); audioStart += count
                }
                drainBoth(); NativeVideos.transfer(5, transfer.token, frame + 1, frames)
            }
            video.queueInputBuffer(input(video), 0, 0, frames * den * 1_000_000 / num, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
            audio.queueInputBuffer(input(audio), 0, 0, audioStart * 1_000_000 / sampleRate, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
            val deadline = System.nanoTime() + 10_000_000_000
            while (!ended.all { it }) { transfer.check(); drainBoth(); videoCheck(System.nanoTime() < deadline, R.string.videos_err_encode_unfinished); Thread.sleep(1) }
            videoCheck(muxing, R.string.videos_err_encode_metadata); output.stop(); muxing = false
        } catch (error: Exception) { file.delete(); throw error }
        finally { if (muxing) runCatching { muxer?.stop() }; runCatching { muxer?.release() }; runCatching { video.stop() }; runCatching { video.release() }; runCatching { audio.stop() }; runCatching { audio.release() } }
    }
    // Half.toFloat explicitly decodes the IEEE binary16 bits. Android lint's
    // Kotlin inference incorrectly treats this conversion as implicit widening.
    @android.annotation.SuppressLint("HalfFloat") // l10n-ok: a lint id
    private fun decodeHalf(encoded: Short): Double = android.util.Half.toFloat(encoded).toDouble()

    @androidx.annotation.RequiresApi(33)
    private fun fillHDR(image: Image, rgba: ByteArray, width: Int, height: Int) {
        videoCheck(image.format == ImageFormat.YCBCR_P010 && image.planes.size == 3, R.string.videos_err_10bit)
        val pixels = ByteBuffer.wrap(rgba).order(java.nio.ByteOrder.LITTLE_ENDIAN)
        val planes = image.planes
        fun put(plane: Int, x: Int, y: Int, code: Int) {
            val p = planes[plane]; val at = p.buffer.position() + y * p.rowStride + x * p.pixelStride
            val value = code.coerceIn(0, 1023) shl 6
            p.buffer.put(at, value.toByte()); p.buffer.put(at + 1, (value shr 8).toByte())
        }
        fun rgb(x: Int, y: Int): DoubleArray {
            val at = 8 + (y * width + x) * 8
            return DoubleArray(3) { channel ->
                decodeHalf(pixels.getShort(at + channel * 2)).coerceIn(0.0, 1.0)
            }
        }
        for (y in 0 until height) for (x in 0 until width) {
            val color = rgb(x, y); val luma = 0.2627 * color[0] + 0.6780 * color[1] + 0.0593 * color[2]
            put(0, x, y, kotlin.math.round(64 + 876 * luma).toInt())
            if (x % 2 == 0 && y % 2 == 0) {
                val mean = DoubleArray(3)
                for (dy in 0..1) for (dx in 0..1) { val pixel = rgb(x + dx, y + dy); for (channel in 0..2) mean[channel] += pixel[channel] / 4 }
                val yMean = 0.2627 * mean[0] + 0.6780 * mean[1] + 0.0593 * mean[2]
                put(1, x / 2, y / 2, kotlin.math.round(512 + 896 * (mean[2] - yMean) / (2 * (1 - 0.0593))).toInt())
                put(2, x / 2, y / 2, kotlin.math.round(512 + 896 * (mean[0] - yMean) / (2 * (1 - 0.2627))).toInt())
            }
        }
    }
    private fun fill(image: Image, rgba: ByteArray, width: Int, height: Int) {
        videoCheck(image.format == ImageFormat.YUV_420_888 && image.planes.size == 3, R.string.videos_err_layout)
        val planes = image.planes
        fun put(plane: Int, x: Int, y: Int, value: Int) { val p = planes[plane]; p.buffer.put(p.buffer.position() + y * p.rowStride + x * p.pixelStride, value.coerceIn(0, 255).toByte()) }
        for (y in 0 until height) for (x in 0 until width) {
            val offset = 8 + (y * width + x) * 4; val r = rgba[offset].toInt() and 255; val g = rgba[offset + 1].toInt() and 255; val b = rgba[offset + 2].toInt() and 255
            put(0, x, y, 16 + ((47 * r + 157 * g + 16 * b + 128) shr 8))
            if (x % 2 == 0 && y % 2 == 0) {
                var red = 0; var green = 0; var blue = 0
                for (dy in 0..1) for (dx in 0..1) { val at = 8 + ((y + dy) * width + x + dx) * 4; red += rgba[at].toInt() and 255; green += rgba[at + 1].toInt() and 255; blue += rgba[at + 2].toInt() and 255 }
                red /= 4; green /= 4; blue /= 4
                put(1, x / 2, y / 2, 128 + ((-26 * red - 86 * green + 112 * blue + 128) shr 8)); put(2, x / 2, y / 2, 128 + ((112 * red - 102 * green - 10 * blue + 128) shr 8))
            }
        }
    }
}
