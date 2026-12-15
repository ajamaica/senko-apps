package com.usesenko.app.sandbox.offload

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import java.net.URISyntaxException
import org.json.JSONObject

class OpenOffloadHandler(private val context: Context) : NativeOffloadHandler {
    companion object {
        private val help = """
            android-open - open a URL or URI with the app the system assigns to it.

            Usage:
              android-open <url> [options]
              android-open --help

            Options:
              -q, --quiet   On failure print only the error code
              --compact     Accepted; the error JSON is already on one line
              -h, --help    Show this help

            Output:
              On success one plain-text line: Opened: <url>

            Schemes:
              https://   a web page, in the browser
              tel:       a phone number, in the dialer
              mailto:    a new message, in the mail app
              geo:       a place, in the maps app
              market:    an app's page, in the app store
              intent:    an Android intent URI
              Any other scheme works too when an installed app handles it.

            On Huawei devices without the Play Store a market: link falls back to AppGallery.

            Errors:
              Printed as JSON: {"error": "no_handler", "message": "...", "url": "..."}
        """.trimIndent() + "\n"
    }

    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        val args = OffloadArgs(request.argv.drop(1))
        if (args.hasFlag("help", "h")) return NativeOffloadResult(0, help)
        val url = args.positional.firstOrNull()
        if (url.isNullOrBlank()) return NativeOffloadResult(2, "android-open: missing <url>\n$help")
        // An address split by the shell is refused, not opened cut short.
        args.positional.getOrNull(1)?.let { extra ->
            return NativeOffloadResult(2, "android-open: unexpected operand '$extra': give one <url>, quoted if it has spaces\n$help")
        }
        return open(url, args)
    }

    private fun open(url: String, args: OffloadArgs): NativeOffloadResult {
        var destination = url
        while (true) {
            try {
                val intent = if (destination.startsWith("intent:") || destination.startsWith("android-app:")) {
                    try {
                        Intent.parseUri(destination, Intent.URI_INTENT_SCHEME or Intent.URI_ANDROID_APP_SCHEME)
                    } catch (malformed: URISyntaxException) {
                        return error(2, "bad_intent_uri", "Malformed intent: URI: ${malformed.message}", destination, args)
                    }
                } else {
                    Intent(Intent.ACTION_VIEW, Uri.parse(destination))
                }
                intent.selector = null
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                intent.resolveActivity(context.packageManager)
                context.startActivity(intent)
                return NativeOffloadResult(0, "Opened: $destination\n")
            } catch (missing: ActivityNotFoundException) {
                val retry = appGalleryDestination(destination)
                if (retry != null) {
                    destination = retry
                    continue
                }
                val description = when (Uri.parse(destination).scheme) {
                    "http", "https" -> "no browser installed"
                    "tel" -> "no phone/dialer app installed"
                    "mailto" -> "no email app installed"
                    "geo" -> "no maps app installed"
                    "market" -> "no app store installed"
                    "sms" -> "no SMS app installed"
                    else -> "no app can handle this URI scheme"
                }
                return error(1, "no_handler", "Cannot open '$destination': $description. Ask the user to install a compatible app.",
                    destination, args, missing.message ?: "ActivityNotFoundException")
            } catch (denied: SecurityException) {
                return error(1, "open_denied", "The system refused to open this URL: ${denied.message}", destination, args)
            } catch (failure: Throwable) {
                return error(1, "open_failed", failure.message ?: "Failed to open URL.", destination, args)
            }
        }
    }

    private fun appGalleryDestination(url: String): String? {
        if (!url.startsWith("market://")) return null
        val maker = Build.MANUFACTURER
        if (!maker.equals("huawei", ignoreCase = true) && !maker.equals("honor", ignoreCase = true)) return null
        val identifier = Uri.parse(url).getQueryParameter("id") ?: url.substringBefore('&')
        if (identifier.isBlank()) return null
        return Uri.Builder().scheme("https").authority("appgallery.huawei.com")
            .appendPath("app").appendPath(identifier).build().toString()
    }

    private fun error(
        exit: Int,
        code: String,
        message: String,
        url: String,
        args: OffloadArgs,
        detail: String? = null,
    ): NativeOffloadResult {
        val body = JSONObject().put("error", code).put("message", message).put("url", url)
        if (detail != null) body.put("detail", detail)
        return NativeOffloadResult(exit, OffloadOutput.formatBody(body.toString(), args) + "\n")
    }
}
