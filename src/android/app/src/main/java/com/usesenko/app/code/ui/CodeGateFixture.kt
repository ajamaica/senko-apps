package com.usesenko.app.code.ui

import android.app.Activity
import android.content.Intent
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import android.view.Choreographer
import android.view.FrameMetrics
import android.view.Window
import androidx.lifecycle.lifecycleScope
import com.usesenko.app.BuildConfig
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeQuery
import com.usesenko.app.code.core.CodeSearchModel
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeStore
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import kotlin.coroutines.resume

/**
 * Debug builds only (every entry returns at once unless [BuildConfig.DEBUG]): `am start -n …/.MainActivity
 * -e codeGateFixture senko` runs the Phase 1 performance scenarios inside the app (docs/design/code/perf-gate.md, "In
 * the app"). It clones nothing: the library must already hold a `senko` folder, a copy of this repository put there
 * from the Mac. MainActivity hands the intent here; the copy becomes a library recent and opens in [CodeActivity], whose
 * workspace runs the scenarios through its model and an input connection, appending one JSON line per run to
 * `files/code-gate.jsonl`. iOS twin: Code/Core/CodeGateFixture.swift.
 */
internal object CodeGateFixture {
    const val NAME = "senko"
    const val EXTRA = "codeGateFixture"
    private const val TYPE_PATH = "build/code-gate/type_5000.rs"
    private const val HIGHLIGHT_PATH = "build/code-gate/highlight_20000.rs"

    @Volatile private var requested = 0L
    private var ran = false

    fun startIfAsked(activity: Activity, intent: Intent?) {
        if (!BuildConfig.DEBUG || intent?.getStringExtra(EXTRA) != NAME || requested != 0L) return
        val root = File(CodeStore.application(activity).library, NAME)
        if (!File(root, ".gitignore").isFile) return
        requested = -1
        val owner = activity as? androidx.lifecycle.LifecycleOwner ?: return
        owner.lifecycleScope.launch {
            writeLongFiles(root)
            delay(3_000)
            val recent = CodeCoordinator.shared(activity).addLibraryFolder(NAME)
            requested = SystemClock.elapsedRealtimeNanos()
            activity.startActivity(CodeActivity.intent(activity, recent.id).putExtra(EXTRA, NAME))
        }
    }

    /** The 5,000- and 20,000-line Rust files repeat `linux.rs`, as in Phase 1, under the ignored `build/` folder. */
    private fun writeLongFiles(root: File) {
        val source = File(root, "src/shared/core/runtime/src/linux.rs").takeIf { it.isFile }?.readText() ?: return
        val lines = source.split("\n").dropLast(1)
        fun repeated(count: Int) = (0 until count).joinToString("\n", postfix = "\n") { lines[it % lines.size] }
        File(root, "build/code-gate").mkdirs()
        File(root, TYPE_PATH).writeText(repeated(5_000))
        File(root, HIGHLIGHT_PATH).writeText(repeated(20_000))
    }

    /** [CodeActivity]'s hook: runs the scenarios once per process on the gate's project. */
    fun runIfAsked(activity: CodeActivity, intent: Intent?, model: CodeWorkspaceModel) {
        if (!BuildConfig.DEBUG || intent?.getStringExtra(EXTRA) != NAME || ran || requested <= 0) return
        ran = true
        activity.lifecycleScope.launch { run(activity, model) }
    }

    private suspend fun run(activity: CodeActivity, model: CodeWorkspaceModel) {
        val out = JSONObject().put("platform", "android-emulator")
        val probe = Probe()
        val start = requested

        // Tree: the request to the root's rows on screen in the Files tab.
        while (model.loading || model.tree.rows.isEmpty()) delay(1)
        model.phoneTab = CodePhoneTab.FILES
        frames()
        out.put("tree_shown_ms", ms(start)).put("tree_root_rows", model.tree.rows.size)

        // The Phase 1 tree: every folder down to three levels expanded through the tree's state.
        probe.start()
        var t = SystemClock.elapsedRealtimeNanos()
        var level = model.tree.rows.filter { it.entry.dir }.map { it.entry.path }
        var folders = 0
        repeat(3) {
            val next = mutableListOf<String>()
            for (folder in level) {
                if (!model.tree.expand(folder)) continue
                folders += 1
                next += model.tree.rows.filter { it.entry.dir && model.tree.parent(it.entry.path) == folder }.map { it.entry.path }
            }
            level = next
        }
        frames()
        out.put("tree3_ms", ms(t)).put("tree3_folders", folders).put("tree3_rows", model.tree.rows.size)
            .put("tree3_main_stall_ms", probe.stop())
        model.tree.rows.filter { it.depth == 0 && it.entry.dir }.map { it.entry.path }.forEach { model.tree.collapse(it) }

        // Search: time to the first result shown, and to the whole answer; five in a row.
        val search = CodeSearchModel(model, model.coordinator, activity.lifecycleScope)
        search.query = CodeQuery("ChatStore")
        val first = JSONArray()
        val done = JSONArray()
        repeat(5) {
            t = SystemClock.elapsedRealtimeNanos()
            search.run()
            while (search.results.isEmpty() && search.running) delay(1)
            frames()
            first.put(ms(t))
            while (search.running) delay(1)
            done.put(ms(t))
        }
        out.put("search_first_ms", first).put("search_done_ms", done).put("search_matches", search.matchCount)
            .put("search_files", search.results.size)

        // Typing: 200 keystrokes in the middle of the 5,000-line file through an input connection, as the IME's.
        model.phoneTab = CodePhoneTab.CODE
        model.show(TYPE_PATH, CodeSel.caret(CodePos(2_500, 0)))
        while (model.editor.lineCount < 5_000) delay(1)
        frames()
        val ime = CodeInputConnection(activity.window.decorView, model.editor, model::perform)
        val metrics = Frames(activity.window)
        probe.start()
        metrics.start()
        val keys = mutableListOf<Double>()
        repeat(200) {
            frames(1)
            val k = SystemClock.elapsedRealtimeNanos()
            ime.commitText("x", 1) // l10n-ok: a key the perf fixture types, never shown
            keys += ms(k)
            delay(30)
        }
        delay(400)
        out.put("type5000_key_ms", summary(keys)).put("type5000_frame_ui_ms", summary(metrics.stop()))
            .put("type5000_main_stall_ms", probe.stop())

        // 20,000 lines: open at the last screen while keys arrive every 8 ms; then 50 keystrokes there.
        probe.start()
        metrics.start()
        val typist = Typist(ime)
        typist.start(everyMillis = 8, forMillis = 600)
        t = SystemClock.elapsedRealtimeNanos()
        model.show(HIGHLIGHT_PATH, CodeSel.caret(CodePos(19_999, 0)))
        frames()
        out.put("highlight20000_open_ms", ms(t))
        delay(700)
        out.put("highlight20000_during_key_ms", summary(typist.latencies())).put("highlight20000_main_stall_ms", probe.stop())
            .put("highlight20000_open_frame_ui_ms", summary(metrics.stop()))
        probe.start()
        metrics.start()
        keys.clear()
        repeat(50) {
            frames(1)
            val k = SystemClock.elapsedRealtimeNanos()
            ime.commitText("x", 1) // l10n-ok: a key the perf fixture types, never shown
            keys += ms(k)
            delay(30)
        }
        delay(400)
        out.put("highlight20000_after_key_ms", summary(keys)).put("highlight20000_after_frame_ui_ms", summary(metrics.stop()))
            .put("highlight20000_after_main_stall_ms", probe.stop())

        // Leave the project as it opened (no tabs, Senko tab), so the next launch measures the same thing.
        model.flush()
        for (tab in model.tabs.toList()) model.closeTab(tab.id)
        model.phoneTab = CodePhoneTab.SENKO
        delay(1_000)
        File(activity.filesDir, "code-gate.jsonl").appendText(out.toString() + "\n")
    }

