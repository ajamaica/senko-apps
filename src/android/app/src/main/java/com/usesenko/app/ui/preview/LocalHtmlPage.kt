package com.usesenko.app.ui.preview

import android.annotation.SuppressLint
import android.net.Uri
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.core.view.doOnLayout
import java.io.File
import java.security.MessageDigest

/**
 * Interactive local HTML with sibling assets, without unrestricted file:// access (the file browser's HTML preview).
 * The page is the guest's: it runs in its chat's WebView profile ([PageProfiles]), never the default one with the
 * user's cookies, with third-party cookies off; where profiles are missing it stays in the default profile and leaves
 * for a web address only on the user's tap.
 */
object LocalHtmlPage {
    @SuppressLint("SetJavaScriptEnabled")
    /** What a top-level move to a web address does: load in place, or wait for the user's tap on the prompt ([ask]). */
    enum class Leave { LOAD, ASK }

    /**
     * Where the page may go by itself: another site only in its own profile (none of the user's cookies there); Google
     * sign-in's Custom Tab (the user's real session) never. Anything else waits for the prompt, a touch on the page
     * not being the user's choice.
     */
    fun leave(url: String, ownHost: String, mainFrame: Boolean, hasGesture: Boolean, ownProfile: Boolean): Leave = when {
        PreviewNavigation.asksBeforeLeaving(url, ownHost, mainFrame, hasGesture, ownProfile) -> Leave.ASK
        PreviewNavigation.systemBrowser(url, guestPage = true, hasGesture = false) != PreviewNavigation.SystemBrowser.NO -> Leave.ASK
        else -> Leave.LOAD
    }

    /** [ask]: an address the page tried to leave for, for the "Open <host> in browser" prompt. */
    /** [refusesOwnAppLinks]: a Code conversation's page, whose links never open Senko itself (none today: the Files screen). */
    fun load(view: WebView, file: File, profilesSupported: Boolean = RecordProfiles.supported(), refusesOwnAppLinks: Boolean = false,
             ask: (String) -> Unit = {}, notes: com.usesenko.app.ui.components.SenkoPassingNoteState) {
        // One origin per folder, serving only that folder's tree, without following a link.
        val origin = ChatPageOrigin(requireNotNull(file.canonicalFile.parentFile))
        val host = origin.host
        // The profile goes on before anything else touches the view; a profile that cannot be used loads nothing.
        val profile = if (profilesSupported) PageProfiles.ensureFor(origin.root, view.context.filesDir, null) else null
        if (profilesSupported && (profile == null || runCatching { androidx.webkit.WebViewCompat.setProfile(view, profile) }.isFailure)) {
            view.loadUrl("about:blank")
            return
        }
        val cookies = if (profile == null) android.webkit.CookieManager.getInstance()
            else runCatching { androidx.webkit.ProfileStore.getInstance().getProfile(profile)?.cookieManager }.getOrNull()
        if (cookies == null) { view.loadUrl("about:blank"); return }
        cookies.setAcceptThirdPartyCookies(view, false)
        view.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            @Suppress("DEPRECATION") allowFileAccessFromFileURLs = false
            @Suppress("DEPRECATION") allowUniversalAccessFromFileURLs = false
            useWideViewPort = true
            loadWithOverviewMode = true
        }
        // Autofill and saved logins are not per profile: a guest's page is never offered the user's.
        view.importantForAutofill = android.view.View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
        // In its chat's profile the page may go anywhere (none of the user's cookies there); in the default profile
        // (no profiles) it may not leave its exact origin by itself (PreviewNavigation.asksBeforeLeaving).
        val ownProfile = profile != null
        view.webViewClient = object : WebViewClient() {
            override fun shouldInterceptRequest(webView: WebView, request: WebResourceRequest): WebResourceResponse? {
                val url = request.url
                if (ChatPageOrigin.isBlockedScheme(url.scheme)) return SenkoPageFiles.notFound()
                if (url.host == host) {
                    // Only the folder's exact origin is served; its host on another port or scheme gets nothing.
                    return if (ChatPageOrigin.isOwnAddress(url.scheme, url.host, url.port, host)) ChatPageResponses.serve(origin, request) else SenkoPageFiles.notFound()
                }
                // A form post or redirect to another site from the default profile is refused (it never reaches the check below).
                if (PreviewNavigation.asksBeforeLeaving(url.toString(), host, request.isForMainFrame, request.hasGesture(), ownProfile)) return SenkoPageFiles.notFound()
                return null
            }
            override fun shouldOverrideUrlLoading(webView: WebView, request: WebResourceRequest): Boolean {
                val url = request.url
                if (ChatPageOrigin.isOwnAddress(url.scheme, url.host, url.port, host)) return false
                return when (val decision = PreviewNavigation.decide(url.scheme, request.hasGesture(), fromRecord = false, folderPage = true)) {
                    PreviewNavigation.Decision.Block -> {
                        PreviewNavigation.tell(notes, webView.context, PreviewNavigation.blockedNotice(url.scheme, request.hasGesture(), decision))
                        true
                    }
                    is PreviewNavigation.Decision.External ->
                        openPageLinkOutside(webView.context, url.toString(), decision.origin, refusesOwnAppLinks)
                    PreviewNavigation.Decision.Load -> when (leave(url.toString(), host, request.isForMainFrame, request.hasGesture(), ownProfile)) {
                        Leave.LOAD -> false
                        // The same prompt as every other preview: opened only on the user's tap on it.
                        Leave.ASK -> { if (request.isForMainFrame) ask(url.toString()); true }
                    }
                }
            }
        }
        view.doOnLayout { view.loadUrl(origin.address(File(origin.root, file.name)) ?: "about:blank") }
    }
}
