package com.usesenko.app.ui.sandbox

import android.content.Context
import android.content.ContextWrapper
import android.content.res.Configuration
import android.graphics.Bitmap
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelStore
import androidx.lifecycle.viewModelScope
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import java.util.UUID
import java.util.Locale
import java.util.TimeZone
import kotlinx.coroutines.Job
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.BeforeClass
import org.junit.AfterClass
import org.junit.Rule
import org.junit.Test
import org.junit.FixMethodOrder
import org.junit.runners.MethodSorters
import org.junit.rules.TestName

/** Captures the original screen through rendered semantics and pixels, never its body. */
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
class FileBrowserSurfaceContractTest {
    companion object {
        private var priorLocale: Locale? = null
        private var priorDisplay: Locale? = null
        private var priorFormat: Locale? = null
        private var priorZone: TimeZone? = null

        @JvmStatic @BeforeClass fun fixedDateEnvironment() {
            if (InstrumentationRegistry.getInstrumentation().targetContext.packageName != "com.usesenko.app.filebrowsersurfacechecks") return
            priorLocale = Locale.getDefault()
            priorDisplay = Locale.getDefault(Locale.Category.DISPLAY)
            priorFormat = Locale.getDefault(Locale.Category.FORMAT)
            priorZone = TimeZone.getDefault()
            Locale.setDefault(Locale.US)
            TimeZone.setDefault(TimeZone.getTimeZone("UTC"))
            // Initialize date formatters under the fixture environment before any screen renders.
            assertEquals("Sep 13, 2020", FileItem(File("date.txt"), "date.txt", false, false, 0,
                1_600_000_000_000L).formattedDate("Yesterday"))
        }

        @JvmStatic @AfterClass fun restoreDateEnvironment() {
            priorLocale?.let(Locale::setDefault)
            priorDisplay?.let { Locale.setDefault(Locale.Category.DISPLAY, it) }
            priorFormat?.let { Locale.setDefault(Locale.Category.FORMAT, it) }
            priorZone?.let(TimeZone::setDefault)
        }
    }
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    @get:Rule val testName = TestName()
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val arguments get() = InstrumentationRegistry.getArguments()
    private val observedNames = linkedSetOf<String>()
    private var recordTextStyle = false
    private val kindNames = listOf("01-picture.png", "02-audio.mp3", "03-video.mp4", "04-document.pdf",
        "05-package.apk", "06-archive.zip", "07-code.py", "08-terminal.sh", "09-database.db", "10-library.so",
        "11-unknown.bin", "12-" + "long-file-name-".repeat(10) + ".txt")

    @Before fun isolatedPackage() {
        val isolated = instrumentation.targetContext.packageName == "com.usesenko.app.filebrowsersurfacechecks"
        if (arguments.getString("fileBrowserSurfaceIsolated") == "true") assertTrue(isolated)
        else org.junit.Assume.assumeTrue(isolated)
        val marker = try { Class.forName("com.usesenko.app.ui.sandbox.FileBrowserSurfaceOriginalBuild", false, javaClass.classLoader) }
            catch (_: ClassNotFoundException) { null }
        assertEquals(arguments.getString("fileBrowserSurfaceOriginal") == "true", marker != null)
        marker?.let { assertEquals("a57824759be8953e7ca3dab7feaabf7af37f36007519d17b4dcd19eb39ca6568", it.getField("SHA").get(null)) }
    }

    @After fun writeInventory() {
        val runId = arguments.getString("fileBrowserSurfaceRunId") ?: return
        require(runId.matches(Regex("[a-f0-9-]{36}")))
        val record = JSONObject().put("test", "${javaClass.name}#${testName.methodName}")
            .put("names", JSONArray(observedNames.toList()))
        File(instrumentation.targetContext.filesDir, "file-browser-surface-inventory-$runId.jsonl")
            .appendText(record.toString() + "\n")
    }

