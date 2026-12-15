package com.usesenko.app.images

/**
 * The canvas's strokes against the model's revisions (pure; iOS twin: the version and gesture state ImagesEditorView
 * captures when a stroke begins). Each stroke captures the identity it began on and its [context] (the path, transform
 * target and hit it was drawn against); it commits with that identity as its draft, so an edit that arrives meanwhile
 * (Senko, undo) makes it stale instead of being written over.
 *
 * One exception keeps quick drawing working: a [Stroke.rebasable] stroke (Brush, Select — their params don't depend on
 * the document) that began while the canvas's own previous stroke was still being committed may follow that commit's
 * revision, and only that one ([committed] records it). Such a stroke ending while the commit is still running is queued
 * (one at most) and runs when it finishes ([next]). Paths and Move strokes never rebase: a change under them cancels them.
 * Thread-safe: [committed] is called from the model's worker.
 */
class ImagesStrokes<T> {
    class Stroke<T>(val id: Int, val identity: ImageIdentity?, val context: T, val rebasable: Boolean)

    sealed interface End<T> {
        val stroke: Stroke<T>
        /** Commit now with [draft] (the stroke's identity, or the canvas commit it follows). */
        data class Run<T>(override val stroke: Stroke<T>, val draft: ImageIdentity) : End<T>
        /** The canvas's previous commit is still running: this one runs after it ([next]). */
        data class Queued<T>(override val stroke: Stroke<T>) : End<T>
        /** Stale (the image changed under it) or no room to queue: drop it and its ink. */
        data class Cancelled<T>(override val stroke: Stroke<T>) : End<T>
    }

    private var ids = 0
    /** The canvas's own commits: the identity each rebasable commit started on → the one it produced. */
    private val rebases = LinkedHashMap<ImageIdentity, ImageIdentity>()
    /** The draft of the rebasable commit in flight, if any. */
    var running: ImageIdentity? = null
        @Synchronized get
        private set
    var queued: Stroke<T>? = null
        @Synchronized get
        private set

    @Synchronized fun begin(identity: ImageIdentity?, context: T, rebasable: Boolean): Stroke<T> = Stroke(++ids, identity, context, rebasable)

    /** The identity the stroke may commit on, given the model's [current] one; null when stale. */
    @Synchronized fun draft(stroke: Stroke<T>, current: ImageIdentity?): ImageIdentity? {
        val base = stroke.identity ?: return null
        if (current == base) return current
        if (!stroke.rebasable) return null
        var at = base
        repeat(rebases.size) { at = rebases[at] ?: return null; if (at == current) return current }
        return null
    }

    /** Whether the stroke may go on: not stale, or its base is the canvas commit still running (decided when it ends). */
    @Synchronized fun valid(stroke: Stroke<T>, current: ImageIdentity?): Boolean =
        draft(stroke, current) != null || (stroke.rebasable && running != null && follows(stroke, running!!))

    private fun follows(stroke: Stroke<T>, target: ImageIdentity): Boolean {
        var at = stroke.identity ?: return false
        if (at == target) return true
        repeat(rebases.size) { at = rebases[at] ?: return false; if (at == target) return true }
        return false
    }

    /** The stroke ended with the model at [current] and [busy]. */
    @Synchronized fun end(stroke: Stroke<T>, current: ImageIdentity?, busy: Boolean): End<T> {
        if (busy || running != null) {
            if (!stroke.rebasable || queued != null || !valid(stroke, current)) return End.Cancelled(stroke)
            queued = stroke
            return End.Queued(stroke)
        }
        return run(stroke, current)
    }

    /** The model may be free: the queued stroke, to run (or drop when stale), if it can go now. */
    @Synchronized fun next(current: ImageIdentity?, busy: Boolean): End<T>? {
        if (busy || running != null) return null
        val stroke = queued ?: return null
        queued = null
        return run(stroke, current)
    }

    private fun run(stroke: Stroke<T>, current: ImageIdentity?): End<T> {
        val draft = draft(stroke, current) ?: return End.Cancelled(stroke)
        if (stroke.rebasable) running = draft
        return End.Run(stroke, draft)
    }

    /**
     * The rebasable commit begun on [from] finished: [to] is the identity it produced, or null when it failed (stale) or
     * was dropped. Only a successful commit can be followed; after a failure a stroke still on [from] is stale.
     */
    @Synchronized fun committed(from: ImageIdentity, to: ImageIdentity?) {
        if (running == from) running = null
        if (to != null && to != from) {
            rebases[from] = to
            while (rebases.size > 16) rebases.remove(rebases.keys.first())
        }
    }
}
