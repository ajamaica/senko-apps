package com.usesenko.app.code.ui

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Lightbulb
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.code.core.CodeCodeAction
import com.usesenko.app.code.core.CodeFileKind
import com.usesenko.app.code.core.CodeLspAnswer
import com.usesenko.app.code.core.CodeLspKind
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSel
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * The gutter's lightbulb: the caret's line has code actions the person can choose; [end] is the line's end its ask used;
 * [marks] the line's diagnostics when asked (it is asked again when they change, never for an update that left this line
 * as it was: final fix wave, ruling 2).
 */
data class CodeLightbulb(val tab: Long, val revision: Long, val line: Int, val end: CodePos, val marks: List<CodeDiagnosticMark> = emptyList()) {
    /** The range the bulb's own ask used (a tap asks exactly this again). */
    val range: CodeSel get() = CodeSel(CodePos(line, 0), end)
}

/** How long the caret rests on a line before its actions are asked. */
internal const val LIGHTBULB_DEBOUNCE_MS = 400L

/**
 * The lightbulb in the gutter (Phase 5 Task 9c): when the caret settles on a line, a running server is asked once for that
 * line's code actions (after a pause, off the main thread, a newer line, tab or revision cancelling the older ask and its
 * ticket); if any can be chosen, a lightbulb shows beside the line, and its tap opens the same list Ctrl+. opens, for
 * exactly the range the bulb's ask used. Nothing is asked with no running server, while the peek shows, or per keystroke;
 * an answer is used only for the tab, revision and line it was asked for. iOS twin: Code/UI/CodeLightbulb.swift.
 */
fun CodeWorkspaceModel.lightbulbSoon() {
    val tab = active
    val service = language
    val caret = editor.selections.singleOrNull()?.head
    val cache = tab?.let { caches[it.id] }
    if (closed || peekShown || !serverRunning || tab == null || tab.kind != CodeFileKind.TEXT || tab.buffer == 0L || service == null ||
        caret == null || cache == null || editor.cache !== cache || !editable(tab) || unsaved != null) return clearLightbulb()
    val end = CodePos(caret.line, cache.wholeText(caret.line).length)
    val key = CodeLightbulb(tab.id, tab.revision, caret.line, end,
        diagnostics.marks(tab.path).filter { it.start.line <= caret.line && caret.line <= it.end.line })
    if (lightbulb == key || lightbulbAsked == key) return
    if (lightbulb != null) lightbulb = null
    lightbulbJob?.cancel()
    lightbulbAsked = key
    val buffer = tab.buffer
    lightbulbJob = scope.launch {
        delay(LIGHTBULB_DEBOUNCE_MS)
        // Still a tab that takes edits after the pause (recovered edits or a pending close make its actions moot).
        val settled = active
        if (settled == null || settled.id != key.tab || settled.revision != key.revision || !editable(settled) || unsaved != null || peekShown) {
            lightbulbAsked = null
            return@launch
        }
        val answer = service.request(buffer, key.revision, CodePos(key.line, 0), CodeLspKind.CodeActions(key.end))
        val choosable = if (answer is CodeLspAnswer.Result && !answer.stale && answer.revision == key.revision) {
            withContext(Dispatchers.Default) { CodeCodeAction.list(answer.json).orEmpty().any { it.choosable } }
        } else false
        val now = active
        if (!isActive || lightbulbAsked != key || now == null || now.id != key.tab || now.revision != key.revision ||
            editor.selections.singleOrNull()?.head?.line != key.line || peekShown) return@launch
        lightbulb = if (choosable) key else null
    }
}

fun CodeWorkspaceModel.clearLightbulb() {
    lightbulbJob?.cancel()
    lightbulbJob = null
    lightbulbAsked = null
    if (lightbulb != null) lightbulb = null
}

/** The lightbulb was tapped: the code-actions list for exactly the range the bulb asked about. */
fun CodeWorkspaceModel.openLightbulb() {
    val shown = lightbulb ?: return
    if (shown.tab != activeTab || active?.revision != shown.revision || editor.selections.singleOrNull()?.head?.line != shown.line) return
    startCodeActions(range = shown.range)
}

/** The width of the gutter's lightbulb lane (also its button's width): a 48 dp tap target clear of the line numbers. */
internal val LIGHTBULB_LANE = 48.dp

/**
 * The gutter's lightbulb button (an approved icon-only gutter marker, with its spoken label "Code actions"): a 48 dp tap
 * target in the gutter's own lane, left of the line numbers, centred on its line. Its place is worked out in the layout
 * pass from the editor's scroll position, so it follows every scroll without a recomposition; a line off screen places
 * nothing (no bulb, nothing to tap). `code.editor.lightbulb`.
 */
@Composable
// style: exception (Style composition: composes SenkoIconButton (ember) placed on its line in the gutter's lane; draws no control look of its own)
fun CodeLightbulbButton(model: CodeWorkspaceModel) {
    val shown = model.lightbulb ?: return
    val editor = model.editor
    if (shown.tab != model.activeTab || model.peekShown || model.active?.revision != shown.revision || !model.serverRunning) return
    val label = stringResource(R.string.code_lightbulb_label, shown.line + 1)
    SenkoIconButton(Icons.Filled.Lightbulb, label, { model.openLightbulb() }, selected = null, tone = SenkoIconTone.Ember,
        modifier = Modifier
            .layout { measurable, constraints ->
                val placeable = measurable.measure(constraints)
                val lh = editor.lineHeight
                val top = shown.line * lh - editor.scrollY + lh / 2f - placeable.height / 2f
                val viewport = editor.viewport.height
                layout(placeable.width, placeable.height) {
                    // On screen only while its line is (its centre inside the editor).
                    val centre = shown.line * lh - editor.scrollY + lh / 2f
                    if (lh > 0f && centre >= 0f && centre <= viewport) placeable.place(0, top.roundToInt())
                }
            }
            .testTag("code.editor.lightbulb"))
}
