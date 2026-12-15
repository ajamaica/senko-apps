package com.usesenko.app.ui.chat

import com.usesenko.app.ui.components.LocalSenkoPassingNotes
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import androidx.compose.runtime.CompositionLocalProvider
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Rect
import android.net.Uri
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.SenkoApp
import com.usesenko.app.office.editor.OfficeEditorTestSupport
import com.usesenko.app.office.editor.OfficeTestAssets
import com.usesenko.app.office.editor.OpenedEditor
import com.usesenko.app.office.editor.idle
import com.usesenko.app.office.editor.node
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.openEditorScreen
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * The chat composer's pixels, before and after Phase 6 Task 7 moved its visual pieces into
 * ChatComposerParts (the user's ask: the chat looks and behaves as before). The real
 * [ChatComposerAttachmentStrip], [ChatComposerTextField] and [ChatComposerButtonRow], on a
 * [ChatViewModel] built from the app as its factory builds it, in the composer Column with the
 * chat's surface (when recorded, before the move: a verbatim copy of ChatScreen's drawBehind and
 * input font scale; now [composerSurface] and [rememberChatInputFontScale]), light theme, English, in four states: empty, "Hello" typed, one photo attached,
 * and streaming with an empty field (Stop).
 *
 * The baselines are in the repo, in the test APK's assets: `src/androidTest/assets/chat-baselines/<key>/`,
 * one folder per device configuration, keyed by model, density and API level ([configuration], e.g.
 * `sdk_gphone64_arm64-420dpi-api37`), since the pixels differ between them. The comparison allows at most
 * 0.5% of the pixels to differ by more than 8 in a channel; a mismatch fails. With no baseline for this
 * configuration the test is skipped (assumeTrue), saying which folder it looked for.
 *
 * Recording: run it with the instrumentation argument `composerBaseline=record`
 * (`./gradlew connectedDebugAndroidTest -Pandroid.testInstrumentationRunnerArguments.class=com.usesenko.app.ui.chat.ChatComposerBaselineTest
 * -Pandroid.testInstrumentationRunnerArguments.composerBaseline=record`, on the unchanged chat). It writes the PNGs to
 * the app's external files, `chat-baselines/<key>/`; pull them into the repo with
 * `adb pull /sdcard/Android/data/com.usesenko.app/files/chat-baselines/<key> src/android/app/src/androidTest/assets/chat-baselines/`
 * and commit them. A comparison writes `after-*.png` (and `diff-*.png` on a mismatch) to that same external folder.
 * Hosted test-side, in the editor's Activity (as OfficeRibbonTest), not through MainActivity. iOS mirror:
 * ChatComposerBaselineUITests.
 */
