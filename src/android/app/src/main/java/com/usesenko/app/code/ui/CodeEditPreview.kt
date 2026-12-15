package com.usesenko.app.code.ui

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.DriveFileMove
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.ArrowDownward
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.NoteAdd
import androidx.compose.material.icons.outlined.Remove
import androidx.compose.material.icons.outlined.Report
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.code.core.CodeApplyAnswer
import com.usesenko.app.code.core.CodeCodeAction
import com.usesenko.app.code.core.CodeEditPreview
import com.usesenko.app.code.core.CodeEditRefusal
import com.usesenko.app.code.core.CodeUntrustedText
import com.usesenko.app.code.core.refusal
import com.usesenko.app.code.senko.CodeActionCards
import com.usesenko.app.code.senko.cards.CodeLeftToRight
import com.usesenko.app.code.senko.cards.CodeVisibleText
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/** Sentences to show, one after another (a blank line between): each a resource and its arguments. */
data class CodeSentence(val parts: List<CodeServerText>) {
    constructor(res: Int, vararg args: Any) : this(listOf(CodeServerText(res, args.toList())))

    fun resolve(context: Context): String = parts.joinToString("\n\n") { it.resolve(context) }

    operator fun plus(other: CodeSentence) = CodeSentence(parts + other.parts)
}

/**
 * What the person reads for a refusal: the engine's code (never its message), the files it names shown plain (hidden
 * characters escaped), one per line. [closedPaths]: the named files with no open tab (their copy on the machine is what
 * the server read: "Sync and restart" updates it). iOS twin: CodeEditRefusal.message(closedPaths:).
 */
fun CodeEditRefusal.message(closedPaths: Set<String> = emptySet()): CodeSentence {
    val named = paths.joinToString("\n") { CodeVisibleText.plain(it) }
    return when (code) {
        "stale" -> {
            val first = if (paths.isEmpty()) CodeSentence(R.string.code_edit_stale) else CodeSentence(R.string.code_edit_stale_paths, named)
            when {
                paths.any { it in closedPaths } -> first + CodeSentence(R.string.code_edit_stale_closed)
                paths.isNotEmpty() -> first + CodeSentence(R.string.code_edit_try_again)
                else -> first
            }
        }
        "previewTruncated" -> CodeSentence(R.string.code_edit_preview_truncated)
        "tooLarge" -> if (paths.isEmpty()) CodeSentence(R.string.code_edit_too_large) else CodeSentence(R.string.code_edit_too_large_paths, named)
        "deletesFiles" -> CodeSentence(R.string.code_edit_deletes)
        "linkInPath" -> CodeSentence(R.string.code_edit_link, named)
        "badPath", "escapes" -> CodeSentence(R.string.code_edit_bad_path)
        "outsideProject" -> CodeSentence(R.string.code_edit_outside)
        "protectedPath" -> CodeSentence(R.string.code_edit_protected)
        "applyIncomplete" -> CodeSentence(R.string.code_edit_incomplete, named)
        "exists" -> CodeSentence(R.string.code_edit_exists, named)
        "notFile" -> CodeSentence(R.string.code_edit_not_file, named)
        "binary", "readOnly" -> CodeSentence(R.string.code_edit_read_only, named)
        "limit" -> CodeSentence(R.string.code_edit_limit, named)
        "badEdit" -> CodeSentence(R.string.code_edit_bad_edit)
        "busy" -> CodeSentence(R.string.code_edit_busy)
        "badRequest" -> CodeSentence(R.string.code_edit_bad_request)
        "noServer" -> CodeSentence(R.string.code_nav_needs_server)
        "noEdit" -> CodeSentence(R.string.code_edit_no_edit)
        else -> CodeSentence(R.string.code_edit_failed)
    }
}

/** Why a code action can't be chosen, said plainly (a server's reason as its plain text), or null when it can. */
fun CodeCodeAction.reason(): CodeSentence? {
    disabled?.let { return CodeSentence(R.string.code_actions_not_available, CodeUntrustedText.shown(it, CodeUntrustedText.ITEM_BYTES)) }
    val code = unavailable ?: return if (choosable) null else CodeSentence(R.string.code_edit_no_edit)
    return codeActionReason(code)
}

