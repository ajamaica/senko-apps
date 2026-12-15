package com.usesenko.app.share

/** Launch fallback remains available even when diagnostic reporting itself fails. */
object ShareHandoffPolicy {
    enum class Outcome { LAUNCHED, LAUNCHED_VIA_FALLBACK, FAILED }

    fun handOff(primary: () -> Unit, fallback: () -> Unit, onError: (stage: String, error: Throwable) -> Unit = { _, _ -> }): Outcome {
        fun attempt(stage: String, launch: () -> Unit): Boolean = try {
            launch()
            true
        } catch (error: Throwable) {
            runCatching { onError(stage, error) }
            false
        }
        if (attempt("primary", primary)) return Outcome.LAUNCHED
        return if (attempt("fallback", fallback)) Outcome.LAUNCHED_VIA_FALLBACK else Outcome.FAILED
    }
}
