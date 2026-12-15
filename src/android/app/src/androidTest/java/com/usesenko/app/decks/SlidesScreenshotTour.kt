package com.usesenko.app.decks

import android.accessibilityservice.AccessibilityService
import android.app.Activity
import android.graphics.Bitmap
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.util.Log
import android.view.InputDevice
import android.view.MotionEvent
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.editor.OfficeEditorActivity
import com.usesenko.app.office.editor.OfficeTestAssets
import com.usesenko.app.office.editor.click
import com.usesenko.app.office.editor.idle
import com.usesenko.app.office.editor.node
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.office.sheets.SheetsActivity
import com.usesenko.app.office.sheets.core.SheetsEngine
import com.usesenko.app.ui.settings.KEY_THEME_MODE
import com.usesenko.app.ui.settings.getAppearancePrefs
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * S1 screenshot tour of the Slides shell next to the Docs and Sheets editors, for the design critique.
 * Runs only when asked (`-e slidesTour s1`; `-e slidesOnly <text>` keeps the variants whose name contains it),
 * on emulator-5590. Files: `s1-android-<phone|tablet|fold>-<portrait|landscape>-<light|dark|large>-<surface>.png`
 * in files/slides-shots. Window size, density, font scale and theme are always put back.
 */
@RunWith(AndroidJUnit4::class)
class SlidesScreenshotTour {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val shots = File(context.filesDir, "slides-shots")
    private var themeMode = 0
    private var fontScale = "1.0"
    private val model get() = DeckModel.get(context.applicationContext as android.app.Application)

    private class Variant(val device: String, val orientation: String, val theme: String, val size: String, val density: Int) {
        val stem get() = "s1-android-$device-$orientation-$theme"
    }

    private val variants = listOf(
        Variant("phone", "portrait", "light", "1080x2400", 420),
        Variant("phone", "portrait", "dark", "1080x2400", 420),
        Variant("phone", "portrait", "large", "1080x2400", 420),
        Variant("phone", "landscape", "light", "2400x1080", 420),
        Variant("phone", "landscape", "dark", "2400x1080", 420),
        Variant("tablet", "landscape", "light", "2560x1600", 320),
        Variant("tablet", "landscape", "dark", "2560x1600", 320),
        Variant("fold", "landscape", "light", "2208x1840", 420),
        Variant("fold", "landscape", "dark", "2208x1840", 420),
    )

    @Before fun setUp() {
        assumeTrue("screenshot tour: run with -e slidesTour s1",
            InstrumentationRegistry.getArguments().getString("slidesTour") == "s1")
        shots.mkdirs()
        themeMode = getAppearancePrefs(context).getInt(KEY_THEME_MODE, 0)
        fontScale = shell("settings get system font_scale").trim().takeIf { it.isNotEmpty() && it != "null" } ?: "1.0"
    }

    @After fun tearDown() {
        if (InstrumentationRegistry.getArguments().getString("slidesTour") != "s1") return
        restoreDevice()
        closeOpenDeck()
    }

    private fun restoreDevice() {
        getAppearancePrefs(context).edit().putInt(KEY_THEME_MODE, themeMode).commit()
        shell("wm size reset")
        shell("wm density reset")
        shell("settings put system font_scale $fontScale")
    }

    private fun shell(command: String): String {
        val output = instrumentation.uiAutomation.executeShellCommand(command)
        return ParcelFileDescriptor.AutoCloseInputStream(output).bufferedReader().use { it.readText() }
    }

    private fun shoot(name: String) {
        idle(1_000)
        var bitmap: Bitmap? = null
        repeat(6) { if (bitmap == null) { bitmap = instrumentation.uiAutomation.takeScreenshot(); if (bitmap == null) SystemClock.sleep(700) } }
        val taken = bitmap ?: error("no screenshot")
        File(shots, "$name.png").outputStream().use { taken.compress(Bitmap.CompressFormat.PNG, 100, it) }
        Log.i(TAG, "shot $name")
    }

    private fun back() {
        instrumentation.uiAutomation.performGlobalAction(AccessibilityService.GLOBAL_ACTION_BACK)
        idle(600)
    }