fun codeActionReason(code: String): CodeSentence = when (code) {
    "runsCommand" -> CodeSentence(R.string.code_actions_runs_command)
    "noEdit" -> CodeSentence(R.string.code_edit_no_edit)
    else -> CodeEditRefusal(code).message()
}

/**
 * A preview's display, prepared once off the main thread: one row per line of the sheet (each file's header, each change's
 * place, each side's title and its text in pieces of [CHUNK_LINES] lines, already escaped as [CodeVisibleText] shows it,
 * escapes in ember). Joined, a side's pieces are exactly its escaped text: never cut. Nothing is split or escaped while
 * drawing. iOS twin: CodeEditPreviewDisplay.
 */
class CodeEditPreviewDisplay(val rows: List<Row>) {
    sealed interface Row {
        class File(val index: Int, val op: CodeEditPreview.Op, val path: AnnotatedString, val newPath: AnnotatedString?, val open: Boolean,
                   val edits: Int) : Row
        class Place(val file: Int, val change: Int, val line: Int, val col: Int) : Row
        class Side(val file: Int, val change: Int, val removed: Boolean, val empty: Boolean) : Row
        class Text(val file: Int, val change: Int, val removed: Boolean, val piece: Int, val shown: AnnotatedString) : Row
        class More(val file: Int) : Row
        data object Gap : Row
    }

    override fun toString(): String = "CodeEditPreviewDisplay(${rows.size})"

    companion object {
        const val CHUNK_LINES = 40
        const val CHUNK_CHARACTERS = 2_000

        /** Prepared off the main thread ([escapes] colours the escapes). */
        fun of(preview: CodeEditPreview, escapes: androidx.compose.ui.graphics.Color): CodeEditPreviewDisplay {
            val rows = ArrayList<Row>()
            preview.files.forEachIndexed { index, file ->
                rows += Row.File(index, file.op, CodeVisibleText.annotated(file.path, escapes), file.newPath?.let { CodeVisibleText.annotated(it, escapes) },
                    file.open, file.edits)
                file.changes.forEachIndexed { number, change ->
                    rows += Row.Place(index, number, change.start.line + 1, change.start.col + 1)
                    for ((removed, text) in listOf(true to change.old, false to change.new)) {
                        rows += Row.Side(index, number, removed, text.isEmpty())
                        if (text.isNotEmpty()) pieces(text).forEachIndexed { piece, part ->
                            rows += Row.Text(index, number, removed, piece, CodeVisibleText.annotated(part, escapes))
                        }
                    }
                }
                if (file.more) rows += Row.More(index)
                rows += Row.Gap
            }
            return CodeEditPreviewDisplay(rows)
        }

        /**
         * [text] in pieces of at most [CHUNK_LINES] lines and about [CHUNK_CHARACTERS] characters (a single long line from a
         * server, minified text, is never one row laid out whole); joined back they are [text] exactly. A cut inside a line
         * comes only on a grapheme-cluster boundary (the platform's rules: a flag, a skin-tone or joined emoji, Hangul jamo
         * stay whole; final fix wave, ruling 6), never splits a surrogate pair, never comes before a combining mark, and
         * never leaves spaces at a piece's end (they would show as trailing spaces), so each piece escapes as it does in the
         * whole text.
         */
        fun pieces(text: String): List<String> {
            val clusters by lazy(LazyThreadSafetyMode.NONE) { java.text.BreakIterator.getCharacterInstance().apply { setText(text) } }
            val out = ArrayList<String>()
            var start = 0
            var lines = 0
            var i = 0
            while (i < text.length) {
                val c = text[i]
                i += 1
                if (c == '\n') lines += 1
                if (lines < CHUNK_LINES && i - start < CHUNK_CHARACTERS) continue
                var cut = i
                if (c != '\n') {
                    // Not after spaces (they'd be drawn as trailing): back to the last other character, if there is one.
                    var back = cut
                    while (back > start + 1 && (text[back - 1] == ' ' || text[back - 1] == '\t')) back -= 1
                    if (back > start + 1) cut = back
                    // Not inside a pair, not before a mark: a few characters more.
                    while (cut < text.length && cut - start < CHUNK_CHARACTERS + 32 &&
                        (Character.isLowSurrogate(text[cut]) || isMark(text.codePointAt(cut)))) cut += 1
                    // On a grapheme-cluster boundary: the next one (within the same few characters more), else the one
                    // before; a cluster longer than that stays whole in its piece.
                    if (cut < text.length && !clusters.isBoundary(cut)) {
                        val next = clusters.following(cut)
                        val before = clusters.preceding(cut)
                        cut = if (next - start <= CHUNK_CHARACTERS + 32 || before <= start) next else before
                    }
                }
                out += text.substring(start, cut)
                start = cut
                i = cut
                lines = 0
            }
            if (start < text.length || out.isEmpty()) out += text.substring(start)
            return out
        }

        private fun isMark(cp: Int): Boolean = when (Character.getType(cp)) {
            Character.NON_SPACING_MARK.toInt(), Character.COMBINING_SPACING_MARK.toInt(), Character.ENCLOSING_MARK.toInt() -> true
            else -> cp == 0x200D || cp in 0xFE00..0xFE0F
        }
    }
}

