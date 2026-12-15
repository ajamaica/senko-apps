package com.usesenko.app.ui.settings

import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.net.Uri
import android.os.Looper
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasScrollToIndexAction
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performScrollToIndex
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import java.io.RandomAccessFile
import java.util.Collections
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import org.junit.After
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class DiagnosticsIntegrationTest {
    @get:Rule val rule = createComposeRule()
    private val app = ApplicationProvider.getApplicationContext<Context>()
    private val fixtureRoot = File(app.cacheDir, "diagnostics-v1-${UUID.randomUUID()}").apply { mkdirs() }
    private val context = object : ContextWrapper(app) {
        override fun getFilesDir() = fixtureRoot
    }
    @After fun cleanup() { fixtureRoot.deleteRecursively() }

    private fun fixture(text: String): File = File(fixtureRoot, "logs/fixture.log").apply {
        parentFile!!.mkdirs(); writeText(text)
    }

    @Test fun realSharePathKeepsStreamClipAndBothGrantsWithoutLaunchingReceiver() {
        val file = fixture("share me")
        val capture = CapturingContext(context)
        val uri = Uri.parse("content://com.usesenko.app.fileprovider/diagnostics/fixture.log")
        val staged = File(app.cacheDir, "shared/log-export/fixture.log")
        shareLogFile(capture, file, uriProvider = { _, supplied ->
            // The other app is handed a copy from the swept share folder, never the log folder's own file.
            assertEquals(staged, supplied)
            assertEquals("share me", supplied.readText())
            uri
        })
        assertTrue(staged.delete())
        assertEquals("share me", file.readText())
        val chooser = capture.started.single()
        assertEquals(Intent.ACTION_CHOOSER, chooser.action)
        assertTrue(chooser.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION != 0)
        val send = chooser.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)!!
        assertEquals(Intent.ACTION_SEND, send.action)
        assertEquals("text/plain", send.type)
        assertEquals(uri, send.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java))
        assertEquals(uri, send.clipData!!.getItemAt(0).uri)
        assertTrue(send.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION != 0)
    }

    @Test fun actualProviderFailureUsesBoundedTextFallbackWithoutLaunchingReceiver() {
        val file = fixture("é🙂".repeat(100_000))
        val capture = CapturingContext(context)
        shareLogFile(capture, file, uriProvider = { _, _ -> throw IllegalArgumentException("fixture provider failure") })
        val chooser = capture.started.single()
        assertEquals(Intent.ACTION_CHOOSER, chooser.action)
        val send = chooser.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)!!
        assertEquals("text/plain", send.type)
        assertEquals("é🙂".repeat(100_000).take(100_000), send.getStringExtra(Intent.EXTRA_TEXT))
        assertFalse(send.hasExtra(Intent.EXTRA_STREAM))
        assertFalse("a copy that was not handed over is removed at once", File(app.cacheDir, "shared/log-export/fixture.log").exists())
    }

    @Test fun realDetailScreenReadsPagesOffMainAndClosesOnRemoval() {
        val file = fixture((0..500).joinToString("\n") { "row-$it 🙂" })
        val visible = mutableStateOf(true)
        val handleReady = CountDownLatch(1)
        val disposed = CountDownLatch(1)
        lateinit var handle: TrackingFile
        rule.setContent {
            SenkoTheme {
                CompositionLocalProvider(LocalContext provides context) {
                    if (visible.value) {
                        DisposableEffect(Unit) { onDispose { disposed.countDown() } }
                        LogDetailScreen(file.name, onBack = { visible.value = false }, openLog = { path ->
                            IndexedLogText.open(path, openFile = { TrackingFile(it).also { opened -> handle = opened; handleReady.countDown() } })
                        })
                    }
                }
            }
        }
        assertTrue(handleReady.await(5, TimeUnit.SECONDS))
        rule.waitUntil(5_000) { rule.onAllNodes(androidx.compose.ui.test.hasText("row-0 🙂")).fetchSemanticsNodes().isNotEmpty() }
        rule.onNode(hasScrollToIndexAction()).performScrollToIndex(450)
        rule.waitUntil(5_000) { rule.onAllNodes(androidx.compose.ui.test.hasText("row-450 🙂")).fetchSemanticsNodes().isNotEmpty() }
        rule.onNodeWithText("row-450 🙂").assertIsDisplayed()
        val row450Offset = (0 until 450).sumOf { "row-$it 🙂\n".toByteArray().size.toLong() }
        assertTrue("The real reader must seek to row 450", handle.seekPositions.contains(row450Offset))
        rule.runOnIdle { visible.value = false }
        // A state write schedules removal; the test clock must apply that frame before awaiting IO cleanup.
        rule.waitForIdle()
        rule.waitUntil(5_000) { disposed.count == 0L }
        assertTrue("Disposed reader did not close", handle.closed.await(5, TimeUnit.SECONDS))
        assertFalse(handle.fd.valid())
        assertTrue("Disk operations on Main: ${handle.mainOperations}", handle.mainOperations.isEmpty())
        assertTrue(handle.seeks > 0)
    }

    @Test fun leavingBeforeOpenReturnsStillClosesTheLateReader() {
        val file = fixture("late reader\n")
        val visible = mutableStateOf(true)
        val opened = CountDownLatch(1)
        val returnFromOpen = CountDownLatch(1)
        val gateReturned = AtomicBoolean(false)
        val factoryFailure = AtomicReference<Throwable?>(null)
        val disposed = CountDownLatch(1)
        lateinit var handle: TrackingFile
        rule.setContent {
            SenkoTheme {
                CompositionLocalProvider(LocalContext provides context) {
                    if (visible.value) {
                        DisposableEffect(Unit) { onDispose { disposed.countDown() } }
                        LogDetailScreen(file.name, onBack = {}, openLog = { path ->
                            val reader = IndexedLogText.open(path, openFile = { TrackingFile(it).also { tracked -> handle = tracked } })
                            opened.countDown()
                            try {
                                check(returnFromOpen.await(5, TimeUnit.SECONDS)) { "Test did not release the late open" }
                                gateReturned.set(true)
                                reader
                            } catch (error: Throwable) {
                                factoryFailure.set(error)
                                reader.close() // The injected factory still owns the handle if its gate fails.
                                throw error
                            }
                        })
                    }
                }
            }
        }
        try {
            assertTrue(opened.await(5, TimeUnit.SECONDS))
            rule.runOnIdle { visible.value = false }
            rule.waitForIdle()
            rule.waitUntil(5_000) { disposed.count == 0L }
            assertEquals("Open must still be blocked after host disposal", 1L, returnFromOpen.count)
            assertTrue("Late handle should remain open until the factory returns", handle.fd.valid())
        } finally { returnFromOpen.countDown() }
        assertTrue("Late reader did not close after disposal", handle.closed.await(5, TimeUnit.SECONDS))
        factoryFailure.get()?.let { throw AssertionError("Late-open factory failed before returning its reader", it) }
        assertTrue("The gate must return successfully before production can own and close the reader", gateReturned.get())
        assertFalse(handle.fd.valid())
        assertTrue(handle.mainOperations.isEmpty())
    }

    private class CapturingContext(base: Context) : ContextWrapper(base) {
        val started = mutableListOf<Intent>()
        override fun startActivity(intent: Intent) { started += intent }
    }

    private class TrackingFile(file: File) : RandomAccessFile(file, "r") {
        val closed = CountDownLatch(1)
        val mainOperations = Collections.synchronizedList(mutableListOf<String>())
        val seekPositions = Collections.synchronizedList(mutableListOf<Long>())
        @Volatile var seeks = 0
        private fun record(operation: String) {
            if (Looper.myLooper() == Looper.getMainLooper()) mainOperations += operation
        }
        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            record("read"); return super.read(buffer, offset, length)
        }
        override fun seek(position: Long) { record("seek"); seeks++; seekPositions += position; super.seek(position) }
        override fun close() { record("close"); try { super.close() } finally { closed.countDown() } }
    }
}
