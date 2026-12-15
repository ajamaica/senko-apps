package com.usesenko.app.ui.preview

import android.net.Uri
import android.util.Base64
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import com.usesenko.app.ui.browser.BrowserWebView
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * A page in a chat's workspace, as the guest could write it, cannot read a file outside its folder
 * (fetch, XHR, iframe, img of a `file://` path to a made-up file in the app's files folder, or a
 * link in its own folder), while its relative styles, script and image load.
 */
class ChatPreviewFileAccessTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()

    private fun js(holder: WebViewHolder, script: String): String {
        val done = CountDownLatch(1)
        var value = ""
        ui.runOnIdle { holder.webView.evaluateJavascript(script) { value = it; done.countDown() } }
        assertTrue("JavaScript callback", done.await(10, TimeUnit.SECONDS))
        return value
    }

    private val pixel = Base64.decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=", Base64.DEFAULT)

    @Test fun aWorkspacePageReadsOnlyItsOwnFolder() {
        val files = ui.activity.filesDir
        val session = "file-access-" + UUID.randomUUID().toString().replace("-", "")
        val sessionRoot = File(files, "senko-sessions/$session")
        val site = File(sessionRoot, "workspace/site").apply { mkdirs() }
        val secret = File(files, "made-up-secret-${UUID.randomUUID()}.txt").apply { writeText("made-up-secret-text") }
        val secretImage = File(files, "made-up-secret-${UUID.randomUUID()}.png").apply { writeBytes(pixel) }
        File(site, "style.css").writeText("body{color:rgb(1, 2, 3)}")
        File(site, "app.js").writeText("window.assetScript='ok'")
        File(site, "dot.png").writeBytes(pixel)
        java.nio.file.Files.createSymbolicLink(File(site, "link.txt").toPath(), secret.toPath())
        val target = "file://" + secret.absolutePath
        val page = File(site, "index.html").apply {
            writeText("""<html><head><link rel="stylesheet" href="style.css"><script src="app.js"></script></head><body>
                <img id="own" src="dot.png" onload="window.own='loaded'" onerror="window.own='refused'">
                <img id="other" src="file://${secretImage.absolutePath}" onload="window.other='loaded'" onerror="window.other='refused'">
                <iframe id="frame" src="$target" onload="try{window.frame=document.getElementById('frame').contentDocument.body.innerText}catch(e){window.frame='refused'}"></iframe>
                <script>
                  fetch('$target').then(r=>r.text()).then(t=>window.fetched=t).catch(()=>window.fetched='refused');
                  fetch('link.txt').then(r=>r.ok?r.text():'refused').then(t=>window.linked=t).catch(()=>window.linked='refused');
                  fetch('../../../../../${secret.name}').then(r=>r.ok?r.text():'refused').then(t=>window.climbed=t).catch(()=>window.climbed='refused');
                  try{var x=new XMLHttpRequest();x.open('GET','$target');x.onload=function(){window.xhr=x.responseText};x.onerror=function(){window.xhr='refused'};x.send()}catch(e){window.xhr='refused'}
                </script></body></html>""")
        }
        lateinit var holder: WebViewHolder
        ui.runOnIdle { holder = WebViewHolder(ui.activity.applicationContext, Uri.fromFile(page).toString(), session) }
        try {
            ui.setContent { BrowserWebView(holder.webView, Modifier.fillMaxSize()) }
            ui.runOnIdle { holder.startIfNeeded() }
            // A refused frame may never fire its load event; every other probe answers.
            val probes = listOf("own", "other", "fetched", "linked", "climbed", "xhr")
            ui.waitUntil(20_000) { probes.all { js(holder, "window.$it===undefined") == "false" } }
            Thread.sleep(1_000)
            assertEquals("\"ok\"", js(holder, "window.assetScript"))
            assertEquals("\"rgb(1, 2, 3)\"", js(holder, "getComputedStyle(document.body).color"))
            assertEquals("\"loaded\"", js(holder, "window.own"))
            assertEquals("\"refused\"", js(holder, "window.other"))
            for (probe in listOf("frame", "fetched", "linked", "climbed", "xhr")) {
                val value = js(holder, "String(window.$probe)")
                assertFalse("$probe read the file: $value", value.contains("made-up-secret-text"))
            }
            assertTrue(holder.currentUrl, holder.currentUrl.startsWith("file:"))
            assertFalse(js(holder, "location.href"), js(holder, "location.href").contains("file:"))
        } finally {
            ui.runOnIdle { holder.destroy() }
            sessionRoot.deleteRecursively(); secret.delete(); secretImage.delete()
        }
    }
}
