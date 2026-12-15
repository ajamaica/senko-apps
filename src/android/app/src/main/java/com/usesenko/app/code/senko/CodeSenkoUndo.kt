package com.usesenko.app.code.senko

import androidx.annotation.MainThread
import com.usesenko.app.code.core.CodeCommandResult
import com.usesenko.app.code.core.CodeFileKind
import com.usesenko.app.code.core.CodeOrigin
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSession
import com.usesenko.app.code.core.CodeTextEdit
import com.usesenko.app.code.senko.cards.CodeDiffCard
import com.usesenko.app.code.senko.cards.CodeUndoRefusal
import com.usesenko.app.code.ui.engineEdited
import com.usesenko.app.ui.editor.panel.EditorPanelUndo
import kotlin.math.abs
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** An Undo that wrote nothing, and why. */
class CodeUndoRefused(val refusal: CodeUndoRefusal) : Exception()

/**
 * Takes back Senko's edits of one file: a diff card's Undo. While the buffer is exactly as Senko left it (same open
 * buffer, at the card's `revisionAfter`, same text), the engine's own undo. Otherwise each hunk is found by its lines
 * (`before + new + after`) in the text as it is now, and replaced by `before + old + after` in one `senko` edit, so the
 * person's typing elsewhere stays; a hunk that can't be found (typed into, or gone) refuses, and nothing is written. A
 * cut-short diff has no hunks to find, so it undoes only at `revisionAfter`. Undo writes only the card's own path, which
 * the host recorded from a write it made inside the project. iOS twin: Code/Senko/CodeSenkoUndo.swift.
 */
@MainThread
object CodeSenkoUndo {
    /** How far from where it was a hunk is looked for when its lines occur more than once. */
    const val SEARCH_WINDOW = 200

    /** The new revision, or [CodeUndoRefused]. */
    suspend fun undo(card: CodeDiffCard, key: String, host: CodeEditorHost): Long =
        CodeMessageUndo.run(listOf(key to card), host).firstOrNull() ?: 0

    /** [text] with [card]'s hunks taken back, or null when one of them isn't found exactly once (near where it was). */
    fun reverted(card: CodeDiffCard, text: String): String? {
        if (card.truncated || card.hunks.isEmpty()) return null
        val lines = text.split("\n").toMutableList()
        class Spot(val start: Int, val count: Int, val replacement: List<String>)
        val spots = ArrayList<Spot>()
        for (hunk in card.hunks) {
            val block = hunk.before + hunk.new + hunk.after
            val replacement = hunk.before + hunk.old + hunk.after
            if (block.isEmpty()) {
                // Senko emptied the file: only an empty file takes it back.
                if (lines != listOf("")) return null
                spots += Spot(0, 1, replacement)
                continue
            }
            val at = locate(block, lines, hunk.newStart - hunk.before.size) ?: return null
            spots += Spot(at, block.size, replacement)
        }
        val sorted = spots.sortedBy { it.start }
        for (i in 0 until sorted.size - 1) if (sorted[i].start + sorted[i].count > sorted[i + 1].start) return null
        for (spot in sorted.asReversed()) {
            repeat(spot.count) { lines.removeAt(spot.start) }
            lines.addAll(spot.start, spot.replacement)
        }
        return lines.joinToString("\n")
    }

    /** Where [block] starts in [lines]: its one occurrence, or, among several, the one within [SEARCH_WINDOW] lines of [expected] when only one is. */
    fun locate(block: List<String>, lines: List<String>, expected: Int): Int? {
        if (block.isEmpty() || block.size > lines.size) return null
        val hits = ArrayList<Int>()
        for (start in 0..(lines.size - block.size)) {
            if (lines[start] != block[0]) continue
            if ((block.indices).all { lines[start + it] == block[it] }) hits += start
        }
        if (hits.size == 1) return hits[0]
        val near = hits.filter { abs(it - expected) <= SEARCH_WINDOW }
        return if (near.size == 1) near[0] else null
    }
}

/**
 * The panel's one Undo for a message: every file the message's diff cards changed, all or none. Each file is checked
 * first (and its change worked out off the main thread); then, with no suspension in between, each file takes one
 * `senko` edit (or one engine undo) and is saved. Pending suggestions and what commands changed aren't part of it. iOS
 * twin: CodeMessageUndo in Code/Senko/CodeSenkoUndo.swift.
 */
@MainThread
object CodeMessageUndo {
    /** [EditorPanelUndo.Available] when every card can be taken back, Unavailable when one can't, None when there is nothing to take back. */
    suspend fun check(keys: List<String>, host: CodeEditorHost): EditorPanelUndo {
        val cards = undoable(keys, host)
        if (cards.isEmpty()) return EditorPanelUndo.None
        return try {
            prepare(cards, host).forEach { it.release() }
            EditorPanelUndo.Available
        } catch (refused: CodeUndoRefused) {
            EditorPanelUndo.Unavailable(host.messageUndoUnavailableReason)
        }
    }

