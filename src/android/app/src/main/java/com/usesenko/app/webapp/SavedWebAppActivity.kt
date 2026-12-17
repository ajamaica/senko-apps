package com.usesenko.app.webapp

import com.usesenko.app.ui.theme.LocalSenkoPalette
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoCircleColors
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoNavigationBar
import android.annotation.SuppressLint
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.view.ViewGroup
import android.view.MotionEvent
import android.webkit.JsPromptResult
import android.webkit.JsResult
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.EditText
import androidx.activity.result.contract.ActivityResultContracts
import android.app.AlertDialog
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.activity.compose.setContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.FileProvider
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.lifecycleScope
import androidx.webkit.WebViewAssetLoader
import com.usesenko.app.MainActivity
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.ui.chat.OffloadPermissionHost
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoPassingNoteHost
import com.usesenko.app.ui.components.SenkoPassingNoteState
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoTheme
import com.usesenko.app.ui.theme.senkoAppDarkTheme
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import java.io.File
import com.usesenko.app.ui.theme.SenkoMotion

/** Native host for a persisted local app; its file grant is the containing folder. */
class WebAppActivity : ComponentActivity() {
    companion object {
        const val EXTRA_SHORTCUT_ID = "webapp_shortcut_id"
        const val ACTION_OPEN_WEBAPP = "com.usesenko.app.action.OPEN_WEBAPP"
        private const val LOCAL_HOST = "appassets.androidplatform.net"
    }
    private sealed interface Screen {
        data object Loading : Screen
        data class Missing(val session: String?) : Screen
        data class Page(val file: File, val instance: Long, val session: String?) : Screen
    }
    private var screen by mutableStateOf<Screen>(Screen.Loading)
    private var fullscreen by mutableStateOf(false)
    private var controlsVisible by mutableStateOf(true)
    private var interaction by mutableLongStateOf(0L)
    private var webView: WebView? = null
    private var lookup: Job? = null
    private var nextPage = 0L
    private var pageDialog: AlertDialog? = null
    /** Notes over the page (a link it may not follow, nothing to open or share with). */
    private val notes = SenkoPassingNoteState()
    private var pendingFiles: ValueCallback<Array<Uri>>? = null
    private val filePicker = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        pendingFiles?.onReceiveValue(WebChromeClient.FileChooserParams.parseResult(result.resultCode, result.data))
        pendingFiles = null
    }

    override fun attachBaseContext(newBase: Context) { super.attachBaseContext(LocaleWrap.wrap(newBase)) }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        applyBars()
        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() {
                if (fullscreen) updateFullscreen(false) else finish()
            }
        })
        setContent {
            SenkoTheme(darkTheme = senkoAppDarkTheme()) {
                OffloadPermissionHost()
                when (val current = screen) {
                    // style: exception (Document and canvas content: the web app's page canvas, white as a browser's until the page paints)
                    Screen.Loading -> Box(Modifier.fillMaxSize().background(Color.White))
                    is Screen.Missing -> MissingPage(current.session)
                    is Screen.Page -> key(current) { LocalPage(current.file, current.session) }
                }
            }
        }
        openShortcut(launchedShortcut(intent))
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        openShortcut(launchedShortcut(intent))
    }

    /** The saved shortcut [intent] names; every other extra it carries is ignored (WebAppLaunch). */
    private fun launchedShortcut(intent: Intent?): String? =
        WebAppLaunch.shortcutId(intent?.action, runCatching { intent?.getStringExtra(EXTRA_SHORTCUT_ID) }.getOrNull())

    override fun onResume() { super.onResume(); applyBars(); revealControls() }

    /** The saved app being shown: its id keys its WebView profile. */
    private var currentShortcut: String? = null

    private fun openShortcut(id: String?) {
        currentShortcut = id
        lookup?.cancel()
        releaseWebView()
        updateFullscreen(false)
        screen = Screen.Loading
        if (id.isNullOrBlank()) { screen = Screen.Missing(null); return }
        lookup = lifecycleScope.launch {
            try {
                val shortcut = withContext(Dispatchers.IO) {
                    (application as SenkoApp).webAppShortcutRepository.get(id)
                }
                title = shortcut?.title?.takeIf { it.isNotBlank() } ?: getString(R.string.webapp_activity_label)
                val file = withContext(Dispatchers.IO) { shortcut?.let { WebAppPathResolver.resolve(this@WebAppActivity, it) } }
                screen = if (file == null) Screen.Missing(shortcut?.sourceSessionId) else Screen.Page(file, ++nextPage, shortcut?.scopeContext?.takeIf { shortcut.pathScope == "session_attachment" } ?: shortcut?.sourceSessionId)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                AppLogger.warning("WebApp", "Unable to resolve saved web app: ${error.javaClass.simpleName}")
                screen = Screen.Missing(null)
            }
        }
    }

    private fun updateFullscreen(value: Boolean) { fullscreen = value; applyBars() }

    @Suppress("DEPRECATION")
    private fun applyBars() {
        window.statusBarColor = android.graphics.Color.TRANSPARENT
        window.navigationBarColor = android.graphics.Color.TRANSPARENT
        val bars = WindowCompat.getInsetsController(window, window.decorView)
        bars.isAppearanceLightStatusBars = false
        bars.isAppearanceLightNavigationBars = false
        bars.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        if (fullscreen) bars.hide(WindowInsetsCompat.Type.systemBars()) else bars.show(WindowInsetsCompat.Type.systemBars())
    }

    private fun revealControls() { controlsVisible = true; interaction++ }

    @Composable private fun LocalPage(file: File, session: String?) {
        var menu by remember(file) { mutableStateOf(false) }
        LaunchedEffect(interaction, menu) {
            if (menu) return@LaunchedEffect
            controlsVisible = true
            delay(4_000)
            controlsVisible = false
        }
        // style: exception (Document and canvas content: the web app's page canvas, white as a browser's until the page paints)
        Box(Modifier.fillMaxSize().background(Color.White)) {
            AndroidView(factory = { context -> createWebView(context, file, session).also { webView = it } }, modifier = Modifier.fillMaxSize())
            // Only the two circles consume taps. The app keeps the space between them.
            AnimatedVisibility(
                visible = controlsVisible,
                modifier = Modifier.align(Alignment.TopCenter).windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal)),
                enter = SenkoMotion.fadeIn(), exit = SenkoMotion.fadeOut(),
            ) {
                // style: exception (Camera and media overlays: keep controls legible over arbitrary full-screen app content)
                val palette = LocalSenkoPalette.current
                val overlay = SenkoCircleColors(palette.overlay, palette.onOverlay, palette.scrim)
                Row(Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s8),
                    horizontalArrangement = Arrangement.SpaceBetween) {
                    SenkoCircleButton(Icons.Outlined.Close, stringResource(R.string.webapp_action_close), { finish() }, colors = overlay)
                    Box {
                        SenkoCircleButton(Icons.Outlined.MoreHoriz, stringResource(R.string.webpreview_more), { menu = true }, colors = overlay)
                        SenkoMenu(menu, { menu = false }, alignEnd = true) {
                            fun perform(action: () -> Unit) { menu = false; revealControls(); action() }
                            SenkoMenuItem(stringResource(R.string.webapp_action_reload), { perform { reload() } }, icon = Icons.Outlined.Refresh)
                            SenkoMenuItem(stringResource(if (fullscreen) R.string.webapp_action_exit_fullscreen else R.string.webapp_action_fullscreen),
                                { perform { updateFullscreen(!fullscreen) } }, icon = if (fullscreen) Icons.Outlined.FullscreenExit else Icons.Outlined.Fullscreen)
                            SenkoMenuItem(stringResource(R.string.webapp_action_share), { perform { export(file, share = true) } }, icon = Icons.Outlined.Share)
                            SenkoMenuItem(stringResource(R.string.webapp_action_open_browser), { perform { export(file, share = false) } }, icon = Icons.AutoMirrored.Outlined.OpenInNew)
                        }
                    }
                }
            }
            SenkoPassingNoteHost(notes, Modifier.align(Alignment.BottomCenter).windowInsetsPadding(WindowInsets.navigationBars)
                .padding(bottom = SenkoSpace.s24))
        }
    }

    @OptIn(ExperimentalMaterial3Api::class)
    @Composable private fun MissingPage(session: String?) {
        Scaffold(topBar = { SenkoNavigationBar(title = { Text(stringResource(R.string.webapp_activity_label)) }, navigationIcon = { SenkoCloseButton({ finish() }) }) }) { insets ->
            Box(Modifier.fillMaxSize().padding(insets).padding(SenkoSpace.s24), contentAlignment = Alignment.Center) {
                SenkoSectionEmpty(
                    title = stringResource(R.string.webapp_source_missing_title),
                    message = stringResource(R.string.webapp_source_missing_body),
                    action = {
                        SenkoActionButton(stringResource(R.string.webapp_open_in_senko), Icons.AutoMirrored.Outlined.OpenInNew, { openOwner(session) })
                    },
                )
            }
        }
    }

    /** [session] comes from the saved record, never from an intent; it opens through the app's own session link. */
    private fun openOwner(session: String?) {
        val target = Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        WebAppLaunch.ownerLink(session)?.let { target.setAction(Intent.ACTION_VIEW).setData(Uri.parse(it)) }
        startActivity(target)
        finish()
    }

    @SuppressLint("SetJavaScriptEnabled")
    @Suppress("DEPRECATION")
    private fun createWebView(context: Context, file: File, session: String?): WebView {
        val loader = WebViewAssetLoader.Builder().setDomain(LOCAL_HOST)
            .addPathHandler("/", WebViewAssetLoader.InternalStoragePathHandler(context, requireNotNull(file.parentFile))).build()
        return WebView(context).apply {
            // The app's own profile first (before anything else touches the view); if it cannot be used, nothing loads.
            val usable = SavedWebAppProfiles.apply(this, currentShortcut ?: "unknown")
            if (!usable) { loadUrl("about:blank"); return@apply }
            // In its own profile (none of the user's cookies) the app may post forms and follow redirects elsewhere.
            val ownProfile = com.usesenko.app.ui.preview.RecordProfiles.support().usable
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.allowFileAccess = false
            settings.allowContentAccess = false
            settings.allowFileAccessFromFileURLs = false
            settings.allowUniversalAccessFromFileURLs = false
            settings.mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            settings.useWideViewPort = true
            settings.loadWithOverviewMode = true
            settings.mediaPlaybackRequiresUserGesture = false
            setOnTouchListener { _, event ->
                if (event.actionMasked == MotionEvent.ACTION_DOWN || event.actionMasked == MotionEvent.ACTION_MOVE || event.actionMasked == MotionEvent.ACTION_UP) revealControls()
                false
            }
            webViewClient = object : WebViewClient() {
                override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
                    // A form post or redirect to another site (never seen by shouldOverrideUrlLoading) is refused.
                    val own = request.url.scheme == "https" && request.url.host == LOCAL_HOST
                    if (SavedWebAppProfiles.refusesLeaving(request.isForMainFrame, own, ownProfile)) {
                        view.post { notes.show(getString(R.string.webapp_external_nav_blocked), Icons.Outlined.Block) }
                        return com.usesenko.app.ui.preview.SenkoPageFiles.notFound()
                    }
                    return com.usesenko.app.ui.preview.SenkoPageFiles.response(applicationContext, session, request.url) ?: loader.shouldInterceptRequest(request.url)
                }
                override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                    val url = request.url
                    val allowed = url.scheme == "about" || (url.scheme == "https" && url.host == LOCAL_HOST)
                    if (allowed) return false
                    // A server's redirect is followed in the app's own profile, as its form posts are.
                    if (ownProfile && request.isRedirect) return false
                    // The app itself stays local; a web link the person taps opens in their browser.
                    val web = url.scheme == "https" || url.scheme == "http"
                    val opened = web && request.hasGesture() && request.isForMainFrame && try {
                        startActivity(Intent(Intent.ACTION_VIEW, url).addCategory(Intent.CATEGORY_BROWSABLE))
                        true
                    } catch (_: ActivityNotFoundException) { false }
                    if (!opened) notes.show(getString(R.string.webapp_external_nav_blocked), Icons.Outlined.Block)
                    return true
                }
            }
            // Without a chrome client alert() shows nothing, confirm() answers false and a file input does nothing.
            webChromeClient = object : WebChromeClient() {
                override fun onJsAlert(view: WebView?, url: String?, message: String?, result: JsResult?): Boolean =
                    askPage(message, result, cancellable = false)
                override fun onJsConfirm(view: WebView?, url: String?, message: String?, result: JsResult?): Boolean =
                    askPage(message, result, cancellable = true)
                override fun onJsPrompt(view: WebView?, url: String?, message: String?, defaultValue: String?, result: JsPromptResult?): Boolean =
                    askPage(message, result, cancellable = true, prompt = defaultValue.orEmpty())
                override fun onShowFileChooser(view: WebView?, callback: ValueCallback<Array<Uri>>?, params: FileChooserParams?): Boolean {
                    if (callback == null || params == null) return false
                    // A chooser left unanswered would stop the page from ever opening another.
                    pendingFiles?.onReceiveValue(null)
                    pendingFiles = callback
                    return try {
                        filePicker.launch(params.createIntent())
                        true
                    } catch (_: ActivityNotFoundException) {
                        pendingFiles = null
                        callback.onReceiveValue(null)
                        notes.show(getString(R.string.webapp_no_browser_app), Icons.Outlined.ErrorOutline)
                        true
                    }
                }
            }
            // Start only after attachment and a usable viewport exist.
            val listener = object : android.view.View.OnLayoutChangeListener {
                override fun onLayoutChange(v: android.view.View, l: Int, t: Int, r: Int, b: Int, oldL: Int, oldT: Int, oldR: Int, oldB: Int) {
                    if (isAttachedToWindow && width > 0 && height > 0) {
                        removeOnLayoutChangeListener(this)
                        loadUrl(pageUrl(file))
                    }
                }
            }
            addOnLayoutChangeListener(listener)
        }
    }

    /** Every path answers the page exactly once; an unanswered dialog freezes its JavaScript. */
    private fun askPage(message: String?, result: JsResult?, cancellable: Boolean, prompt: String? = null): Boolean {
        if (result == null) return true
        if (isFinishing || isDestroyed) { result.cancel(); return true }
        pageDialog?.cancel()
        val input = prompt?.let { EditText(this).apply { setText(it); setSelection(text.length) } }
        var answered = false
        fun answer(accepted: Boolean) {
            if (answered) return
            answered = true
            if (!accepted) result.cancel()
            else if (input != null && result is JsPromptResult) result.confirm(input.text.toString())
            else result.confirm()
        }
        try {
            val builder = AlertDialog.Builder(this).setMessage(message.orEmpty())
                .setPositiveButton(R.string.ok) { _, _ -> answer(true) }
                .setOnCancelListener { answer(false) }
                .setOnDismissListener { dismissed ->
                    answer(false)
                    if (pageDialog === dismissed) pageDialog = null
                }
            if (cancellable) builder.setNegativeButton(R.string.cancel) { _, _ -> answer(false) }
            if (input != null) builder.setView(input)
            pageDialog = builder.show()
        } catch (_: android.view.WindowManager.BadTokenException) {
            answer(false)
        }
        return true
    }

    private fun pageUrl(file: File) = "https://$LOCAL_HOST/${Uri.encode(file.name)}"

    private fun reload() { webView?.reload() }

    private fun export(file: File, share: Boolean) {
        lifecycleScope.launch {
            val uri = withContext(Dispatchers.IO) {
                try {
                    val root = File(cacheDir, "share/webapps").apply { mkdirs() }
                    val expiredBefore = System.currentTimeMillis() - java.util.concurrent.TimeUnit.HOURS.toMillis(24)
                    for (entry in root.listFiles().orEmpty()) {
                        val owned = runCatching { java.util.UUID.fromString(entry.name).toString() == entry.name }.getOrDefault(false)
                        if (owned && entry.isDirectory && entry.lastModified() < expiredBefore) entry.deleteRecursively()
                    }
                    val folder = File(root, java.util.UUID.randomUUID().toString()).apply { mkdirs() }
                    try {
                        val staged = File(folder, file.name)
                        file.copyTo(staged, overwrite = true)
                        FileProvider.getUriForFile(this@WebAppActivity, "$packageName.fileprovider", staged)
                    } catch (error: Exception) {
                        folder.deleteRecursively()
                        throw error
                    }
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (error: Exception) {
                    AppLogger.warning("WebApp", "Unable to stage web app: ${error.javaClass.simpleName}")
                    null
                }
            } ?: run {
                notes.show(getString(R.string.webapp_no_browser_app), Icons.Outlined.ErrorOutline)
                return@launch
            }
            val target = if (share) {
                Intent(Intent.ACTION_SEND).setType("text/html").putExtra(Intent.EXTRA_STREAM, uri)
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            } else Intent(Intent.ACTION_VIEW).setDataAndType(uri, "text/html").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            try {
                startActivity(if (share) Intent.createChooser(target, getString(R.string.webapp_share_chooser_title)) else target)
            } catch (_: ActivityNotFoundException) {
                notes.show(getString(R.string.webapp_no_browser_app), Icons.Outlined.ErrorOutline)
            }
        }
    }

    private fun releaseWebView() {
        pageDialog?.cancel()
        pageDialog = null
        pendingFiles?.onReceiveValue(null)
        pendingFiles = null
        val previous = webView ?: return
        webView = null
        (previous.parent as? ViewGroup)?.removeView(previous)
        previous.stopLoading()
        previous.removeAllViews()
        previous.destroy()
    }

    override fun onDestroy() { lookup?.cancel(); releaseWebView(); super.onDestroy() }
}
