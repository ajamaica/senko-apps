package com.usesenko.app.videos.ask

import org.json.JSONArray
import org.json.JSONObject

/**
 * A Videos editor for Ask Senko's JVM tests: the "Transport fixture" (a 6 s matte, clip 1 on V1, under a 2 s title, clip 2
 * on V2, at 24 fps) with an engine History that keeps the adapter's rules (`history_*` in senko-videos tests/history.rs):
 * - Every History push (an edit, a batch with a project change, a squash) moves `history.serial` by one; undo, the limit's
 *   trim and a selection never do. A batch that only moves editor state (a selection) is a revision, no step.
 * - `batch` is all or nothing: a failing command puts the project back and fails `Command index:i (id) failed: …`.
 * - `historyMark` remembers the project and History's length (no revision); `historySquash` folds every step since it into
 *   one step (one revision), or answers `squashed:false` with nothing pushed; a mark the limit trimmed out is an error, and
 *   the squash always uses the mark up; `historyUnmark` drops it at any revision and never fails.
 * - Every write goes out at an expected revision and is refused stale ("This project changed…") when it moved.
 * - [historyLimitTest] is the adapter's device-test op: the limit lowered and History trimmed now.
 *
 * The editor and the engine are apart, as in the app: [snapshot] is what the editor shows (Ask's [show] and the editor's own
 * refresh set it); [engine] is what the session holds. [outside] is the chat agent (action 16): it writes the engine only.
 * [agent] is the chat's senko-videos `run` routed through the host (action 16 while held), with the agent's version check.
 * Transport: [playing] and [parked] stand for VideosModel's playback and its parked playhead; the pause before Ask's first
 * change ([prepare]) commits the playhead, a revision with no History step ([commitPlayhead]).
 * The hold has an owner token, as VideosModel's (decks.AskHold): only the owner lets it go. Reads need no hold.
 */
class FakeVideosAskHost : VideosAskHost {
    data class Clip(val id: Long, val track: String, val start: Long, val end: Long, val name: String, val effects: List<String> = emptyList())
    data class Project(val clips: List<Clip>, val selection: List<Long>, val name: String = "Transport fixture")

    var project = Project(listOf(Clip(1, "V1", 0, 144, "Color Matte"), Clip(2, "V2", 0, 48, "Senko")), emptyList())
        private set
    private val past = mutableListOf<Pair<String, Project>>()
    private val redo = mutableListOf<Pair<String, Project>>()
    /** The adapter starts it at the History's length (empty here). */
    var serial = 0L
        private set
    var revision = 1L
        private set
    private var limit = 50
    /** The mark: the project at it and how many past steps were there (the trim moves it down; below 0 it is gone). */
    private var markProject: Project? = null
    private var markLength: Int? = null
    val marked: Boolean get() = markLength != null

    override var snapshot: JSONObject = JSONObject()
        private set
    override var commandList: JSONArray = JSONArray()
        private set
    override val projectTitle: String get() = snapshot.optJSONObject("project")?.optString("name").orEmpty()
    override var frame = 12L
    override var previewTarget: com.usesenko.app.videos.VideoPreviewTarget? = null

    override var busy = false
    override var holding = false
        private set
    /** Who holds the editor (the owner token). */
    var holder: Any? = null
        private set
    override val canHold: Boolean get() = !busy && !holding && open
    override var open = true

    var prepares = 0
    var releases = 0
    /** VideosModel's playback and its parked playhead (`pendingPlayhead`). */
    var playing = false
    var parked: Long? = null
    var parks = 0
    /** Every engine write, in order: `mark`, `batch[ids]`, `squash`, `unmark`, `undo`, `outside`, `agent[id]`. */
    val log = mutableListOf<String>()

    init { snapshot = engine() }

    val pastLabels: List<String> get() = past.map { it.first }
    val effects: List<String> get() = project.clips.flatMap { clip -> clip.effects.map { "${clip.id}:$it" } }