    private fun observe(name: String, value: JSONObject) {
        check(observedNames.add(name))
        val prefix = "${arguments.getString("fileBrowserSurfaceRunId")}|$name|"
        val bytes = value.toString().toByteArray(Charsets.UTF_8)
        val chunks = bytes.asList().chunked(1_800)
        chunks.forEachIndexed { index, chunk ->
            android.util.Log.i("SenkoFileBrowserSurfaceCheck", prefix + "chunk:$index/${chunks.size}|" +
                android.util.Base64.encodeToString(chunk.toByteArray(), android.util.Base64.NO_WRAP))
        }
        if (arguments.getString("fileBrowserSurfaceRecord") == "true") return
        val expected = instrumentation.context.assets.open("file-browser-surface.json").bufferedReader().use {
            JSONObject(it.readText()).getJSONObject(name)
        }
        assertEquals(name, expected.toString(), value.toString())
    }

    private fun semantics(node: SemanticsNode, root: File): JSONObject {
        val config = node.config
        val bounds = node.boundsInRoot
        fun normalized(value: String) = value.replace(root.path, "<fixture>")
        val result = JSONObject().put("text", JSONArray(config.getOrNull(SemanticsProperties.Text).orEmpty().map { normalized(it.text) }))
            .put("description", JSONArray(config.getOrNull(SemanticsProperties.ContentDescription).orEmpty().map(::normalized)))
            .put("role", config.getOrNull(SemanticsProperties.Role)?.toString() ?: JSONObject.NULL)
            .put("selected", config.getOrNull(SemanticsProperties.Selected) ?: JSONObject.NULL)
            .put("toggle", config.getOrNull(SemanticsProperties.ToggleableState)?.toString() ?: JSONObject.NULL)
            .put("disabled", config.contains(SemanticsProperties.Disabled))
            .put("progress", config.getOrNull(SemanticsProperties.ProgressBarRangeInfo)?.let {
                JSONArray(listOf(it.current, it.range.start, it.range.endInclusive, it.steps))
            } ?: JSONObject.NULL)
            .put("click", config.contains(SemanticsActions.OnClick))
            .put("longClick", config.contains(SemanticsActions.OnLongClick))
            .put("bounds", JSONArray(listOf(bounds.left, bounds.top, bounds.right, bounds.bottom)))
            .put("children", JSONArray(node.children.map { semantics(it, root) }))
        if (recordTextStyle) {
            val layouts = mutableListOf<TextLayoutResult>()
            compose.runOnIdle { config.getOrNull(SemanticsActions.GetTextLayoutResult)?.action?.invoke(layouts) }
            result.put("textStyles", JSONArray(layouts.map { layout ->
                val style = layout.layoutInput.style
                fun finite(value: Float): Any = if (value.isFinite()) value else JSONObject.NULL
                JSONObject().put("size", finite(style.fontSize.value)).put("lineHeight", finite(style.lineHeight.value))
                    .put("weight", style.fontWeight?.weight ?: JSONObject.NULL)
                    .put("spacing", finite(style.letterSpacing.value))
                    .put("color", if (style.color == Color.Unspecified) JSONObject.NULL else style.color.toArgb())
                    .put("align", style.textAlign.toString()).put("maxLines", layout.layoutInput.maxLines)
                    .put("softWrap", layout.layoutInput.softWrap).put("overflow", layout.layoutInput.overflow.toString())
            }))
        }
        return result
    }