    /** Popup menu items carry no test tags (only the screen's own window exposes them), so they are found by their text. */
    private fun nodeText(text: String): android.view.accessibility.AccessibilityNodeInfo? {
        val automation = instrumentation.uiAutomation
        automation.serviceInfo = automation.serviceInfo.apply { flags = flags or android.accessibilityservice.AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS }
        automation.clearCache()
        fun find(n: android.view.accessibility.AccessibilityNodeInfo): android.view.accessibility.AccessibilityNodeInfo? {
            if (n.text?.toString() == text) return n
            for (i in 0 until n.childCount) n.getChild(i)?.let { c -> find(c)?.let { return it } }
            return null
        }
        for (w in automation.windows) { w.root?.let { r -> find(r)?.let { return it } } }
        return null
    }

    private fun clickText(text: String) {
        var target = waitFor { nodeText(text) } ?: throw AssertionError("no menu item " + text)
        while (!target.isClickable) target = target.parent ?: break
        check(target.performAction(android.view.accessibility.AccessibilityNodeInfo.ACTION_CLICK)) { text + " refused the click" }
        idle(400)
    }

    /** Closes [layers] open popups or dialogs, one Back each, and checks the editor is still there (a stray Back would leave it). */
    private fun closeMenus(layers: Int = 1) {
        repeat(layers) { back() }
        waitFor { node("slides.editor.more") } ?: throw AssertionError("the editor left the screen after closing a menu")
    }

    /** A real long press at the middle of the tile: down, hold, up. */
    private fun longPress(tag: String) {
        val target = waitFor { node(tag) } ?: throw AssertionError("no node $tag")
        val bounds = android.graphics.Rect().also(target::getBoundsInScreen)
        val x = bounds.exactCenterX()
        val y = bounds.exactCenterY()
        val down = SystemClock.uptimeMillis()
        fun send(action: Int, at: Long) {
            val event = MotionEvent.obtain(down, at, action, x, y, 0)
            event.source = InputDevice.SOURCE_TOUCHSCREEN
            instrumentation.uiAutomation.injectInputEvent(event, true)
            event.recycle()
        }
        send(MotionEvent.ACTION_DOWN, down)
        SystemClock.sleep(900)
        send(MotionEvent.ACTION_UP, SystemClock.uptimeMillis())
        idle(500)
    }

    private fun closeOpenDeck() {
        runCatching {
            waitFor(20_000) { if (!model.busy) true else null }
            if (model.opened) {
                instrumentation.runOnMainSync { model.back() }
                waitFor(20_000) { if (!model.busy && !model.opened) true else null }
            }
        }
    }

    private fun apply(variant: Variant) {
        getAppearancePrefs(context).edit().putInt(KEY_THEME_MODE, if (variant.theme == "dark") 2 else 1).commit()
        shell("wm size ${variant.size}")
        shell("wm density ${variant.density}")
        shell("settings put system font_scale ${if (variant.theme == "large") "1.3" else "1.0"}")
        idle(1_800)
    }

    private fun slideExists(n: Int) = node("slides.rail.slide.$n") != null

    /** Decks left behind by earlier runs would number the new one ("Untitled Presentation 5"); the dedicated emulator's store starts clean. */
    private fun clearStore() {
        closeOpenDeck()
        runCatching {
            instrumentation.runOnMainSync { model.load() }
            waitFor(20_000) { if (!model.busy) true else null }
            model.projects.filter { it.title.startsWith("Untitled Presentation") }.forEach { stale -> runCatching { model.office { officeDelete(stale) } } }
        }
    }

    private fun openDeck(): Pair<DeckModel.Project, ActivityScenario<DeckActivity>> {
        clearStore()
        val project = model.office { officeCreate() }
        val scenario = ActivityScenario.launch<DeckActivity>(DeckActivity.intent(context, project.id))
        waitFor(25_000) { node("slides.editor.done") } ?: throw AssertionError("no Slides editor")
        waitFor(25_000) { node("slides.rail.slide.1") } ?: throw AssertionError("no rail")
        idle(1_000)
        return project to scenario
    }

