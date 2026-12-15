@file:OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)

package com.usesenko.app.office.sheets

import android.app.Activity
import android.graphics.Bitmap
import android.util.Log
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.OfficeEnvironment
import com.usesenko.app.office.editor.OfficeEditorActivity
import com.usesenko.app.office.editor.OfficeTestAssets
import com.usesenko.app.office.editor.click
import com.usesenko.app.office.editor.idle
import com.usesenko.app.office.editor.node
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.office.sheets.agent.SheetsCard
import com.usesenko.app.office.sheets.ask.SheetsDocumentId
import com.usesenko.app.office.sheets.core.SheetsEngine
import com.usesenko.app.ui.chat.blocks.spreadsheet.SpreadsheetCard
import com.usesenko.app.ui.settings.KEY_THEME_MODE
import com.usesenko.app.ui.settings.getAppearancePrefs
import com.usesenko.app.ui.theme.SenkoTheme
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * R4's screenshots on the shared chat panel (phase 3 Task 10), light and dark: the Ask Senko panel at half (empty), then
 * collapsed while Senko's edit lands and expanded with Updated and Undo, the "Senko edited this sheet" note (another
 * chat's edit), and the spreadsheet card in chat. Runs only with `-e sheetsTour r4c`; Ask Senko answers from a script
 * (no model call). The pictures go to the app's files/sheets-shots.
 */
@RunWith(AndroidJUnit4::class)
class SheetsAskScreenshotTour {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val documents = OfficeEnvironment.documentsDir(context)
    private val shots = File(context.filesDir, "sheets-shots")
    private val made = mutableListOf<File>()
    private var themeMode = 0

    @Before fun setUp() {
        assumeTrue("screenshot tour: run with -e sheetsTour r4c (or -e p3 layout:suffix)",
            InstrumentationRegistry.getArguments().getString("sheetsTour") == "r4c" || p3 != null)
        documents.mkdirs()
        shots.mkdirs()
        themeMode = getAppearancePrefs(context).getInt(KEY_THEME_MODE, 0)
    }

    @After fun tearDown() {
        getAppearancePrefs(context).edit().putInt(KEY_THEME_MODE, themeMode).commit()
        made.forEach { it.delete() }
    }

    /** Phase 3's shot pass: `-e p3 <phone|tablet|fold>:<suffix>`; the host sets the window, font scale and locale. */
    private val p3: String? get() = InstrumentationRegistry.getArguments().getString("p3")

