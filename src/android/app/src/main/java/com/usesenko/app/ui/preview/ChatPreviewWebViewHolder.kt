package com.usesenko.app.ui.preview

import android.annotation.SuppressLint
import android.app.AlertDialog
import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.JsPromptResult
import android.webkit.JsResult
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.EditText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import com.usesenko.app.R
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.browser.GoogleAuthRouter
import com.usesenko.app.ui.browser.BrowserExternalSchemeHandler

/** A preview owns its page independently of the sheet or fullscreen host. */
@SuppressLint("SetJavaScriptEnabled")
class WebViewHolder(
    appContext: Context,
    private val initialUrl: String,
    private val sessionId: String? = null,
    /** Whether a guest's `senko-open` record opened the page; unknown counts as yes. */
    fromRecord: Boolean = true,
    /**
     * A guest record's web page in a private profile of its own ([RecordProfiles]): none of the user's cookies or
     * storage go with it, and what it keeps is deleted with the preview ([destroy]). When no profile can be made the
     * page is not loaded at all ([blocked]).
     */
    private val isolated: Boolean = false,
    /** With [isolated]: the shared overflow profile (a chip past the cap, a restored preview), not a fresh one. */
    overflow: Boolean = false,
    /** Sets a profile on a new WebView; tests make it fail. */
    setProfile: (WebView, String) -> Unit = androidx.webkit.WebViewCompat::setProfile,
    /** False for a page the guest wrote but hosted elsewhere (a published app): no third-party cookies for it. */
    private val thirdPartyCookies: Boolean = true,
    /** Whether this WebView has profiles ([RecordProfiles.supported]); tests pass false for the no-profile fallback. */
    profilesSupported: Boolean = RecordProfiles.supported(),
    /**
     * The chat's link gate, read when a page's link is used ([refusesOwnAppLinks]): true for a Code conversation's preview,
     * or one whose kind isn't known yet (failing closed; ChatViewModel.linksGated). False (every other chat, and pages
     * outside a chat): main's dispatch.
     */
    private val linksGated: () -> Boolean = { false },
) {
    /** Whether a link on the page may not open Senko itself, as the chat is now ([openPageLinkOutside]). */
    val refusesOwnAppLinks: Boolean get() = linksGated()
    /** A page a guest's record opened: its navigations are the agent's ([PreviewNavigation]). */
    private val agentPage = fromRecord
    /**
     * A local page (`file://…`) is served from its own virtual origin ([ChatPageOrigin]), never
     * from `file://`: only its folder tree, without links. Null for a web page.
     */
    private val origin = ChatPageOrigin.forPage(initialUrl)
    /** A page the guest wrote, served from a chat's folder: it runs in its chat's profile ([PageProfiles]). */
    private val chatPage = origin != null && !isolated
    /**
     * The profile the page runs in, never the default one for a guest's page: a new private one for a record's web
     * page ([RecordProfiles]); its chat's for a chat page where the WebView has profiles. Null: the default profile.
     */
    private val profile: String? = when {
        isolated && overflow -> RecordProfiles.overflow()
        isolated -> RecordProfiles.create()
        chatPage && profilesSupported -> PageProfiles.ensureFor(origin!!.root, appContext.filesDir, sessionId)
        else -> null
    }
    /** Shown as a private preview ("Private preview" and "Open in browser"). */
    val isPrivate: Boolean = isolated
    /** The page runs in a profile of its own (a record's or its chat's), without the user's cookies. */
    private val ownProfile = profile != null
    /** The profile the page runs in, null for the default one (tests and diagnostics). */
    val profileName: String? get() = profile
    /**
     * A profile was asked for and none could be made, set or used: nothing loads (`about:blank`), so no cookie of the
     * user's is sent, and the preview says it could not open the page privately. Never the default profile instead.
     */
    var blocked by mutableStateOf((isolated || (chatPage && profilesSupported)) && profile == null)
        private set
    /**
     * A web address a guest's page tried to take the top level to, waiting for the user's tap on "Open <host> in
     * browser" ([PreviewNavigation.asksBeforeLeaving]); null when none.
     */
    var pendingOpen by mutableStateOf<String?>(null)
    /** Notes about this page (a refused link, a failed hand-off), shown by whichever preview shows the page. */
    val notes = com.usesenko.app.ui.components.SenkoPassingNoteState()
    var pageTitle by mutableStateOf("")
    var currentUrl by mutableStateOf(initialUrl)
    var isLoading by mutableStateOf(true)
    var desktopMode by mutableStateOf(false)
    var pageFavicon by mutableStateOf<Bitmap?>(null)
    // The profile is set before anything else touches the WebView (androidx.webkit's rule).
    val webView = WebView(appContext).also { view ->
        profile?.let { name -> runCatching { setProfile(view, name) }.onFailure { failClosed("profile not set") } }
        // Autofill and saved logins are not per profile: a guest's page is never offered the user's.
        if ((isolated || chatPage) && android.os.Build.VERSION.SDK_INT >= 26) view.importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
    }

    private val mobileAgent = webView.settings.userAgentString
    private var requestedStart = false
    private var loaded = false
    private var closed = false
    private val firstLoad = ChatPageOrigin.pageFile(initialUrl)?.let { origin?.address(it) } ?: initialUrl
    /** Read off the main thread by request interception: only a local page is given the chat's files. */
    @Volatile private var localPage = origin != null
    private var cacheBeforeReload: Int? = null
    private var dialog: AlertDialog? = null
    private var dialogResult: JsResult? = null
    private var cancelDialog: (() -> Unit)? = null

    /** Nothing loads in this preview (see [blocked]); a record's new profile is deleted. Logged by kind only. */
    private fun failClosed(why: String) {
        blocked = true
        AppLogger.warning("WebPreview", "page not opened privately: $why")
        if (isolated) profile?.let(RecordProfiles::delete)
    }

    /** [PreviewNavigation.asksBeforeLeaving] for this page. Any thread. */
    private fun asks(url: String, mainFrame: Boolean, gesture: Boolean): Boolean {
        val page = origin ?: return false
        return PreviewNavigation.asksBeforeLeaving(url, page.host, mainFrame, gesture, privateProfile = ownProfile)
    }

    /** Takes the address waiting on the prompt, if any. */
    fun takePendingOpen(): String? = pendingOpen.also { pendingOpen = null }

    private val attachment = object : View.OnAttachStateChangeListener {
        override fun onViewAttachedToWindow(view: View) { view.post { loadWhenReady() } }
        override fun onViewDetachedFromWindow(view: View) = Unit
    }
    private val layout = View.OnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> loadWhenReady() }

    init {
        @Suppress("DEPRECATION")
        webView.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            // No page reads the device's files: local pages come from their virtual origin.
            allowFileAccess = false
            allowContentAccess = false
            allowFileAccessFromFileURLs = false
            allowUniversalAccessFromFileURLs = false
            useWideViewPort = true
            loadWithOverviewMode = true
            setSupportZoom(true)
        }
        // A private page keeps cookies in its own profile only, for as long as the preview lives; a chat page in its
        // chat's. A guest's page never accepts third-party cookies, in any profile.
        val cookieStore = if (profile == null || blocked) null
            else runCatching { androidx.webkit.ProfileStore.getInstance().getProfile(profile!!)?.cookieManager }.getOrNull()
        // A profile whose cookie store cannot be reached fails closed: the default store is never touched for it.
        if (profile != null && !blocked && cookieStore == null) failClosed("profile cookies unavailable")
        val cookies = if (profile == null) CookieManager.getInstance() else cookieStore
        cookies?.setAcceptCookie(true)
        cookies?.setAcceptThirdPartyCookies(webView, !chatPage && thirdPartyCookies)
        webView.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                if (closed) return true
                val url = request.url.toString()
                // A holder opened on a folder page stays a guest's page whatever it navigated to (review N2).
                return when (val decision = PreviewNavigation.decide(request.url.scheme, request.hasGesture(), agentPage, folderPage = origin != null)) {
                    PreviewNavigation.Decision.Block -> {
                        PreviewNavigation.tell(notes, appContext, PreviewNavigation.blockedNotice(request.url.scheme, request.hasGesture(), decision))
                        true
                    }
                    // A page's link never opens Senko itself (fromWebPage), whatever conversation opened the page.
                    is PreviewNavigation.Decision.External -> { openPageLinkOutside(appContext, url, decision.origin, refusesOwnAppLinks); true }
                    PreviewNavigation.Decision.Load -> if (asks(url, request.isForMainFrame, request.hasGesture())) {
                        pendingOpen = url
                        true
                    } else when (PreviewNavigation.systemBrowser(url, guestPage = agentPage || origin != null || isolated, hasGesture = request.hasGesture())) {
                        PreviewNavigation.SystemBrowser.OPEN -> { GoogleAuthRouter.openInCustomTab(appContext, url); true }
                        // A guest's page reaches the system browser only on the user's tap on the prompt.
                        PreviewNavigation.SystemBrowser.ASK -> { pendingOpen = url; true }
                        PreviewNavigation.SystemBrowser.NO -> false
                    }
                }
            }

            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
                val address = request.url
                if (ChatPageOrigin.isBlockedScheme(address.scheme)) return SenkoPageFiles.notFound()
                val page = origin
                // A form post or redirect away from a guest's page (never seen above): refused, and asked about instead.
                if (asks(address.toString(), request.isForMainFrame, request.hasGesture())) {
                    val wanted = address.toString()
                    webView.post { if (!closed) pendingOpen = wanted }
                    return SenkoPageFiles.notFound()
                }
                // Only the folder's exact origin is served; its host on another port or scheme gets nothing.
                if (page != null && address.host == page.host) {
                    if (!ChatPageOrigin.isOwnAddress(address.scheme, address.host, address.port, page.host)) return SenkoPageFiles.notFound()
                    if (!ChatPageOrigin.serves(request.isForMainFrame, localPage)) return SenkoPageFiles.notFound()
                    return ChatPageResponses.serve(page, request)
                }
                return if (localPage) SenkoPageFiles.response(appContext, sessionId, address) else null
            }

            override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) {
                localPage = origin?.owns(url) == true
                if (closed) return
                currentUrl = shown(url)
                isLoading = true
                if (favicon != null) pageFavicon = favicon
            }

            override fun onPageFinished(view: WebView, url: String) {
                if (closed) return
                currentUrl = shown(url)
                isLoading = false
                restoreCacheMode()
            }

            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (!closed && request.isForMainFrame) {
                    isLoading = false
                    restoreCacheMode()
                }
            }
        }
        webView.webChromeClient = object : WebChromeClient() {
            override fun onReceivedTitle(view: WebView?, title: String?) {
                if (!closed && !title.isNullOrEmpty()) pageTitle = title
            }
            override fun onReceivedIcon(view: WebView?, icon: Bitmap?) {
                if (!closed && icon != null) pageFavicon = icon
            }
            override fun onShowFileChooser(view: WebView?, callback: ValueCallback<Array<Uri>>?, params: FileChooserParams?): Boolean {
                if (closed || callback == null || params == null) return false
                WebFilePickerActivity.pick(hostContext(appContext), params, callback)
                return true
            }
            override fun onJsAlert(view: WebView?, url: String?, message: String?, result: JsResult?): Boolean =
                showDialog(hostContext(appContext), message, result, cancellable = false)

            override fun onJsConfirm(view: WebView?, url: String?, message: String?, result: JsResult?): Boolean =
                showDialog(hostContext(appContext), message, result, cancellable = true)

            override fun onJsPrompt(view: WebView?, url: String?, message: String?, defaultValue: String?, result: JsPromptResult?): Boolean =
                showDialog(hostContext(appContext), message, result, cancellable = true, prompt = defaultValue.orEmpty())
        }
    }

    /**
     * The activity showing the page. The WebView itself is built on the application context, which
     * cannot own a dialog: asking there throws and the page's alert or confirm is answered "no".
     */
    private fun hostContext(fallback: Context): Context {
        var context = (webView.parent as? View)?.context
        while (context is android.content.ContextWrapper) {
            if (context is android.app.Activity) return context
            context = context.baseContext
        }
        return fallback
    }

    fun startIfNeeded() {
        if (closed || loaded || requestedStart) return
        requestedStart = true
        webView.addOnAttachStateChangeListener(attachment)
        webView.addOnLayoutChangeListener(layout)
        loadWhenReady()
    }

    private fun loadWhenReady() {
        if (closed || loaded || !requestedStart || !webView.isAttachedToWindow || webView.width <= 0 || webView.height <= 0) return
        loaded = true
        removeStartListeners()
        webView.loadUrl(if (blocked) "about:blank" else firstLoad)
    }

    private fun removeStartListeners() {
        webView.removeOnAttachStateChangeListener(attachment)
        webView.removeOnLayoutChangeListener(layout)
    }

    fun reload() {
        if (closed) return
        if (!loaded) { startIfNeeded(); return }
        if (origin?.owns(webView.url ?: firstLoad) == true) {
            if (cacheBeforeReload == null) cacheBeforeReload = webView.settings.cacheMode
            // Chromium can retain file subresources despite LOAD_NO_CACHE. Its
            // public cache API evicts shared resource memory, not cookies or DOM storage.
            webView.clearCache(false)
            webView.settings.cacheMode = WebSettings.LOAD_NO_CACHE
        }
        webView.reload()
    }

    /** What the app shows and compares as the page's address: a served file's `file://` address, else the address itself. */
    private fun shown(url: String): String { lastAddress = url; return origin?.fileUrl(url) ?: url }

    @Volatile private var lastAddress: String = firstLoad

    /**
     * The file the page shows, checked now: a file its folder origin serves (inside the folder,
     * no link), else null. Open in browser, pinning, publishing and reuse act on this only.
     */
    fun localFile(): java.io.File? {
        @Suppress("UNUSED_VARIABLE") val observed = currentUrl
        return origin?.file(lastAddress)
    }

    /**
     * A private copy of [localFile], made from the file opened now without following a link
     * ([PreviewShareCopies]), for handing to an outside app; null when there is no such file.
     */
    fun shareCopy(cacheDir: java.io.File): java.io.File? {
        val page = origin ?: return null
        val file = localFile() ?: return null
        val opened = page.open(file) ?: return null
        return PreviewShareCopies.copy(cacheDir, opened.input, file.name)
    }

    /** The page's address for an action, checked now: [localFile]'s `file://` address, else the page's own (web) address. */
    fun safeUrl(): String {
        val observed = currentUrl
        val page = origin ?: return observed
        return page.fileUrl(lastAddress) ?: lastAddress.takeIf { !it.startsWith("file:", ignoreCase = true) } ?: "about:blank"
    }

    private fun restoreCacheMode() {
        cacheBeforeReload?.let { webView.settings.cacheMode = it }
        cacheBeforeReload = null
    }

    fun toggleDesktopMode() {
        if (closed) return
        desktopMode = !desktopMode
        webView.settings.apply {
            userAgentString = if (desktopMode) DESKTOP_AGENT else mobileAgent
            useWideViewPort = desktopMode
            loadWithOverviewMode = desktopMode
            if (desktopMode) {
                builtInZoomControls = true
                displayZoomControls = false
            }
        }
        reload()
    }

    fun stopLoading() {
        if (closed) return
        webView.stopLoading()
        isLoading = false
        restoreCacheMode()
    }

    fun detach() { (webView.parent as? ViewGroup)?.removeView(webView) }

    fun destroy() {
        if (closed) return
        removeStartListeners()
        stopLoading()
        cancelDialog?.invoke()
        dialog?.cancel()
        dialogResult = null
        dialog = null
        detach()
        closed = true
        webView.webChromeClient = null
        webView.webViewClient = WebViewClient()
        webView.removeAllViews()
        // A record's profile is retired when it closes; its HTTP cache is emptied now.
        if (isolated && profile != null) runCatching { webView.clearCache(true) }
        webView.destroy()
        // A record's profile goes with its preview; a chat's stays for the chat.
        if (isolated) profile?.let(RecordProfiles::delete)
    }

    private fun showDialog(context: Context, message: String?, result: JsResult?, cancellable: Boolean, prompt: String? = null): Boolean {
        if (closed || result == null) { result?.cancel(); return true }
        cancelDialog?.invoke()
        dialog?.cancel()
        dialogResult = result
        val input = prompt?.let { EditText(context).apply { setText(it); setSelection(text.length) } }
        var resolved = false
        fun finish(accepted: Boolean) {
            if (resolved) return
            resolved = true
            if (dialogResult === result) { dialogResult = null; cancelDialog = null }
            if (!accepted) result.cancel()
            else if (input != null && result is JsPromptResult) result.confirm(input.text.toString())
            else result.confirm()
        }
        cancelDialog = { finish(false) }
        try {
            val builder = AlertDialog.Builder(context).setMessage(message.orEmpty())
                .setPositiveButton(R.string.ok) { _, _ -> finish(true) }
                .setOnCancelListener { finish(false) }
                .setOnDismissListener { dismissed ->
                    finish(false)
                    if (dialog === dismissed) dialog = null
                }
            if (cancellable) builder.setNegativeButton(R.string.cancel) { _, _ -> finish(false) }
            if (input != null) builder.setView(input)
            dialog = builder.show()
        } catch (_: android.view.WindowManager.BadTokenException) {
            finish(false)
        }
        return true
    }

    private companion object {
        const val DESKTOP_AGENT = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36"
    }
}

