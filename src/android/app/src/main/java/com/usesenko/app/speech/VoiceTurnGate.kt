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

    fun acceptFinal(token: Long, text: String): Boolean {
        if (!accepting || token != generation || text.isBlank()) return false
        accepting = false
        return true
    }
}