/**
 * The gate in front of a language server's edit (a rename, a code action's edit): Apply acts only on a preview the person
 * has had in front of them (the list's end on screen, nothing left unlisted, at least [armDelayMs] since the content last
 * changed) and only once (single shot, single flight). It passes only the preview's handle; every refusal comes back as a
 * [CodeEditRefusal]. A new preview (after Try again) is a new version: read again, re-armed, with a "this changed" notice.
 * A sheet drawn anew over the same gate (a recreation) must be read to the end again ([attached]). Main thread. iOS
 * twin: CodeEditPreviewGate.
 */
class CodeEditPreviewGate(
    private val clock: () -> Long = { System.nanoTime() / 1_000_000 },
    val armDelayMs: Long = CodeActionCards.REARM_MILLIS,
    /** Where the display is prepared (tests may hold it). */
    private val prepare: CoroutineDispatcher = Dispatchers.Default,
) {
    sealed interface Phase {
        data object Empty : Phase
        class Ready(val preview: CodeEditPreview) : Phase
        data object Applying : Phase
        data object Applied : Phase
        data class Refused(val refusal: CodeEditRefusal) : Phase
    }

    var phase by mutableStateOf<Phase>(Phase.Empty)
        private set
    /** Bumped each time what the sheet shows changes. */
    var version by mutableIntStateOf(0)
        private set
    /** The list's end has been on screen for this version. */
    var seenEnd by mutableStateOf(false)
        private set
    /** The content changed since an earlier version was shown ("review it again"). */
    var changed by mutableStateOf(false)
        private set
    var display by mutableStateOf<CodeEditPreviewDisplay?>(null)
        private set
    private var shownBefore = false
    private var laid: Pair<Int, Long>? = null
    /** The handles this gate already applied (or tried to): never twice. */
    private val used = HashSet<String>()

    val preview: CodeEditPreview? get() = (phase as? Phase.Ready)?.preview

    /**
     * A preview to show: its display prepared off the main thread first, then shown as a new version. False when the gate
     * moved on meanwhile (cleared, refused, another preview): nothing is shown.
     */
    suspend fun show(preview: CodeEditPreview, escapes: androidx.compose.ui.graphics.Color): Boolean {
        val before = version
        val prepared = withContext(prepare) { CodeEditPreviewDisplay.of(preview, escapes) }
        if (version != before) return false
        show(preview, prepared)
        return true
    }

    fun show(preview: CodeEditPreview, display: CodeEditPreviewDisplay) {
        this.display = display
        changed = shownBefore
        shownBefore = true
        version += 1
        seenEnd = false
        laid = null
        phase = Phase.Ready(preview)
    }

    /** The sheet showed something else in the gate's place (a refusal): the next preview is a change. */
    fun shownOther() { shownBefore = true }

    fun refuse(refusal: CodeEditRefusal) {
        display = null
        version += 1
        seenEnd = false
        laid = null
        phase = Phase.Refused(refusal)
    }

    /** The preview went away (a new request is being made). */
    fun clear() {
        display = null
        version += 1
        seenEnd = false
        laid = null
        phase = Phase.Empty
    }

    /** A view of the gate was (re)created: what it showed before doesn't count; read to the end and wait again. */
    fun attached() {
        seenEnd = false
        laid = null
    }

    /** The sheet laid [version] out (its first report starts the wait). */
    fun laidOut(version: Int) {
        if (laid?.first == version) return
        laid = version to clock()
    }

    fun armed(version: Int): Boolean {
        val at = laid ?: return false
        return at.first == version && clock() - at.second >= armDelayMs
    }

    /** The row after the last change came on screen while [version] shows. */
    fun endVisibility(visible: Boolean, version: Int) {
        if (!visible || version != this.version || phase !is Phase.Ready || seenEnd) return
        seenEnd = true
    }

    /** Why Apply is off, if it is (shown under the list). */
    sealed interface Hold {
        data class Unlisted(val count: Int) : Hold
        data object ReadToEnd : Hold
        data object Wait : Hold
        data object None : Hold
    }

    fun hold(version: Int): Hold {
        val preview = preview ?: return Hold.None
        if (version != this.version) return Hold.None
        if (!preview.listedWhole) return Hold.Unlisted(maxOf(preview.unlisted, 1))
        if (!seenEnd) return Hold.ReadToEnd
        if (!armed(version)) return Hold.Wait
        return Hold.None
    }

    /** Apply would act for [version] now. */
    fun canApply(version: Int): Boolean {
        val preview = preview ?: return false
        return version == this.version && preview.listedWhole && seenEnd && armed(version) && preview.preview !in used
    }

    /** The person's tap on Apply: once, by the preview's handle only. True when the edit was applied. */
    suspend fun apply(version: Int, apply: suspend (String) -> Result<CodeApplyAnswer>): Boolean {
        if (!canApply(version)) return false
        val preview = preview ?: return false
        used += preview.preview
        phase = Phase.Applying
        val result = apply(preview.preview)
        if (result.isSuccess) {
            phase = Phase.Applied
            return true
        }
        val refusal = result.refusal ?: CodeEditRefusal("failed")
        if (refusal == CodeEditRefusal.CLOSED) phase = Phase.Empty else refuse(refusal)
        return false
    }
}

