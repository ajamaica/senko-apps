package com.usesenko.app.ui.chat

import android.content.Context
import com.usesenko.app.speech.ReadAloudPlayer

/** Holds off building a [ReadAloudPlayer], which binds a TTS engine, until there is speech. */
internal class LazyReadAloudPlayer(context: Context, private val sessionId: String? = null) {
    private val appContext = context.applicationContext
    private val lock = Any()
    private var player: ReadAloudPlayer? = null

    fun speak(text: String) {
        if (text.isBlank()) return
        val active = synchronized(lock) {
            player ?: ReadAloudPlayer(appContext, sessionId).also { player = it }
        }
        active.speak(text)
    }

    /** Runs on every new reply, so it must never be the thing that builds a player. */
    fun stop() {
        synchronized(lock) { player }?.stop()
    }

    fun shutdown() {
        val retired = synchronized(lock) { player.also { player = null } }
        retired?.shutdown()
    }
}
