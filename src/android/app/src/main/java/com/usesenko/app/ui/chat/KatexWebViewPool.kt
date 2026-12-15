package com.usesenko.app.ui.chat

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.View
import android.webkit.JavascriptInterface
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.ui.unit.IntSize
import com.usesenko.app.ui.chat.text.BudgetLru
import com.usesenko.app.ui.chat.text.KatexRenderPolicy
import com.usesenko.app.ui.chat.text.KatexRenderQueue
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/** A rendered formula: the bitmap and the CSS (= dp) size to lay it out at. */
internal class KatexRenderResult(val bitmap: Bitmap, val size: IntSize)

/**
 * LaTeX (and mhchem) to bitmap through one offscreen WebView running KaTeX (iOS KaTeXRenderer).
 *
 * A request evaluates `renderMath(…)` in the page; the page reports the formula's measured size
 * through `AndroidBridge.onRendered(w, h, err)`, and the WebView is then drawn into a bitmap cropped to
 * that size. [KatexRenderQueue] serialises requests, because the bridge has a single callback slot.
 * Results are cached by (latex, mode, theme, size) in a byte-bounded LRU
 * ([KatexRenderPolicy.cacheBudgetBytes]).
 *
 * Evicted bitmaps are never recycled: a composition may still be drawing one, and a recycled bitmap
 * would crash it. Dropping the reference lets GC free the native pixels once nothing draws it.
 */
internal object KatexWebViewPool {
    private const val TAG = "KatexWebViewPool"
    private const val PAGE = "file:///android_asset/katex/katex-render.html"
    private val mainHandler = Handler(Looper.getMainLooper())
    private val releases = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private val cache = BudgetLru<String, KatexRenderResult>(
        budget = KatexRenderPolicy.cacheBudgetBytes(Runtime.getRuntime().maxMemory()).toLong(),
        minEntries = 0,
    ) { _, value -> value.bitmap.allocationByteCount.coerceAtLeast(1).toLong() }

    private val queue = KatexRenderQueue<KatexRenderResult>(
        timeoutMs = KatexRenderPolicy.RENDER_TIMEOUT_MS,
        lookup = ::cached,
        store = { key, result -> synchronized(cache) { cache[key] = result } },
        log = { Log.w(TAG, it) },
    )

    private fun cached(key: String): KatexRenderResult? = synchronized(cache) { cache[key] }

    /** The cached result of a [render] with these arguments, without waiting. */
    fun peek(latex: String, displayMode: Boolean, isDark: Boolean, fontSizePx: Int = KatexRenderPolicy.DEFAULT_FONT_SIZE_PX): KatexRenderResult? =
        cached(KatexRenderPolicy.cacheKey(latex, displayMode, isDark, fontSizePx))

    /** Drops every cached formula; safe at any time (see the class note on recycling). */
    fun evictAll() {
        val released = synchronized(cache) { cache.total.also { cache.clear() } }
        Log.i(TAG, "evictAll: released ~${released / 1024}KB of cached formula bitmaps")
    }

    /** Destroys the WebView too, under severe memory pressure, after any render in flight; the next render rebuilds it. */
    fun releaseWebView() {
        releases.launch { queue.release() }
    }

    /** Renders [latex], or null on error or timeout (callers then show the source). */
    suspend fun render(
        context: Context,
        latex: String,
        displayMode: Boolean,
        isDark: Boolean,
        fontSizePx: Int = KatexRenderPolicy.DEFAULT_FONT_SIZE_PX,
    ): KatexRenderResult? {
        val key = KatexRenderPolicy.cacheKey(latex, displayMode, isDark, fontSizePx)
        cached(key)?.let { return it }
        val app = context.applicationContext
        return queue.render(key, KatexRenderPolicy.renderCall(latex, displayMode, fontSizePx, isDark)) {
            onMainAwait { OffscreenPage(WebView(app)) }
        }
    }

    /** One WebView and everything tied to it, so a released page's late events touch nothing current. */
    private class OffscreenPage(private val view: WebView) : KatexRenderQueue.Page<KatexRenderResult> {
        private val loaded = CompletableDeferred<Unit>()