    private fun surface(dark: Boolean = false, empty: Boolean = false, prefix: String? = null, fontScale: Float = 1f,
        language: String = "en", shared: Boolean = false, delayLoading: Boolean = false,
        distinctDates: Boolean = false, kinds: Boolean = false, backProbe: Boolean = false, childFile: Boolean = false,
        allowBusy: Boolean = false, childFolder: Boolean = false, links: Boolean = false, zeroDates: Boolean = false,
        action: (FileBrowserViewModel, File, (String) -> Unit) -> Unit = { _, _, capture -> capture(testName.methodName) }) {
        val base = compose.activity
        val identity = "browser-surface-${UUID.randomUUID()}"
        val root = if (shared) File(base.filesDir, "senko-global/shared/browser-surface-fixture") else File(base.cacheDir, identity)
        check(!root.exists()) { "The isolated surface fixture must start empty" }
        check(root.mkdirs())
        val preferenceNames = mutableSetOf<String>()
        val context = object : ContextWrapper(base) {
            override fun getSharedPreferences(name: String, mode: Int) =
                super.getSharedPreferences("$identity-$name", mode).also { preferenceNames += "$identity-$name" }
        }
        if (!empty) {
            File(root, "Documents").mkdirs()
            File(root, "Documents").setLastModified(1_600_000_000_000L)
            for ((name, content) in listOf("notes.txt" to "Project notes", "budget.csv" to "item,cost\nPaper,12",
                "index.html" to "<h1>Fixture</h1>", ".hidden.txt" to "Hidden fixture")) {
                File(root, name).apply { writeText(content); setLastModified(1_600_000_000_000L) }
            }
            if (shared) File(root, "index.html").apply {
                writeText("<!doctype html><html><head><title>Fixture</title></head><body><h1>Fixture</h1></body></html>")
                setLastModified(1_600_000_000_000L)
            }
            if (distinctDates) {
                for ((name, offset) in listOf("Documents" to 3, "budget.csv" to 2, "index.html" to 0,
                    "notes.txt" to 1, ".hidden.txt" to -1)) {
                    check(File(root, name).setLastModified(1_600_000_000_000L + offset * 86_400_000L))
                }
            }
            if (childFile) {
                File(root, "Documents/child.txt").apply { writeText("child"); setLastModified(1_600_000_000_000L) }
                File(root, "Documents").setLastModified(1_600_000_000_000L)
            }
            if (childFolder) {
                File(root, "Documents/Subfolder").apply { mkdirs(); setLastModified(1_600_000_000_000L) }
                File(root, "Documents").setLastModified(1_600_000_000_000L)
            }
            if (links) {
                java.nio.file.Files.createSymbolicLink(File(root, "Documents-link").toPath(), File(root, "Documents").toPath())
                java.nio.file.Files.createSymbolicLink(File(root, "notes-link.txt").toPath(), File(root, "notes.txt").toPath())
            }
            if (kinds) {
                root.listFiles().orEmpty().filter { it.isFile }.forEach { check(it.delete()) }
                kindNames.forEach { name -> File(root, name).apply { writeText("fixture"); setLastModified(1_600_000_000_000L) } }
                File(root, "Documents").setLastModified(1_600_000_000_000L)
            }
        }
        if (zeroDates) root.listFiles().orEmpty().forEach { check(it.setLastModified(0L)) }
        val owner = ViewModelStore()
        val entered = java.util.concurrent.CountDownLatch(1)
        val release = java.util.concurrent.CountDownLatch(if (delayLoading) 1 else 0)
        val firstListing = java.util.concurrent.atomic.AtomicBoolean(delayLoading)
        val browserRoot = if (delayLoading) object : File(root.path) {
            override fun listFiles(): Array<File>? {
                if (firstListing.compareAndSet(true, false)) {
                    entered.countDown()
                    check(release.await(30, java.util.concurrent.TimeUnit.SECONDS)) { "The loading capture was not released" }
                }
                return super.listFiles()
            }
        } else root
        lateinit var vm: FileBrowserViewModel
        compose.runOnUiThread { vm = FileBrowserViewModel(browserRoot, rootLabel = "Files", appContext = context,
            displayLinuxPrefix = prefix); owner.put("fixture", vm) }
        val visible = mutableStateOf(true)
        var backs = 0
        var systemBacks = 0
        val fallback = object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() { systemBacks++ }
        }
        if (backProbe) compose.runOnUiThread { base.onBackPressedDispatcher.addCallback(fallback) }
        val previews = mutableListOf<String>()
        val configuration = Configuration(base.resources.configuration).apply {
            val locale = java.util.Locale.forLanguageTag(language)
            setLocale(locale); setLayoutDirection(locale)
        }
        val renderContext = base.createConfigurationContext(configuration)
        val direction = if (configuration.layoutDirection == android.view.View.LAYOUT_DIRECTION_RTL) LayoutDirection.Rtl else LayoutDirection.Ltr
        compose.setContent { CompositionLocalProvider(LocalContext provides renderContext,
            LocalConfiguration provides configuration, LocalLayoutDirection provides direction) {
            SenkoTheme(darkTheme = dark, fontScale = fontScale) {
            if (visible.value) FileBrowserScreen(vm, { backs++ }, { previews += it.name })
        } } }
        try {
            if (delayLoading) assertTrue(entered.await(10, java.util.concurrent.TimeUnit.SECONDS))
            else compose.waitUntil(10_000) { !vm.uiState.value.isLoading && vm.uiState.value.items.size ==
                if (empty) 0 else if (kinds) kindNames.size + 1 else if (links) 6 else 4 }
            compose.waitForIdle()
            fun capture(name: String) {
                if (release.count == 0L && !allowBusy) {
                    compose.waitUntil(10_000) { !vm.uiState.value.isLoading && !vm.uiState.value.isTransferring }
                }
                compose.mainClock.advanceTimeBy(1_000)
                compose.waitForIdle()
                instrumentation.uiAutomation.waitForIdle(1_000, 5_000)
                val nodes = compose.onAllNodes(isRoot(), useUnmergedTree = true).fetchSemanticsNodes()
                val state = vm.uiState.value
                val record = JSONObject().put("roots", JSONArray(nodes.map { semantics(it, root) }))
                    .put("backs", backs).put("previews", JSONArray(previews))
                    .put("path", state.currentPath.replace(root.path, "<fixture>"))
                    .put("items", JSONArray(state.items.map { it.name }))
                    .put("pending", JSONArray(state.pendingTransfer.map { it.name }))
                    .put("move", state.pendingMove).put("hidden", state.showHidden)
                    .put("loading", state.isLoading).put("transferring", state.isTransferring)
                    .put("sort", state.sortKey.name).put("ascending", state.sortAscending)
                    .put("foldersFirst", state.foldersFirst)
                    .put("error", state.errorMessage?.replace(root.path, "<fixture>") ?: JSONObject.NULL)
                if (backProbe) record.put("systemBacks", systemBacks)
                observe(name, record)
                val runId = checkNotNull(arguments.getString("fileBrowserSurfaceRunId"))
                val captures = File(instrumentation.targetContext.filesDir, "file-browser-surface-captures-$runId").apply { mkdirs() }
                val screenshot = checkNotNull(instrumentation.uiAutomation.takeScreenshot())
                try { File(captures, "$name.png").outputStream().use {
                    check(screenshot.compress(Bitmap.CompressFormat.PNG, 100, it))
                } } finally { screenshot.recycle() }
            }
            action(vm, root, ::capture)
            if (delayLoading) {
                release.countDown(); settle(vm)
                capture(testName.methodName + "_loaded")
            }
        } finally {
            release.countDown()
            val job = vm.viewModelScope.coroutineContext[Job]
            compose.runOnIdle { visible.value = false; owner.clear(); fallback.remove() }
            runBlocking { withTimeout(10_000) { job?.join() } }
            preferenceNames.forEach(base::deleteSharedPreferences)
            root.deleteRecursively()
        }
    }

    @Test fun mainLight() = surface()
    @Test fun mainDark() = surface(dark = true)
    @Test fun emptyLight() = surface(empty = true)
    @Test fun largeText() = surface(fontScale = 1.5f)
    @Test fun arabicRtl() = surface(language = "ar")
    @Test fun japanese() = surface(language = "ja")
    @Test fun loading() = surface(delayLoading = true)
    @Test fun typography() { recordTextStyle = true; surface() }
    @Test fun fileKindRows() = surface(kinds = true) { _, _, capture ->
        capture("kind_rows_top")
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText(kindNames.last()))
        capture("kind_rows_bottom")
    }

    private fun openMore() {
        if (compose.onAllNodesWithText("Name").fetchSemanticsNodes().isEmpty()) {
            compose.onAllNodesWithContentDescription("More").onLast().performClick()
        }
    }

    private fun dismissPopup() {
        if (compose.onAllNodes(isRoot()).fetchSemanticsNodes().size > 1) {
            instrumentation.sendKeyDownUpSync(android.view.KeyEvent.KEYCODE_BACK)
            compose.waitForIdle()
        }
    }

    @Test fun topMenu() = surface { _, _, capture ->
        compose.onAllNodesWithContentDescription("More").onLast().performClick()
        capture("top_menu")
    }

    @Test fun fileMenu() = surface { _, _, capture ->
        compose.onNodeWithText("notes.txt").performTouchInput { longClick() }
        capture("file_menu")
    }

    @Test fun htmlMenu() = surface { _, _, capture ->
        compose.onNodeWithText("index.html").performTouchInput { longClick() }
        capture("html_menu")
    }

    @Test fun selection() = surface { _, _, capture ->
        compose.onNodeWithText("Select").performClick()
        capture("selection_empty")
        compose.onNodeWithText("notes.txt").performClick()
        capture("selection_one")
        compose.onNodeWithText("Select all").performClick()
        capture("selection_all")
        compose.onNodeWithText("Done").performClick()
        capture("selection_done")
    }

    @Test fun navigationAndPreview() = surface { _, _, capture ->
        compose.onNodeWithText("notes.txt").performClick()
        capture("preview_text")
        compose.onNodeWithText("Documents").performClick()
        capture("navigation_child")
        compose.onNode(hasText("Files") and hasClickAction()).performClick()
        capture("navigation_breadcrumb")
        compose.onNodeWithContentDescription("Close").performClick()
        capture("close_callback")
    }

    @Test fun sortingAndHidden() = surface(distinctDates = true) { _, _, capture ->
        for ((label, key) in listOf("Date Modified" to "modified", "Size" to "size", "Kind" to "kind", "Name" to "name",
            "Ascending" to "descending", "Folders First" to "mixed", "Show Hidden Files" to "hidden", "Hide Hidden Files" to "visible")) {
            openMore()
            compose.onNodeWithText(label).performClick()
            capture("sort_$key")
            dismissPopup()
        }
    }

    @Test fun copyFlow() = surface { vm, root, capture ->
        compose.onNodeWithText("notes.txt").performTouchInput { longClick() }
        compose.onNodeWithText("Copy").performClick()
        compose.onNodeWithText("Documents").performClick()
        compose.onNodeWithText("Copy here").performClick()
        compose.waitUntil(10_000) { File(root, "Documents/notes.txt").exists() }
        settle(vm)
        // Copy creates a current-time mtime. Re-seed it before the visual capture.
        assertTrue(File(root, "Documents/notes.txt").setLastModified(1_600_000_000_000L))
        compose.runOnIdle { vm.setShowHidden(vm.uiState.value.showHidden) }
        assertEquals("Project notes", File(root, "Documents/notes.txt").readText())
        assertTrue(File(root, "notes.txt").exists())
    }

    @Test fun moveSelection() = surface { _, root, capture ->
        compose.onNodeWithText("Select").performClick()
        compose.onNodeWithText("notes.txt").performClick()
        compose.onNodeWithText("budget.csv").performClick()
        compose.onNodeWithText("Move").performClick()
        compose.onNodeWithText("Documents").performClick()
        compose.onNodeWithText("Move here").performClick()
        compose.waitUntil(10_000) { File(root, "Documents/budget.csv").exists() && !File(root, "notes.txt").exists() }
        assertEquals("Project notes", File(root, "Documents/notes.txt").readText())
        assertFalse(File(root, "budget.csv").exists())
    }

    @Test fun cancelTransfer() = surface { _, _, capture ->
        compose.onNodeWithText("notes.txt").performTouchInput { longClick() }
        compose.onNodeWithText("Move").performClick()
        compose.onNodeWithText("Cancel").performClick()
    }

    @Test fun deleteFlow() = surface { _, root, capture ->
        fun requestDelete() {
            compose.onNodeWithText("notes.txt").performTouchInput { longClick() }
            compose.onNodeWithText("Delete").performClick()
        }
        requestDelete()
        capture("delete_confirmation")
        compose.onNodeWithText("Cancel").performClick()
        capture("delete_cancelled")
        assertTrue(File(root, "notes.txt").exists())
        requestDelete()
        compose.onNodeWithText("Delete", useUnmergedTree = true).performClick()
        compose.waitUntil(10_000) { !File(root, "notes.txt").exists() }
        capture("delete_complete")
    }

    @Test fun copyConflict() = surface { _, _, capture ->
        compose.onNodeWithText("notes.txt").performTouchInput { longClick() }
        compose.onNodeWithText("Copy").performClick()
        compose.onNodeWithText("Copy here").performClick()
        compose.onNodeWithText("OK").performClick()
        capture("error_dismissed")
    }

    @Test fun htmlMenuWithLinuxPath() = surface(prefix = "/var/senko") { _, _, capture ->
        compose.onNodeWithText("index.html").performTouchInput { longClick() }
        capture("html_linux_menu")
    }

    private fun settle(vm: FileBrowserViewModel) {
        runBlocking { withTimeout(10_000) {
            repeat(20) {
                var children = emptyList<Job>()
                compose.runOnUiThread { children = vm.viewModelScope.coroutineContext[Job]!!.children.toList() }
                if (children.isEmpty()) return@withTimeout
                children.forEach { it.join() }
            }
            error("Surface model operations did not settle")
        } }
        compose.waitForIdle()
    }

    @Test fun folderOverflow() = surface { _, _, capture ->
        compose.onAllNodesWithContentDescription("More").onFirst().performClick()
        capture("folder_overflow")
    }

    // Run last: restoring a clipboard can show a SystemUI preview over later screenshots.
    @Test fun zzClipboardPaths() = surface(prefix = "/var/senko") { _, _, capture ->
        val clipboard = compose.activity.getSystemService(Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
        val previous = compose.runOnIdle { clipboard.primaryClip }
        try {
            compose.onNodeWithText("notes.txt").performTouchInput { longClick() }
            compose.onNodeWithText("Copy Absolute Path").performClick()
            val copied = compose.runOnIdle { clipboard.primaryClip?.getItemAt(0)?.text?.toString() }
            assertEquals("/var/senko/notes.txt", copied)
            capture("clipboard_linux_path")
        } finally {
            compose.runOnIdle { if (previous == null) clipboard.clearPrimaryClip() else clipboard.setPrimaryClip(previous) }
        }
    }

    @Test fun sharedHtmlMenu() = surface(shared = true, prefix = "/var/senko/shared/browser-surface-fixture") { _, root, capture ->
        assertNotNull(com.usesenko.app.webapp.WebAppPathResolver.inferScope(File(root, "index.html")))
        compose.onAllNodesWithContentDescription("More")[2].performClick()
        capture("shared_html_menu")
        compose.onNodeWithText("Add to Home Screen").assertDoesNotExist()
    }

    @Test fun systemBackRouting() = surface(backProbe = true) { _, _, capture ->
        fun back() = compose.runOnIdle { compose.activity.onBackPressedDispatcher.onBackPressed() }
        back(); capture("system_back_root")
        compose.onNodeWithText("Documents").performClick()
        back(); capture("system_back_child")
        compose.onNodeWithText("Select").performClick()
        back(); capture("system_back_selection")
    }

    @Test fun transferInteractions() = surface(backProbe = true) { _, _, capture ->
        compose.onNodeWithText("notes.txt").performTouchInput { longClick() }
        compose.onNodeWithText("Copy").performClick()
        compose.onNodeWithText("notes.txt").performClick()
        compose.onNodeWithText("notes.txt").performTouchInput { longClick() }
        compose.runOnIdle { compose.activity.onBackPressedDispatcher.onBackPressed() }
    }

    @Test fun selectionNavigation() = surface(childFile = true) { _, _, capture ->
        compose.onNodeWithText("Documents").performClick()
        compose.onNodeWithText("Select").performClick()
        compose.onNodeWithText("child.txt").performClick()
        capture("child_selected")
        compose.onNode(hasText("Files") and hasClickAction()).performClick()
        capture("selection_breadcrumb")
    }

    @Test fun transferBusy() = surface(backProbe = true, allowBusy = true, childFolder = true) { vm, root, capture ->
        val source = vm.uiState.value.items.first { it.name == "notes.txt" }
        val entered = java.util.concurrent.CountDownLatch(1)
        val release = java.util.concurrent.CountDownLatch(1)
        val first = java.util.concurrent.atomic.AtomicBoolean(true)
        val delayed = object : File(source.file.path) {
            override fun toPath(): java.nio.file.Path {
                if (first.compareAndSet(true, false)) {
                    entered.countDown()
                    check(release.await(30, java.util.concurrent.TimeUnit.SECONDS)) { "Copy capture was not released" }
                }
                return super.toPath()
            }
        }
        try {
            compose.runOnIdle { vm.prepareTransfer(listOf(source.copy(file = delayed)), false) }
            compose.onNodeWithText("Documents").performClick()
            compose.onNodeWithText("Copy here").performClick()
            assertTrue(entered.await(10, java.util.concurrent.TimeUnit.SECONDS))
            compose.onNodeWithText("Subfolder").performClick()
            compose.onNode(hasText("Files") and hasClickAction()).performClick()
            compose.runOnIdle { compose.activity.onBackPressedDispatcher.onBackPressed() }
            release.countDown(); settle(vm)
            assertEquals("Project notes", File(root, "Documents/notes.txt").readText())
            assertTrue(File(root, "Documents/notes.txt").setLastModified(1_600_000_000_000L))
            assertTrue(File(root, "Documents").setLastModified(1_600_000_000_000L))
            compose.runOnIdle { vm.setShowHidden(vm.uiState.value.showHidden) }; settle(vm)
        } finally { release.countDown() }
    }

    @Test fun closeRouting() = surface { _, _, capture ->
        compose.onNodeWithText("Documents").performClick()
        compose.onNodeWithContentDescription("Close").performClick()
        capture("close_child")
        compose.onNodeWithText("Select").performClick()
        compose.onNodeWithContentDescription("Close").performClick()
        capture("close_selection")
    }

    @Test fun symlinkRows() = run { recordTextStyle = true; surface(links = true) { _, _, capture ->
        capture("symlink_rows")
        compose.onNodeWithText("Documents-link").performTouchInput { longClick() }
        capture("directory_symlink_menu")
        dismissPopup()
        compose.onNodeWithText("notes-link.txt").performTouchInput { longClick() }
        capture("file_symlink_menu")
    } }

    @Test fun transferBackFromChild() = surface(backProbe = true) { _, _, capture ->
        compose.onNodeWithText("notes.txt").performTouchInput { longClick() }
        compose.onNodeWithText("Copy").performClick()
        compose.onNodeWithText("Documents").performClick()
        compose.runOnIdle { compose.activity.onBackPressedDispatcher.onBackPressed() }
        compose.runOnIdle { compose.activity.onBackPressedDispatcher.onBackPressed() }
    }

    @Test fun closeTransfer() = surface { _, _, capture ->
        fun copy() {
            compose.onNodeWithText("notes.txt").performTouchInput { longClick() }
            compose.onNodeWithText("Copy").performClick()
        }
        copy()
        compose.onNodeWithContentDescription("Close").performClick()
        copy()
        compose.onNodeWithText("Documents").performClick()
        compose.onNodeWithContentDescription("Close").performClick()
    }

    @Test fun closeTag() = surface { _, _, capture ->
        compose.onNodeWithTag("files.close").assertExists().performClick()
        capture("close_tag")
    }

    @Test fun zeroTimestampRows() = surface(zeroDates = true)

    @Test fun deepBreadcrumbs() = surface { vm, root, capture ->
        val names = (1..4).map { "Level-$it-with-a-long-folder-name" }
        var directory = File(root, "Documents")
        val directories = mutableListOf(directory)
        names.forEach { name -> directory = File(directory, name).apply { check(mkdir()) }; directories += directory }
        directories.forEach { check(it.setLastModified(1_600_000_000_000L)) }
        compose.onNodeWithText("Documents").performClick(); settle(vm)
        names.forEach { name -> compose.onNodeWithText(name).performClick(); settle(vm) }
        capture("deep_breadcrumb")
        compose.runOnIdle { vm.navigateToPathComponent(1) }
        capture("deep_breadcrumb_parent")
    }
}
