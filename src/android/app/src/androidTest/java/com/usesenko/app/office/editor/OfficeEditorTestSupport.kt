package com.usesenko.app.office.editor

import android.accessibilityservice.AccessibilityServiceInfo
import android.graphics.Rect
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.view.accessibility.AccessibilityNodeInfo
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.core.DocAutosaveScheduler
import com.usesenko.app.office.core.DocScheduledWork
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.docs.core.DocsEngine
import com.usesenko.app.office.docs.editor.DocsCanvasSession
import com.usesenko.app.office.docs.editor.DocsCanvasView
import com.usesenko.app.office.docs.editor.DocsEditorSetup
import com.usesenko.app.office.docs.editor.DocsPos
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import java.io.File

/** The shared fixtures and templates, from the test APK's assets (src/shared/docs). */
object OfficeTestAssets {
    private val context get() = InstrumentationRegistry.getInstrumentation().context

    fun names(folder: String): List<String> = context.assets.list(folder).orEmpty().filter { it.endsWith(".docx") }.sorted()

    fun file(path: String): File {
        val target = File(InstrumentationRegistry.getInstrumentation().targetContext.cacheDir, "office-assets/$path")
        target.parentFile?.mkdirs()
        context.assets.open(path).use { input -> target.outputStream().use { input.copyTo(it) } }
        return target
    }

    /** A solid [width]×[height] PNG. */
    fun png(width: Int, height: Int): ByteArray {
        val bitmap = android.graphics.Bitmap.createBitmap(width, height, android.graphics.Bitmap.Config.ARGB_8888)
        bitmap.eraseColor(0xFF3366CC.toInt())
        val out = java.io.ByteArrayOutputStream()
        bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, out)
        bitmap.recycle()
        return out.toByteArray()
    }

    /**
     * A `.docx` whose body is [markdown], imported by WordCraft (`WD_SET_MARKDOWN`) into [template]; [landscape] turns
     * the page to a landscape Letter page (`layout.orientation`, `layout.size`).
     */
    fun docx(markdown: String?, template: String = "blank", landscape: Boolean = false): ByteArray = runBlocking {
        var bytes = file("templates/$template.docx").readBytes()
        if (markdown == null && !landscape) return@runBlocking bytes
        DocsEngine.open("$template.docx", bytes).use { engine ->
            var revision = 1L
            if (markdown != null) engine.setMarkdown(markdown, revision++)
            if (landscape) {
                engine.run("""{"id":"layout.orientation","params":{"value":"landscape"}}""", revision++)
                engine.run("""{"id":"layout.size","params":{"width":792,"height":612}}""", revision)
            }
            bytes = engine.save("docx").bytes
        }
        bytes
    }
}

/**
 * Pins a test that compares spoken or shown text with English (Task 6 ruling 3): the
 * app's Office strings are translated, so such a test only means something in English.
 * It fails at once, with this message, on a device or app set to another language.
 */
fun requireEnglishStrings() {
    // R5 wave 3's locale passes (`-e sheetsLocalePass 1`) run the screenshot tours in other languages: the shots come
    // first, and an English check after them may fail without hiding a layout problem.
    if (InstrumentationRegistry.getArguments().getString("sheetsLocalePass") == "1") return
    val context = InstrumentationRegistry.getInstrumentation().targetContext
    org.junit.Assert.assertEquals(
        "this test compares English text; run it with the device and app language set to English",
        "Done", context.getString(com.usesenko.app.R.string.office_done),
    )
}

/** Autosaves that run only when a test fires them. */
class ManualScheduler : DocAutosaveScheduler {
    val pending = mutableListOf<() -> Unit>()
    override fun schedule(delayMs: Long, work: () -> Unit): DocScheduledWork {
        pending.add(work)
        return DocScheduledWork { pending.remove(work) }
    }
    fun fire() { pending.toList().forEach { it() }; pending.clear() }
}

/** A fresh document store in the app's cache (emptied on creation) and models opened from it, on WordCraft. */
class OfficeEditorTestSupport(folder: String) {
    val store: DocumentStore
    val scheduler = ManualScheduler()
    /** Exports go here, next to the store (not into the app's share folder). */
    val exportRoot: File
    /** Every model [openOnWordCraft] opened: [release] closes their WordCraft sessions. */
    private val opened = mutableListOf<OfficeEditorModel>()