    private fun slidesTour(stem: String) {
        val (project, scenario) = openDeck()
        try {
            shoot("$stem-editor")

            longPress("slides.editor.play"); waitFor { nodeText("Play from Start") } ?: throw AssertionError("no play menu"); shoot("$stem-play-menu"); closeMenus()
            click("slides.editor.share"); waitFor { nodeText("PDF") } ?: throw AssertionError("no share menu"); shoot("$stem-share-menu"); closeMenus()
            click("slides.editor.more"); shoot("$stem-more-menu")
            clickText("View"); shoot("$stem-more-view-menu"); closeMenus()
            click("slides.editor.more"); clickText("Presentation Info")
            idle(1_000); shoot("$stem-info"); closeMenus()
            if (node("slides.editor.title") != null) click("slides.editor.title") else { click("slides.editor.more"); clickText("Rename") } // short windows hide the title row
            idle(1_200)
            shoot("$stem-rename"); closeMenus()

            longPress("slides.rail.slide.1")
            waitFor { nodeText("New Slide") } ?: throw AssertionError("no rail menu")
            shoot("$stem-rail-menu")
            clickText("New Slide")
            waitFor(10_000) { if (slideExists(2)) true else null } ?: throw AssertionError("no slide 2")
            waitFor(20_000) { if (!model.busy) true else null }
            longPress("slides.rail.slide.2")
            idle(300)
            clickText("Hide Slide")
            waitFor(20_000) { if (!model.busy) true else null }
            idle(1_200)
            shoot("$stem-hidden-slide")

            // A failed command: the banner (lead line plus the engine's message) and the red Not saved.
            waitFor(20_000) { if (!model.busy) true else null }
            instrumentation.runOnMainSync { model.command("no.such.command") }
            waitFor(20_000) { node("slides.editor.error") } ?: throw AssertionError("no error banner")
            idle(600)
            shoot("$stem-error")
        } finally {
            scenario.close()
            closeOpenDeck()
            runCatching { model.office { officeDelete(project) } }
        }
        // The unavailable state: a deck that isn't in the store.
        val missing = ActivityScenario.launch<DeckActivity>(DeckActivity.intent(context, "00000000-0000-0000-0000-000000000000"))
        try {
            waitFor(25_000) { node("slides.editor.unavailable") } ?: throw AssertionError("no unavailable state")
            shoot("$stem-unavailable")
        } finally {
            missing.close()
            closeOpenDeck()
        }
    }

    /** A new Docs document and a new spreadsheet as they open, in the same window and theme. */
    private fun referenceShots(stem: String) {
        val holder = File(context.cacheDir, "slides-tour-ref").apply { deleteRecursively(); mkdirs() }
        try {
            val doc = File(holder, "Document.docx").apply { writeBytes(OfficeTestAssets.file("templates/blank.docx").readBytes()) }
            val docs = ActivityScenario.launch<Activity>(OfficeEditorActivity.intent(context, doc))
            try {
                waitFor(20_000) { node("office.editor.done") } ?: throw AssertionError("no Docs editor")
                idle(1_200)
                shoot("$stem-docs-editor")
            } finally { docs.close(); idle(800) }

            val sheet = File(holder, "Spreadsheet.xlsx")
            runBlocking { SheetsEngine.create().use { sheet.writeBytes(it.save("xlsx").bytes) } }
            val sheets = ActivityScenario.launch<Activity>(SheetsActivity.intent(context, sheet))
            try {
                waitFor(20_000) { node("sheets.grid") } ?: throw AssertionError("no Sheets grid")
                idle(1_200)
                shoot("$stem-sheets-editor")
            } finally { sheets.close(); idle(800) }
        } finally {
            holder.deleteRecursively()
        }
    }

    @Test fun s1Tour() {
        val only = InstrumentationRegistry.getArguments().getString("slidesOnly")
        for (variant in variants) {
            if (only != null && !variant.stem.contains(only)) continue
            try {
                apply(variant)
                slidesTour(variant.stem)
                referenceShots(variant.stem)
            } catch (e: Throwable) {
                // One broken variant must not stop the rest; the log names it and a failure shot is kept.
                Log.e(TAG, "variant ${variant.stem} failed: $e")
                runCatching { shoot("${variant.stem}-FAILED") }
                File(shots, "${variant.stem}-FAILED.txt").writeText(e.toString() + "\n")
            } finally {
                restoreDevice()
                idle(1_200)
            }
        }
    }

    private companion object {
        const val TAG = "SlidesTour"
    }
}
