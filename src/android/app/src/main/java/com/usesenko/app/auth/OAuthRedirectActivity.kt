package com.usesenko.app.auth

import android.app.Activity
import android.net.Uri
import android.os.Bundle
import com.usesenko.app.logging.AppLogger
import java.net.HttpURLConnection
import java.net.Proxy
import java.net.URL
import kotlin.concurrent.thread

private const val TAG = "OAuthRedirect"
private const val DEFAULT_PORT = 54545
private const val TIMEOUT_MS = 5_000

/** Mirrors this Activity's manifest filters. A port with no filter never reaches a browser here. */
private val CALLBACK_PATHS = mapOf(
    54545 to "/callback",
    1455 to "/auth/callback",
    8085 to "/oauth2callback",
    3000 to "/callback",
    3001 to "/callback",
    3002 to "/callback",
)

/** Where to forward an OAuth redirect, or null when it is not one Senko asked for. */
internal fun oauthForwardUrl(uri: Uri): String? =
    oauthForwardUrl(uri.scheme, uri.host, uri.port, uri.encodedPath, uri.encodedQuery)

/** Parts stay percent-encoded: decoding here would corrupt a code holding `%2B` or `%26`. */
internal fun oauthForwardUrl(scheme: String?, host: String?, port: Int, path: String?, query: String?): String? {
    if (scheme != "http" || host != "localhost" || query == null) return null
    val target = if (port == -1) DEFAULT_PORT else port
    if (CALLBACK_PATHS[target] != path) return null
    if (query.split('&').none { it.substringBefore('=') == "code" }) return null
    return "http://127.0.0.1:$target$path?$query"
}

/**
 * Stops the browser showing a chooser for localhost redirects, and passes the redirect to the
 * [OAuthCallbackServer] already listening on loopback. Exported, so any app can send it anything.
 * Never log the query: it holds the authorization code and state.
 */
class OAuthRedirectActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val redirect = intent?.data
        val label = "port ${redirect?.port} path ${redirect?.encodedPath}"
        val target = redirect?.let(::oauthForwardUrl)
        if (target == null) {
            AppLogger.warning(TAG, "ignored redirect, $label")
        } else {
            thread(name = TAG) { forward(target, label) }
        }
        finish()
    }
}

internal fun forward(target: String, label: String) {
    try {
        // The loopback server must get this directly, never a configured proxy.
        val connection = URL(target).openConnection(Proxy.NO_PROXY) as HttpURLConnection
        try {
            connection.requestMethod = "GET"
            connection.connectTimeout = TIMEOUT_MS
            connection.readTimeout = TIMEOUT_MS
            AppLogger.info(TAG, "forwarded $label: HTTP ${connection.responseCode}")
        } finally {
            connection.disconnect()
        }
    } catch (error: Exception) {
        // The type only: exception messages can carry the URL.
        AppLogger.warning(TAG, "forwarding $label failed: ${error.javaClass.simpleName}")
    }
}
