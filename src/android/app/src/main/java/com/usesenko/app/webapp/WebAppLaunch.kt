package com.usesenko.app.webapp

import java.util.UUID

/**
 * What a start of [WebAppActivity] may decide: which saved shortcut to look up, and nothing else. The activity is not
 * exported, so only Senko's own uid starts it (pinned launcher shortcuts are started by the system as Senko); this is
 * the second line: the page, its folder and its chat always come from the saved record, never from the intent.
 */
internal object WebAppLaunch {
    /** The only extra the activity reads from its intent. */
    val READ_EXTRAS: Set<String> = setOf(WebAppActivity.EXTRA_SHORTCUT_ID)

    /**
     * The shortcut id [action] and [id] name, or null when the intent is not a saved-app launch: the action must be
     * the one pinned shortcuts carry, and the id must have the form the store gives ids (a lower-case UUID), so a path,
     * an address or a made-up string never reaches the lookup. Whether the record exists is the store's answer.
     */
    fun shortcutId(action: String?, id: String?): String? {
        if (action != WebAppActivity.ACTION_OPEN_WEBAPP || id == null) return null
        val parsed = runCatching { UUID.fromString(id) }.getOrNull() ?: return null
        return id.takeIf { parsed.toString() == it }
    }

    /**
     * The link that opens the chat owning a saved app, the same `senko://session/<id>` route the task notifications
     * use, or null (Home) when [session] is not one plain path segment.
     */
    fun ownerLink(session: String?): String? {
        if (session.isNullOrEmpty() || session == "." || session == "..") return null
        if (session.any { it == '/' || it == '\\' || it == '?' || it == '#' || it == '%' || it.isWhitespace() || it.isISOControl() }) return null
        return "senko://session/$session"
    }
}
