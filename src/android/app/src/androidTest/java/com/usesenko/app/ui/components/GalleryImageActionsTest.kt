package com.usesenko.app.ui.components

import android.content.*
import android.content.pm.ProviderInfo
import android.content.res.AssetFileDescriptor
import android.database.Cursor
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.net.Uri
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import android.view.accessibility.AccessibilityNodeInfo
import androidx.activity.ComponentActivity
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.core.content.FileProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoTheme
import kotlinx.coroutines.*
import org.junit.After
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.io.FileNotFoundException
import java.io.ByteArrayOutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

@RunWith(AndroidJUnit4::class)
class GalleryImageActionsTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private val context get() = ui.activity
    private val resolver get() = context.contentResolver
    private val root by lazy { File(context.cacheDir, "shared/image-action-test-${UUID.randomUUID()}").apply { mkdirs() } }
    private val cleanupUris = mutableListOf<Uri>()
    private val images = mutableListOf<Bitmap>()
    private val visible = mutableStateOf(true)
    private fun bitmap(color: Int = Color.RED) = Bitmap.createBitmap(17, 11, Bitmap.Config.ARGB_8888).apply {
        eraseColor(color); images += this
    }
    private fun file() = File(root, "fixture.png").apply {
        outputStream().use { assertTrue(bitmap().compress(Bitmap.CompressFormat.PNG, 100, it)) }
    }
    private fun assertPixels(image: Bitmap?, color: Int = Color.RED) {
        assertNotNull(image); image!!
        assertEquals(17, image.width); assertEquals(11, image.height)
        assertEquals(color, image.getPixel(8, 5))
        assertNotEquals(Bitmap.Config.HARDWARE, image.config)
    }
    private fun assertPng(uri: Uri, color: Int = Color.RED) {
        val decoded = resolver.openInputStream(uri)!!.use { BitmapFactory.decodeStream(it) }
        try { assertPixels(decoded, color) } finally { decoded?.recycle() }
    }
    @After fun cleanup() {
        ui.runOnIdle { visible.value = false }
        ui.waitForIdle()
        val clipboard = context.getSystemService(ClipboardManager::class.java)
        ui.runOnIdle {
            if (clipboard.primaryClip?.getItemAt(0)?.uri in cleanupUris) clipboard.clearPrimaryClip()
        }
        cleanupUris.forEach { resolver.delete(it, null, null) }
        root.deleteRecursively()
        // Decoded fixture bitmaps may be held by Coil's cache; do not recycle those.
    }

    @Test fun decodesFilePathContentUriAndBitmapWithoutHardwarePixels() = runBlocking {
        val fixture = file()
        val uri = FileProvider.getUriForFile(context, context.packageName + ".fileprovider", fixture)
        for (model in listOf(fixture, fixture.path, uri, bitmap())) assertPixels(loadBitmap(context, model))
        assertNull(loadBitmap(context, File(root, "missing.png")))
    }

    @Test fun stagedPngUrisAreUniqueReadableAndHaveCorrectMime() = runBlocking {
        val source = bitmap()
        val first = stageGalleryImage(context, source).also(cleanupUris::add)
        val second = stageGalleryImage(context, source).also(cleanupUris::add)
        assertNotEquals(first, second)
        for (uri in listOf(first, second)) {
            assertEquals("content", uri.scheme)
            assertEquals("image/png", resolver.getType(uri))
            assertPng(uri)
        }
    }

    @Test fun clipboardPublishesReadableImageAndFailurePreservesPreviousClip() = runBlocking {
        val uri = copyGalleryImage(context, file()).also(cleanupUris::add)
        val clipboard = context.getSystemService(ClipboardManager::class.java)
        ui.runOnIdle {
            assertEquals(uri, clipboard.primaryClip!!.getItemAt(0).uri)
            assertTrue(clipboard.primaryClipDescription!!.hasMimeType("image/png"))
        }
        assertPng(uri)
        try { copyGalleryImage(context, File(root, "missing.png")); fail("Expected decode failure") }
        catch (_: java.io.IOException) { }
        ui.runOnIdle { assertEquals(uri, clipboard.primaryClip!!.getItemAt(0).uri) }
    }

    @Test fun shareChooserSupportsApplicationContextsAndCarriesReadGrantAndClipData() = runBlocking {
        var captured: Intent? = null
        val capture = object : ContextWrapper(context.applicationContext) {
            override fun startActivity(intent: Intent) {
                assertEquals(Looper.getMainLooper(), Looper.myLooper())
                captured = intent
            }
        }
        shareImage(capture, file()) {}
        val chooser = requireNotNull(captured)
        assertEquals(Intent.ACTION_CHOOSER, chooser.action)
        assertTrue(chooser.flags and Intent.FLAG_ACTIVITY_NEW_TASK != 0)
        @Suppress("DEPRECATION") val send = chooser.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)!!
        assertEquals(Intent.ACTION_SEND, send.action); assertEquals("image/png", send.type)
        assertTrue(send.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION != 0)
        @Suppress("DEPRECATION") val uri = send.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)!!.also(cleanupUris::add)
        assertEquals(uri, send.clipData!!.getItemAt(0).uri)
        assertPng(uri)
        captured = null
        shareImage(capture, File(root, "missing.png")) {}
        assertNull(captured)
    }

    @Test fun realMediaStorePublishesCompletePngUnderSenkoAlbum() = runBlocking {
        val name = "senko-test-${UUID.randomUUID()}.png"
        val uri = withContext(Dispatchers.IO) { publishGalleryImage(resolver, bitmap(), name) }.also(cleanupUris::add)
        assertPng(uri)
        resolver.query(uri, arrayOf(MediaStore.Images.Media.DISPLAY_NAME, MediaStore.Images.Media.MIME_TYPE,
            MediaStore.Images.Media.RELATIVE_PATH, MediaStore.Images.Media.IS_PENDING), null, null, null)!!.use {
            assertTrue(it.moveToFirst()); assertEquals(name, it.getString(0)); assertEquals("image/png", it.getString(1))
            assertEquals("Pictures/Senko/", it.getString(2)); assertEquals(0, it.getInt(3))
        }
    }

    private inner class Storage(private val failure: String) : ContentProvider() {
        val output = File(root, "provider-${UUID.randomUUID()}.png")
        var deletes = 0
        var publications = 0
        override fun onCreate() = true
        override fun getType(uri: Uri) = "image/png"
        override fun query(uri: Uri, projection: Array<out String>?, selection: String?, selectionArgs: Array<out String>?, sortOrder: String?): Cursor? = null
        override fun insert(uri: Uri, values: ContentValues?): Uri? {
            assertEquals(1, values!!.getAsInteger(MediaStore.Images.Media.IS_PENDING))
            return if (failure == "insert") null else Uri.parse("content://image-test/1")
        }
        override fun openAssetFile(uri: Uri, mode: String): AssetFileDescriptor? {
            if (failure == "null-stream") return null
            if (failure == "open") throw FileNotFoundException("fixture failure")
            val fd = ParcelFileDescriptor.open(output, ParcelFileDescriptor.MODE_CREATE or ParcelFileDescriptor.MODE_TRUNCATE or ParcelFileDescriptor.MODE_READ_WRITE)
            return AssetFileDescriptor(fd, 0, AssetFileDescriptor.UNKNOWN_LENGTH)
        }
        override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?): Int {
            assertPixels(BitmapFactory.decodeFile(output.path))
            assertEquals(0, values!!.getAsInteger(MediaStore.Images.Media.IS_PENDING))
            publications++
            return if (failure == "publish") 0 else 1
        }
        override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int {
            deletes++; output.delete(); return 1
        }
        fun resolver(): ContentResolver {
            attachInfo(this@GalleryImageActionsTest.context, ProviderInfo().apply { authority = "image-test" })
            return ContentResolver.wrap(this)
        }
    }

    @Test fun failedMediaStoreTransactionsRollBackWithoutPublishingPartialImages() {
        for (fault in listOf("insert", "null-stream", "open", "publish", "encode")) {
            val storage = Storage(fault)
            val source = bitmap().apply { if (fault == "encode") recycle() }
            try { publishGalleryImage(storage.resolver(), source, "failure.png"); fail("Expected $fault failure") }
            catch (_: Exception) { }
            assertEquals(if (fault == "insert") 0 else 1, storage.deletes)
            assertEquals(if (fault == "publish") 1 else 0, storage.publications)
            assertFalse(storage.output.exists())
        }
    }

    @Test fun saveWrapperReportsNativeWriteFailureAndLegacyWritesAreComplete() = runBlocking {
        val storage = Storage("null-stream")
        val wrapped = object : ContextWrapper(context) { override fun getContentResolver() = storage.resolver() }
        assertFalse(saveToGallery(wrapped, bitmap()))
        assertEquals(1, storage.deletes)
        val successful = Storage("none")
        val available = object : ContextWrapper(context) { override fun getContentResolver() = successful.resolver() }
        assertTrue(saveToGallery(available, bitmap()))
        assertEquals(1, successful.publications)
        assertEquals(0, successful.deletes)
        val folder = File(root, "legacy")
        val result = writeLegacyGalleryImage(bitmap(), folder, "saved.png")
        assertPixels(BitmapFactory.decodeFile(result.path))
        assertEquals(listOf("saved.png"), folder.list()!!.toList())
        try { writeLegacyGalleryImage(bitmap().apply { recycle() }, folder, "broken.png"); fail("Expected encode failure") }
        catch (_: Exception) { }
        assertEquals(listOf("saved.png"), folder.list()!!.toList())
    }

    @Test fun cancellingAnActiveNetworkDecodeDoesNotPublishAFileOrChooser() = runBlocking {
        var launched = false
        val wrapped = object : ContextWrapper(context) { override fun startActivity(intent: Intent) { launched = true } }
        val server = ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).apply { soTimeout = 5000 }
        val started = CountDownLatch(1)
        val finish = CountDownLatch(1)
        val worker = thread {
            try {
                server.accept().use { socket ->
                    socket.soTimeout = 5000
                    val reader = socket.getInputStream().bufferedReader()
                    while (!reader.readLine().isNullOrEmpty()) { }
                    started.countDown()
                    finish.await(10, TimeUnit.SECONDS)
                }
            } catch (_: java.io.IOException) { }
        }
        val folder = File(context.cacheDir, "share")
        val before = folder.list()?.toSet().orEmpty()
        val request = async(Dispatchers.Default) { shareImage(wrapped, "http://127.0.0.1:${server.localPort}/held.png") {} }
        try {
            assertTrue("Coil must start the network request", started.await(5, TimeUnit.SECONDS))
            withTimeout(5000) { request.cancelAndJoin() }
            assertTrue(request.isCancelled)
            assertFalse(launched)
            assertEquals(before, folder.list()?.toSet().orEmpty())
        } finally {
            request.cancel(); finish.countDown(); server.close(); worker.join(2000)
        }
    }

    @Test fun actionHasOneButtonLabelAndNativeTouchTarget() {
        var clicks = 0
        ui.setContent { SenkoTheme { ImageActionButton(Icons.Outlined.ContentCopy, "Copy") { clicks++ } } }
        val button = ui.onNodeWithText("Copy")
        button.assert(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Button))
        button.assertHeightIsAtLeast(androidx.compose.ui.unit.Dp(48f)).performClick()
        ui.runOnIdle { assertEquals(1, clicks) }
        ui.onAllNodesWithText("Copy").assertCountEquals(1)
    }

    @Test fun galleryCopyUsesCurrentPageAndCloseRemainsReachable() {
        var dismissals = 0
        val red = bitmap(); val blue = bitmap(Color.BLUE)
        ui.setContent { SenkoTheme { if (visible.value) ImageGalleryViewer(
            listOf(ImageGalleryItem(red, "Red fixture"), ImageGalleryItem(blue, "Blue fixture")), startIndex = 1,
            onDismiss = { dismissals++; visible.value = false }) } }
        ui.onNodeWithText("Blue fixture").assertIsDisplayed()
        val clipboard = context.getSystemService(ClipboardManager::class.java)
        ui.onNodeWithText(context.getString(R.string.image_action_copy)).performClick()
        var uri: Uri? = null
        ui.waitUntil(15_000) {
            // The first immersive dialog can trigger Android's education overlay.
            // Acknowledge only that specific system prompt so clipboard reads regain focus.
            val root = InstrumentationRegistry.getInstrumentation().uiAutomation.rootInActiveWindow
            if (root?.findAccessibilityNodeInfosByViewId("android:id/immersive_cling_title")?.isNotEmpty() == true) {
                root.findAccessibilityNodeInfosByViewId("android:id/ok").firstOrNull()
                    ?.performAction(AccessibilityNodeInfo.ACTION_CLICK)
            }
            ui.runOnIdle { uri = clipboard.primaryClip?.getItemAt(0)?.uri }
            uri?.lastPathSegment?.startsWith("image-") == true
        }
        cleanupUris += requireNotNull(uri)
        assertPng(uri!!, Color.BLUE)
        ui.onNodeWithContentDescription(context.getString(R.string.common_close)).performClick()
        ui.runOnIdle { assertEquals(1, dismissals) }
    }

    @Test fun galleryClampsItsStartPageAndTogglesChromeAfterPaging() {
        val red = bitmap(); val blue = bitmap(Color.BLUE)
        ui.setContent { SenkoTheme { if (visible.value) ImageGalleryViewer(
            listOf(ImageGalleryItem(red, "Red fixture"), ImageGalleryItem(blue, "Blue fixture")),
            startIndex = 99, onDismiss = { visible.value = false }) } }
        ui.onNodeWithText("Blue fixture").assertIsDisplayed()
        ui.onNode(isDialog()).performTouchInput { doubleClick(center) }
        ui.onNode(isDialog()).performTouchInput { swipeRight() }
        ui.onNodeWithText("Blue fixture").assertIsDisplayed()
        ui.onNode(isDialog()).performTouchInput { doubleClick(center) }
        ui.onNode(isDialog()).performTouchInput { swipeRight() }
        ui.onNodeWithText("Red fixture").assertIsDisplayed()
        ui.onNode(isDialog()).performTouchInput { click(center) }
        // Single taps wait for the double-tap window before toggling the controls.
        ui.waitUntil(3_000) { ui.onAllNodesWithText("Red fixture").fetchSemanticsNodes().isEmpty() }
        ui.onNodeWithText("Red fixture").assertDoesNotExist()
        ui.onNode(isDialog()).performTouchInput { click(center) }
        ui.waitUntil(3_000) { ui.onAllNodesWithContentDescription(context.getString(R.string.common_close)).fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithContentDescription(context.getString(R.string.common_close)).assertIsDisplayed().performClick()
    }

    @Test fun galleryPinchClampsZoomAndPanBeforeReturningToPaging() {
        val pattern = bitmap().apply {
            for (x in width / 2 until width) for (y in 0 until height) setPixel(x, y, Color.BLUE)
        }
        val next = bitmap(Color.GREEN)
        ui.setContent { SenkoTheme { if (visible.value) ImageGalleryViewer(
            listOf(ImageGalleryItem(pattern, "Pattern fixture"), ImageGalleryItem(next, "Next fixture")),
            onDismiss = { visible.value = false }) } }
        val photo = ui.onNodeWithContentDescription("Pattern fixture")
        ui.onNode(isDialog()).performTouchInput {
            pinch(start0 = center - Offset(20f, 0f), start1 = center + Offset(20f, 0f),
                end0 = center - Offset(180f, 0f), end1 = center + Offset(180f, 0f))
        }
        photo.assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "500%"))
        repeat(8) { ui.onNode(isDialog()).performTouchInput { swipeLeft() } }
        ui.onNodeWithText("Pattern fixture").assertIsDisplayed()
        val atEdge = photo.captureToImage().toPixelMap()
        repeat(2) { ui.onNode(isDialog()).performTouchInput { swipeLeft() } }
        val afterMorePan = photo.captureToImage().toPixelMap()
        assertEquals(atEdge.width, afterMorePan.width); assertEquals(atEdge.height, afterMorePan.height)
        for (x in 1..9) for (y in 1..9) {
            val px = atEdge.width * x / 10; val py = atEdge.height * y / 10
            assertEquals(atEdge[px, py], afterMorePan[px, py])
        }
        repeat(2) {
            ui.onNode(isDialog()).performTouchInput {
                pinch(start0 = center - Offset(180f, 0f), start1 = center + Offset(180f, 0f),
                    end0 = center - Offset(10f, 0f), end1 = center + Offset(10f, 0f))
            }
        }
        photo.assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "100%"))
        ui.onNode(isDialog()).performTouchInput { swipeLeft() }
        ui.onNodeWithText("Next fixture").assertIsDisplayed()
    }

    @Test fun repeatedShareTapsStaySingleWhileChromeHidesAndCanRetryAfterCompletion() {
        val captured = mutableListOf<Intent>()
        val wrapped = object : ContextWrapper(context) {
            override fun startActivity(intent: Intent) {
                captured += intent
                @Suppress("DEPRECATION") val send = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)!!
                @Suppress("DEPRECATION") val uri = send.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)!!
                cleanupUris += uri
            }
        }
        val bytes = ByteArrayOutputStream().apply { bitmap(Color.BLUE).compress(Bitmap.CompressFormat.PNG, 100, this) }.toByteArray()
        val server = ServerSocket(0, 4, InetAddress.getByName("127.0.0.1"))
        val release = CountDownLatch(1)
        val handlers = java.util.concurrent.ConcurrentLinkedQueue<Thread>()
        val worker = thread {
            try {
                while (!server.isClosed) {
                    val socket = server.accept()
                    handlers += thread {
                        try { socket.use {
                            it.soTimeout = 5000
                            val reader = it.getInputStream().bufferedReader()
                            while (!reader.readLine().isNullOrEmpty()) { }
                            release.await(30, TimeUnit.SECONDS)
                            it.getOutputStream().apply {
                                write("HTTP/1.1 200 OK\r\nContent-Type: image/png\r\nContent-Length: ${bytes.size}\r\nConnection: close\r\n\r\n".toByteArray())
                                write(bytes); flush()
                            }
                        } } catch (_: java.io.IOException) { }
                    }
                }
            } catch (_: java.io.IOException) { }
        }
        try {
            ui.setContent { CompositionLocalProvider(LocalContext provides wrapped) { SenkoTheme {
                if (visible.value) ImageGalleryViewer(listOf(ImageGalleryItem("http://127.0.0.1:${server.localPort}/held.png", "Held fixture")),
                    onDismiss = { visible.value = false })
            } } }
            val share = context.getString(R.string.image_action_share)
            ui.onNodeWithText(share).performClick().performClick()
            ui.onNode(isDialog()).performTouchInput { click(center) }
            ui.waitUntil(3000) { ui.onAllNodesWithText(share).fetchSemanticsNodes().isEmpty() }
            ui.onNode(isDialog()).performTouchInput { click(center) }
            ui.waitUntil(3000) { ui.onAllNodesWithText(share).fetchSemanticsNodes().isNotEmpty() }
            ui.onNodeWithText(share).performClick()
            release.countDown()
            ui.waitUntil(15_000) { captured.size == 1 }
            val deadline = android.os.SystemClock.elapsedRealtime() + 500
            ui.waitUntil(3000) {
                ui.runOnIdle { assertEquals(1, captured.size) }
                android.os.SystemClock.elapsedRealtime() >= deadline
            }
            ui.onNodeWithText(share).performClick()
            ui.waitUntil(15_000) { captured.size == 2 }
            cleanupUris.forEach { assertPng(it, Color.BLUE) }
        } finally {
            release.countDown(); server.close(); worker.join(2000)
            handlers.forEach { it.join(2000) }
        }
    }
}