        @Volatile private var listener: ((Int, Int, String) -> Unit)? = null

        init {
            configure()
        }

        @SuppressLint("SetJavaScriptEnabled")
        private fun configure() {
            val size = View.MeasureSpec.makeMeasureSpec(KatexRenderPolicy.LAYOUT_PIXELS, View.MeasureSpec.EXACTLY)
            view.apply {
                // KaTeX needs a real frame to measure in; the snapshot is cropped afterwards.
                measure(size, size)
                layout(0, 0, KatexRenderPolicy.LAYOUT_PIXELS, KatexRenderPolicy.LAYOUT_PIXELS)
                // Software layer: a hardware-accelerated WebView drawn into a software canvas returns stale
                // pixels (the previous formula) instead of the current one.
                setLayerType(View.LAYER_TYPE_SOFTWARE, null)
                with(settings) {
                    // The formula size already comes from KatexRenderPolicy.cssFontPx; page text zoom would
                    // apply the system font scale a second time.
                    textZoom = 100
                    cacheMode = WebSettings.LOAD_NO_CACHE
                    allowFileAccess = true
                    javaScriptEnabled = true
                }
                setBackgroundColor(Color.TRANSPARENT)
                addJavascriptInterface(Bridge { w, h, err -> listener?.invoke(w, h, err) }, "AndroidBridge")
                webViewClient = object : WebViewClient() {
                    override fun onPageFinished(finished: WebView?, url: String?) {
                        if (finished === view) loaded.complete(Unit)
                    }
                }
                loadUrl(PAGE)
            }
        }

        override suspend fun awaitReady() = loaded.await()

        override suspend fun evaluate(call: String, onReply: (Int, Int, String) -> Unit) {
            listener = onReply
            onMainAwait { view.evaluateJavascript(call, null) }
        }

        override fun stopListening() {
            listener = null
        }

        override suspend fun capture(widthCss: Int, heightCss: Int): KatexRenderResult? =
            onMainAwait { snapshot(view, widthCss, heightCss) }

        override suspend fun close() {
            onMainAwait { view.destroy() }
            Log.i(TAG, "offscreen KaTeX WebView destroyed")
        }
    }

    /**
     * Draws the page into a bitmap of the formula's size. The WebView is not resized first (that would
     * reflow the formula and shift or clip its first glyph); canvas clipping crops instead. Oversized
     * formulas are scaled down whole ([KatexRenderPolicy.snapshot]).
     */
    private fun snapshot(view: WebView, widthCss: Int, heightCss: Int): KatexRenderResult? = try {
        val plan = KatexRenderPolicy.snapshot(widthCss, heightCss, view.context.resources.displayMetrics.density)
        if (plan.scale < 1f) {
            val savedKb = (plan.rawWidth.toLong() * plan.rawHeight - plan.width.toLong() * plan.height) * 4 / 1024
            Log.i(TAG, "snapshot clamped ${plan.rawWidth}x${plan.rawHeight} -> ${plan.width}x${plan.height} (scale=${plan.scale}) saved=${savedKb}KB")
        }
        val bitmap = Bitmap.createBitmap(plan.width, plan.height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        if (plan.scale < 1f) canvas.scale(plan.scale, plan.scale)
        view.draw(canvas)
        KatexRenderResult(bitmap, IntSize(widthCss, heightCss))
    } catch (e: Throwable) {
        Log.w(TAG, "snapshot failed: ${e.message}")
        null
    }

    /** Runs [block] on main and hands back its result or failure. */
    private suspend fun <T> onMainAwait(block: () -> T): T {
        if (Looper.myLooper() == Looper.getMainLooper()) return block()
        val result = CompletableDeferred<T>()
        mainHandler.post { runCatching(block).fold(result::complete, result::completeExceptionally) }
        return result.await()
    }

    /** The page's only way back; called on the WebView's bridge thread. */
    private class Bridge(private val onResult: (Int, Int, String) -> Unit) {
        @JavascriptInterface
        fun onRendered(width: Int, height: Int, error: String?) = onResult(width, height, error.orEmpty())
    }
}
