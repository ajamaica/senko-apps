package com.usesenko.app.browser

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.Message
import android.os.SystemClock
import android.util.Base64
import android.view.View
import android.webkit.*
import androidx.webkit.WebSettingsCompat
import androidx.webkit.WebViewFeature
import com.usesenko.app.sandbox.SandboxKernel
import com.usesenko.app.ui.browser.BrowserExternalSchemeHandler
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.URLDecoder
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import kotlin.coroutines.resume

/** Owns one WebView's observable state and the browser action protocol. */
class BrowserUseManager(
    val webView: WebView,
    profile: UserAgentProfile = UserAgentProfile.MOBILE_CHROME,
    private val sessionIdProvider: () -> String? = { null },
    private val appContext: Context? = null,
) {
    companion object {
        /** `navigate` wait; a page that answered and is still loading at the limit is reported as it is. */
        private const val NAVIGATION_TIMEOUT_MS = 30_000L
        /** How long `navigate` waits for a site's first response. A site that sends nothing by then was not reached. */
        private const val RESPONSE_TIMEOUT_MS = 15_000L
        /** Google Pay asks a WebView that sends its own user agent to carry this, or it reports itself not ready. */
        private const val GOOGLE_PAY_AGENT = "GOOGLE_PAY_SUPPORTED"

        /** What [loadURL] loads for [urlString]: as is with a scheme or an `about:` page, else with https://. */
        internal fun loadTarget(urlString: String): String {
            val url = normalizedURL(urlString)
            return if (url.contains("://") || url.startsWith("about:")) url else "https://$url"
        }

        /**
         * [urlString] as Chromium reads a URL: leading and trailing C0 controls (U+0000–U+001F) and spaces stripped, and
         * tab, CR and LF removed anywhere. [loadTarget] loads this, so the scheme check (BrowserActionGuard.schemeRefusal)
         * sees exactly what loads. A normal address is unchanged.
         */
        internal fun normalizedURL(urlString: String): String =
            urlString.trim { it <= ' ' }.filterNot { it == '\t' || it == '\r' || it == '\n' }

        internal fun walletUserAgent(agent: String): String =
            if (agent.contains(GOOGLE_PAY_AGENT)) agent else "$agent $GOOGLE_PAY_AGENT"

        private fun applyUserAgent(settings: WebSettings, agent: String) {
            settings.userAgentString =
                if (WebViewFeature.isFeatureSupported(WebViewFeature.PAYMENT_REQUEST)) walletUserAgent(agent) else agent
        }

        /**
         * A link is the user's own only when they tapped it and Senko is not driving the tab. Only then may any app's
         * scheme (a wallet, a bank) open; an agent's click or a page's own redirect keeps the background rules.
         */
        internal fun externalOrigin(hasGesture: Boolean, agentDriving: Boolean): BrowserExternalSchemeHandler.Origin =
            if (hasGesture && !agentDriving) BrowserExternalSchemeHandler.Origin.USER_INITIATED
            else BrowserExternalSchemeHandler.Origin.AGENT_BACKGROUND

        fun configureWebView(webView: WebView, profile: UserAgentProfile, customUA: String? = null) {
            webView.settings.apply {
                javaScriptEnabled = true
                domStorageEnabled = true
                databaseEnabled = true
                useWideViewPort = true
                loadWithOverviewMode = true
                setSupportMultipleWindows(true)
                allowFileAccess = false
                allowContentAccess = true
                mixedContentMode = WebSettings.MIXED_CONTENT_ALWAYS_ALLOW
                (customUA ?: profile.userAgentString)?.let { applyUserAgent(this, it) }
                // Off by default in a WebView; without it a shop's wallet button does nothing.
                if (WebViewFeature.isFeatureSupported(WebViewFeature.PAYMENT_REQUEST)) {
                    WebSettingsCompat.setPaymentRequestEnabled(this, true)
                }
            }
            CookieManager.getInstance().apply {
                setAcceptCookie(true)
                setAcceptThirdPartyCookies(webView, true)
            }
        }
    }

    private var selectedProfile = profile
    private val address = MutableStateFlow("")
    private val title = MutableStateFlow("")
    private val loading = MutableStateFlow(false)
    private val back = MutableStateFlow(false)
    private val forward = MutableStateFlow(false)
    val currentURL: StateFlow<String> = address.asStateFlow()
    val pageTitle: StateFlow<String> = title.asStateFlow()
    val isLoading: StateFlow<Boolean> = loading.asStateFlow()
    val canGoBack: StateFlow<Boolean> = back.asStateFlow()
    val canGoForward: StateFlow<Boolean> = forward.asStateFlow()
    /** Whether Senko is using this tab. Until the tab's owner says, links are treated as the agent's. */
    var isAgentDriving: () -> Boolean = { true }
    /** Whether the person is paying on a page of this tab's pool ([CheckoutHold]). */
    var isHeld: () -> Boolean = { false }
    var onNewWindow: ((Message) -> Unit)? = null
    var onCloseWindow: (() -> Unit)? = null
    var onDownloadStart: ((url: String, userAgent: String?, contentDisposition: String?, mimeType: String?, contentLength: Long) -> Unit)? = null
    var onBlobDownloadData: ((data: ByteArray, filename: String, mimeType: String?) -> Unit)? = null
    private val dialogs = InterceptedDialogQueue()
    internal val agentScript = AgentScriptMark()
    private val replies = ConcurrentHashMap<String, CompletableDeferred<String>>()
    private val navigationWaiters = LinkedHashSet<CompletableDeferred<Unit>>()
    /** Whether the site answered the current `navigate` (WebView committed a page). */
    private var navigationAnswered = false
    /** Why the current `navigate` could not load its page, when the connection failed. */
    private var navigationFailure: String? = null
    /** A load given up on for want of an answer; its late page-finished must not end the wait for the next page. */
    private var abandonedLoad: String? = null
    /** Counts loads, so a watch started for one load cannot act on a later one. */
    private var loadSerial = 0
    /** The search load, started outside `navigate`, that has had no answer yet. */
    private var searchAwaitingAnswer: Int? = null
    /** The engine a search was just moved away from, until its replacement answers. */
    private var searchMovedFrom: String? = null
    private val main = Handler(Looper.getMainLooper())

    init {
        configureWebView(webView, profile)
        webView.addJavascriptInterface(ReplyBridge(), "SenkoBrowserReply")
        webView.webViewClient = object : WebViewClient() {
            override fun onPageStarted(view: WebView, url: String?, favicon: Bitmap?) {
                agentScript.pageStarted()
                loading.value = true
                back.value = view.canGoBack()
                forward.value = view.canGoForward()
            }
            override fun onPageCommitVisible(view: WebView, url: String?) {
                agentScript.pageCommitted()
                // The error page of a load that was given up on is not an answer.
                if (url != null && url == abandonedLoad) return
                navigationAnswered = true
                searchAwaitingAnswer = null
                // The replacement engine answered where the first did not: remember that for the next search.
                searchMovedFrom?.let(BrowserSearchFallback::noteUnreachable)
                searchMovedFrom = null
            }
            override fun onPageFinished(view: WebView, url: String?) {
                if (url != null && url == abandonedLoad) { abandonedLoad = null; return }
                address.value = url.orEmpty()
                title.value = view.title.orEmpty()
                loading.value = false
                back.value = view.canGoBack()
                forward.value = view.canGoForward()
                if (appContext != null && !url.isNullOrEmpty() && url != "about:blank") {
                    BrowserHistoryStore.getInstance(appContext).record(url, title.value)
                }
                finishNavigation()
            }
            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                // A page that cannot load ends the wait now, not at the 30 s limit.
                if (request.isForMainFrame) {
                    // A search whose engine could not be connected to moves to the fallback engine instead of showing the error.
                    val offline = error.description?.contains("ERR_INTERNET_DISCONNECTED") == true
                    val asked = lastRequestedURL
                    if (searchAwaitingAnswer != null && !offline && asked != null && moveSearch(asked)) return
                    searchAwaitingAnswer = null
                    searchMovedFrom = null
                    loading.value = false
                    navigationFailure = error.description?.toString()?.takeIf { it.isNotBlank() } ?: "error ${error.errorCode}"
                    finishNavigation()
                }
            }
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? = guestPage(request.url)
            override fun shouldOverrideUrlLoading(view: WebView, url: String?): Boolean =
                route(view, url, BrowserExternalSchemeHandler.Origin.AGENT_BACKGROUND)
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean =
                route(view, request.url.toString(), externalOrigin(request.hasGesture(), isAgentDriving()), request.isForMainFrame)
        }
        webView.webChromeClient = object : WebChromeClient() {
            override fun onReceivedTitle(view: WebView, value: String?) { title.value = value.orEmpty() }
            override fun onCreateWindow(view: WebView, isDialog: Boolean, isUserGesture: Boolean, resultMsg: Message): Boolean {
                val callback = onNewWindow ?: return false
                callback(resultMsg)
                return true
            }
            override fun onCloseWindow(window: WebView) { onCloseWindow?.invoke() }
            override fun onJsAlert(view: WebView, url: String?, message: String?, result: JsResult): Boolean {
                recordDialog("alert", message.orEmpty(), null, url, "(dismissed)")
                result.confirm()
                return true
            }
            override fun onJsConfirm(view: WebView, url: String?, message: String?, result: JsResult): Boolean {
                recordDialog("confirm", message.orEmpty(), null, url, "false")
                result.cancel()
                return true
            }
            override fun onJsPrompt(view: WebView, url: String?, message: String?, defaultValue: String?, result: JsPromptResult): Boolean {
                recordDialog("prompt", message.orEmpty(), defaultValue, url, "null")
                result.cancel()
                return true
            }
        }
        webView.setDownloadListener { url, agent, disposition, mime, length ->
            if (url.startsWith("blob:")) {
                val literal = JSONObject.quote(url)
                webView.evaluateJavascript("""
                    (function(){fetch($literal).then(function(r){return r.blob();}).then(function(blob){
                        var reader=new FileReader();reader.onload=function(){
                            SenkoBrowserReply.blob($literal,blob.type,String(reader.result).split(',')[1]);
                        };reader.readAsDataURL(blob);
                    });})();
                """.trimIndent(), null)
            } else if (url.startsWith("data:")) {
                // The bytes are in the address itself, so there is nothing to request.
                try {
                    val comma = url.indexOf(',')
                    require(comma > 0) { "Data URL has no payload" }
                    val header = url.substring("data:".length, comma).split(';')
                    val body = url.substring(comma + 1)
                    val type = header[0].ifEmpty { mime ?: "text/plain" }
                    val bytes = if (header.drop(1).any { it.equals("base64", ignoreCase = true) }) Base64.decode(body, Base64.DEFAULT)
                    else URLDecoder.decode(body, "UTF-8").toByteArray()
                    onBlobDownloadData?.invoke(bytes, URLUtil.guessFileName(url, disposition, type), type)
                } catch (_: IllegalArgumentException) { }
            } else onDownloadStart?.invoke(url, agent, disposition, mime, length)
        }
    }

    private fun finishNavigation() {
        val completed = navigationWaiters.toList()
        navigationWaiters.clear()
        completed.forEach { it.complete(Unit) }
    }

    /** Serves `senko://<area>/<file>` from the chat's guest files, which no web server holds. */
    private fun guestPage(address: Uri): WebResourceResponse? {
        if (address.scheme != "senko") return null
        val name = address.host.orEmpty() + address.path.orEmpty()
        val guestPath = "/var/senko/$name"
        val file = sessionIdProvider()?.let { SandboxKernel.resolveSessionHostPath(it, guestPath, appContext ?: webView.context) }
            ?: SandboxKernel.resolveHostPath(guestPath)
        if (file == null || !file.isFile) {
            return WebResourceResponse("text/plain", "UTF-8", 404, "Not Found", emptyMap(), ByteArrayInputStream("File not found: $name".toByteArray()))
        }
        val type = MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.extension.lowercase()) ?: "application/octet-stream"
        if (type != "text/html") return WebResourceResponse(type, "UTF-8", file.inputStream())
        // A page written without a viewport tag would lay out at desktop width.
        var page = file.readText()
        if (!Regex("<meta[^>]+name\\s*=\\s*[\"']?viewport", RegexOption.IGNORE_CASE).containsMatchIn(page)) {
            val tag = "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\">"
            val head = Regex("<head(?:\\s[^>]*)?>", RegexOption.IGNORE_CASE).find(page)
            page = if (head == null) tag + page else page.substring(0, head.range.last + 1) + tag + page.substring(head.range.last + 1)
        }
        return WebResourceResponse(type, "UTF-8", ByteArrayInputStream(page.toByteArray()))
    }

    private fun route(view: WebView, url: String?, origin: BrowserExternalSchemeHandler.Origin, mainFrame: Boolean = true): Boolean {
        val context = view.context
        if (GoogleAuthRouter.shouldRouteExternally(url)) {
            GoogleAuthRouter.openInCustomTab(context, url!!)
            return true
        }
        // fromWebPage: a tap on a page must never reach the app's own links (senko://open_terminal and the like).
        // A frame's fallback is dropped: loading it here would move the whole tab.
        val loadInPage: ((String) -> Unit)? = if (mainFrame) { next -> view.loadUrl(next) } else null
        return BrowserExternalSchemeHandler.handle(context, url, origin, fromWebPage = true, loadInPage = loadInPage)
    }

    private inner class ReplyBridge {
        @JavascriptInterface
        fun deliver(id: String, value: String) { replies.remove(id)?.complete(value) }

        @JavascriptInterface
        fun blob(name: String, mime: String, data: String) {
            try {
                val bytes = Base64.decode(data, Base64.DEFAULT)
                val filename = name.substringAfterLast('/') + "." + extension(mime)
                main.post { onBlobDownloadData?.invoke(bytes, filename, mime) }
            } catch (_: IllegalArgumentException) { }
        }
    }

    /** Keeps a dialog for Senko's next result, unless the page is in the person's hands: then it is theirs alone. */
    internal fun recordDialog(kind: String, message: String, defaultText: String?, pageURL: String?, defaultResponse: String) {
        if (isAgentDriving() && !isHeld()) dialogs.record(kind, message, defaultText, pageURL, defaultResponse)
    }

    fun dropInterceptedDialogs() = dialogs.clear()

    fun drainInterceptedDialogReport(): String? = dialogs.drainReport()

    fun setUserAgent(profile: UserAgentProfile, customUA: String? = null) {
        selectedProfile = profile
        (customUA ?: profile.userAgentString)?.let { applyUserAgent(webView.settings, it) }
        applyViewport()
        // The open page was served for the previous agent string.
        reload()
    }

    fun applyViewport() { val size = selectedProfile.viewportSize; applyViewport(size.first, size.second) }

    fun applyViewport(cssWidth: Int, cssHeight: Int) {
        if (cssWidth <= 0 || cssHeight <= 0) return
        // Callers pass CSS pixels; views are measured in device pixels.
        val density = webView.resources.displayMetrics.density
        val width = (cssWidth * density).toInt()
        val height = (cssHeight * density).toInt()
        webView.layoutParams?.let { size ->
            size.width = width
            size.height = height
            webView.layoutParams = size
        }
        webView.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.EXACTLY))
        webView.layout(0, 0, width, height)
        webView.requestLayout()
    }

    fun goBack() = webView.goBack()
    fun goForward() = webView.goForward()
    fun reload() = webView.reload()
    fun stopLoading() {
        webView.stopLoading()
        // No page-finished callback is guaranteed after a stop.
        loading.value = false
    }
    /** The address the last [loadURL] asked for: what a tab still loading its first page shows (iOS: lastRequestedURL). */
    @Volatile var lastRequestedURL: String? = null
        private set

    /**
     * Loads [urlString]. A search whose engine this network does not carry moves to the fallback engine: at once when the
     * engine was just found unreachable, else when it has not answered after [RESPONSE_TIMEOUT_MS] or the connection
     * fails. `navigate` does that itself and reports it, so it passes [movesSearch] false. iOS twin: load(_:in:movesSearch:).
     */
    fun loadURL(urlString: String, movesSearch: Boolean = true) {
        loading.value = true
        var target = loadTarget(urlString)
        loadSerial += 1
        searchAwaitingAnswer = null
        searchMovedFrom = null
        val other = if (movesSearch) BrowserSearchFallback.alternative(target) else null
        if (other != null) {
            if (BrowserSearchFallback.host(target)?.let(BrowserSearchFallback::isKnownUnreachable) == true) {
                target = other
            } else {
                val serial = loadSerial
                val asked = target
                searchAwaitingAnswer = serial
                main.postDelayed({ if (searchAwaitingAnswer == serial && webView.progress < 100) moveSearch(asked) }, RESPONSE_TIMEOUT_MS)
            }
        }
        if (abandonedLoad == target) abandonedLoad = null
        lastRequestedURL = target
        webView.loadUrl(target)
    }

    /** Runs a search the engine did not answer on the fallback engine. False when [url] is not a search. */
    private fun moveSearch(url: String): Boolean {
        searchAwaitingAnswer = null
        val other = BrowserSearchFallback.alternative(url) ?: return false
        abandonedLoad = url
        loadURL(other, movesSearch = false)
        searchMovedFrom = BrowserSearchFallback.host(url)
        return true
    }

    private suspend fun waitForNavigation(start: () -> Unit) {
        val waiter = CompletableDeferred<Unit>()
        navigationWaiters.add(waiter)
        try { start(); withTimeout(30_000) { waiter.await() } }
        finally { navigationWaiters.remove(waiter) }
    }

    /**
     * Loads [url] and waits for it to finish, fail, or run out of time. A load WebView is still waiting on with no page
     * committed after [RESPONSE_TIMEOUT_MS] has had no answer. (A jump within the page commits nothing either, but is
     * not loading.)
     */
    private suspend fun loadAndWait(url: String): NavigationOutcome {
        val waiter = CompletableDeferred<Unit>()
        navigationWaiters.add(waiter)
        navigationAnswered = false
        navigationFailure = null
        fun unanswered() = !navigationAnswered && webView.progress < 100
        // Nothing arrived, so there is no page: stop the load.
        fun giveUp(): NavigationOutcome {
            abandonedLoad = url
            stopLoading()
            return NavigationOutcome.NoResponse
        }
        try {
            loadURL(url, movesSearch = false)
            if (withTimeoutOrNull(RESPONSE_TIMEOUT_MS) { waiter.await() } == null) {
                if (unanswered()) return giveUp()
                if (withTimeoutOrNull(NAVIGATION_TIMEOUT_MS - RESPONSE_TIMEOUT_MS) { waiter.await() } == null) {
                    return if (unanswered()) giveUp() else NavigationOutcome.TimedOut
                }
            }
            return navigationFailure?.let { NavigationOutcome.Failed(it) } ?: NavigationOutcome.Finished
        } finally { navigationWaiters.remove(waiter) }
    }

    /** `navigate`: the page's details, or why no page was loaded. */
    private suspend fun navigate(url: String): BrowserActionResult {
        val landing = BrowserReach.open(loadTarget(url), load = ::loadAndWait)
        when (val outcome = landing.outcome) {
            NavigationOutcome.NoResponse ->
                return BrowserActionResult.error(BrowserReach.noResponseMessage(landing.target, RESPONSE_TIMEOUT_MS / 1000))
            is NavigationOutcome.Failed -> return BrowserActionResult.error(BrowserReach.failedMessage(landing.target, outcome.reason))
            else -> Unit
        }
        var text = "Navigated to ${webView.url.orEmpty()}\n  Title: ${title.value}\n" + pageDetails(metrics())
        if (landing.outcome == NavigationOutcome.TimedOut) {
            text = "Navigation did not finish within ${NAVIGATION_TIMEOUT_MS / 1000} seconds. The page may still be loading, " +
                "so the content below may be partial or stale.\n\n" + text
        }
        return BrowserActionResult(landing.detour?.let { "$it\n\n$text" } ?: text)
    }

    suspend fun reloadAndWait(): Unit = withContext(Dispatchers.Main) { waitForNavigation { webView.reload() } }

    /** For a tab that was closed: its page ends and opens no window, and no action goes on waiting for its answer. Main thread. */
    fun leavePage() {
        onNewWindow = null
        webView.loadUrl("about:blank")
        replies.values.forEach { it.complete("null") }
    }

    suspend fun loadBlankPage(): Unit = withContext(Dispatchers.Main) {
        waitForNavigation { loading.value = true; webView.loadUrl("about:blank") }
        // The blank page gets a mobile viewport too, so sizes read from it match later pages.
        evaluate("(function(){var m=document.createElement('meta');m.name='viewport';m.content='width=device-width, initial-scale=1.0';document.head.appendChild(m);})()")
        delay(150)
    }

    /**
     * Whether [input] would submit a form ([BrowserSubmitIntent]), read from the page before the action runs: null for
     * anything but a click (by selector or point) or a type that ends with Enter. A page that doesn't answer within
     * `limits.scriptDeadlineSeconds` gets [BrowserSubmitIntent.UNKNOWN], so the caller asks. iOS twin:
     * BrowserUseManager.submitIntent(for:).
     */
    suspend fun submitIntent(input: BrowserActionInput): BrowserSubmitIntent? {
        // The same selector check as execute()'s click and type, so the intent reads the element the action will hit.
        val selector = input.selector
        val script = when (input.action) {
            BrowserAction.CLICK -> when {
                selector != null -> BrowserUseJS.submitIntentScript(selector, null, null, pressesEnter = false)
                input.coordinateX != null && input.coordinateY != null ->
                    BrowserUseJS.submitIntentScript(null, input.coordinateX, input.coordinateY, pressesEnter = false)
                else -> return null
            }
            BrowserAction.TYPE -> {
                if (selector == null || !BrowserSubmitIntent.pressesEnter(input.text)) return null
                BrowserUseJS.submitIntentScript(selector, null, null, pressesEnter = true)
            }
            else -> return null
        }
        val raw = withContext(Dispatchers.Main) {
            withTimeoutOrNull(com.usesenko.app.browser.ask.BrowserAsk.Limits.SCRIPT_DEADLINE_SECONDS * 1000L) { evaluate(script) }
        }
        val text = raw?.let { runCatching { JSONTokener(it).nextValue() as? String }.getOrNull() }
        return BrowserSubmitIntent.parse(text) ?: BrowserSubmitIntent.UNKNOWN
    }

    private suspend fun evaluate(script: String): String = suspendCancellableCoroutine { waiter ->
        webView.evaluateJavascript(script) { if (waiter.isActive) waiter.resume(it ?: "null") }
    }

    /** Runs [body] as the body of an async function, so it may use `await` and `return`. */
    private suspend fun asyncScript(body: String, limitMs: Long? = null): String {
        val id = UUID.randomUUID().toString()
        val waiter = CompletableDeferred<String>()
        replies[id] = waiter
        try {
            val key = JSONObject.quote(id)
            webView.evaluateJavascript("""
                (function(){
                    (async function(){ $body
                    })().then(function(value){
                        SenkoBrowserReply.deliver($key,JSON.stringify(value===undefined?'undefined':value));
                    },function(error){
                        SenkoBrowserReply.deliver($key,JSON.stringify({error:error&&error.message?error.message:String(error)}));
                    });
                })();
            """.trimIndent(), null)
            if (limitMs == null) return waiter.await()
            return withTimeoutOrNull(limitMs) { waiter.await() } ?: throw BrowserScriptDeadline()
        } finally { replies.remove(id) }
    }

    private class BrowserScriptDeadline : Exception("JavaScript execution timed out (30s)")

    suspend fun execute(input: BrowserActionInput): BrowserActionResult = withContext(Dispatchers.Main) {
        val before = webView.url.orEmpty()
        try {
            var result = action(input)
            title.value = webView.title.orEmpty()
            if (result.success && input.action in BrowserAction.visualChangeActions) {
                delay(150)
                val bitmap = captureLiveSnapshot()
                if (bitmap != null) try { result = result.copy(imageFilePath = store(bitmap, 70, "snapshot").first) }
                finally { bitmap.recycle() }
            }
            val after = webView.url.orEmpty()
            if (before.isNotEmpty() && before != after) result = result.copy(text = result.text + "\n[URL Changed] Page navigated: $before -> $after. Take a screenshot to see the current state before continuing.")
            result
        } catch (cancelled: CancellationException) { throw cancelled }
        catch (failure: Exception) { BrowserActionResult.error(failure.message ?: failure.javaClass.simpleName) }
    }

    private suspend fun action(input: BrowserActionInput): BrowserActionResult {
        suspend fun dom(script: String): BrowserActionResult {
            val raw = evaluate(script)
            val transport = try { JSONTokener(raw).nextValue() } catch (_: Exception) { null }
            return BrowserToolResultText.render(if (transport is String) transport else raw)
        }
        return when (input.action) {
            BrowserAction.NAVIGATE -> {
                val url = input.url ?: return BrowserActionResult.error("Missing 'url' parameter")
                navigate(url)
            }
            BrowserAction.SCREENSHOT -> screenshot(input.fullPage)
            BrowserAction.CLICK -> when {
                input.selector != null -> dom(BrowserUseJS.click(input.selector))
                input.coordinateX != null && input.coordinateY != null -> dom(BrowserUseJS.clickCoordinate(input.coordinateX, input.coordinateY))
                else -> BrowserActionResult.error("click requires 'selector' or 'coordinate_x'/'coordinate_y'")
            }
            BrowserAction.TYPE -> {
                val selector = input.selector ?: return BrowserActionResult.error("type requires 'selector'")
                val text = input.text ?: return BrowserActionResult.error("type requires 'text'")
                dom(BrowserUseJS.type(selector, text))
            }
            BrowserAction.GET_TEXT -> dom(BrowserUseJS.getText(input.selector))
            BrowserAction.SCROLL -> dom(BrowserUseJS.scroll(input.direction ?: ScrollDirection.DOWN, input.amount ?: 500, input.selector))
            BrowserAction.GET_PAGE_INFO -> dom(BrowserUseJS.getPageInfo())
            BrowserAction.EXECUTE_JS -> {
                val script = input.script ?: return BrowserActionResult.error("execute_js requires 'script'")
                agentScript.scriptRan()
                BrowserToolResultText.render(asyncScript(script, limitMs = 30_000))
            }
            BrowserAction.FIND_ELEMENTS -> dom(BrowserUseJS.findElements(input.selector ?: return BrowserActionResult.error("find_elements requires 'selector'")))
            BrowserAction.HOVER -> dom(BrowserUseJS.hover(input.selector ?: return BrowserActionResult.error("hover requires 'selector'")))
            BrowserAction.GET_READABLE -> dom(BrowserUseJS.getReadable())
            BrowserAction.SET_USER_AGENT -> {
                val profile = input.userAgent ?: UserAgentProfile.MOBILE_CHROME
                waitForNavigation { setUserAgent(profile) }
                val (width, height) = profile.viewportSize
                BrowserActionResult("Switched to ${profile.value} (${width}x$height)")
            }
            BrowserAction.SET_VIEWPORT -> BrowserActionResult.error("set_viewport must be routed through BrowserTabPool")
            BrowserAction.GET_BACKBONE -> dom(BrowserUseJS.getBackbone(input.maxDepth ?: 5))
            BrowserAction.FETCH -> fetch(input.url ?: return BrowserActionResult.error("fetch requires 'url' parameter"))
            BrowserAction.NEW_TAB, BrowserAction.CLOSE_TAB, BrowserAction.LIST_TABS -> BrowserActionResult.error("Tab management actions must be routed through BrowserTabPool")
            BrowserAction.GET_COOKIES -> BrowserCookieActions.read(address.value, input.keywords, input.fuzzy)
            BrowserAction.SET_COOKIES -> BrowserCookieActions.write(address.value, input.url, input.cookies)
            BrowserAction.SCROLL_AND_COLLECT -> collect(input)
            BrowserAction.WAIT_FOR_DOM_STABLE -> stable(input.timeoutMs ?: 5_000)
        }
    }

    private suspend fun metrics(): JSONObject {
        val raw = evaluate("""
            JSON.stringify({vw:innerWidth,vh:innerHeight,
                pw:Math.max(document.documentElement.scrollWidth,innerWidth),
                ph:Math.max(document.documentElement.scrollHeight,innerHeight),
                x:scrollX,y:scrollY})
        """.trimIndent())
        return BrowserToolResultText.decode(raw) as? JSONObject ?: JSONObject()
    }

    private fun pageDetails(data: JSONObject): String = "  Viewport: ${data.optInt("vw")}x${data.optInt("vh")}\n  Page size: ${data.optInt("pw")}x${data.optInt("ph")}\n  Scroll position: (${data.optInt("x")}, ${data.optInt("y")})"

    private fun draw(width: Int, height: Int, scale: Float = 1f): Bitmap {
        val image = Bitmap.createBitmap(width.coerceAtLeast(1), height.coerceAtLeast(1), Bitmap.Config.ARGB_8888)
        try {
            val canvas = Canvas(image)
            canvas.drawColor(Color.WHITE)
            canvas.scale(scale, scale)
            webView.draw(canvas)
            return image
        } catch (failure: Throwable) { image.recycle(); throw failure }
    }

    suspend fun tabPreview(): Bitmap? = withContext(Dispatchers.Main) {
        if (webView.width <= 0 || webView.height <= 0) null
        else draw(320, (webView.height * (320f / webView.width)).toInt().coerceIn(1, 640), 320f / webView.width)
    }

    suspend fun captureLiveSnapshot(): Bitmap? = withContext(Dispatchers.Main) {
        if (webView.width <= 0 || webView.height <= 0) null else draw(webView.width, webView.height)
    }

    private suspend fun store(bitmap: Bitmap, quality: Int, prefix: String): Pair<String, ByteArray> = withContext(Dispatchers.IO) {
        val bytes = ByteArrayOutputStream().use { output ->
            check(bitmap.compress(Bitmap.CompressFormat.JPEG, quality, output)) { "Could not encode browser screenshot" }
            output.toByteArray()
        }
        val directory = File((appContext ?: webView.context).cacheDir, "browser_screenshots")
        directory.mkdirs()
        val file = File(directory, "${prefix}_${System.currentTimeMillis()}.jpg")
        file.writeBytes(bytes)
        file.absolutePath to bytes
    }

    private suspend fun screenshot(fullPage: Boolean): BrowserActionResult {
        val data = metrics()
        // The page height is in CSS pixels and the bitmap in device pixels. A bitmap
        // taller than 16,000 px can exhaust memory, so a longer page is cut there.
        val pageHeight = (webView.width.toDouble() * data.optInt("ph") / data.optInt("vw").coerceAtLeast(1)).toInt()
        val height = if (fullPage) pageHeight.coerceIn(1, 16_000) else webView.height
        val image = draw(webView.width, height)
        try {
            val (path, bytes) = store(image, 80, "screenshot")
            val text = buildString {
                append("Screenshot captured\n  URL: ${address.value}\n  Title: ${title.value}\n  Image: ${image.width}x${image.height} (${bytes.size / 1024}KB)\n")
                append("  Viewport: ${data.optInt("vw")}x${data.optInt("vh")}\n  Page size: ${data.optInt("pw")}x${data.optInt("ph")}")
                if (fullPage) append("\n  Full page: true\n  Original height: ${(data.optInt("ph") * webView.resources.displayMetrics.density).toInt()}px")
                append("\n  Scroll position: (${data.optInt("x")}, ${data.optInt("y")})")
            }
            return BrowserActionResult(text, base64Image = Base64.encodeToString(bytes, Base64.NO_WRAP), imageFilePath = path)
        } finally { image.recycle() }
    }

    private fun extension(mime: String): String = MimeTypeMap.getSingleton().getExtensionFromMimeType(mime.substringBefore(';').trim()) ?: "bin"

    private suspend fun fetch(url: String): BrowserActionResult {
        val payload = asyncScript("return (${BrowserUseJS.fetch(url)});")
        val data = BrowserToolResultText.decode(payload) as? JSONObject ?: return BrowserActionResult.error("Invalid fetch response")
        if (data.has("error")) return BrowserActionResult.error(data.optString("error"))
        if (!data.has("base64")) return BrowserActionResult.error("Invalid fetch response")
        val bytes = Base64.decode(data.getString("base64"), Base64.DEFAULT)
        val mime = data.optString("contentType")
        val headerName = Regex("filename=[\"']?([^\"';]+)").find(data.optString("contentDisposition"))?.groupValues?.get(1)?.substringAfterLast('/')
        val name = headerName?.takeIf(String::isNotEmpty) ?: "fetch_${System.currentTimeMillis()}.${extension(mime)}"
        return BrowserActionResult("Fetched $url\n  Status: ${data.optInt("status")}\n  Content-Type: $mime\n  Size: ${bytes.size} B\n  Filename: $name", fetchedFileData = bytes, fetchedFileName = name)
    }

    private suspend fun collect(input: BrowserActionInput): BrowserActionResult {
        val selector = input.itemSelector ?: return BrowserActionResult.error("scroll_and_collect requires --item-selector")
        val count = (input.scrollCount ?: 3).coerceIn(0, 100)
        val values = LinkedHashSet<String>()
        suspend fun sample() {
            val raw = evaluate("""
                (function(){try{return JSON.stringify(Array.prototype.map.call(document.querySelectorAll(${JSONObject.quote(selector)}),function(e){return (e.innerText||e.textContent||'').trim();}));}catch(e){return '[]';}})()
            """.trimIndent())
            val array = BrowserToolResultText.decode(raw) as? JSONArray ?: JSONArray()
            for (i in 0 until array.length()) values.add(array.optString(i))
        }
        sample()
        for (scroll in 1..count) {
            // The person pays on this page now; the pool withholds what was collected.
            if (isHeld()) break
            // Collecting always walks down the page itself; the item selector says what to read.
            evaluate(BrowserUseJS.scroll(ScrollDirection.DOWN, input.amount ?: 500, null))
            delay(250)
            sample()
        }
        val selected = values.filter { text -> input.keywords.isNullOrEmpty() || input.keywords.any { text.contains(it, ignoreCase = true) } }
        return BrowserActionResult(buildString {
            append("scroll_and_collect: $count scrolls, selector='$selector'\n  matched: ${selected.size} / ${values.size} total")
            selected.forEachIndexed { index, text -> append("\n  [${index + 1}] $text") }
        })
    }

    private suspend fun stable(timeout: Int): BrowserActionResult {
        suspend fun sample(): JSONObject = BrowserToolResultText.decode(evaluate("JSON.stringify({ready:document.readyState,length:document.body?document.body.innerHTML.length:0})")) as? JSONObject ?: JSONObject()
        val started = SystemClock.elapsedRealtime()
        val limit = timeout.coerceAtLeast(1000)
        // One reading cannot show stability: the page counts as settled only when
        // two readings a moment apart agree.
        val first = sample()
        delay(50)
        var previous = sample()
        if (first.optString("ready") == "complete" && previous.optString("ready") == "complete" &&
            previous.optInt("length") > 0 && first.optInt("length") == previous.optInt("length")
        ) return BrowserActionResult("DOM stable immediately (readyState=complete, body length=${previous.optInt("length")})")
        while (SystemClock.elapsedRealtime() - started < limit) {
            delay(200)
            if (SystemClock.elapsedRealtime() - started >= limit) break
            val current = sample()
            if (current.optInt("length") == previous.optInt("length")) return BrowserActionResult("DOM stable after ${SystemClock.elapsedRealtime() - started}ms (body length=${current.optInt("length")})")
            previous = current
        }
        return BrowserActionResult("DOM did not stabilize within ${limit}ms (last body length=${previous.optInt("length")})", success = false)
    }
}
