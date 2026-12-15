package com.usesenko.app.ui.preview

import android.net.Uri
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import com.usesenko.app.publish.PublishFromPreview
import com.usesenko.app.ui.browser.BrowserWebView
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * What ordinary local pages need from their folder origin: index pages, real content types,
 * ranges (media seeking), ES modules, workers, storage kept across a reload, `<base href>`,
 * absolute paths, and publishing from the page's real folder. Also that a navigated-to remote
 * page cannot read the folder, and that an address leaving the folder never becomes a file
 * address. Made-up files in a made-up chat's workspace.
 */
class ChatPreviewFolderOriginTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()

    private fun js(holder: WebViewHolder, script: String): String {
        val done = CountDownLatch(1)
        var value = ""
        ui.runOnIdle { holder.webView.evaluateJavascript(script) { value = it; done.countDown() } }
        assertTrue("JavaScript callback", done.await(10, TimeUnit.SECONDS))
        return value
    }

    private fun waitFor(holder: WebViewHolder, expression: String, expected: String, timeout: Long = 15_000) {
        try { ui.waitUntil(timeout) { js(holder, expression) == expected } }
        catch (error: androidx.compose.ui.test.ComposeTimeoutException) {
            throw AssertionError("$expression expected $expected, observed ${js(holder, expression)}", error)
        }
    }

    private fun wav(seconds: Int, rate: Int = 8000): ByteArray {
        val pcm = ByteArray(seconds * rate * 2)
        return ByteBuffer.allocate(44 + pcm.size).order(ByteOrder.LITTLE_ENDIAN)
            .put("RIFF".toByteArray()).putInt(36 + pcm.size).put("WAVEfmt ".toByteArray())
            .putInt(16).putShort(1).putShort(1).putInt(rate).putInt(rate * 2).putShort(2).putShort(16)
            .put("data".toByteArray()).putInt(pcm.size).put(pcm).array()
    }

    private class Chat(val session: String, val root: File, val site: File)

    private fun chat(files: File): Chat {
        val session = "folder-origin-" + UUID.randomUUID().toString().replace("-", "")
        val root = File(files, "senko-sessions/$session")
        return Chat(session, root, File(root, "workspace/site").apply { mkdirs() })
    }

    /** [profiles]: null uses the device's answer; false forces the no-profile fallback. */
    private fun open(chat: Chat, page: File, profiles: Boolean? = null, action: (WebViewHolder) -> Unit) {
        lateinit var holder: WebViewHolder
        ui.runOnIdle {
            val context = ui.activity.applicationContext
            val url = Uri.fromFile(page).toString()
            holder = if (profiles == null) WebViewHolder(context, url, chat.session, fromRecord = false)
                else WebViewHolder(context, url, chat.session, fromRecord = false, profilesSupported = profiles)
        }
        try {
            ui.setContent { BrowserWebView(holder.webView, Modifier.fillMaxSize()) }
            ui.runOnIdle { holder.startIfNeeded() }
            action(holder)
        } finally {
            ui.runOnIdle { holder.destroy() }
            chat.root.deleteRecursively()
        }
    }

    @Test fun ordinaryPagesWork() {
        val chat = chat(ui.activity.filesDir)
        val site = chat.site
        File(site, "mod.mjs").writeText("export const value = 'module';")
        File(site, "worker.js").writeText("onmessage = e => postMessage('worker:' + e.data)")
        File(site, "abs.js").writeText("window.absolute='ok'")
        File(site, "sub").mkdirs()
        File(site, "sub/pic.svg").writeText("<svg xmlns='http://www.w3.org/2000/svg' width='4' height='4'><rect width='4' height='4'/></svg>")
        File(site, "docs").mkdirs()
        File(site, "docs/index.html").writeText("<html><title>Docs index</title><body>docs</body></html>")
        File(site, "clip.bin").writeBytes(ByteArray(64) { it.toByte() })
        File(site, "tone.wav").writeBytes(wav(2))
        File(site, "style.css").writeText("body{margin:0}")
        File(site, "data.json").writeText("{}")
        val page = File(site, "index.html").apply {
            writeText("""<html><head><title>Folder fixture</title><base href="sub/"></head><body>
                <img id="based" src="pic.svg" onload="window.based='loaded'" onerror="window.based='refused'">
                <script src="/abs.js"></script>
                <script type="module">import { value } from '/mod.mjs'; window.mod = value;</script>
                <audio id="tone" src="/tone.wav" preload="auto"></audio>
                <script>
                  const w = new Worker('/worker.js'); w.onmessage = e => window.worker = e.data; w.postMessage('hi');
                  fetch('/clip.bin', { headers: { Range: 'bytes=2-5' } }).then(async r => {
                    const bytes = new Uint8Array(await r.arrayBuffer());
                    window.range = r.status + '|' + r.headers.get('Content-Range') + '|' + Array.from(bytes).join(',');
                  });
                  Promise.all(['/style.css', '/mod.mjs', '/data.json', '/sub/pic.svg', '/tone.wav'].map(p => fetch(p).then(r => r.headers.get('Content-Type'))))
                    .then(types => window.types = types.join(';'));
                  const a = document.getElementById('tone');
                  a.addEventListener('loadedmetadata', () => { a.currentTime = 1.0; });
                  a.addEventListener('seeked', () => { window.seeked = String(a.currentTime >= 0.9); });
                  window.stored = localStorage.getItem('folder-fixture');
                  localStorage.setItem('folder-fixture', 'kept');
                </script></body></html>""")
        }
        open(chat, page) { holder ->
            waitFor(holder, "window.mod", "\"module\"")
            waitFor(holder, "window.worker", "\"worker:hi\"")
            waitFor(holder, "window.absolute", "\"ok\"")
            waitFor(holder, "window.based", "\"loaded\"")
            waitFor(holder, "window.range", "\"206|bytes 2-5/64|2,3,4,5\"")
            val types = js(holder, "window.types")
            for (type in listOf("text/css", "text/javascript", "application/json", "image/svg+xml", "audio/wav")) {
                assertTrue("$type in $types", types.contains(type))
            }
            waitFor(holder, "window.seeked", "\"true\"", 20_000)
            assertEquals("null", js(holder, "window.stored"))
            // Saved data stays across a reload of the same folder.
            ui.runOnIdle { holder.reload() }
            waitFor(holder, "window.stored", "\"kept\"")
            // A folder address serves its index page.
            js(holder, "location.href = '/docs/'")
            ui.waitUntil(15_000) { holder.pageTitle == "Docs index" }
            assertTrue(holder.currentUrl, holder.currentUrl.endsWith("/docs/index.html"))
        }
    }

    @Test fun publishingFromThePreviewUsesTheRealFolder() {
        val chat = chat(ui.activity.filesDir)
        val page = File(chat.site, "index.html").apply { writeText("<html><title>Publish fixture</title><body>p</body></html>") }
        open(chat, page) { holder ->
            ui.waitUntil(15_000) { holder.pageTitle == "Publish fixture" }
            var url = ""
            ui.runOnIdle { url = holder.safeUrl() }
            assertEquals(Uri.fromFile(page).toString(), url)
            val publish = PublishFromPreview.forPreview(ui.activity.applicationContext, chat.session, url)
            assertNotNull("the preview offers publishing for its real folder", publish)
            assertNotEquals(PublishFromPreview.State.Hidden, publish!!.state.value)
        }
    }

    @Test fun anAddressLeavingTheFolderIsNeverAFileAddress() {
        val chat = chat(ui.activity.filesDir)
        val other = File(ui.activity.filesDir, "senko-sessions/other-${UUID.randomUUID()}/workspace").apply { mkdirs() }
        File(other, "notes.md").writeText("other chat")
        val page = File(chat.site, "index.html").apply { writeText("<html><title>Leaving fixture</title></html>") }
        try {
            open(chat, page) { holder ->
                ui.waitUntil(15_000) { holder.pageTitle == "Leaving fixture" }
                val climb = "..%2F..%2F..%2F${other.parentFile!!.name}%2Fworkspace%2Fnotes.md"
                js(holder, "location.href = '/$climb'")
                ui.waitUntil(15_000) { !holder.isLoading && !holder.currentUrl.endsWith("index.html") }
                assertFalse(holder.currentUrl, holder.currentUrl.startsWith("file:"))
                var local: File? = File("/")
                var safe = ""
                ui.runOnIdle { local = holder.localFile(); safe = holder.safeUrl() }
                assertNull(local)
                assertFalse(safe, safe.startsWith("file:"))
            }
        } finally { other.parentFile?.deleteRecursively() }
    }

    /** A remote page: its title, and an image from the folder's origin that says whether the folder answered. */
    private class Remote(host: String) : AutoCloseable {
        val requests = java.util.concurrent.atomic.AtomicInteger()
        val server = java.net.ServerSocket(0, 10, java.net.InetAddress.getByName("127.0.0.1"))
        val address = "http://127.0.0.1:${server.localPort}/"
        // An image needs no CORS answer, so it shows whether the folder answered at all.
        private val bytes = ("<html><title>Remote fixture</title><body>" +
            "<img src='https://$host/secret.svg' onload=\"window.read='loaded'\" onerror=\"window.read='refused'\">" +
            "</body></html>").toByteArray()
        private val worker = Thread {
            while (!server.isClosed) {
                try {
                    server.accept().use { socket ->
                        socket.soTimeout = 3_000
                        val reader = socket.getInputStream().bufferedReader()
                        while (!reader.readLine().isNullOrEmpty()) { /* the request head */ }
                        requests.incrementAndGet()
                        socket.getOutputStream().apply {
                            write("HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: ${bytes.size}\r\nConnection: close\r\n\r\n".toByteArray())
                            write(bytes); flush()
                        }
                    }
                } catch (_: java.io.IOException) { if (server.isClosed) break }
            }
        }.apply { isDaemon = true; start() }
        override fun close() { server.close(); worker.join(2_000) }
    }

    private fun folderWithSecret(): Pair<Chat, File> {
        val chat = chat(ui.activity.filesDir)
        File(chat.site, "secret.svg").writeText("<svg xmlns='http://www.w3.org/2000/svg' width='4' height='4'><rect width='4' height='4'/></svg>")
        return chat to File(chat.site, "index.html").apply { writeText("<html><title>Local fixture</title></html>") }
    }

    /**
     * In its chat's own profile (none of the user's cookies), a page the guest wrote may take the top level to another
     * site without a prompt; that remote page still cannot read the folder.
     */
    @Test fun aRemotePageReachedFromTheFolderCannotReadIt() {
        ProfileTestSupport.requireProfiles("ChatPreviewFolderOriginTest.aRemotePageReachedFromTheFolderCannotReadIt")
        val (chat, page) = folderWithSecret()
        Remote(ChatPageOrigin(chat.site).host).use { remote ->
            open(chat, page) { holder ->
                assertEquals("the page runs in its chat's profile", PageProfiles.forChat(chat.session), holder.profileName)
                ui.waitUntil(15_000) { holder.pageTitle == "Local fixture" }
                js(holder, "location.href = '${remote.address}'")
                try { ui.waitUntil(15_000) { js(holder, "document.title") == "\"Remote fixture\"" } }
                catch (error: androidx.compose.ui.test.ComposeTimeoutException) {
                    throw AssertionError("the remote page did not load: location=${js(holder, "location.href")} " +
                        "title=${js(holder, "document.title")} prompt=${holder.pendingOpen != null} blocked=${holder.blocked} " +
                        "profile=${holder.profileName}", error)
                }
                assertNull("no prompt: the chat's profile holds none of the user's cookies", holder.pendingOpen)
                waitFor(holder, "window.read===undefined", "false")
                assertEquals("\"refused\"", js(holder, "window.read"))
            }
        }
    }

    /**
     * Without profiles the page runs in the default profile (the user's cookies), so it cannot leave for another site by
     * itself: the navigation becomes the "Open <host> in browser" prompt, the remote page never loads (no request reaches
     * it), and the folder's file is never read by it.
     */
    @Test fun withoutProfilesAFolderPageCannotLeaveForAnotherSiteByItself() {
        val (chat, page) = folderWithSecret()
        Remote(ChatPageOrigin(chat.site).host).use { remote ->
            open(chat, page, profiles = false) { holder ->
                assertNull("the default profile", holder.profileName)
                assertFalse(holder.blocked)
                ui.waitUntil(15_000) { holder.pageTitle == "Local fixture" }
                js(holder, "location.href = '${remote.address}'")
                ui.waitUntil(15_000) { holder.pendingOpen != null }
                assertEquals(remote.address, holder.pendingOpen)
                assertEquals("127.0.0.1", com.usesenko.app.terminal.RecordWebOpen.chipHost(holder.pendingOpen!!))
                Thread.sleep(1_000)
                assertEquals("the remote page was never requested", 0, remote.requests.get())
                assertEquals("\"Local fixture\"", js(holder, "document.title"))
                assertEquals("true", js(holder, "window.read===undefined"))
            }
        }
    }

    private fun jsIn(view: android.webkit.WebView, script: String): String {
        val done = CountDownLatch(1)
        var value = ""
        ui.runOnIdle { view.evaluateJavascript(script) { value = it; done.countDown() } }
        assertTrue("JavaScript callback", done.await(10, TimeUnit.SECONDS))
        return value
    }

    /**
     * The Files screen's HTML preview (its own WebView, [LocalHtmlPage]) without profiles: a script cannot take it to
     * another site (no request reaches the remote server), nor to its own host on another port.
     */
    @Test fun theFilesPreviewWithoutProfilesCannotLeaveForAnotherSiteByItself() {
        val (chat, page) = folderWithSecret()
        Remote(ChatPageOrigin(chat.site).host).use { remote ->
            lateinit var view: android.webkit.WebView
            try {
                ui.setContent {
                    androidx.compose.ui.viewinterop.AndroidView(factory = { context ->
                        android.webkit.WebView(context).also { view = it; LocalHtmlPage.load(it, page, profilesSupported = false, notes = com.usesenko.app.ui.components.SenkoPassingNoteState()) }
                    }, modifier = Modifier.fillMaxSize())
                }
                ui.waitUntil(15_000) { jsIn(view, "document.title") == "\"Local fixture\"" }
                assertEquals(android.view.View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS, view.importantForAutofill)
                jsIn(view, "location.href = '${remote.address}'")
                Thread.sleep(2_000)
                assertEquals("the remote page was never requested", 0, remote.requests.get())
                assertEquals("\"Local fixture\"", jsIn(view, "document.title"))
                val host = ChatPageOrigin(chat.site).host
                // Another file of the folder at the port address: served there, it would change the title.
                File(chat.site, "other.html").writeText("<html><title>Other fixture</title></html>")
                jsIn(view, "location.href = 'https://$host:8443/other.html'")
                Thread.sleep(1_500)
                assertEquals("its own host on another port is not served", "\"Local fixture\"", jsIn(view, "document.title"))
                assertEquals("still on the folder's own origin", "\"\"", jsIn(view, "location.port"))
            } finally {
                ui.runOnIdle { view.destroy() }
                chat.root.deleteRecursively()
            }
        }
    }
}