    /** The project as the engine holds it now (the inspect JSON). */
    fun engine(): JSONObject {
        val sequence = JSONObject()
            .put("settings", JSONObject().put("width", 1280).put("height", 720).put("frame_rate", JSONObject().put("num", 24).put("den", 1)))
            .put("durationFrames", 144).put("playhead", 12 * TICKS)
            .put("selection", JSONArray(project.selection))
        for (kind in listOf("video" to "V", "audio" to "A")) {
            val tracks = JSONArray()
            for (index in 1..2) {
                val label = kind.second + index
                if (kind.first == "audio" && index == 2) continue
                val items = JSONArray(project.clips.filter { it.track == label }.map { clip ->
                    JSONObject().put("clip", clip.id).put("name", clip.name).put("startFrame", clip.start).put("endFrame", clip.end)
                        .put("effects", JSONArray(clip.effects.map { JSONObject().put("effect", it) }))
                })
                tracks.put(JSONObject().put("id", index).put("name", label).put("items", items).put("transitions", JSONArray()))
            }
            sequence.put(kind.first, tracks)
        }
        return JSONObject().put("revision", revision).put("version", "v$revision")
            .put("project", JSONObject().put("name", project.name).put("dirty", false))
            .put("canUndo", past.isNotEmpty()).put("canRedo", redo.isNotEmpty())
            .put("history", JSONObject().put("past", JSONArray(past.map { it.first })).put("redo", JSONArray(redo.map { it.first })).put("serial", serial))
            .put("sequence", sequence)
    }

    /** The editor shows the engine as it is now (its own refresh). */
    fun sync() { snapshot = engine() }

    private fun check(expected: Long) {
        if (expected != revision) throw IllegalStateException("This project changed. Refresh it before editing.") // l10n-ok: the engine's error
    }

    private fun push(label: String, next: Project) {
        past += label to project
        redo.clear()
        serial++
        project = next
        while (past.size > limit) {
            past.removeAt(0)
            markLength = markLength?.minus(1)
        }
    }

    private fun apply(from: Project, id: String, params: JSONObject): Pair<Project, Boolean> = when (id) {
        "effects.apply" -> {
            val clips = params.optJSONArray("clips") ?: throw IllegalArgumentException("clips is missing")
            val ids = (0 until clips.length()).map { clips.optLong(it) }
            require(ids.all { id -> from.clips.any { it.id == id } }) { "no such clip" }
            val effect = params.optString("effect")
            from.copy(clips = from.clips.map { if (it.id in ids) it.copy(effects = it.effects + effect) else it }) to true
        }
        "timeline.select" -> {
            val clips = params.optJSONArray("clips") ?: JSONArray()
            from.copy(selection = (0 until clips.length()).map { clips.optLong(it) }) to false
        }
        else -> throw IllegalArgumentException("unknown command")
    }

    // The chat agent, the person

    /** Another writer (the chat's senko-videos, action 16) adds a 1 s matte: its own step. The editor doesn't see it. */
    fun outside() {
        log += "outside"
        val id = (project.clips.maxOfOrNull { it.id } ?: 0) + 1
        push("New Color Matte", project.copy(clips = project.clips + Clip(id, "V1", 144, 168, "Color Matte")))
        revision++
    }

    /** The person's own edit: one step, shown. Refused (never queued) while Ask holds the editor, as VideosModel's entry
     *  points are: `perform` refuses while busy, and the title queue (Undo, Redo, runEdit, the timeline) refuses while
     *  askHolding (VideoTitleTest.titleQueueRefusesWhileAskHolds, VideosAskModelDeviceTest.historyAndEditsWaitWhileAskHolds). */
    fun user(effect: String): Boolean {
        if (busy) return false
        push("Apply Effect", apply(project, "effects.apply", JSONObject().put("clips", JSONArray().put(2)).put("effect", effect)).first)
        revision++
        sync()
        return true
    }