    init {
        val root = File(InstrumentationRegistry.getInstrumentation().targetContext.cacheDir, folder)
        root.deleteRecursively()
        store = DocumentStore(root)
        exportRoot = File(root.parentFile, "$folder-export").apply { deleteRecursively() }
    }

    /** A new document from one of the shared templates (WordCraft not attached yet). */
    fun open(template: String = "blank"): OfficeEditorModel =
        open(store.create("Test", OfficeTestAssets.file("templates/$template.docx").readBytes()))

    fun open(file: File): OfficeEditorModel = OfficeEditorModel.open(file, store, scheduler, exportRoot)

    /** A new document whose body is [markdown], open on WordCraft as the editor opens it. Main thread. */
    suspend fun openOnWordCraft(markdown: String? = null, title: String = "Test"): OfficeEditorModel =
        openOnWordCraft(store.create(title, OfficeTestAssets.docx(markdown)))

    /** [file] open on WordCraft as the editor opens it (DocsEditorSetup.attach). Main thread. */
    suspend fun openOnWordCraft(file: File): OfficeEditorModel {
        val model = open(file)
        opened += model
        check(DocsEditorSetup.attach(model)) { "WordCraft didn't open ${file.name}: ${model.wordcraft?.failure}" }
        return model
    }

    /** Closes every WordCraft session the test opened (the core keeps at most 4 documents open). */
    fun release() = runBlocking(Dispatchers.Main) { opened.forEach { it.release() }; opened.clear() }
}

/** The body as WordCraft's Markdown export (what the editor shows), after its queued edits. */
suspend fun OfficeEditorModel.shownMarkdown(): String {
    val canvas = wordcraft!!
    canvas.idle()
    return canvas.queued { it.markdown() }
}

/** Selects body paragraph [block]'s characters [from]..[to] (UTF-8 offsets, as WordCraft counts) and waits for WordCraft. */
suspend fun OfficeEditorModel.selectInBlock(block: Int, from: Int, to: Int) {
    val canvas = wordcraft!!
    canvas.select(DocsPos(listOf(block), from), DocsPos(listOf(block), to))
    canvas.idle()
}

/** Types [text] at the caret on WordCraft and waits for it. */
suspend fun OfficeEditorModel.typeOnWordCraft(text: String) {
    val canvas: DocsCanvasSession = wordcraft!!
    canvas.insert(text)
    canvas.idle()
}

/** Taps down page 0 until WordCraft selects a picture (its handle and actions then show); false when none is there. Main thread. */
suspend fun DocsCanvasSession.selectPictureByTapping(): Boolean {
    var y = 72f
    while (y < 720f) {
        var x = 90f
        while (x < 520f) {
            tap(0, x, y)
            idle()
            if (selectedPicture != null) return true
            x += 40f
        }
        y += 12f
    }
    return false
}

// Window and node helpers for tests that drive the real editor screen (OfficeEditorLayoutTest).
// Compose nodes are found by their test tags, which the screens expose as resource ids
// (testTagsAsResourceId), in every window on screen: the editor, a sheet, a popup menu.

/** Runs [command] in the device shell (`wm size 1248x1972`, `wm density reset`) and returns its output once it has finished. */
fun shell(command: String): String {
    val output = InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand(command)
    return ParcelFileDescriptor.AutoCloseInputStream(output).bufferedReader().use { it.readText() }
}

/**
 * The Office list opens on the tab it showed last (Docs | Sheets); a test that looks for the Docs list
 * clears that first, so a device left on Sheets doesn't hide `office.documents.list`.
 */
fun showDocsTab() {
    val context = InstrumentationRegistry.getInstrumentation().targetContext
    com.usesenko.app.office.OfficeEnvironment.preferences(context).edit()
        .remove(com.usesenko.app.office.ui.TAB_PREFERENCE).commit()
}

/** Puts the window back as the emulator had it. Every test that resizes calls it in @After and in a finally. */
fun resetWindow() {
    shell("wm size reset")
    shell("wm density reset")
}

/** Lets the app take in a window change: the main thread goes idle, a few frames are drawn, and it goes idle again. */
fun idle(ms: Long = 600) {
    val instrumentation = InstrumentationRegistry.getInstrumentation()
    instrumentation.waitForIdleSync()
    SystemClock.sleep(ms)
    instrumentation.waitForIdleSync()
}