    /** Takes back every file of [keys]' cards, or none ([CodeUndoRefused]). The cards turn undone. */
    suspend fun undo(keys: List<String>, host: CodeEditorHost) {
        val cards = undoable(keys, host)
        if (cards.isEmpty()) throw CodeUndoRefused(CodeUndoRefusal.UNAVAILABLE)
        run(cards, host)
    }

    /** The cards of [keys] that still offer Undo, in order. */
    fun undoable(keys: List<String>, host: CodeEditorHost): List<Pair<String, CodeDiffCard>> =
        keys.mapNotNull { key -> host.cards.record(key)?.diff?.takeIf { it.undoable }?.let { key to it } }

    /** One file, ready to write: the buffer, the revision everything was worked out at, and what to do. */
    class Prepared(val path: String, val buffer: Long, val revision: Long, val engineUndo: Boolean, val edits: List<CodeTextEdit>,
                   val keys: List<String>, val release: () -> Unit)

    /** Checks and writes [cards] (all files, or nothing): the new revision of each file, in file order. */
    suspend fun run(cards: List<Pair<String, CodeDiffCard>>, host: CodeEditorHost): List<Long> {
        val files = prepare(cards, host)
        val session = host.session ?: throw CodeUndoRefused(CodeUndoRefusal.UNAVAILABLE)
        val results = ArrayList<Pair<Prepared, CodeCommandResult>>()
        try {
            // Every file is still at the revision its change was worked out at; from here on nothing suspends until all
            // are written, so no keystroke comes in between (they run on this thread).
            for (file in files) {
                if (runCatching { session.info(file.buffer).revision }.getOrNull() != file.revision) throw CodeUndoRefused(CodeUndoRefusal.CHANGED)
            }
            for (file in files) {
                val result = try {
                    if (file.engineUndo) {
                        session.undo(file.buffer, file.revision).also { host.engineUndosForTests += 1 }
                    } else {
                        session.edit(file.buffer, file.revision, file.edits, CodeOrigin.SENKO)
                    }
                } catch (failure: Exception) {
                    // The checks above held, so the engine refusing here is unexpected: take back what was written.
                    for ((written, back) in results.asReversed()) {
                        runCatching { session.undo(written.buffer, back.revision) }.onSuccess { host.workspace?.engineEdited(written.buffer, it) }
                    }
                    throw CodeUndoRefused(CodeUndoRefusal.FAILED)
                }
                host.workspace?.engineEdited(file.buffer, result)
                results += file to result
            }
            for ((file, _) in results) {
                for (key in file.keys) {
                    host.cards.setLive(key, null)
                    host.cards.update(key, null) { it.copy(diff = it.diff?.copy(state = CodeDiffCard.State.UNDONE, refusal = null)) }
                }
            }
            for ((file, result) in results) host.agentTools.saveAfterUndo(file.buffer, result.revision)
            return results.map { it.second.revision }
        } finally {
            files.forEach { it.release() }
        }
    }

    /** Works out each file's change (all must be possible), holding each file's buffer until `release`. */
    suspend fun prepare(cards: List<Pair<String, CodeDiffCard>>, host: CodeEditorHost): List<Prepared> {
        // Files in the order their first card came; cards of a file in order.
        val byPath = LinkedHashMap<String, MutableList<Pair<String, CodeDiffCard>>>()
        for (entry in cards) byPath.getOrPut(entry.second.path) { ArrayList() } += entry
        val ready = ArrayList<Prepared>()
        try {
            for ((path, ofFile) in byPath) ready += prepareFile(path, ofFile, host)
        } catch (failure: Throwable) {
            ready.forEach { it.release() }
            throw failure
        }
        return ready
    }