    /** Header Undo (or another writer's undo, [force]: while Ask holds the editor): one step back, no push, no serial. */
    fun userUndo(force: Boolean = false): Boolean {
        if ((busy && !force) || past.isEmpty()) return false
        val (label, before) = past.removeAt(past.size - 1)
        redo += label to project
        project = before
        if (markLength != null && past.size < markLength!!) { markLength = null; markProject = null }
        revision++
        if (!force) sync()
        return true
    }

    /** Header Redo: one step forward, no push, no serial. */
    fun userRedo(): Boolean {
        if (busy || redo.isEmpty()) return false
        val (label, after) = redo.removeAt(redo.size - 1)
        past += label to project
        project = after
        revision++
        sync()
        return true
    }

    /** A History jump to row [index] (0 is before `past[0]`): undoes or redoes to it in one revision. */
    fun jump(index: Int): Boolean {
        if (busy) return false
        while (past.size > index) { val (label, before) = past.removeAt(past.size - 1); redo += label to project; project = before }
        while (past.size < index && redo.isNotEmpty()) { val (label, after) = redo.removeAt(redo.size - 1); past += label to project; project = after }
        if (markLength != null && past.size < markLength!!) { markLength = null; markProject = null }
        revision++
        sync()
        return true
    }

    /** The person selects (editor state: a revision, no History step). */
    fun select(vararg clips: Long): Boolean {
        if (busy) return false
        project = project.copy(selection = clips.toList())
        revision++
        sync()
        return true
    }

    /** A playhead committed (`playhead.set`, the release's commit of a parked frame): a revision, no History step. */
    fun commitPlayhead(frame: Long) {
        this.frame = frame
        revision++
        sync()
    }

    /** The version senko-videos reads with `inspect` and `run` must name. */
    val version: String get() = "v$revision"

    /** `historyLimitTest`: History's limit lowered to [value] and trimmed now (no revision, no serial). */
    fun historyLimitTest(value: Int) {
        limit = value
        while (past.size > limit) { past.removeAt(0); markLength = markLength?.minus(1) }
        sync()
    }

    // VideosAskHost

    override fun hold(owner: Any): Boolean {
        if (!canHold) return false
        busy = true
        holding = true
        holder = owner
        return true
    }

    override fun release(owner: Any) {
        if (!holding || holder !== owner) return
        holding = false
        holder = null
        busy = false
        releases++
    }

    /** The pause before Ask's first change commits the playhead where playback was: a revision, no History step. */
    override suspend fun prepare() {
        prepares++
        val wasPlaying = playing
        parkPlayback(force = true)
        if (wasPlaying) commitPlayhead(frame)
    }

    /** Ask's change stops playback; the frame it reached waits for the release. [force]: prepare's pause, which commits. */
    private fun parkPlayback(force: Boolean) {
        if (!playing) return
        playing = false
        if (!force) parked = frame
    }

    override fun parkPlayback() {
        parks++
        if (holding) parkPlayback(force = false)
    }

    private fun held() = check(holding) { "Videos is still working. Try again in a moment." } // l10n-ok: a test double

    /** Reads need no hold (phase 4: the lock waits for Senko's first change). */
    override suspend fun inspect(): JSONObject = engine()

    override suspend fun show(snapshot: JSONObject) { this.snapshot = snapshot }

    override suspend fun commands(): JSONArray {
        return JSONArray().put(JSONObject().put("id", "effects.apply").put("label", "Apply Effect").put("supported", true).put("enabled", true)
            .put("fields", JSONArray().put(JSONObject().put("name", "clips").put("kind", "array")).put(JSONObject().put("name", "effect").put("kind", "string"))))
    }

    /** Batches that went out (the host's own count is VideosEditorHost.batchesSent). */
    val batches = mutableListOf<List<VideoCommandStep>>()

    /** The clips each batch started with. */
    val selections = mutableListOf<List<Long>>()