/** Polls [probe] until it returns non-null (or [timeoutMs] passes, then null). */
fun <T> waitFor(timeoutMs: Long = 8_000, probe: () -> T?): T? {
    val deadline = SystemClock.uptimeMillis() + timeoutMs
    while (true) {
        probe()?.let { return it }
        if (SystemClock.uptimeMillis() > deadline) return null
        SystemClock.sleep(100)
    }
}

/** The node whose Compose test tag is [tag] in any window on screen, or null. */
fun node(tag: String): AccessibilityNodeInfo? {
    val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
    // Every window, not only the focused one: a sheet or popup menu is a window of its own.
    automation.serviceInfo = automation.serviceInfo.apply { flags = flags or AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS }
    automation.clearCache()
    val roots = automation.windows.mapNotNull { it.root }.ifEmpty { listOfNotNull(automation.rootInActiveWindow) }
    for (root in roots) find(root, tag)?.let { return it }
    return null
}

private fun find(node: AccessibilityNodeInfo, tag: String): AccessibilityNodeInfo? {
    if (node.viewIdResourceName == tag) return node
    for (i in 0 until node.childCount) node.getChild(i)?.let { child -> find(child, tag)?.let { return it } }
    return null
}

/** Clicks the node tagged [tag] through accessibility, as TalkBack or a tap would. */
fun click(tag: String) {
    val target = waitFor { node(tag) } ?: throw AssertionError("no node $tag")
    check(target.performAction(AccessibilityNodeInfo.ACTION_CLICK)) { "$tag refused the click" }
    idle(300)
}

/** Puts the keyboard away when it is up. */
fun putKeyboardAway() {
    val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
    fun up() = automation.windows.any { it.type == android.view.accessibility.AccessibilityWindowInfo.TYPE_INPUT_METHOD }
    node("office.close")   // Asks for every window, the keyboard's too.
    if (!up()) return
    automation.performGlobalAction(android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_BACK)
    waitFor { true.takeIf { !up() } } ?: throw AssertionError("the keyboard stayed")
    idle(300)
}

/** Opens the tool panel on the dock's [group] (format, insert, styles, review), or moves the open one to it. */
fun openTools(group: String) {
    if (node("office.panel") == null) {
        // The dock is away while the page is typed in.
        putKeyboardAway()
        click("office.dock.$group")
        waitFor { node("office.panel") } ?: throw AssertionError("no tool panel")
        idle(400)
    } else click("office.panel.$group")
}

fun closeTools() {
    if (node("office.panel") != null) click("office.panel.close")
    waitFor { true.takeIf { node("office.panel") == null } } ?: throw AssertionError("the tool panel stayed")
}

/** Opens the Document menu and clicks its row or tile [id] (`office.menu.find`). */
fun clickInDocumentMenu(id: String) {
    click("office.title")
    reach(id, inside = "office.menu") ?: throw AssertionError("no $id in the Document menu")
    click(id)
}

/**
 * The node tagged [tag], brought whole into view: what is scrolled away has no node, so the list in (or around) the node
 * tagged [inside] is scrolled down and then back up until it has one. Null when it never does.
 */
fun reach(tag: String, inside: String): AccessibilityNodeInfo? {
    fun below(node: AccessibilityNodeInfo): AccessibilityNodeInfo? {
        if (node.isScrollable && node.className?.endsWith("HorizontalScrollView") != true) return node
        for (i in 0 until node.childCount) node.getChild(i)?.let { child -> below(child)?.let { return it } }
        return null
    }
    fun list(): AccessibilityNodeInfo? {
        val start = node(inside) ?: return null
        return below(start) ?: generateSequence(start.parent) { it.parent }.firstOrNull { it.isScrollable }
    }
    waitFor { node(inside) } ?: return null
    for (action in listOf(AccessibilityNodeInfo.ACTION_SCROLL_FORWARD, AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD)) {
        for (page in 0 until 12) {
            if (node(tag) != null || list()?.performAction(action) != true) break
            idle(250)
        }
    }
    // A menu or panel that has only just opened gets its rows a moment after itself.
    waitFor(2_000) { node(tag) }?.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SHOW_ON_SCREEN.id)
    idle(200)
    return node(tag)
}

/**
 * Brings the node tagged [tag] into view in a scroller whose visible bounds are [visible]: the node, once its words lie
 * inside them, else null. Flush with an edge a node's own bounds read the same whole or cut; its words, inside its
 * padding, don't.
 */
