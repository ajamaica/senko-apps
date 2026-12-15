package com.usesenko.app.webapp

import android.webkit.CookieManager
import android.webkit.WebView
import androidx.webkit.ProfileStore
import androidx.webkit.WebViewCompat
import com.usesenko.app.ui.preview.PageProfiles
import com.usesenko.app.ui.preview.RecordProfiles

/**
 * A saved web app's WebView profile ([PageProfiles.forApp]): the guest's JavaScript never runs in the default profile,
 * which holds the user's browser cookies. Third-party cookies are off for the app's view in any profile, set on that
 * view only (never the process-wide switch). Where the WebView has no profiles the app stays in the default profile.
 */
object SavedWebAppProfiles {
    /**
     * Whether a top-level request leaving the app's own address is refused: only in the default profile (no profiles),
     * whose cookies are the user's. In the app's own profile a form post or redirect to another site goes through.
     */
    fun refusesLeaving(mainFrame: Boolean, toOwnAddress: Boolean, ownProfile: Boolean): Boolean = mainFrame && !toOwnAddress && !ownProfile

    /** Puts [view] (new, nothing else done to it yet) on [appId]'s profile; false when it cannot (load nothing then). */
    fun apply(view: WebView, appId: String, supported: Boolean = RecordProfiles.supported()): Boolean {
        val cookies = if (!supported) CookieManager.getInstance() else {
            val name = PageProfiles.ensure(PageProfiles.forApp(appId)) ?: return false
            if (runCatching { WebViewCompat.setProfile(view, name) }.isFailure) return false
            runCatching { ProfileStore.getInstance().getProfile(name)?.cookieManager }.getOrNull() ?: return false
        }
        cookies.setAcceptThirdPartyCookies(view, false)
        view.importantForAutofill = android.view.View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
        return true
    }
}
