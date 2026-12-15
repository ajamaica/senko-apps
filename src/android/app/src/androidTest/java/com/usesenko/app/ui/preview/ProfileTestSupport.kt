package com.usesenko.app.ui.preview

import android.os.Bundle
import android.util.Log
import androidx.test.platform.app.InstrumentationRegistry
import androidx.webkit.WebViewCompat
import org.junit.Assume.assumeTrue

/**
 * For the tests that need WebView profiles: a device without them skips those tests, and says so loudly (logcat and
 * the instrumentation's status output, with the WebView version), since `am instrument` counts a skip as "OK".
 */
internal object ProfileTestSupport {
    private const val TAG = "SenkoProfileTests"
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()

    /** The installed WebView's package version, or "unknown". */
    fun webViewVersion(): String = runCatching {
        WebViewCompat.getCurrentWebViewPackage(instrumentation.targetContext)?.versionName
    }.getOrNull() ?: "unknown"

    /** This process's profile answer, asked on the main thread. */
    fun support(): ProfileSupport {
        var answer = ProfileSupport.UNKNOWN
        instrumentation.runOnMainSync { answer = RecordProfiles.support() }
        return answer
    }

    /** One line in logcat and in the instrumentation's status output (`am instrument -r` shows it). */
    fun report(line: String) {
        Log.w(TAG, line)
        runCatching { instrumentation.sendStatus(2, Bundle().apply { putString("stream", "$line\n"); putString(TAG, line) }) }
    }

    /** Skips the calling test, loudly, unless this WebView has profiles. */
    fun requireProfiles(test: String) {
        val support = support()
        if (support != ProfileSupport.SUPPORTED) {
            report("SKIPPED: no multi-profile support ($test; support=$support webview=${webViewVersion()})")
        }
        assumeTrue("no multi-profile support (webview ${webViewVersion()})", support == ProfileSupport.SUPPORTED)
    }
}