/** The key of the end marker for [version]: made anew per version. */
private fun endKey(version: Int) = "code.edit.end.$version"

/**
 * A preview as the person reads it, as items of the sheet's one lazy list: the "changed" notice, the totals, the
 * too-large line, every row of the prepared display (drawn lazily, nothing escaped here), then the end marker as the list's
 * last item (so "seen the end" comes only from the person reaching it), and the hold line.
 */
fun LazyListScope.codeEditPreviewItems(gate: CodeEditPreviewGate, preview: CodeEditPreview, armTick: Int) {
    val version = gate.version
    if (gate.changed) item(key = "code.edit.changed.$version") {
        CodeEditNote(stringResource(R.string.code_edit_changed), Icons.Outlined.Sync, "code.edit.changed", strong = true)
    }
    item(key = "code.edit.totals.$version") {
        Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 6.dp).semantics(mergeDescendants = true) {}.testTag("code.edit.totals"),
            horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.ContentCopy, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(stringResource(R.string.code_action_files, preview.fileCount), style = MaterialTheme.typography.titleSmall)
            Icon(Icons.Outlined.Edit, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(stringResource(R.string.code_edit_changes, preview.editCount), style = MaterialTheme.typography.titleSmall)
        }
    }
    if (!preview.listedWhole) item(key = "code.edit.unlisted.$version") {
        val count = maxOf(preview.unlisted, 1)
        CodeEditNote(pluralStringResource(R.plurals.code_edit_unlisted, count, count), Icons.Outlined.WarningAmber, "code.edit.unlisted")
    }
    val rows = gate.display?.rows.orEmpty()
    items(rows.size, key = { "r$version.$it" }) { index -> CodeEditPreviewRow(rows[index]) }
    // The list's last row: on screen only once the person has reached it.
    item(key = endKey(version)) { Spacer(Modifier.fillMaxWidth().height(1.dp).testTag("code.edit.end")) }
}

