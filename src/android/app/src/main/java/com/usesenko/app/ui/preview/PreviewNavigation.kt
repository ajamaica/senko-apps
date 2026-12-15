package com.usesenko.app.ui.preview

import com.usesenko.app.ui.browser.BrowserExternalSchemeHandler
import androidx.compose.material.icons.outlined.Block
import java.util.Locale

/**
 * Where a navigation inside a preview goes. A preview shows pages the user did not write (a
 * guest-written page, any web page), so a page may not leave for the app's own deep links
 * (`senko://open_terminal?init_command=…`, settings, sessions) or another app without the user's
 * tap; a page a `senko-open` record opened is the agent's throughout, so even a tap there goes
 * through the handler's agent origin, and an encoded `intent:` is not followed at all.
 */
internal object PreviewNavigation {
    sealed interface Decision {
        data object Load : Decision
        data object Block : Decision
        data class External(val origin: BrowserExternalSchemeHandler.Origin) : Decision
    }

    private val web = setOf("http", "https", "about")

    /**
     * The scheme to name in the "external link blocked" notice when the user's tap was refused
     * ([Decision.Block] with a gesture), as the handler names other app schemes it blocks; null
     * when nothing was refused or nobody tapped.
     */
    fun blockedNotice(scheme: String?, hasGesture: Boolean, decision: Decision): String? =
        if (decision == Decision.Block && hasGesture) scheme?.lowercase(Locale.ROOT) else null

    /** Shows the notice for [blockedNotice]'s scheme, if any, as a passing note over the preview ([notes]). Main thread. */
    fun tell(notes: com.usesenko.app.ui.components.SenkoPassingNoteState, context: android.content.Context, scheme: String?) {
        scheme ?: return
        notes.show(context.getString(com.usesenko.app.R.string.external_link_blocked, scheme),
            androidx.compose.material.icons.Icons.Outlined.Block)
    }

    /** How long the prompt's address must have been on screen before a tap opens it. */
    const val PROMPT_READABLE_MS = 500L

    /**
     * What a tap on the "Open <host> in browser" prompt opens: the address it showed ([shown]), only if that is still
     * the one waiting ([current]; a page cannot swap it under the finger) and it has been on screen
     * [PROMPT_READABLE_MS]; else nothing.
     */
    fun promptTap(shown: String, current: String?, shownAt: Long, now: Long): String? =
        shown.takeIf { current == it && now - shownAt >= PROMPT_READABLE_MS }

    enum class SystemBrowser { NO, OPEN, ASK }

    /**
     * Whether a navigation to [url] leaves for the system browser (Google sign-in's Custom Tab, which has the user's
     * real session and cookies): [SystemBrowser.OPEN] for a page the user opened or on the user's own tap;
     * [SystemBrowser.ASK] (the "Open <host> in browser" prompt) for a [guestPage] (a record's or one the guest wrote)
     * without a tap; [SystemBrowser.NO] when the address is not one the system browser takes.
     */
    fun systemBrowser(url: String, guestPage: Boolean, hasGesture: Boolean): SystemBrowser = when {
        !com.usesenko.app.browser.GoogleAuthRouter.shouldRouteExternally(url) -> SystemBrowser.NO
        guestPage && !hasGesture -> SystemBrowser.ASK
        else -> SystemBrowser.OPEN
    }

    /**
     * Whether a top-level navigation of a page the guest wrote (served from [ownHost]) to [url] waits for the user's
     * tap on an "Open <host> in browser" prompt instead of loading. Only where the page runs in the default profile
     * (no [privateProfile]: the WebView has no profiles), whose cookies are the user's: a web address on another host,
     * however the page got there (script, a redirect, a form, a tap on something it drew). Subresources are not
     * asked about (third-party cookies are off for such a page).
     */
    @Suppress("UNUSED_PARAMETER")
    fun asksBeforeLeaving(url: String, ownHost: String, mainFrame: Boolean, hasGesture: Boolean, privateProfile: Boolean): Boolean {
        if (privateProfile || !mainFrame) return false
        val scheme = url.substringBefore(':', "").lowercase(Locale.ROOT)
        if (scheme != "http" && scheme != "https") return false
        // Only the page's exact origin (https, its host, no port) is its own; another port or scheme is another site.
        val own = "https://$ownHost"
        return !(url == own || url.startsWith("$own/") || url.startsWith("$own?") || url.startsWith("$own#"))
    }

    /**
     * [folderPage]: the page is served from a chat's folder origin, so it is guest-written however
     * it was opened, and counts as the agent's like a record's page.
     */
    fun decide(scheme: String?, hasGesture: Boolean, fromRecord: Boolean, folderPage: Boolean = false): Decision {
        val agents = fromRecord || folderPage
        val normalized = scheme?.lowercase(Locale.ROOT)
        return when {
            normalized == null || normalized in web -> Decision.Load
            ChatPageOrigin.isBlockedScheme(normalized) -> Decision.Block
            !hasGesture -> Decision.Block
            agents && (normalized == "intent" || normalized == "android-app") -> Decision.Block
            agents -> Decision.External(BrowserExternalSchemeHandler.Origin.AGENT_BACKGROUND)
            else -> Decision.External(BrowserExternalSchemeHandler.Origin.USER_INITIATED)
        }
    }
}