    override suspend fun askInspect(params: JSONObject): JSONObject {
        params.opt("effect")?.let { return JSONObject().put("effect", it).put("params", JSONArray()) }
        val clip = project.clips.firstOrNull { it.id == params.optLong("clip") } ?: throw IllegalStateException("There is no such clip.")
        return JSONObject().put("clip", clip.id).put("effects", JSONArray(clip.effects))
    }

    override suspend fun batch(steps: List<VideoCommandStep>, selection: List<Long>, expected: Long): JSONObject {
        held()
        check(expected)
        selections += selection
        batches += steps
        log += "batch" + steps.map { it.id }
        var next = project
        var pushed = false
        steps.forEachIndexed { index, step ->
            try {
                val (after, changes) = apply(next, step.id, step.params)
                next = after
                pushed = pushed || changes
            } catch (e: IllegalArgumentException) {
                throw IllegalStateException("Command index:$index (${step.id}) failed: ${e.message}")
            }
        }
        if (pushed) push(VideosAsk.EDIT_LABEL, next) else project = next
        revision++
        return engine().put("output", JSONObject().put("changed", pushed).put("outputs", JSONArray(steps.map { JSONObject() })))
    }

    override suspend fun mark(expected: Long) {
        held()
        check(expected)
        log += "mark"
        markProject = project
        markLength = past.size
    }

    override suspend fun squash(expected: Long): JSONObject {
        held()
        check(expected)
        log += "squash"
        val length = markLength
        val at = markProject
        markLength = null
        markProject = null
        if (length == null || at == null || length < 0) throw IllegalStateException("The History mark is gone.") // l10n-ok: a test double
        if (past.size == length) return JSONObject().put("squashed", false).put("revision", revision)
        val before = past[length].second
        while (past.size > length) past.removeAt(past.size - 1)
        past += VideosAsk.EDIT_LABEL to before
        serial++
        revision++
        return engine().put("squashed", true)
    }

    /**
     * The chat's senko-videos `run` (action 16) while Ask holds the editor: the agent's version check, then the command as
     * its own step, labelled by it (`file.newColorMatte` adds a 1 s matte, "New Color Matte"; `effects.apply` as the editor).
     */
    override suspend fun agent(args: List<String>): ByteArray {
        held()
        require(args.size == 3 && args[0] == "run") { "bad args" }
        val request = JSONObject(args[2])
        if (request.optString("version") != version) throw IllegalStateException("This project changed. Inspect it again and use its latest version.") // l10n-ok: the engine's error
        val id = request.optString("id")
        log += "agent[$id]"
        when (id) {
            "file.newColorMatte" -> {
                val clip = (project.clips.maxOfOrNull { it.id } ?: 0) + 1
                push("New Color Matte", project.copy(clips = project.clips + Clip(clip, "V1", 144, 168, "Color Matte")))
            }
            else -> push("Apply Effect", apply(project, id, request.optJSONObject("params") ?: JSONObject()).first)
        }
        revision++
        return JSONObject().put("projectId", args[1]).put("revision", revision).toString().toByteArray()
    }

    override suspend fun unmark() {
        log += "unmark"
        markLength = null
        markProject = null
    }

    /** The card's Undo, as VideosModel.askUndo: inside the editor's work; the engine read first, then `edit.undo` there. */
    override suspend fun undo(stands: (JSONObject) -> Boolean): Boolean {
        if (busy || !open) return false
        busy = true
        try {
            val latest = engine()
            if (!stands(latest)) { snapshot = latest; return false }
            check(latest.optLong("revision"))
            log += "undo"
            val (label, before) = past.removeAt(past.size - 1)
            redo += label to project
            project = before
            revision++
            if (markLength != null && past.size < markLength!!) { markLength = null; markProject = null }
            snapshot = engine()
            return true
        } finally {
            busy = false
        }
    }

    companion object {
        /** 254 016 000 000 ticks a second at 24 fps. */
        const val TICKS = 254_016_000_000L / 24
    }
}