fun showWhole(tag: String, visible: Rect): AccessibilityNodeInfo? {
    node(tag)?.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SHOW_ON_SCREEN.id) ?: return null
    fun words(n: AccessibilityNodeInfo): AccessibilityNodeInfo? =
        if (!n.text.isNullOrBlank()) n else (0 until n.childCount).firstNotNullOfOrNull { i -> n.getChild(i)?.let(::words) }
    // The scroller glides there.
    return waitFor(2_000) {
        node(tag)?.takeIf { found ->
            val bounds = Rect().also { words(found)?.getBoundsInScreen(it) }
            !bounds.isEmpty && bounds.left > visible.left && bounds.right < visible.right
        }
    }
}

/** The display's density now (`wm density` changes it), in pixels per dp. */
fun screenDensity(): Double {
    val numbers = Regex("""(\d+)""").findAll(shell("wm density")).map { it.value.toInt() }.toList()
    return numbers.last() / 160.0
}

/** [node]'s on-screen bounds, in dp. */
fun boundsDp(node: AccessibilityNodeInfo): android.graphics.RectF {
    val bounds = Rect().also(node::getBoundsInScreen)
    val density = screenDensity().toFloat()
    return android.graphics.RectF(bounds.left / density, bounds.top / density, bounds.right / density, bounds.bottom / density)
}

/** [node]'s on-screen width, in dp. */
fun widthDp(node: AccessibilityNodeInfo): Double = boundsDp(node).width().toDouble()

// The editor screen in its own Activity (Phase 6: the page view, the ribbon). Tests that resize
// the window put it back with resetWindow() in @After and in a finally, as above.

/** Runs [block] on the main thread and returns its result (or rethrows what it threw). */
fun <T> onMain(block: () -> T): T {
    // Already on the main thread (inside runBlocking(Dispatchers.Main)): run it here.
    if (android.os.Looper.myLooper() == android.os.Looper.getMainLooper()) return block()
    var result: Result<T>? = null
    InstrumentationRegistry.getInstrumentation().runOnMainSync { result = runCatching(block) }
    return result!!.getOrThrow()
}

/** The WordCraft page (DocsCanvasView) under [view], if any. */
fun findCanvas(view: android.view.View): DocsCanvasView? = view.findViewWithTag(DocsCanvasView.TAG)

/** The editor screen on a document: its Activity, the page ([canvas]) and the screen's own [model]. */
class OpenedEditor(val scenario: androidx.test.core.app.ActivityScenario<OfficeEditorActivity>, val canvas: DocsCanvasView) {
    val activity: OfficeEditorActivity
        get() {
            var found: OfficeEditorActivity? = null
            scenario.onActivity { found = it }
            return found!!
        }

    val model: OfficeEditorModel get() = onMain { activity.shortcutModel!! }

    /** Waits for WordCraft's queued work, on the main thread. */
    fun settle() {
        runBlocking(Dispatchers.Main) { canvas.session.idle() }
        idle(300)
    }

    fun close() = scenario.close()
}

/**
 * Opens the editor screen on [file] and waits until WordCraft shows it. [landscapeSection] passes the DEBUG
 * `officeTestLandscapeSection` extra (the body's page becomes a landscape Letter page). [configure] adds other
 * extras.
 */
fun openEditorScreen(
    file: File, landscapeSection: Boolean = false,
    configure: (android.content.Intent) -> Unit = {},
): OpenedEditor {
    val instrumentation = InstrumentationRegistry.getInstrumentation()
    val intent = OfficeEditorActivity.intent(instrumentation.targetContext, file)
    if (landscapeSection) intent.putExtra(OfficeEditorActivity.EXTRA_TEST_LANDSCAPE_SECTION, true)
    configure(intent)
    val scenario = androidx.test.core.app.ActivityScenario.launch<OfficeEditorActivity>(intent)
    val canvas = waitFor(15_000) {
        var found: DocsCanvasView? = null
        scenario.onActivity { activity -> found = findCanvas(activity.window.decorView) }
        found?.takeIf { onMain { it.session.isOpen && it.session.pages.isNotEmpty() } }
    } ?: run {
        scenario.close()
        throw AssertionError("the editor never showed the document")
    }
    return OpenedEditor(scenario, canvas).also { it.settle() }
}
