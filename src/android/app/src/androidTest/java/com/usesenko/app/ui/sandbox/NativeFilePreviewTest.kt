package com.usesenko.app.ui.sandbox

import android.content.Intent
import android.graphics.Color
import android.graphics.pdf.PdfDocument
import android.net.Uri
import androidx.activity.ComponentActivity
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.core.content.FileProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoTheme
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.UUID

@RunWith(AndroidJUnit4::class)
class NativeFilePreviewTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private val directory by lazy { File(compose.activity.cacheDir, "shared/preview-test-" + UUID.randomUUID()).apply { mkdirs() } }
    private fun file(name: String, text: String = ""): FileItem {
        val file = File(directory, name).apply { writeText(text) }
        return FileItem(file, name, false, false, file.length(), file.lastModified())
    }
    private val actions = mutableListOf<String>()
    private val effects = PreviewActions({ actions += "share" }, { actions += "save" }, { actions += "print" }, { actions += "open" })
    private fun show(item: FileItem) { compose.setContent { SenkoTheme { NativeFilePreview(item, { actions += "back" }, effects) } } }
    private fun tag(name: String) = compose.onNodeWithTag("preview.$name")
    private fun waitFor(name: String) { compose.waitUntil(10000) { compose.onAllNodesWithTag("preview.$name").fetchSemanticsNodes().isNotEmpty() } }
    @After fun cleanup() { directory.deleteRecursively() }

    @Test fun textTitleAndToolbarDispatchWithoutChangingTheFile() {
        val item = file("notes.txt", "Readable preview")
        show(item.copy(guestPath = "/workspace/notes.txt")); waitFor("text")
        tag("text").assertTextEquals("Readable preview")
        tag("title").performClick().assertTextEquals("/workspace/notes.txt")
        tag("title").performClick().assertTextEquals("notes.txt")
        for (action in listOf("share", "save", "print", "back")) {
            if (action == "save" || action == "print") tag("more").performClick()
            tag(action).performClick()
        }
        compose.runOnIdle { assertEquals(listOf("share", "save", "print", "back"), actions) }
        assertEquals("Readable preview", item.file.readText())
    }
    @Test fun fileSwitchDropsErrorAndOldContent() {
        val missing = file("gone.txt"); missing.file.delete()
        val good = file("good.json", "{\"answer\":42}")
        val selected = mutableStateOf(missing)
        compose.setContent { SenkoTheme { NativeFilePreview(selected.value, {}, effects) } }
        waitFor("error")
        compose.runOnIdle { selected.value = good }
        waitFor("text"); tag("error").assertDoesNotExist()
        tag("text").assertTextContains("\"answer\": 42", substring = true)
    }
    @Test fun oversizedTextShowsLimitAndBoundedContent() {
        show(file("large.txt", "line\n".repeat(103000))); waitFor("text")
        tag("truncated").assertExists()
        val text = tag("text").fetchSemanticsNode().config[androidx.compose.ui.semantics.SemanticsProperties.Text].single().text
        assertEquals(512000, text.length)
    }
    @Test fun csvDisplaysQuotedCellsAndTruncation() {
        show(file("table.csv", "name,value\n\"a,b\",\"c\"\"d\"\n" + "x,y\n".repeat(201))); waitFor("table")
        compose.onNodeWithText("a,b").assertExists(); compose.onNodeWithText("c\"d").assertExists()
        tag("rows.truncated").assertExists(); tag("more").performClick(); tag("print").assertExists()
    }
    @Test fun archiveListsEntriesAndPackageFallbackNeverShowsZipContents() {
        val zip = file("archive.zip")
        previewArchiveFixture(zip.file, listOf("z/", "a.txt"))
        val selected = mutableStateOf(zip)
        compose.setContent { SenkoTheme { NativeFilePreview(selected.value, {}, effects) } }
        waitFor("archive"); compose.onNodeWithText("a.txt").assertExists(); tag("more").performClick()
        tag("print").assertDoesNotExist()
        androidx.test.espresso.Espresso.pressBack()
        val badApk = file("broken.apk", "not a package")
        compose.runOnIdle { selected.value = badApk }
        waitFor("package"); tag("archive").assertDoesNotExist()
        compose.onNodeWithText(compose.activity.getString(R.string.filepreview_apk_unreadable)).assertExists()
    }
    @Test fun officeFallbackShowsMetadataAndExternalOpen() {
        show(file("report.docx").copy(guestPath = "/workspace/report.docx"))
        tag("info").assertExists(); tag("more").performClick()
        tag("print").assertDoesNotExist()
        androidx.test.espresso.Espresso.pressBack()
        compose.onNodeWithText("/workspace/report.docx").assertExists()
        tag("open").performClick()
        compose.runOnIdle { assertEquals(listOf("open"), actions) }
    }
    private fun pdf(): FileItem {
        val item = file("pages.pdf")
        val doc = PdfDocument()
        try {
            repeat(3) { index ->
                val page = doc.startPage(PdfDocument.PageInfo.Builder(300, 400, index + 1).create())
                page.canvas.drawColor(if (index == 0) Color.RED else Color.BLUE); doc.finishPage(page)
            }
            item.file.outputStream().use { doc.writeTo(it) }
        } finally { doc.close() }
        return item.copy(size = item.file.length())
    }
    @Test fun nativePdfRendersAndScrollsToAnotherPage() {
        show(pdf()); waitFor("page.0")
        tag("page.0").assertContentDescriptionEquals(compose.activity.getString(R.string.filepreview_page_n, 1))
        tag("pdf").performScrollToIndex(2); waitFor("page.2")
        tag("page.2").assertContentDescriptionEquals(compose.activity.getString(R.string.filepreview_page_n, 3))
    }
    @Test fun malformedPdfOffersExternalOpenAndMetadata() {
        show(file("bad.pdf", "broken")); waitFor("info")
        tag("open").performClick()
        compose.runOnIdle { assertEquals(listOf("open"), actions) }
        compose.onAllNodesWithText("bad.pdf").assertCountEquals(2)
    }
    @Test fun realPackageInspectionAndPdfOwnership() {
        val info = inspectPreviewPackage(compose.activity, File(compose.activity.applicationInfo.sourceDir))
        assertNotNull(info); assertEquals(compose.activity.packageName, info!!.id)
        assertNotNull(info.icon)
        val doc = PreviewPdf(pdf().file)
        assertEquals(3, doc.pages)
        val bitmap = doc.render(0); assertEquals(Color.RED, bitmap.getPixel(100, 100)); bitmap.recycle()
        doc.close(); doc.close()
        assertThrows(IllegalStateException::class.java) { doc.render(0) }
    }

    @Test fun markdownUsesDocumentRendererAndImageUsesGalleryChrome() {
        val selected = mutableStateOf(file("readme.md", "# Preview heading\n\nBody text"))
        compose.setContent { SenkoTheme { NativeFilePreview(selected.value, { actions += "back" }, effects) } }
        compose.waitUntil(10000) { compose.onAllNodesWithText("Preview heading").fetchSemanticsNodes().isNotEmpty() }
        tag("more").performClick(); tag("print").assertExists()
        val image = file("photo.png")
        val bitmap = android.graphics.Bitmap.createBitmap(8, 8, android.graphics.Bitmap.Config.ARGB_8888)
        image.file.outputStream().use { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }; bitmap.recycle()
        compose.runOnIdle { selected.value = image.copy(guestPath = "/workspace/photo.png") }
        compose.waitUntil(10000) { compose.onAllNodesWithText("photo.png").fetchSemanticsNodes().isNotEmpty() }
        tag("title").assertDoesNotExist(); tag("save").assertDoesNotExist()
        compose.onNodeWithContentDescription(compose.activity.getString(R.string.common_close)).performClick()
        compose.runOnIdle { assertEquals(listOf("back"), actions) }
    }

    @Test fun htmlKeepsInteractiveSiblingAssetLoading() {
        file("preview.js", "document.getElementById('result').textContent = 'Sibling asset loaded';")
        show(file("page.html", "<html><body><p id='result'>Loading</p><script src='preview.js'></script></body></html>"))
        waitFor("html")
        compose.onNodeWithText(compose.activity.getString(R.string.preview_local_app)).assertExists()
        fun browser(view: android.view.View): android.webkit.WebView? {
            if (view is android.webkit.WebView) return view
            if (view is android.view.ViewGroup) for (i in 0 until view.childCount) browser(view.getChildAt(i))?.let { return it }
            return null
        }
        val body = java.util.concurrent.atomic.AtomicReference("")
        compose.waitUntil(10000) {
            compose.runOnIdle { browser(compose.activity.window.decorView)?.evaluateJavascript("document.body.innerText") { body.set(it) } }
            body.get().contains("Sibling asset loaded")
        }
    }

    @Test fun fileProviderIntentsGrantReadAccessAndDocumentCopyUsesResolver() = runBlocking {
        val item = file("share.txt", "exact bytes")
        val share = PreviewTransfer.intent(compose.activity, item, true)
        assertEquals(Intent.ACTION_SEND, share.action); assertEquals("text/plain", share.type)
        @Suppress("DEPRECATION") val uri = share.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)!!
        assertEquals("content", uri.scheme); assertEquals(uri, share.clipData!!.getItemAt(0).uri)
        assertTrue(share.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION != 0)
        val view = PreviewTransfer.intent(compose.activity, item, false)
        assertEquals(Intent.ACTION_VIEW, view.action); assertEquals(uri, view.data)
        val destination = file("saved.txt")
        val output = FileProvider.getUriForFile(compose.activity, compose.activity.packageName + ".fileprovider", destination.file)
        PreviewTransfer.save(compose.activity, item.file, output)
        assertEquals("exact bytes", destination.file.readText())
    }
    @Test fun webPrintAdapterDispatchesAfterLoadAndCanFinish() {
        val item = file("print.txt", "Print <literal> & text")
        val received = java.util.concurrent.atomic.AtomicReference<android.print.PrintDocumentAdapter?>()
        val failure = java.util.concurrent.atomic.AtomicReference<String?>()
        val title = java.util.concurrent.atomic.AtomicReference<String?>()
        val printer = PreviewPrinter(compose.activity) { name, adapter -> title.set(name); received.set(adapter) }
        try {
            runBlocking(kotlinx.coroutines.Dispatchers.Main) { printer.print(item) { failure.set(it.message) } }
            compose.waitUntil(10000) { received.get() != null || failure.get() != null }
            assertNull(failure.get()); assertNotNull(received.get())
            assertTrue(title.get()!!.endsWith("print.txt"))
            compose.runOnIdle { received.get()!!.onStart(); received.get()!!.onFinish() }
        } finally { compose.runOnIdle { printer.close() } }
    }
}
