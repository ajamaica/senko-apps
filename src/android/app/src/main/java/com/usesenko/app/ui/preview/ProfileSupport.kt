package com.usesenko.app.ui.preview

/**
 * Whether this WebView has profiles (androidx.webkit MULTI_PROFILE), kept per process once definite ([Once]) and shared by
 * every caller. [UNSUPPORTED] is a definite "no": guest pages take the no-profile fallback. [UNKNOWN] is a check that
 * failed: it never takes the fallback; profile use fails instead, and the page is blocked (fail closed).
 */
enum class ProfileSupport {
    SUPPORTED, UNSUPPORTED, UNKNOWN;

    /** Guest pages run in the default profile under the fallback rules: only when profiles definitely do not exist. */
    val takesFallback: Boolean get() = this == UNSUPPORTED

    /** Profiles can be made and used. */
    val usable: Boolean get() = this == SUPPORTED

    /**
     * The answer, kept for the process once it is definite ([SUPPORTED] or [UNSUPPORTED]). A check that failed
     * ([UNKNOWN]: the WebView provider could not load, as while it is being updated) is asked again on the next use
     * after [RETRY_MS], so a passing failure does not block pages until the process ends.
     */
    class Once(private val clock: () -> Long = { System.nanoTime() / 1_000_000 }, private val check: () -> Boolean) {
        private var answer: ProfileSupport? = null
        private var failedAt: Long? = null

        @Synchronized fun get(): ProfileSupport {
            answer?.let { return it }
            val now = clock()
            failedAt?.let { if (now - it < RETRY_MS) return UNKNOWN }
            val fresh = evaluate(check)
            if (fresh == UNKNOWN) failedAt = now else answer = fresh
            return fresh
        }
    }

    companion object {
        /** How long a failed check is not asked again. */
        const val RETRY_MS = 5_000L

        /** [check]'s answer; an exception is [UNKNOWN], logged by its kind only. */
        fun evaluate(check: () -> Boolean): ProfileSupport = try {
            if (check()) SUPPORTED else UNSUPPORTED
        } catch (error: Exception) {
            runCatching { android.util.Log.w("ProfileSupport", "profile check failed: ${error.javaClass.simpleName}") }
            UNKNOWN
        }
    }
}
