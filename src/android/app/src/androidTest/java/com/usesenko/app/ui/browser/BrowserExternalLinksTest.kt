package com.usesenko.app.ui.browser

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** Observes the real dispatch boundary; no intent is allowed to leave this fixture. */
class BrowserExternalLinksTest {
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val arguments get() = InstrumentationRegistry.getArguments()
    @Before fun isolatedPackage() {
        val isolated = instrumentation.targetContext.packageName == "com.usesenko.app.browserchecks"
        if (arguments.getString("browserSettingsIsolated") == "true") assertTrue(isolated)
        else org.junit.Assume.assumeTrue(isolated)
    }
    private fun observe(name: String, fields: Map<String, Any>) {
        val actual = JSONObject(fields)
        android.util.Log.i("SenkoExternalLinksCheck", "$name|$actual")
        if (arguments.getString("browserExternalRecord") == "true") return
        val expected = instrumentation.context.assets.open("browser-external-links.json").bufferedReader().use {
            JSONObject(it.readText()).getJSONObject(name)
        }
        assertEquals(name, expected.toString(), actual.toString())
    }
    @Test fun routeAndDetectionMatrix() {
        val schemes = listOf(null, "", "http", "https", "about", "file", "data", "blob", "javascript", "senko", "content",
            "intent", "android-app", "tel", "mailto", "sms", "smsto", "mms", "mmsto", "geo", "market", "weixin", "wechat",
            "whatsapp", "alipay", "alipays", "taobao", "androidamap", "imeituan", "ctrip", "qqmusic", "orpheus", "dianping",
            "snssdk141", "weibo", "toutiao", "ftp", "ftps", "rtsp", "spotify", "vnd.youtube", "tg", "skype", "sip", "sips",
            "someapplaunchedtomorrow", "HTTPS", "Intent", "TEL", "AndroidAmap", " https ")
        for ((index, scheme) in schemes.withIndex()) {
            observe("route-$index", mapOf("scheme" to (scheme ?: "<null>"),
                "user" to BrowserExternalSchemeHandler.route(scheme, BrowserExternalSchemeHandler.Origin.USER_INITIATED).name,
                "agent" to BrowserExternalSchemeHandler.route(scheme, BrowserExternalSchemeHandler.Origin.AGENT_BACKGROUND).name))
        }
        val urls = listOf(null, "", "  ", "relative/path", "https://fixture.invalid/page", "HTTPS://fixture.invalid/page",
            "about:blank", "file:///fixture.html", "data:text/plain,Fixture", "blob:https://fixture.invalid/id", "javascript:void(0)",
            "senko://browser/fixture", "content://fixture/path", "tel:12345", "mailto:fixture@example.invalid", "androidamap://route",
            "intent://fixture#Intent;scheme=fixtureapp;end", "android-app://fixture.app/https/fixture.invalid", " https://fixture.invalid ", "not a url:fixture")
        for ((index, url) in urls.withIndex()) observe("detect-$index", mapOf("url" to (url ?: "<null>"), "external" to BrowserExternalSchemeHandler.shouldHandleExternally(url)))
    }
    private class DispatchCapture(base: Context, private val failure: String) : ContextWrapper(base) {
        val intents = mutableListOf<Intent>()
        override fun getApplicationContext(): Context = this
        override fun startActivity(intent: Intent) = capture(intent)
        override fun startActivity(intent: Intent, options: Bundle?) = capture(intent)
        private fun capture(intent: Intent) {
            intents.add(Intent(intent))
            when {
                failure == "always" || failure == "first" && intents.size == 1 -> throw ActivityNotFoundException("Fixture no handler")
                failure == "security" -> throw SecurityException("Fixture denied")
            }
        }
    }
    private fun intentFields(intent: Intent): Map<String, Any> = mapOf(
        "action" to (intent.action ?: "<null>"), "data" to (intent.dataString ?: "<null>"), "flags" to intent.flags,
        "package" to (intent.`package` ?: "<null>"), "component" to (intent.component?.flattenToString() ?: "<null>"),
        "categories" to intent.categories.orEmpty().sorted().joinToString("|"),
        "selector" to (intent.selector?.toUri(0) ?: "<null>"),
        "extras" to intent.extras?.keySet().orEmpty().sorted().joinToString("|") { "$it=${intent.extras?.get(it)}" }
    )
    @Test fun nativeDispatchAndFallbacks() {
        val urls = linkedMapOf<String, String?>(
            "null" to null, "empty" to "", "space" to "  ", "relative" to "fixture/path", "https" to "https://fixture.invalid/page",
            "tel" to "tel:12345", "mailto" to "mailto:fixture@example.invalid", "unknown" to "fixtureapp://thing/one",
            "data" to "data:text/plain,Fixture", "javascript" to "javascript:void(0)", "senko" to "senko://fixture/path",
            "intent" to "intent://thing/one#Intent;scheme=fixtureapp;package=fixture.app;end",
            "fallback" to "intent://thing/one#Intent;scheme=fixtureapp;package=fixture.app;S.browser_fallback_url=https%3A%2F%2Ffixture.invalid%2Ffallback;end",
            "fallback-non-web" to "intent://thing/one#Intent;scheme=fixtureapp;S.browser_fallback_url=tel%3A12345;end",
            "component" to "intent://thing#Intent;scheme=fixtureapp;component=fixture.app/.Hidden;launchFlags=0x10000001;S.fixture=hello;end",
            "selector" to "intent://thing#Intent;scheme=fixtureapp;SEL;action=fixture.ACTION;package=fixture.selector;end",
            "android-app" to "android-app://fixture.app/https/fixture.invalid/page",
            "malformed" to "intent://thing#Intent;scheme=fixtureapp;launchFlags=not-a-number;end",
            "leading-web" to " https://fixture.invalid ", "trailing-tel" to "tel:12345 ",
            "uppercase-intent" to "INTENT://thing#Intent;scheme=fixtureapp;end",
            "bare-intent" to "intent:fixture", "unterminated-intent" to "intent://thing#Intent;scheme=fixtureapp",
            "empty-fallback" to "intent://thing#Intent;scheme=fixtureapp;S.browser_fallback_url=;end",
            "space-fallback" to "intent://thing#Intent;scheme=fixtureapp;S.browser_fallback_url=%20%20;end"
        )
        for ((label, url) in urls) for (origin in BrowserExternalSchemeHandler.Origin.entries) {
            val context = DispatchCapture(instrumentation.targetContext, "none")
            var result = false
            var thrown = "<none>"
            instrumentation.runOnMainSync {
                try { result = BrowserExternalSchemeHandler.handle(context, url, origin) }
                catch (error: Exception) { thrown = error.javaClass.simpleName }
            }
            observe("handle-$label-${origin.name}", mapOf("result" to result, "thrown" to thrown,
                "intents" to context.intents.map(::intentFields)))
        }
        for (failure in listOf("first", "always", "security")) for (label in listOf("tel", "intent", "fallback", "fallback-non-web", "empty-fallback", "space-fallback")) {
            val context = DispatchCapture(instrumentation.targetContext, failure)
            var result = false
            var thrown = "<none>"
            instrumentation.runOnMainSync {
                try { result = BrowserExternalSchemeHandler.handle(context, urls.getValue(label)) }
                catch (error: Exception) { thrown = error.javaClass.simpleName }
            }
            observe("failure-$label-$failure", mapOf("result" to result, "thrown" to thrown,
                "intents" to context.intents.map(::intentFields)))
        }
    }
    @Test fun nativeToastFeedback() {
        androidx.test.core.app.ActivityScenario.launch(androidx.activity.ComponentActivity::class.java).use { scenario ->
            lateinit var activity: androidx.activity.ComponentActivity
            scenario.onActivity { activity = it }
            // Keep the immutable English capture independent of device/app locale.
            // The optional base locale exercises this without changing shared settings.
            val localeBase = arguments.getString("browserExternalBaseLocale")?.let { languageTag ->
                activity.createConfigurationContext(android.content.res.Configuration(activity.resources.configuration).apply {
                    setLocales(android.os.LocaleList.forLanguageTags(languageTag))
                })
            } ?: activity
            val english = localeBase.createConfigurationContext(android.content.res.Configuration(localeBase.resources.configuration).apply {
                setLocales(android.os.LocaleList.forLanguageTags("en-US"))
            })
            val notices = java.util.concurrent.CopyOnWriteArrayList<String>()
            val previousFlags = instrumentation.uiAutomation.serviceInfo.flags
            instrumentation.uiAutomation.serviceInfo = instrumentation.uiAutomation.serviceInfo.apply {
                flags = flags or android.accessibilityservice.AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS
            }
            instrumentation.uiAutomation.setOnAccessibilityEventListener { event ->
                if (event.eventType == android.view.accessibility.AccessibilityEvent.TYPE_NOTIFICATION_STATE_CHANGED) notices.addAll(event.text.map { it.toString() })
            }
            try {
                val cases = listOf(
                    Triple("blocked", "FixtureApp://route", BrowserExternalSchemeHandler.Origin.AGENT_BACKGROUND),
                    Triple("no-handler", "tel:12345", BrowserExternalSchemeHandler.Origin.USER_INITIATED),
                    Triple("malformed", "intent://thing#Intent;scheme=fixtureapp;launchFlags=not-a-number;end", BrowserExternalSchemeHandler.Origin.USER_INITIATED),
                    Triple("security", "tel:12345", BrowserExternalSchemeHandler.Origin.USER_INITIATED),
                    Triple("intent-no-handler", "intent://thing#Intent;scheme=fixtureapp;end", BrowserExternalSchemeHandler.Origin.USER_INITIATED),
                    Triple("intent-security", "intent://thing#Intent;scheme=fixtureapp;end", BrowserExternalSchemeHandler.Origin.USER_INITIATED),
                    Triple("fallback-exhausted", "intent://thing#Intent;scheme=fixtureapp;S.browser_fallback_url=https%3A%2F%2Ffixture.invalid;end", BrowserExternalSchemeHandler.Origin.USER_INITIATED),
                    Triple("fallback-success", "intent://thing#Intent;scheme=fixtureapp;S.browser_fallback_url=https%3A%2F%2Ffixture.invalid;end", BrowserExternalSchemeHandler.Origin.USER_INITIATED)
                )
                for ((name, url, origin) in cases) {
                    Thread.sleep(3_000)
                    notices.clear()
                    val context = DispatchCapture(english, when {
                        name.endsWith("security") -> "security"
                        name == "fallback-success" -> "first"
                        else -> "always"
                    })
                    instrumentation.runOnMainSync { BrowserExternalSchemeHandler.handle(context, url, origin) }
                    Thread.sleep(500)
                    fun texts(node: android.view.accessibility.AccessibilityNodeInfo): List<String> =
                        listOfNotNull(node.text?.toString()) + (0 until node.childCount).flatMap { node.getChild(it)?.let(::texts).orEmpty() }
                    val labels = instrumentation.uiAutomation.windows.flatMap { it.root?.let(::texts).orEmpty() }
                    android.util.Log.i("SenkoExternalLinksNative", JSONObject(mapOf("case" to name, "events" to notices.toList(), "labels" to labels)).toString())
                    val appName = activity.applicationInfo.loadLabel(activity.packageManager).toString()
                    observe("toast-$name", mapOf("messages" to notices.filterNot { it == appName }.distinct().sorted().joinToString("|")))
                    if (arguments.getString("browserExternalCapture") != "true") continue
                    val bitmap = requireNotNull(instrumentation.uiAutomation.takeScreenshot())
                    val bytes = java.io.ByteArrayOutputStream().also { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
                    bitmap.recycle()
                    val chunks = android.util.Base64.encodeToString(bytes, android.util.Base64.NO_WRAP).chunked(2000)
                    chunks.forEachIndexed { index, data -> android.util.Log.i("SenkoWebPreviewPNG", "external-toast-$name|$index|$data"); Thread.sleep(3) }
                    val hash = java.security.MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
                    android.util.Log.i("SenkoWebPreviewPNG", "external-toast-$name|END|${chunks.size}|$hash")
                }
            } finally {
                instrumentation.uiAutomation.setOnAccessibilityEventListener(null)
                instrumentation.uiAutomation.serviceInfo = instrumentation.uiAutomation.serviceInfo.apply { flags = previousFlags }
            }
        }
    }

    @Test fun uriAndDefaultOverloads() {
        for ((index, url) in listOf(null, "https://fixture.invalid", "tel:12345", "fixtureapp://route").withIndex()) {
            val context = DispatchCapture(instrumentation.targetContext, "none")
            var result = false
            instrumentation.runOnMainSync { result = BrowserExternalSchemeHandler.handle(context, url?.let(Uri::parse)) }
            observe("uri-$index", mapOf("result" to result, "intents" to context.intents.map(::intentFields)))
        }
    }
}
