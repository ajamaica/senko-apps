package com.usesenko.app.browser

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.browser.customtabs.CustomTabsIntent
import com.usesenko.app.logging.AppLogger
import java.net.URI

/** Sends Google sign-in navigation to the system browser's authentication surface. */
object GoogleAuthRouter {
    private val externalHosts = listOf("accounts.google.com", "myaccount.google.com", "accounts.youtube.com", "signin.google.com", "oauth2.googleapis.com")

    fun shouldRouteExternally(url: String?): Boolean {
        if (url == null) return false
        return try {
            val host = URI(url).host ?: return false
            externalHosts.any { host.equals(it, ignoreCase = true) || host.endsWith(".$it", ignoreCase = true) }
        } catch (_: Exception) { false }
    }

    fun openInCustomTab(context: Context, url: String) {
        try {
            CustomTabsIntent.Builder().setShowTitle(true).setUrlBarHidingEnabled(false).build().launchUrl(context, Uri.parse(url))
            AppLogger.info("GoogleAuthRouter", "opened in Custom Tab: ${com.usesenko.app.util.SecretRedaction.address(url)}")
        } catch (error: Exception) {
            AppLogger.warning("GoogleAuthRouter", "Custom Tab launch failed, falling back to ACTION_VIEW: ${error.message}")
            try {
                context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            } catch (_: Exception) { /* A device without a URL handler has no further fallback. */ }
        }
    }
}
