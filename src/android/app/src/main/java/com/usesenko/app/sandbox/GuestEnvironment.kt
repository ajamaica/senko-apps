package com.usesenko.app.sandbox

import java.util.Locale

/**
 * How the guest's environment is put together from what the app sets and the user's own variables. The app's
 * values win for every name it sets: its paths and shell setup, the system proxy, the session's ids and the
 * managed service's key and address. A user variable of such a name never overrides it (inside a command, an
 * `export` still does, on purpose).
 */
object GuestEnvironment {
    /**
     * Every name the app sets in some guest environment: the runtime's defaults
     * ([RustRuntimeKernel.defaultEnvironment]), the time zone, the terminal's settings, the system proxy, the
     * session ids and the managed service's (`TYPESAFE_*`). Any `SENKO_` name is the app's too.
     */
    val MANAGED_NAMES: Set<String> = RustRuntimeKernel.defaultEnvironment().keys + setOf(
        "TZ", "TERM", "LANG", "LC_ALL", "PS1",
        "http_proxy", "https_proxy", "HTTP_PROXY", "HTTPS_PROXY", "no_proxy", "NO_PROXY",
        "SENKO_CHAT_SESSION_ID", "SENKO_SESSION_ID", "SENKO_RUN_ID",
        "TYPESAFE_BASE_URL", "TYPESAFE_API_KEY",
    )
    private val managedUpper = MANAGED_NAMES.map { it.uppercase(Locale.ROOT) }.toSet()

    /** Whether the app sets a variable of this name (in any case), or it is a `SENKO_` name. */
    fun isManagedName(name: String): Boolean {
        val upper = name.trim().uppercase(Locale.ROOT)
        return upper in managedUpper || upper.startsWith("SENKO_")
    }

    /**
     * The guest environment: [user] variables, except those whose name (in any case) [app] sets, then [app]. So
     * the app's value wins where it sets one, and a name it does not set this time (a managed key outside a
     * managed session) stays the user's.
     */
    fun compose(app: Map<String, String>, user: Map<String, String>): Map<String, String> {
        val taken = app.keys.map { it.uppercase(Locale.ROOT) }.toSet()
        return user.filterKeys { it.uppercase(Locale.ROOT) !in taken } + app
    }
}