    private suspend fun prepareFile(path: String, cards: List<Pair<String, CodeDiffCard>>, host: CodeEditorHost): Prepared {
        val session = host.session
        if (session == null || !session.isOpen || !host.agentTools.isWritable(path)) throw CodeUndoRefused(CodeUndoRefusal.UNAVAILABLE)
        val opened = try {
            withContext(Dispatchers.IO) { session.openForAgent(path) }
        } catch (failure: Exception) {
            if (failure is CancellationException) throw failure
            throw CodeUndoRefused(CodeUndoRefusal.UNAVAILABLE)
        }
        val release = { session.releaseAgent(opened.buffer) }
        try {
            val info = session.info(opened.buffer)
            if (info.kind != CodeFileKind.TEXT) throw CodeUndoRefused(CodeUndoRefusal.UNAVAILABLE)
            val text = session.wholeText(opened.buffer)
            val keys = cards.map { it.first }
            // Exactly as Senko left it, in the very buffer it edited: the engine's own undo.
            val only = cards.singleOrNull()
            val live = only?.let { host.cards.live(it.first) }
            if (only != null && live != null && live.session === session && live.buffer == opened.buffer &&
                only.second.revisionAfter == info.revision && live.afterDigest == CodeAgentTools.digest(text)) {
                return Prepared(path, opened.buffer, info.revision, engineUndo = true, edits = emptyList(), keys = keys, release = release)
            }
            // Otherwise by the hunks, newest card first.
            var target = text
            for ((_, card) in cards.asReversed()) target = CodeSenkoUndo.reverted(card, target) ?: throw CodeUndoRefused(CodeUndoRefusal.CHANGED)
            val edits = CodeTextEdits.edits(text, target, session)
            return Prepared(path, opened.buffer, info.revision, engineUndo = false, edits = edits, keys = keys, release = release)
        } catch (failure: Throwable) {
            release()
            if (failure is CodeUndoRefused || failure is CancellationException) throw failure
            throw CodeUndoRefused(CodeUndoRefusal.UNAVAILABLE)
        }
    }
}

/**
 * The edits that turn one buffer text into another: one per changed run of lines (the engine's line diff, worked out off
 * the main thread), so a change elsewhere in the file is left alone; one edit of the whole changed span when the line
 * edits wouldn't give exactly `new`. iOS twin: CodeTextEdits in Code/Senko/CodeSenkoUndo.swift.
 */
object CodeTextEdits {
    suspend fun edits(old: String, new: String, session: CodeSession): List<CodeTextEdit> {
        if (old == new) return emptyList()
        val diff = withContext(Dispatchers.Default) { runCatching { session.textDiff(old, new, context = 0) }.getOrNull() }
        if (diff != null && !diff.truncated && diff.hunks.isNotEmpty()) {
            val lines = old.split("\n")
            val edits = diff.hunks.mapNotNull { edit(lines, it.oldStart, it.old.size, it.new) }
            if (edits.size == diff.hunks.size && apply(edits, old) == new) return edits
        }
        return listOf(span(old, new))
    }

    /** Lines `start until start+count` of [lines] replaced by [replacement], as an edit of the text they join to. */
    fun edit(lines: List<String>, start: Int, count: Int, replacement: List<String>): CodeTextEdit? {
        if (start < 0 || start + count > lines.size || lines.isEmpty()) return null
        fun end(line: Int) = CodePos(line, lines[line].length)
        val joined = replacement.joinToString("\n")
        if (count > 0 && replacement.isNotEmpty()) return CodeTextEdit(CodePos(start, 0), end(start + count - 1), joined)
        if (count == 0) {
            if (start < lines.size) return CodeTextEdit(CodePos(start, 0), CodePos(start, 0), joined + "\n")
            return CodeTextEdit(end(lines.size - 1), end(lines.size - 1), "\n" + joined)
        }
        // Lines deleted.
        if (start + count < lines.size) return CodeTextEdit(CodePos(start, 0), CodePos(start + count, 0), "")
        if (start > 0) return CodeTextEdit(end(start - 1), end(start + count - 1), "")
        return CodeTextEdit(CodePos(0, 0), end(lines.size - 1), "")
    }

    /** One edit from the first to the last character that differ. */
    fun span(old: String, new: String): CodeTextEdit {
        var prefix = 0
        while (prefix < old.length && prefix < new.length && old[prefix] == new[prefix]) prefix += 1
        // Not inside a surrogate pair.
        if (prefix > 0 && prefix < old.length && Character.isLowSurrogate(old[prefix])) prefix -= 1
        var suffix = 0
        while (suffix < old.length - prefix && suffix < new.length - prefix && old[old.length - 1 - suffix] == new[new.length - 1 - suffix]) suffix += 1
        if (suffix > 0 && old.length - suffix < old.length && Character.isLowSurrogate(old[old.length - suffix])) suffix -= 1
        val positions = CodeTextPositions(old)
        return CodeTextEdit(positions.position(prefix), positions.position(old.length - suffix), new.substring(prefix, new.length - suffix))
    }

    /** [edits] (ordered, not overlapping) applied to [text]. */
    fun apply(edits: List<CodeTextEdit>, text: String): String {
        val positions = CodeTextPositions(text)
        val out = StringBuilder(text)
        for (edit in edits.sortedWith(compareByDescending<CodeTextEdit> { it.start.line }.thenByDescending { it.start.col })) {
            val start = positions.offset(edit.start)
            val end = positions.offset(edit.end)
            if (start > end || end > out.length) continue
            out.replace(start, end, edit.text)
        }
        return out.toString()
    }
}
