package com.usesenko.app.ui.preview

import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Always runs and never fails: reports, in the run's status output and logcat, whether this device's WebView has
 * profiles and which WebView it is, so every run shows which path (profiles, or the no-profile fallback) the other
 * tests exercised.
 */
@RunWith(AndroidJUnit4::class)
class WebViewProfileSupportReportTest {
    @Test fun reportProfileSupport() {
        val support = runCatching { ProfileTestSupport.support() }.getOrNull()
        ProfileTestSupport.report("supported=${support == ProfileSupport.SUPPORTED} support=$support webview=${ProfileTestSupport.webViewVersion()}")
    }
}