/** Why Apply is off while the list wasn't read to its end: under the list, above the buttons (always on screen). */
@Composable
fun CodeEditHoldLine(gate: CodeEditPreviewGate, armTick: Int) {
    @Suppress("UNUSED_EXPRESSION") armTick
    if (gate.preview != null && gate.hold(gate.version) == CodeEditPreviewGate.Hold.ReadToEnd) {
        CodeEditNote(stringResource(R.string.code_action_scroll_hint), Icons.Outlined.ArrowDownward, "code.edit.more", quiet = true)
    }
}

/**
 * Watches the sheet's list for the gate: the end marker on screen (inside the viewport, not merely composed) counts as
 * read for the version shown; the first layout starts the one-second wait; [armed] runs once it passed (to redraw).
 */
@Composable
fun CodeEditPreviewWatch(gate: CodeEditPreviewGate, list: LazyListState, onArmed: () -> Unit) {
    DisposableEffect(gate) {
        gate.attached()
        onDispose { }
    }
    val version = gate.version
    LaunchedEffect(gate, version) {
        if (gate.preview == null) return@LaunchedEffect
        withFrameNanos { }
        gate.laidOut(version)
        delay(gate.armDelayMs + 50)
        onArmed()
    }
    LaunchedEffect(gate, version) {
        snapshotFlow {
            val info = list.layoutInfo
            // The 1 dp marker inside the viewport; or the list at its very end with the marker laid out last (TalkBack
            // stops on the last text row, and scroll rounding may leave the marker a pixel out: final review M4).
            info.visibleItemsInfo.any { it.key == endKey(version) && it.offset < info.viewportEndOffset && it.offset + it.size > info.viewportStartOffset } ||
                (!list.canScrollForward && info.visibleItemsInfo.lastOrNull()?.key == endKey(version))
        }.collect { gate.endVisibility(it, version) }
    }
}

/** One row of a preview, drawn from its prepared text (never escaped or split here). */
@Composable
private fun CodeEditPreviewRow(row: CodeEditPreviewDisplay.Row) {
    val secondary = MaterialTheme.colorScheme.onSurfaceVariant
    when (row) {
        is CodeEditPreviewDisplay.Row.File -> Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(top = if (row.index == 0) 0.dp else 6.dp)
            .senkoCard().padding(SenkoSpace.s10).testTag("code.edit.file.${row.index}"),
            verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Icon(opIcon(row.op), null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.primary)
                Text(stringResource(opTitle(row.op)), Modifier.weight(1f), style = MaterialTheme.typography.labelLarge)
                Text(stringResource(R.string.code_edit_changes, row.edits), style = MaterialTheme.typography.bodySmall, color = secondary)
            }
            CodeEditExactText(row.path, "code.edit.file.${row.index}.path")
            if (row.op == CodeEditPreview.Op.RENAME && row.newPath != null) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Outlined.ArrowDownward, null, Modifier.size(SenkoIconSize.inline), tint = secondary)
                    Spacer(Modifier.width(4.dp))
                    Text(stringResource(R.string.code_rename_new), style = MaterialTheme.typography.bodySmall, color = secondary)
                }
                CodeEditExactText(row.newPath, "code.edit.file.${row.index}.newPath")
            }
            Text(stringResource(if (row.open) R.string.code_edit_open else R.string.code_edit_not_open), style = MaterialTheme.typography.bodySmall,
                color = secondary)
        }
        is CodeEditPreviewDisplay.Row.Place -> Text(stringResource(R.string.code_editor_caret, row.line, row.col),
            Modifier.padding(start = 22.dp, end = 16.dp, top = 8.dp), style = MaterialTheme.typography.labelMedium, color = secondary)
        is CodeEditPreviewDisplay.Row.Side -> Column(Modifier.padding(start = 22.dp, end = 16.dp, top = 4.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(if (row.removed) Icons.Outlined.Remove else Icons.Outlined.Add, null, Modifier.size(SenkoIconSize.inline), tint = secondary)
                Spacer(Modifier.width(4.dp))
                Text(stringResource(if (row.removed) R.string.code_edit_removed else R.string.code_git_added), style = MaterialTheme.typography.labelSmall,
                    color = secondary)
            }
            if (row.empty) Text(stringResource(R.string.code_edit_nothing), Modifier.testTag(sideTag(row.file, row.change, row.removed)),
                style = MaterialTheme.typography.bodySmall, fontStyle = FontStyle.Italic, color = secondary)
        }
        is CodeEditPreviewDisplay.Row.Text -> Column(Modifier.padding(start = 22.dp, end = 16.dp)) {
            val side = sideTag(row.file, row.change, row.removed)
            CodeEditExactText(row.shown, if (row.piece == 0) side else "$side.${row.piece}")
        }
        is CodeEditPreviewDisplay.Row.More -> Text(stringResource(R.string.code_edit_more), Modifier.padding(start = 22.dp, end = 16.dp, top = 6.dp),
            style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary, fontWeight = FontWeight.Medium)
        CodeEditPreviewDisplay.Row.Gap -> Spacer(Modifier.height(10.dp))
    }
}

