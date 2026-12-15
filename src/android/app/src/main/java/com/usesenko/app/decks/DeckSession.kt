package com.usesenko.app.decks

import androidx.annotation.Keep
import java.io.Closeable

@Keep
class DeckReply(val status: Int, val session: Long, val revision: Long, val bytes: ByteArray)

@Keep
object NativeDecks {
    init { System.loadLibrary("senko_core_jni") }
    external fun call(action: Int, session: Long, revision: Long, input: ByteArray): DeckReply
}

/** Serialized worker ownership; never invoke from Compose or the main thread. */
class DeckSession private constructor(reply: DeckReply) : Closeable {
    private var handle: Long = reply.session
    var revision: Long = reply.revision
        private set
    init { requireSuccess(reply) }
    fun call(action: Int, input: ByteArray = byteArrayOf()): ByteArray = callAt(action, revision, input)
    /** [action] at an explicit [expected] revision: SD_HISTORY_SQUASH checks the revision after Ask Senko's last change. */
    fun callAt(action: Int, expected: Long, input: ByteArray = byteArrayOf()): ByteArray {
        val result = NativeDecks.call(action, handle, expected, input)
        requireSuccess(result)
        if (result.revision > 0) revision = result.revision
        return result.bytes
    }
    override fun close() { if (handle != 0L) { call(12); handle = 0 } }
    companion object {
        /** senko_decks.h SD_HISTORY_MARK / SD_HISTORY_SQUASH (Ask Senko's one undo step). */
        const val HISTORY_MARK = 27
        const val HISTORY_SQUASH = 28
        private fun requireSuccess(reply: DeckReply) {
            if (reply.status != 0) throw IllegalStateException(reply.bytes.toString(Charsets.UTF_8).ifBlank { "Could not complete this presentation edit." })
        }
        private fun opened(action: Int, bytes: ByteArray): DeckSession {
            val reply = NativeDecks.call(action, 0, 0, bytes)
            try { return DeckSession(reply) }
            catch (failure: Exception) { if (reply.session != 0L) NativeDecks.call(12, reply.session, 0, byteArrayOf()); throw failure }
        }
        fun create(json: ByteArray) = opened(1, json)
        fun open(file: ByteArray, name: String): DeckSession {
            val bytes = name.toByteArray(Charsets.UTF_8)
            require(bytes.size in 1..240) { "Choose a shorter file name." }
            return opened(2, byteArrayOf((bytes.size and 255).toByte(), (bytes.size shr 8).toByte()) + bytes + file)
        }
    }
}