    private suspend fun frames(count: Int = 2) = repeat(count) {
        suspendCancellableCoroutine { c -> Choreographer.getInstance().postFrameCallback { c.resume(Unit) } }
    }

    private fun ms(since: Long) = Math.round((SystemClock.elapsedRealtimeNanos() - since) / 10_000.0) / 100.0

    private fun summary(values: List<Double>): JSONObject {
        val sorted = values.sorted()
        if (sorted.isEmpty()) return JSONObject()
        fun at(q: Double) = sorted[minOf(sorted.size - 1, Math.round((sorted.size - 1) * q).toInt())]
        return JSONObject().put("n", sorted.size).put("median", at(0.5)).put("p95", at(0.95)).put("max", sorted.last())
    }

    /** How late the main thread runs work posted to it every 4 ms: the longest wait any keystroke or frame had. */
    private class Probe {
        private val main = Handler(Looper.getMainLooper())
        @Volatile private var running = false
        @Volatile private var worst = 0L

        fun start() {
            worst = 0
            running = true
            Thread {
                while (running) {
                    val posted = SystemClock.elapsedRealtimeNanos()
                    main.post { worst = maxOf(worst, SystemClock.elapsedRealtimeNanos() - posted) }
                    Thread.sleep(4)
                }
            }.start()
        }

        fun stop(): Double {
            running = false
            return Math.round(worst / 10_000.0) / 100.0
        }
    }

    /** Keystrokes posted to the main thread from another thread, each timed from when it was posted to when it ran. */
    private class Typist(private val ime: CodeInputConnection) {
        private val main = Handler(Looper.getMainLooper())
        private val values = java.util.Collections.synchronizedList(mutableListOf<Double>())

        fun latencies(): List<Double> = synchronized(values) { values.toList() }

        fun start(everyMillis: Long, forMillis: Long) {
            Thread {
                val end = SystemClock.elapsedRealtime() + forMillis
                while (SystemClock.elapsedRealtime() < end) {
                    val posted = SystemClock.elapsedRealtimeNanos()
                    main.post {
                        ime.commitText("y", 1) // l10n-ok: a key the perf fixture types, never shown
                        values += Math.round((SystemClock.elapsedRealtimeNanos() - posted) / 10_000.0) / 100.0
                    }
                    Thread.sleep(everyMillis)
                }
            }.start()
        }
    }

    /** The UI thread's share of each frame drawn (input, animation and composition, layout, draw), from FrameMetrics. */
    private class Frames(private val window: Window) {
        private val thread = HandlerThread("code-gate-frames").apply { start() }
        private val values = java.util.Collections.synchronizedList(mutableListOf<Double>())
        private val listener = Window.OnFrameMetricsAvailableListener { _, metrics, _ ->
            val ns = metrics.getMetric(FrameMetrics.INPUT_HANDLING_DURATION) + metrics.getMetric(FrameMetrics.ANIMATION_DURATION) +
                metrics.getMetric(FrameMetrics.LAYOUT_MEASURE_DURATION) + metrics.getMetric(FrameMetrics.DRAW_DURATION)
            values += Math.round(ns / 10_000.0) / 100.0
        }

        fun start() {
            values.clear()
            window.addOnFrameMetricsAvailableListener(listener, Handler(thread.looper))
        }

        fun stop(): List<Double> {
            window.removeOnFrameMetricsAvailableListener(listener)
            return synchronized(values) { values.toList() }
        }
    }
}