private fun sideTag(file: Int, change: Int, removed: Boolean) = "code.edit.file.$file.change.$change.${if (removed) "old" else "new"}"

/** Already-escaped text, drawn as is: monospaced, left to right, wrapped, never cut. */
@Composable
private fun CodeEditExactText(text: AnnotatedString, tag: String) {
    CodeLeftToRight {
        Text(text, Modifier.fillMaxWidth().testTag(tag),
            style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace, textDirection = TextDirection.Ltr),
            color = MaterialTheme.colorScheme.onSurface, softWrap = true)
    }
}

private fun opIcon(op: CodeEditPreview.Op): ImageVector = when (op) {
    CodeEditPreview.Op.EDIT -> Icons.Outlined.Description
    CodeEditPreview.Op.CREATE -> Icons.Outlined.NoteAdd
    CodeEditPreview.Op.RENAME -> Icons.AutoMirrored.Outlined.DriveFileMove
}

private fun opTitle(op: CodeEditPreview.Op): Int = when (op) {
    CodeEditPreview.Op.EDIT -> R.string.code_editor_edited
    CodeEditPreview.Op.CREATE -> R.string.code_new_file
    CodeEditPreview.Op.RENAME -> R.string.code_git_renamed
}

/** A quiet or strong line with its icon. */
@Composable
fun CodeEditNote(text: String, icon: ImageVector, tag: String, strong: Boolean = false, quiet: Boolean = false) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp)
        .then(if (strong) Modifier.background(MaterialTheme.colorScheme.primary.copy(alpha = 0.12f), RoundedCornerShape(SenkoRadius.sm)) else Modifier)
        .padding(8.dp).semantics(mergeDescendants = true) {}.testTag(tag), verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(icon, null, Modifier.size(SenkoIconSize.control), tint = if (quiet) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.primary)
        Text(text, style = MaterialTheme.typography.bodySmall,
            color = if (quiet) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface)
    }
}

/** A refusal said plainly, its code in the tag (`code.edit.refused.<code>`). */
@Composable
fun CodeEditRefusalView(message: String, code: String) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp)
        .background(MaterialTheme.colorScheme.primary.copy(alpha = SenkoOpacity.bannerTint), RoundedCornerShape(SenkoRadius.sm)).padding(SenkoSpace.s10)
        .semantics(mergeDescendants = true) {}.testTag("code.edit.refused.$code"), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(if (code == "applyIncomplete") Icons.Outlined.Report else Icons.Outlined.ErrorOutline, null, Modifier.size(SenkoIconSize.control),
            tint = MaterialTheme.colorScheme.primary)
        Text(message, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurface)
    }
}

/** A button of the edit sheets: icon and label always (no text-only button), primary or secondary, on one line. */
@Composable
// style: exception (Style composition: composes SenkoActionButton with the sheet's tag; draws no control look of its own)
fun CodeEditButton(label: Int, icon: ImageVector, tag: String, primary: Boolean = false, enabled: Boolean = true, onClick: () -> Unit) {
    SenkoActionButton(stringResource(label), icon, onClick, kind = if (primary) SenkoActionKind.Primary else SenkoActionKind.Secondary,
        enabled = enabled, singleLine = true, modifier = Modifier.testTag(tag))
}

/** A progress line ("Asking the language server…"). */
@Composable
fun CodeEditProgress(text: String, tag: String) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 10.dp).testTag(tag), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        SenkoSpinner()
        Text(text, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}