@Composable
fun rememberWebViewHolder(url: String, fromRecord: Boolean = true, isolated: Boolean = false, thirdPartyCookies: Boolean = true, overflow: Boolean = false,
                          linksGated: () -> Boolean = { false }): WebViewHolder {
    val context = LocalContext.current
    // Read when a link is used: a preview opened before the chat's kind was known follows the kind as it is then.
    val gate by androidx.compose.runtime.rememberUpdatedState(linksGated)
    return remember(context, url, fromRecord, isolated, thirdPartyCookies, overflow) {
        WebViewHolder(context, url, fromRecord = fromRecord, isolated = isolated, thirdPartyCookies = thirdPartyCookies, overflow = overflow,
            linksGated = { gate() })
    }
}

/**
 * A page's link to another app ([PreviewNavigation.Decision.External]). [refusesOwnAppLinks] (a Code conversation's
 * page): a link that would open Senko itself (`senko:`, an `intent:`/`android-app:` naming it, a `content:` link it
 * views) is consumed and nothing starts ([BrowserExternalSchemeHandler.opensOwnApp]). Otherwise main's dispatch.
 */
internal fun openPageLinkOutside(context: Context, url: String, origin: BrowserExternalSchemeHandler.Origin, refusesOwnAppLinks: Boolean): Boolean =
    BrowserExternalSchemeHandler.handle(context, url, origin, fromWebPage = refusesOwnAppLinks)