    private fun shoot(name: String, folder: File = shots) {
        idle(900)
        val bitmap = instrumentation.uiAutomation.takeScreenshot() ?: error("no screenshot")
        File(folder, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        Log.i("SheetsTour", "shot $name")
    }

    private fun workbook(): File {
        val bytes = runBlocking {
            SheetsEngine.create().use { engine ->
                var revision = engine.inspect().json().getLong("revision")
                val rows = listOf(listOf("Month", "Sales", "Costs"), listOf("Jan", "120", "80"), listOf("Feb", "140", "90"), listOf("Mar", "160", "95"))
                rows.forEachIndexed { r, row ->
                    row.forEachIndexed { c, value ->
                        val cell = "${'A' + c}${r + 1}"
                        revision = engine.run(JSONObject().put("id", "cell.set").put("params", JSONObject().put("cell", cell).put("input", value)).toString(), revision).revision
                    }
                }
                engine.save("xlsx").bytes
            }
        }
        return File(documents, "Quarter.xlsx").apply { writeBytes(bytes) }.also { made += it }
    }

    private val script = JSONArray()
        .put(JSONObject().put("text", "Adding a total row. ").put("tool", JSONObject().put("action", "edit").put("commands",
            """[{"id":"cell.set","params":{"cell":"A5","input":"Total"}},{"id":"cell.set","params":{"cell":"B5","input":"=SUM(B2:B4)"}},""" +
                """{"id":"cell.set","params":{"cell":"C5","input":"=SUM(C2:C4)"}},{"id":"home.bold","params":{"range":"A5:C5"}}]""")))
        .put(JSONObject().put("text", "Added a Total row: sales come to 420 and costs to 265."))
        .toString()

    /**
     * Phase 3 Task 11: `android-sheets-<layout>[-<state>][-<suffix>].png` in files/p3-shots. B3 is selected, then Senko
     * adds a bold Total row (A5:C5). The phone takes half, typing, collapsed after the edit and the expanded edit; a
     * tablet or a fold takes the side panel at open and after the edit.
     */
    @Test fun p3ShotPass() {
        val arg = p3
        assumeTrue("run with -e p3 <layout>:<suffix>", arg != null)
        val layout = arg!!.substringBefore(":")
        val suffix = arg.substringAfter(":", "")
        val folder = File(context.filesDir, "p3-shots").apply { mkdirs() }
        fun name(state: String?) = listOf("android-sheets", layout, state, suffix).filter { !it.isNullOrEmpty() }.joinToString("-")
        fun bounds(tag: String) = node(tag)?.let { android.graphics.Rect().also(it::getBoundsInScreen) }
        getAppearancePrefs(context).edit().putInt(KEY_THEME_MODE, if (suffix.contains("dark")) 2 else 1).commit()
        val file = workbook()
        val scenario = ActivityScenario.launch<Activity>(SheetsActivity.intent(context, file).putExtra(SheetsActivity.EXTRA_FAKE_ASK, script))
        fun imeVisible(): Boolean {
            var shown = false
            scenario.onActivity {
                shown = androidx.core.view.ViewCompat.getRootWindowInsets(it.window.decorView)
                    ?.isVisible(androidx.core.view.WindowInsetsCompat.Type.ime()) == true
            }
            return shown
        }
        try {
            waitFor(15_000) { node("sheets.grid") } ?: error("no grid")
            click("sheets.cell.B3")
            val wide = layout != "phone"
            click(if (wide && node("sheets.ribbon.ask") != null) "sheets.ribbon.ask" else "sheets.ask")
            waitFor(15_000) { node("sheets.ask.field") } ?: error("no panel")
            shoot(name(if (wide) "open" else "half"), folder)
            val field = waitFor { node("sheets.ask.field") } ?: error("no field")
            field.performAction(android.view.accessibility.AccessibilityNodeInfo.ACTION_CLICK)
            field.performAction(android.view.accessibility.AccessibilityNodeInfo.ACTION_SET_TEXT, android.os.Bundle().apply {
                putCharSequence(android.view.accessibility.AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, "Add a total row")
            })
            waitFor(10_000) { true.takeIf { imeVisible() } }
            if (!wide) shoot(name("typing"), folder)
            click("sheets.ask.send")
            waitFor(15_000) { node("sheets.cell.B5")?.contentDescription?.toString()?.takeIf { it.contains("420") } } ?: error("no edit")
            idle(1500)
            Log.i("SheetsP3", "${name(null)}: ime ${imeVisible()}, grid ${bounds("sheets.grid")}, A5 ${bounds("sheets.cell.A5")}, " +
                "C5 ${bounds("sheets.cell.C5")}, panel ${bounds("sheets.ask.panel")}")
            if (wide) {
                shoot(name(null), folder)
            } else {
                shoot(name("collapsed"), folder)
                click("sheets.ask.expand")
                waitFor(10_000) { node("sheets.ask.undo") } ?: error("no Undo")
                shoot(name("edited"), folder)
            }
            click("sheets.ask.minimize")
        } finally {
            scenario.close()
        }
        // The pass's chats go with the workbook.
        val chats = (context.applicationContext as com.usesenko.app.SenkoApp).chatRepositoryOrNull
        if (chats != null) runBlocking {
            val id = SheetsDocumentId.id(file)
            while (true) {
                val row = chats.newestSessionForDocument("sheets", id) ?: break
                chats.deleteSession(row.id)
                instrumentation.runOnMainSync { com.usesenko.app.ui.chat.ChatViewModelStore.release(row.id) }
            }
        }
    }

    @Test fun r4cAskAndCard() {
        for (dark in TourFilter.modes()) {
            val mode = if (dark) "dark" else "light"
            getAppearancePrefs(context).edit().putInt(KEY_THEME_MODE, if (dark) 2 else 1).commit()
            val file = workbook()
            val scenario = ActivityScenario.launch<Activity>(SheetsActivity.intent(context, file).putExtra(SheetsActivity.EXTRA_FAKE_ASK, script))
            try {
                waitFor(15_000) { node("sheets.grid") } ?: error("no grid")
                // Phones: Ask Senko leads the formula bar; Redo is in the top bar when the measured title fits, else in ⋮.
                click("sheets.more")
                shoot("r4c-overflow-$mode")
                instrumentation.uiAutomation.performGlobalAction(android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_BACK)
                idle(600)
                // The cell menu's Ask Senko, with the Senko mark.
                click("sheets.cell.B2")
                click("sheets.cell.B2")
                waitFor { node("sheets.menu.ask") } ?: error("no Ask Senko in the menu")
                shoot("r4c-menu-$mode")
                instrumentation.uiAutomation.performGlobalAction(android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_BACK)
                idle(600)
                click("sheets.ask")
                waitFor(15_000) { node("sheets.ask.field") } ?: error("no panel")
                shoot("r4c-ask-empty-$mode")
                val field = waitFor { node("sheets.ask.field") } ?: error("no field")
                field.performAction(android.view.accessibility.AccessibilityNodeInfo.ACTION_FOCUS)
                field.performAction(android.view.accessibility.AccessibilityNodeInfo.ACTION_SET_TEXT, android.os.Bundle().apply {
                    putCharSequence(android.view.accessibility.AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, "Add a total row")
                })
                idle(400)
                click("sheets.ask.send")
                waitFor(15_000) { node("sheets.cell.B5")?.contentDescription?.toString()?.takeIf { it.contains("420") } } ?: error("no edit")
                idle(1500)
                shoot("r4c-ask-collapsed-$mode")
                click("sheets.ask.expand")
                waitFor(10_000) { node("sheets.ask.undo") } ?: error("no Undo")
                shoot("r4c-ask-edited-$mode")
                click("sheets.ask.minimize")
                // The note is another chat's: an edit that reaches the editor outside the panel.
                scenario.onActivity { activity ->
                    val model = (activity as SheetsActivity).sheetsModel!!
                    activity.lifecycleScope.launch {
                        model.agentEdit("""[{"id":"cell.set","params":{"cell":"D1","input":"Notes","sheet":0}}]""", null)
                    }
                }
                waitFor { node("sheets.senko.note") } ?: error("no note")
                shoot("r4c-note-$mode")
            } finally {
                scenario.close()
            }
            idle(1200)
            card(file, dark, mode)
        }
    }

    private fun card(file: File, dark: Boolean, mode: String) {
        val fence = runBlocking {
            EngineSession.open(file.name, file.readBytes()).let { session ->
                try {
                    val read = com.usesenko.app.office.sheets.agent.SheetsAgent.ask(session, JSONObject().put("op", "read").put("range", "A1:C5").put("format", "grid"))
                    SheetsCard.fence(SheetsCard.fromRead("/var/senko/shared/Documents/${file.name}", "Quarter", read, 1))
                } finally {
                    session.close()
                }
            }
        }
        val holder = File(context.cacheDir, "sheets-card-shot").apply { mkdirs() }
        val doc = File(holder, "Host.docx").apply { writeBytes(OfficeTestAssets.file("templates/blank.docx").readBytes()) }
        made += doc
        val host = ActivityScenario.launch<OfficeEditorActivity>(OfficeEditorActivity.intent(context, doc))
        try {
            host.onActivity {
                (it as ComponentActivity).setContent {
                    SenkoTheme(darkTheme = dark) {
                        Surface(color = MaterialTheme.colorScheme.background, modifier = Modifier.fillMaxSize().semantics { testTagsAsResourceId = true }) {
                            Column(Modifier.statusBarsPadding().padding(16.dp)) {
                                Text("Added a Total row to Quarter.xlsx.", style = MaterialTheme.typography.bodyLarge, modifier = Modifier.padding(bottom = 12.dp))
                                SpreadsheetCard(fence.removePrefix("```spreadsheet\n").removeSuffix("\n```"))
                            }
                        }
                    }
                }
            }
            waitFor { node("spreadsheet.card") } ?: error("no card")
            shoot("r4c-card-$mode")
        } finally {
            host.close()
        }
    }
}