@RunWith(AndroidJUnit4::class)
class ChatComposerBaselineTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private var host: OpenedEditor? = null
    private var viewModel: ChatViewModel? = null

    @Before fun setUp() {
        val support = OfficeEditorTestSupport("chat-composer-baseline")
        host = openEditorScreen(support.store.create("Host", OfficeTestAssets.file("templates/blank.docx").readBytes()))
    }

    @After fun tearDown() {
        viewModel?.let { vm -> onMain { vm._isStreaming.value = false } }
        host?.close()
        host = null
    }

    private val recording: Boolean get() = InstrumentationRegistry.getArguments().getString("composerBaseline") == "record"

    /** This device's baseline key: model, density and API level, e.g. `sdk_gphone64_arm64-420dpi-api37`. */
    private val configuration: String get() {
        val model = android.os.Build.MODEL.replace(Regex("[^A-Za-z0-9_.-]"), "_")
        val dpi = instrumentation.targetContext.resources.displayMetrics.densityDpi
        return "$model-${dpi}dpi-api${android.os.Build.VERSION.SDK_INT}"
    }

    /** Where a recording and the comparison's after and diff images go: the app's external files (adb pull them). */
    private fun outputDir(): File =
        File(instrumentation.targetContext.getExternalFilesDir(null), "chat-baselines/$configuration").apply { mkdirs() }

    /** The committed baseline [name] for this configuration (the test APK's assets), or null. */
    private fun baseline(name: String): Bitmap? = runCatching {
        instrumentation.context.assets.open("$BASELINES/$configuration/$name.png").use(BitmapFactory::decodeStream)
    }.getOrNull()

    /** Every state's baseline is in the repo for this configuration, or the test is skipped (not failed). */
    private fun requireBaselines() {
        if (recording) return
        val missing = STATES.filter { baseline(it) == null }
        assumeTrue(
            "No chat composer baseline for $configuration (missing ${missing.joinToString()} in src/androidTest/assets/$BASELINES/$configuration/). " +
                "Record it with -Pandroid.testInstrumentationRunnerArguments.composerBaseline=record on the unchanged chat, then adb pull " +
                "/sdcard/Android/data/com.usesenko.app/files/$BASELINES/$configuration into src/android/app/src/androidTest/assets/$BASELINES/ and commit it.",
            missing.isEmpty(),
        )
    }

    /** The composer as ChatScreen lays it out (its Column, surface and children), 380 dp wide on the chat's background. */
    private fun show(vm: ChatViewModel, field: TextFieldValue) {
        onMain {
            // Each state is set before it is shown and holds while it is captured: read once, outside composition.
            val attachments = vm.attachments.value
            val streaming = vm.isStreaming.value
            (host!!.activity as ComponentActivity).setContent {
                // A fresh composition per state: setContent on the same view keeps remembered state otherwise.
                androidx.compose.runtime.key(field.text, attachments.size, streaming) {
                SenkoTheme(darkTheme = false) { CompositionLocalProvider(LocalSenkoPassingNotes provides rememberSenkoPassingNoteState()) {
                    Box(Modifier.fillMaxSize().background(ChatColors.background).semantics { testTagsAsResourceId = true }) {
                        Box(Modifier.align(Alignment.TopStart).padding(top = 80.dp, start = 16.dp).requiredWidth(379.dp)) {
                            val scope = rememberCoroutineScope()
                            val camera = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {}
                            val files = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) {}
                            val media = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia()) {}
                            Column(
                                Modifier.fillMaxWidth()
                                    .composerSurface()
                                    .padding(top = if (attachments.isNotEmpty()) 8.dp else 4.dp)
                                    .testTag("t7.chat.composer"),
                            ) {
                                ChatComposerAttachmentStrip(
                                    onPreviewAttachment = {},
                                    viewModel = vm,
                                    webAppSheetTargetState = remember { mutableStateOf(null) },
                                    previewImageGalleryState = remember { mutableStateOf(null) },
                                )
                                ChatComposerTextField(
                                    chatInputFontScale = rememberChatInputFontScale(),
                                    coroutineScope = scope,
                                    filteredSlashCommands = emptyList(),
                                    inputFocusRequester = remember { FocusRequester() },
                                    inputFocusedState = remember { mutableStateOf(false) },
                                    lastSendTimeMsState = remember { mutableStateOf(0L) },
                                    noteSendForInputModePref = {},
                                    releaseComposerAfterSend = {},
                                    tracedScrollToItem = { _, _, _ -> },
                                    userScrolledAwayState = remember { mutableStateOf(false) },
                                    viewModel = vm,
                                    inputFieldValueState = remember { mutableStateOf(field) },
                                )
                                ChatComposerButtonRow(
                                    cameraPermissionLauncher = camera,
                                    filePickerLauncher = files,
                                    launchCamera = {},
                                    mediaPickerLauncher = media,
                                    performSendOrEnqueue = {},
                                    sessionId = SESSION,
                                    showAttachMenuState = remember { mutableStateOf(false) },
                                    showChatMenuState = remember { mutableStateOf(false) },
                                    viewModel = vm,
                                    voiceUsedSinceClearState = remember { mutableStateOf(false) },
                                )
                            }
                        }
                    }
                } }
                }
            }
        }
        // The new composition is on screen: the composer is placed (its frames settle in [settled]).
        waitFor { node("t7.chat.composer") } ?: throw AssertionError("the composer never showed")
    }

    /**
     * The composer once it has settled: two crops 150 ms apart are equal, and [ready] holds (a thumbnail
     * that has loaded). Fails after [timeoutMs] instead of sleeping a fixed time (fix round 1, F5).
     */
    private fun settled(timeoutMs: Long = 10_000, ready: (Bitmap) -> Boolean = { true }): Bitmap {
        val deadline = android.os.SystemClock.uptimeMillis() + timeoutMs
        var previous: Bitmap? = null
        while (true) {
            instrumentation.waitForIdleSync()
            val now = capture()
            if (previous != null && previous.sameAs(now) && ready(now)) return now
            previous = now
            if (android.os.SystemClock.uptimeMillis() > deadline) throw AssertionError("the composer never settled in ${timeoutMs} ms")
            android.os.SystemClock.sleep(150)
        }
    }

    /** True when [bitmap] shows the test photo's blue circle (its thumbnail has loaded). */
    private fun showsPhoto(bitmap: Bitmap): Boolean {
        for (y in 0 until bitmap.height step 4) for (x in 0 until bitmap.width step 4) {
            val p = bitmap.getPixel(x, y)
            if (Math.abs(android.graphics.Color.red(p) - 30) < 20 && Math.abs(android.graphics.Color.green(p) - 90) < 20 &&
                Math.abs(android.graphics.Color.blue(p) - 200) < 20) return true
        }
        return false
    }

    /** The screen cropped to the composer and 12 dp around it (its shadow). */
    private fun capture(): Bitmap {
        val composer = waitFor { node("t7.chat.composer") } ?: throw AssertionError("no composer")
        val bounds = Rect().also(composer::getBoundsInScreen)
        val margin = (12 * instrumentation.targetContext.resources.displayMetrics.density).toInt()
        bounds.inset(-margin, -margin)
        val shot = instrumentation.uiAutomation.takeScreenshot() ?: throw AssertionError("no screenshot")
        try {
            return Bitmap.createBitmap(shot, bounds.left, bounds.top, bounds.width(), bounds.height())
        } finally {
            shot.recycle()
        }
    }

    /** Records [name], or compares it with its recording; returns the problem, if any. */
    private fun check(name: String, ready: (Bitmap) -> Boolean = { true }): String? {
        val shot = settled(ready = ready)
        if (recording) {
            val file = File(outputDir(), "$name.png")
            file.outputStream().use { shot.compress(Bitmap.CompressFormat.PNG, 100, it) }
            android.util.Log.i("ChatComposerBaseline", "recorded $file; adb pull ${outputDir()} into src/android/app/src/androidTest/assets/$BASELINES/")
            return null
        }
        File(outputDir(), "after-$name.png").outputStream().use { shot.compress(Bitmap.CompressFormat.PNG, 100, it) }
        val before = baseline(name) ?: return "$name: no baseline in $BASELINES/$configuration"
        if (before.width != shot.width || before.height != shot.height) {
            return "$name: ${shot.width}×${shot.height} now, ${before.width}×${before.height} before"
        }
        var differing = 0
        val diff = Bitmap.createBitmap(shot.width, shot.height, Bitmap.Config.ARGB_8888)
        for (y in 0 until shot.height) for (x in 0 until shot.width) {
            val a = before.getPixel(x, y)
            val b = shot.getPixel(x, y)
            val far = Math.abs(android.graphics.Color.red(a) - android.graphics.Color.red(b)) > TOLERANCE ||
                Math.abs(android.graphics.Color.green(a) - android.graphics.Color.green(b)) > TOLERANCE ||
                Math.abs(android.graphics.Color.blue(a) - android.graphics.Color.blue(b)) > TOLERANCE ||
                Math.abs(android.graphics.Color.alpha(a) - android.graphics.Color.alpha(b)) > TOLERANCE
            if (far) {
                differing++
                diff.setPixel(x, y, android.graphics.Color.RED)
            }
        }
        val share = differing.toDouble() / (shot.width * shot.height)
        if (share <= MAX_SHARE) return null
        File(outputDir(), "diff-$name.png").outputStream().use { diff.compress(Bitmap.CompressFormat.PNG, 100, it) }
        return "$name: ${"%.3f".format(share * 100)}% of the pixels differ (diff-$name.png)"
    }

    @Test fun theChatComposerLooksAsBefore() {
        requireBaselines()
        val app = instrumentation.targetContext.applicationContext as SenkoApp
        val chats = app.chatRepositoryOrNull
        val providers = app.providerRepositoryOrNull
        assumeTrue("the app's repositories are up", chats != null && providers != null)
        val vm = onMain { ChatViewModel(SESSION, chats!!, providers!!, app) }
        viewModel = vm
        val problems = mutableListOf<String>()

        // 1. Empty.
        show(vm, TextFieldValue(""))
        check("empty")?.let(problems::add)

        // 2. "Hello" typed.
        onMain { vm.setInputText("Hello") }
        show(vm, TextFieldValue("Hello"))
        check("hello")?.let(problems::add)

        // 3. One photo attached (an orange test JPEG), the field empty again.
        val photo = File(instrumentation.targetContext.cacheDir, "t7-baseline-photo.jpg")
        val bitmap = Bitmap.createBitmap(200, 150, Bitmap.Config.ARGB_8888)
        android.graphics.Canvas(bitmap).apply {
            drawColor(android.graphics.Color.rgb(255, 140, 0))
            drawCircle(100f, 75f, 40f, android.graphics.Paint().apply { color = android.graphics.Color.rgb(30, 90, 200) })
        }
        photo.outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, 92, it) }
        onMain {
            vm.setInputText("")
            vm._attachments.value = listOf(
                InputAttachment(id = "t7-photo", fileName = "photo.jpg", uri = Uri.fromFile(photo), mimeType = "image/jpeg", kind = InputAttachment.Kind.IMAGE),
            )
        }
        show(vm, TextFieldValue(""))
        check("attachment", ready = ::showsPhoto)?.let(problems::add)   // the thumbnail loads asynchronously

        // 4. Streaming with an empty field: Stop.
        onMain {
            vm._attachments.value = emptyList()
            vm._isStreaming.value = true
        }
        show(vm, TextFieldValue(""))
        check("streaming")?.let(problems::add)
        onMain { vm._isStreaming.value = false }

        assertTrue(problems.joinToString("\n"), problems.isEmpty())
    }

    private companion object {
        const val SESSION = "t7-chat-composer-baseline"
        const val TOLERANCE = 8
        const val MAX_SHARE = 0.005
        /** The baselines' folder in the test APK's assets (src/androidTest/assets). */
        const val BASELINES = "chat-baselines"
        val STATES = listOf("empty", "hello", "attachment", "streaming")
    }
}

