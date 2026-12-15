package com.usesenko.app.videos

import androidx.annotation.Keep
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.util.concurrent.atomic.AtomicLong

object VideoUpdates {
    private val generation = AtomicLong()
    private val updates = MutableStateFlow(0L)
    val changes = updates.asStateFlow()
    fun changed() { updates.value = generation.incrementAndGet() }
}

@Keep
class VideoReply(val status: Int, val session: Long, val revision: Long, val bytes: ByteArray)

@Keep
object NativeVideos {
    init { System.loadLibrary("senko_core_jni") }
    external fun call(action: Int, session: Long, revision: Long, bytes: ByteArray): VideoReply
    external fun transfer(action: Int, token: Long, done: Long = 0, total: Long = 0): Long

    // Playback (start a player with call(21, ...)). Buffers must be direct ByteBuffers; a bad
    // buffer (not direct, too small, or audio not 4-byte aligned) answers -2. -1 only ever means
    // "unknown or stopped player": lookups never fail because of a concurrent start or stop.
    // Threads: the audio thread may call only playAudio and playStatus, and one audio thread at a
    // time per player; playVideo belongs to the display thread; playStop and playClearCache to
    // any thread that is not real-time.

    /** Interleaved stereo f32 for [frames] frames, written in native order: read [out] with
     *  `.order(ByteOrder.nativeOrder())`. Silence unless Playing. Frames written, 0 for an
     *  unknown or stopped player, -2 for a bad buffer. Never blocks. */
    external fun playAudio(player: Long, out: java.nio.ByteBuffer, frames: Int): Int

    /** Copies frame [at] (RGBA8; the display's smoothed audible clock, clamped to the playback
     *  clock; negative for the clock itself) and stores its index in frame[0]: 1 new frame,
     *  0 unchanged or not ready, -1 unknown/stopped player, -2 bad or too small buffer. Size
     *  [out] as width × height × 4 from the start reply; no frame is larger. */
    external fun playVideo(player: Long, at: Long, out: java.nio.ByteBuffer, frame: LongArray): Int

    /** Writes SvPlayStatus packed little-endian into [out] (≥ [STATUS_BYTES]); read it with
     *  `.order(ByteOrder.LITTLE_ENDIAN)` (ByteBuffer defaults to big-endian): u32 state,
     *  f32 progress, i64 readyFrom, i64 readyTo, i64 clockFrame, f32 renderRate, u32 width,
     *  u32 height, u32 maxEdge. 0 ok, -1 unknown or stopped player, -2 bad buffer. */
    external fun playStatus(player: Long, out: java.nio.ByteBuffer): Int

    external fun playStop(player: Long)

    /** Drops every cached playback frame (memory warnings). */
    external fun playClearCache()

    const val PLAY = 21
    const val STATUS_BYTES = 48
}
