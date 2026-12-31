package com.usesenko.app.speech

/** A cancelled or already-consumed capture can never send a later recognition result. */
class VoiceTurnGate {
    private var generation = 0L
    private var accepting = false

    fun begin(): Long {
        generation += 1
        accepting = true
        return generation
    }

    fun cancel() {
        generation += 1
        accepting = false
    }

    fun isCurrent(token: Long): Boolean = token == generation

    /** Words heard while the chat's browser is over the microphone ([covered]) end the turn and are dropped. */
    fun acceptFinal(token: Long, text: String, covered: Boolean = false): Boolean {
        if (!accepting || token != generation || text.isBlank()) return false
        accepting = false
        return !covered
    }
}
