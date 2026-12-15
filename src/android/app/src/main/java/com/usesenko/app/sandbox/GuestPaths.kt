package com.usesenko.app.sandbox

/** Guest paths: the Linux environment's app folders live under [ROOT]. */
object GuestPaths {
    const val ROOT = "/var/senko"

    /** The pre-rename root. The environment keeps it as a symlink to [ROOT], so skills,
     *  saved shortcuts and older chats that name it still work. */
    private const val LEGACY_ROOT = "/var/minis"

    /** Map a legacy `/var/minis[/...]` path onto [ROOT]; anything else is returned as is. */
    fun normalize(path: String): String =
        if (path == LEGACY_ROOT || path.startsWith("$LEGACY_ROOT/")) ROOT + path.removePrefix(LEGACY_ROOT) else path
}
