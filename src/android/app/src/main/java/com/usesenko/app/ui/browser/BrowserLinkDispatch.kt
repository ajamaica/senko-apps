package com.usesenko.app.ui.browser

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.Toast
import com.usesenko.app.R
import com.usesenko.app.logging.AppLogger
import java.util.Locale

/** Keeps deliberate app-link taps separate from unattended browser navigation. */
object BrowserExternalSchemeHandler {
    enum class Origin { USER_INITIATED, AGENT_BACKGROUND }
    internal enum class Route { LOAD_IN_WEBVIEW, PARSE_URI, VIEW_INTENT, BLOCK }

    private val webSchemes = setOf("http", "https", "about", "file")
    private val backgroundSchemes = setOf(
        "tel", "mailto", "sms", "smsto", "mms", "mmsto", "geo", "market", "weixin", "whatsapp", "tg"
    )

    internal fun route(scheme: String?, origin: Origin): Route {
        val normalized = scheme?.lowercase(Locale.ROOT)
        return when {
            normalized == null || normalized in webSchemes -> Route.LOAD_IN_WEBVIEW
            normalized == "intent" || normalized == "android-app" -> Route.PARSE_URI
            origin == Origin.USER_INITIATED || normalized in backgroundSchemes -> Route.VIEW_INTENT
            else -> Route.BLOCK
        }
    }

    fun shouldHandleExternally(url: String?): Boolean =
        url != null && route(Uri.parse(url).scheme, Origin.USER_INITIATED) != Route.LOAD_IN_WEBVIEW

    fun handle(context: Context, url: String?, origin: Origin = Origin.USER_INITIATED, fromWebPage: Boolean = false): Boolean =
        handle(context, url?.let(Uri::parse), origin, fromWebPage)

    /**
     * [fromWebPage]: the link comes from a page in one of the app's web views (the preview, a local page, the agent's
     * browser). Such a link never opens the app itself, whatever conversation opened the page: no `senko:` link, and no
     * `intent:`/`android-app:` or other link that resolves to one of the app's own activities (its fallback URL
     * included). It is consumed and nothing opens. Other apps' links behave as before.
     */
    fun handle(context: Context, uri: Uri?, origin: Origin = Origin.USER_INITIATED, fromWebPage: Boolean = false): Boolean {
        if (uri == null) return false
        if (fromWebPage && opensOwnApp(context, uri)) {
            AppLogger.warning("Browser", "Refused a web page's link into the app itself")
            return true
        }
        when (route(uri.scheme, origin)) {
            Route.LOAD_IN_WEBVIEW -> return false
            Route.BLOCK -> {
                val scheme = uri.scheme.orEmpty().lowercase(Locale.ROOT)
                // style: exception (System alerts, menus and lists: a toast with no screen; this one context-only dispatcher also serves the agent's background browser and web view clients, which run with no screen, so every caller gets the same toast)
                Toast.makeText(context, context.getString(R.string.external_link_blocked, scheme), Toast.LENGTH_SHORT).show()
                AppLogger.warning("Browser", "Blocked background external-link scheme: $scheme")
            }
            Route.VIEW_INTENT -> openView(context, uri)
            Route.PARSE_URI -> openEncodedIntent(context, uri.toString())
        }
        // Consuming a failed external dispatch prevents WebView from loading it.
        return true
    }

    /** Whether [uri] would open one of the app's own activities. */
    fun opensOwnApp(context: Context, uri: Uri): Boolean {
        val own = context.packageName
        val scheme = uri.scheme?.lowercase(Locale.ROOT) ?: return false
        if (scheme in webSchemes) return false
        if (scheme == "senko") return true
        val intent = if (scheme == "intent" || scheme == "android-app") {
            val parsed = try {
                Intent.parseUri(uri.toString(), Intent.URI_INTENT_SCHEME or Intent.URI_ANDROID_APP_SCHEME)
            } catch (_: Exception) {
                return false // Malformed: nothing opens it anyway.
            }
            if (parsed.`package` == own || parsed.component?.packageName == own) return true
            if (parsed.data?.scheme.equals("senko", ignoreCase = true)) return true
            parsed.getStringExtra("browser_fallback_url")?.let { fallback ->
                if (opensOwnApp(context, Uri.parse(fallback))) return true
            }
            parsed.apply { addCategory(Intent.CATEGORY_BROWSABLE); selector = null }
        } else {
            // A content: link is matched by the type its provider gives, as startActivity does.
            viewIntent(uri).also { view -> view.resolveTypeIfNeeded(context.contentResolver)?.let { view.setDataAndType(uri, it) } }
        }
        return runCatching {
            context.packageManager.queryIntentActivities(intent, 0).any { it.activityInfo?.packageName == own }
        }.getOrDefault(true)
    }

    private fun openView(context: Context, uri: Uri) {
        try {
            context.startActivity(viewIntent(uri))
        } catch (missing: ActivityNotFoundException) {
            warn(missing)
            noHandler(context)
        } catch (failure: Exception) {
            warn(failure)
        }
    }

    private fun openEncodedIntent(context: Context, address: String) {
        val intent = try {
            Intent.parseUri(address, Intent.URI_INTENT_SCHEME or Intent.URI_ANDROID_APP_SCHEME).apply {
                addCategory(Intent.CATEGORY_BROWSABLE)
                selector = null
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        } catch (malformed: Exception) {
            warn(malformed)
            return
        }
        try {
            context.startActivity(intent)
            return
        } catch (failure: Exception) {
            warn(failure)
        }
        val fallback = intent.getStringExtra("browser_fallback_url")
        if (!fallback.isNullOrBlank()) {
            try {
                context.startActivity(viewIntent(Uri.parse(fallback)))
                return
            } catch (failure: Exception) {
                warn(failure)
            }
        }
        noHandler(context)
    }

    private fun viewIntent(uri: Uri) = Intent(Intent.ACTION_VIEW, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

    private fun noHandler(context: Context) {
        // style: exception (System alerts, menus and lists: a toast with no screen; this one context-only dispatcher also serves the agent's background browser and web view clients, which run with no screen, so every caller gets the same toast)
        Toast.makeText(context, R.string.external_link_no_app, Toast.LENGTH_SHORT).show()
    }

    private fun warn(failure: Exception) {
        AppLogger.warning("Browser", "External-link dispatch failed: ${failure.message}")
    }
}
