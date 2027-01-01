package com.usesenko.app.decks

import android.app.Application
import android.net.Uri
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import androidx.compose.runtime.*
import kotlinx.coroutines.*
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.UUID
import java.util.concurrent.Executors

/** One engine owner survives orientation and folding changes. */
class DeckModel(application: Application) : AndroidViewModel(application) {
    /** A presentation file in the Office Documents folder; [id] stays with it across renames. */
    data class Project(val id: String, val title: String, val modified: Long, val file: File)
    var projects by mutableStateOf(emptyList<Project>())
        private set
    var state by mutableStateOf(JSONObject())
        @androidx.annotation.VisibleForTesting internal set
    var commands by mutableStateOf(JSONArray())
        private set
    var catalog by mutableStateOf(JSONObject())
        @androidx.annotation.VisibleForTesting internal set
    var preview by mutableStateOf<ByteArray?>(null)
        private set
    var opened by mutableStateOf(false)
        private set
    var title by mutableStateOf("")
        private set
    var suspended by mutableStateOf(false)
    var busy by mutableStateOf(false)
        @androidx.annotation.VisibleForTesting internal set
    var error by mutableStateOf<String?>(null)
    /** The last mutating command or rename failed: the title row says "Not saved" until the next one succeeds (UI-only; the engine is untouched). */
    var saveFailed by mutableStateOf(false)
    var tableEditing by mutableStateOf(false)
    var tableData by mutableStateOf(JSONObject())
    var textEditing by mutableStateOf(false)
    var textDraft by mutableStateOf(JSONObject())
        private set
    private var textRequest = JSONObject()
    var presenting by mutableStateOf(false)
        private set
    var showState by mutableStateOf(JSONObject())
        private set
    var showPreview by mutableStateOf<ByteArray?>(null)
        private set
    var nextPreview by mutableStateOf<ByteArray?>(null)
        private set
    private var fontsLoaded = false
    private var nextShowSlide = -1
    private val pendingShow = ArrayDeque<JSONObject>()
    var presenterPen by mutableStateOf(false)
    var showURL by mutableStateOf<String?>(null)
    var rehearsalTimings by mutableStateOf(emptyList<JSONObject>())
    var exportOptions by mutableStateOf(false)
    var exportPurpose = "share"
    var export by mutableStateOf<File?>(null)
    private val noteDrafts = mutableStateMapOf<String,String>()
    var draft: String
        get() { val slide = state.optJSONObject("slide"); return noteDrafts[slide?.optString("id").orEmpty()] ?: slide?.optString("notes").orEmpty() }
        set(value) { noteDrafts[state.optJSONObject("slide")?.optString("id").orEmpty()] = value }
    val audio = DeckAudioOutput(application)
    var mediaState by mutableStateOf(JSONObject())
        private set
    val videoFrames = mutableStateMapOf<Long,ByteArray>()
    var reviewResult by mutableStateOf(JSONArray())
        private set
    var reviewKind by mutableStateOf("")
        private set
    var viewMode by mutableStateOf("Normal")
    var outline by mutableStateOf(JSONArray())
    var preferences by mutableStateOf(JSONObject())
    var showingPreferences by mutableStateOf(false)
    var showingAbout by mutableStateOf(false)
    var gridlines by mutableStateOf(false)
    var guides by mutableStateOf(false)
    var ruler by mutableStateOf(false)
    var grayscale by mutableStateOf(false)
    var showNotes by mutableStateOf(false)
    var showObjects by mutableStateOf(false)
    var reading by mutableStateOf(false)
    private val settings = application.getSharedPreferences("Decks",0)
    var gesturePreview by mutableStateOf<ByteArray?>(null)
    var gestureState by mutableStateOf<JSONObject?>(null)
    private var previewPending: Pair<JSONArray,Long>? = null
    private var previewJob: Job? = null
    private var previewGeneration = 0L
    var touchTool by mutableStateOf("Select")
    var drawPreset by mutableStateOf("rect")
    var multiselect by mutableStateOf(false)
    var slideMultiselect by mutableStateOf(false)
    /** The engine asked for the format pane: Aa opens on a phone, Home on the ribbon. */
    var formatRequests by mutableStateOf(0)
    /** The engine's `format.state` for the selection (plan ruling 7), read on every refresh; null when it fails. */
    var formatState by mutableStateOf<JSONObject?>(null)
    /** The selection as the ribbon and the Aa sheet show it. */
    val selectionFormat: com.usesenko.app.decks.office.SlideSelectionFormat
        get() = com.usesenko.app.decks.office.SlideSelectionFormat.of(state, formatState)

    /**
     * Ask Senko's panel on the open deck (phase 3): the deck's SlidesEditorHost, held here because the chat holds its host
     * weakly, and the chat session the panel shows. Made when the panel first opens; another deck or [back] drops it.
     */
    val askPanel = com.usesenko.app.decks.ask.SlidesAskPanel(viewModelScope)
    /** Ask Senko holds the deck for a whole request (spec §4; plan ruling 4): [busy] stays set, so nothing else starts. */
    var askHolding by mutableStateOf(false)
        private set
    /** [back] is closing the deck: no Ask Senko request may start or take it now (review I2). */
    var closing by mutableStateOf(false)
        private set

    /** Who holds the deck for Ask Senko ([askHold]'s owner); only that owner's [askRelease] and [askStep] count. */
    private val askLock = AskHold()

    /** [owner] (Ask Senko's host or card) holds the deck: false while another task runs or while the deck closes. Main thread. */
    fun askHold(owner: Any): Boolean {
        if (busy || closing || !askLock.take(owner)) return false
        busyOwner++
        busy = true
        askHolding = true
        return true
    }

    /** [owner]'s hold is over (after its squash). Nothing when another owner holds the deck (a late release). Main thread. */
    fun askRelease(owner: Any) {
        if (!askLock.release(owner)) return
        askHolding = false
        busy = false
    }

    /**
     * One Ask Senko step on the engine worker while [owner] holds the deck (its engine calls and their refresh). It refuses,
     * changing nothing, when [projectID] isn't the open deck any more: another deck opened in place (review I1).
     */
    suspend fun <T> askStep(projectID: String, owner: Any, block: DeckModel.() -> T): T {
        askLock.checkStep(owner)
        return withContext(worker) {
            check(project?.id == projectID) { "Another presentation is open." }
            block()
        }
    }

    /** One Ask Senko read on the engine worker, held or not: reads take the deck by id and never lock it (phase 3). */
    suspend fun <T> askRead(block: DeckModel.() -> T): T = withContext(worker) { block() }

    /**
     * The card's Undo: `edit.undo` on the deck [projectID] at [expected] (the revision after Senko's squash), so the engine
     * refuses it when another writer's step landed after the card's guard was read (review I2), and the worker refuses it
     * when another deck opened in place, checked in the same worker call as the Undo (re-review N2). True when it ran
     * without an error, as iOS `deck.error == nil`. Main thread.
     */
    internal suspend fun askUndo(projectID: String, expected: Long): Boolean {
        val job = commandJob("edit.undo", JSONObject(), expected, projectID) ?: return false
        job.join()
        return error == null
    }

    /**
     * Another deck opened in place (open, create, a chat's open) or none is open: Ask's panel goes with its deck (plan
     * ruling 19; iOS publish → dropAsk). Its message stops and still squashes on its own way out. Any thread; the check
     * runs again on the main thread.
     */
    private fun dropStaleAsk() {
        val asked = askPanel.projectID ?: return
        if (asked == project?.id) return
        viewModelScope.launch(Dispatchers.Main.immediate) {
            val current = askPanel.projectID ?: return@launch
            if (current != project?.id) askPanel.drop()
        }
    }

    /** The editor shows the deck as it is now. Worker thread. */
    internal fun askRefresh() = refresh()

    /** Ask Senko's panel shows (spec §4). */
    val askOpen: Boolean get() = askPanel.isOpen
    /**
     * Tests: the scripted turns the panel's chat runs on ([com.usesenko.app.ui.editor.host.ScriptedEditorChatProvider]) instead
     * of the chat's model, and the pictures senko_image gets instead of the managed senko-image path.
     */
    @androidx.annotation.VisibleForTesting var askRunnerOverride: com.usesenko.app.ui.editor.host.ScriptedEditorTurns? = null
    @androidx.annotation.VisibleForTesting var askImagesOverride: com.usesenko.app.decks.ask.SlidesImageGenerator? = null
    /** A chat-list row opened this deck with the panel (DeckActivity's ask extra): it opens once the deck has. */
    var askWhenOpened by mutableStateOf<String?>(null)

    /**
     * Opens Ask Senko's panel on the open deck (spec §4). The top bar and the ribbon open it with no chip; the canvas menu
     * ([withSelection]) puts the selection on its chip (plan ruling 8), in the user's language, unless a message is
     * running. One host and chat per open deck (ruling 19). Main thread.
     */
    fun openAsk(withSelection: Boolean) {
        val id = project?.id ?: return
        if (!opened || closing) return
        askPanel.open(id, withSelection) {
            com.usesenko.app.decks.ask.SlidesEditorHost.forOpenDeck(this, askImagesOverride ?: askImages())
        }
    }

    /** senko_image's pictures: the managed senko-image path, or none outside Senko's own application. */
    private fun askImages(): com.usesenko.app.decks.ask.SlidesImageGenerator {
        val app = getApplication<Application>()
        val empty = com.usesenko.app.i18n.LocaleWrap.localized(app).getString(com.usesenko.app.R.string.deck_ask_image_empty)
        return (app as? com.usesenko.app.SenkoApp)?.let { com.usesenko.app.decks.ask.ManagedSlidesImageGenerator(it, empty) }
            ?: object : com.usesenko.app.decks.ask.SlidesImageGenerator {
                override suspend fun generate(prompt: String, size: String, quality: String): ByteArray =
                    throw com.usesenko.app.decks.ask.SlidesImageUnavailable()
            }
    }

    /** The panel's chat is ready: with [askRunnerOverride] set, it runs on the scripted turns, and asks for no title. */
    fun prepareAskChat(vm: com.usesenko.app.ui.chat.ChatViewModel) {
        val runner = askRunnerOverride ?: return
        val provider = com.usesenko.app.ui.editor.host.ScriptedEditorChatProvider(runner, "Slides")
        vm.providerOverride = { provider }
        vm.titleGenerationAttempts = vm.TITLE_MAX_ATTEMPTS
    }

    /** Ending the chat: a running message stops, same as Stop (spec §6). Main thread. */
    fun closeAsk() = askPanel.close()

    /**
     * The panel's Minimize (and Back with the panel open): the panel goes, its chat stays attached and a running message goes
     * on; Ask Senko shows it working and brings the panel back. Main thread.
     */
    fun minimizeAsk() = askPanel.minimize()

    /**
     * The editor went away without [back] (its activity finished or was destroyed): Ask goes with it (task-7 carry; iOS
     * DeckAskTeardown). A running message stops and still squashes on its own way out. A dialog or sheet over the editor
     * never calls this. Main thread.
     */
    fun dropAsk() = askPanel.drop()

    /** Insert › Text Box (plan ruling 4): a box holding [text], selected, not in edit mode. */
    fun insertTextBox(text: String) = command("insert.textBox", JSONObject().put("text", text).put("rect", DeckPlacement.parameter(480.0, 48.0, state)))
    private val executor = Executors.newSingleThreadExecutor()
    private val worker = executor.asCoroutineDispatcher()
    private val cachedSessions = mutableMapOf<String,DeckSession>()
    private var session: DeckSession? = null
    /** The open presentation's file, nil when none is open. */
    var project: Project? = null
        private set
    /** Presentations are `.deckcraft` files in the Office Documents folder (`/var/senko/shared/Documents`),
     *  beside Docs and Sheets, so Documents, the file picker and the agent all see one store. */
    private val root = com.usesenko.app.office.OfficeEnvironment.documentsDir(application)
    /** Saves, creates, duplicates and deletes go through the pinned Documents folder ([DeckFiles]), never by path. */
    private val files = DeckFiles(root)
    private val store = files.store
    private fun ensureRoot() {
        require(!Files.isSymbolicLink(root.toPath())) { "Invalid presentation storage." }
        if (!root.exists()) check(root.mkdirs()) { "Could not create presentation storage." }
    }
    /** The presentation file for [id], wherever its name has moved. */
    private fun file(id: String): File = listing().firstOrNull { it.id == id }?.file ?: error("Presentation no longer exists.")
    /** A presentation's new bytes, saved inside the pinned Documents folder with its [id] back on it ([DeckFiles.save]). */
    private fun saveDeck(file: File, bytes: ByteArray, id: String) = files.save(file, bytes, id)
    /** A file in the app's own cache (exports, the clipboard), which the guest cannot reach: a hidden temp file, then a move. */
    private fun atomic(file: File, bytes: ByteArray) {
        val temporary = File(file.parentFile, ".${UUID.randomUUID()}.saving")
        try {
            FileOutputStream(temporary).use { it.write(bytes); it.fd.sync() }
            Files.move(temporary.toPath(), file.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        } finally { temporary.delete() }
    }
    /** Newest first. A file without an id (copied in from the file picker or the agent's shell) gets one;
     *  of two files sharing an id (a copy made outside Senko), the older keeps it. */
    private fun listing(): List<Project> {
        ensureRoot()
        val seen = mutableSetOf<String>()
        return root.listFiles().orEmpty()
            .filter { !it.name.startsWith(".") && it.extension.lowercase() == EXTENSION && it.isFile && !Files.isSymbolicLink(it.toPath()) }
            .sortedWith(compareBy<File>({ created(it) }, { it.name }))
            .map { f ->
                var id = projectID(f)
                if (id == null || id in seen) id = UUID.randomUUID().toString().let { if (setProjectID(f, it)) it else nameID(f) }
                seen += id
                Project(id, f.nameWithoutExtension, f.lastModified(), f)
            }.sortedWith(compareByDescending<Project> { it.modified }.thenBy { it.title })
    }
    private fun created(file: File): Long = runCatching {
        Files.readAttributes(file.toPath(), java.nio.file.attribute.BasicFileAttributes::class.java).creationTime().toMillis()
    }.getOrDefault(0L)
    /** A new presentation file named after [title] ("Title 2" if taken). */
    private fun store(bytes: ByteArray, title: String): Project {
        ensureRoot()
        val id = UUID.randomUUID().toString()
        val target = files.create(title.trim().take(80).ifBlank { "Untitled Presentation" }, bytes, id)
        return Project(projectID(target) ?: nameID(target), target.nameWithoutExtension, target.lastModified(), target)
    }
    private fun ensureFonts(current: DeckSession) {
        if (!fontsLoaded) {
            val fonts = File("/system/fonts").listFiles().orEmpty().filter { it.extension.lowercase() in listOf("ttf", "otf", "ttc") && it.length() <= (32L shl 20) }
            for (font in fonts) runCatching { current.call(17, font.readBytes()) }
            fontsLoaded = true
        }
    }
    private fun refresh(initial: JSONObject? = null) {
        val current = session ?: return
        ensureFonts(current)
        settings.getString("preferences",null)?.let { current.call(22,it.toByteArray()) }
        dropStaleAsk()
        val next = initial ?: JSONObject(current.call(3).toString(Charsets.UTF_8))
        // format.state is read before either is published, so selectionFormat never pairs the new state with the old format.
        val format = runCatching { query("format.state") as? JSONObject }.getOrNull()
        // One snapshot: no recomposition sees the new state beside the old format.
        androidx.compose.runtime.snapshots.Snapshot.withMutableSnapshot { state = next; formatState = format }
        commands = JSONArray(current.call(4).toString(Charsets.UTF_8))
        catalog = query("ui.catalog") as JSONObject
        preview = if (state.optJSONObject("document")?.optJSONArray("slides")?.length() == 0 && state.optJSONObject("document")?.optJSONObject("selection")?.optJSONObject("target")?.optString("kind") == "slides") null
            else current.call(8, JSONObject().put("maxSide",1200).toString().toByteArray())
        title = project?.title.orEmpty(); opened = true; saveFailed = false
        mediaState = state.optJSONObject("media") ?: JSONObject()
        if(mediaState.optBoolean("reset")) {audio.stop();mediaState=JSONObject(current.call(19,JSONObject().put("action","flush").toString().toByteArray()).toString(Charsets.UTF_8))}
        updateAudio()
        if(reviewKind.isNotEmpty()) reviewResult = query(reviewKind) as JSONArray
        val captured=project?.id
        val requests=state.optJSONArray("requests").objects()
        val warnings=state.optJSONArray("warnings")
        if(requests.isNotEmpty() || (warnings?.length() ?: 0)>0) viewModelScope.launch {
            while(busy) delay(50)
            if(project?.id!=captured) return@launch
            if((warnings?.length() ?: 0)>0) error=(0 until warnings!!.length()).joinToString("\n") {warnings.optString(it)}
            for(request in requests) when(request.optString("kind")) {
                "startShow" -> show("start",from=request.optInt("from"))
                // Only the format pane opens Aa: the "revisions" pane is the Compare sheet, which its tool presents.
                "pane" -> if(request.optString("id","format")=="format") formatRequests++
                "message" -> error=request.optString("text")
            }
        }
    }
    private fun task(mutating: Boolean = false, block: suspend () -> Unit) {
        if (busy) return
        claim(mutating, work = block)
    }

    /** Counts [claim]s; only the latest claim of [busy] may clear it (a cancelled review can't free a newer one's). */
    private var busyOwner = 0L

    /**
     * The one task skeleton: claims [busy] at once (main thread), runs [work] on the engine worker, then, while [live],
     * hands its result to [publish] on the main thread and reports the outcome in [error] (and [saveFailed] when
     * [mutating]). A task no longer live publishes nothing, not even a cleared error. Callers check [busy] first.
     */
    private fun <T> claim(
        mutating: Boolean = false,
        live: () -> Boolean = { true },
        fallback: () -> String = { "Could not open this presentation." },
        work: suspend () -> T,
        publish: (T) -> Unit = {},
    ): Job {
        val owner = ++busyOwner
        busy = true
        return viewModelScope.launch {
            try {
                val result = withContext(worker) { work() }
                if (live()) { publish(result); error = null; if (mutating) saveFailed = false }
            }
            catch (cancelled: CancellationException) { throw cancelled }
            catch (failure: Exception) { if (live()) { error = failure.message ?: fallback(); if (mutating) saveFailed = true } }
            finally { if (owner == busyOwner) busy = false }
        }
    }
    fun load() = task { projects = listing() }
    private fun publish(next: DeckSession, name: String): Project {
        val project = try { store(next.call(10), name) } catch (failure: Exception) { next.close(); throw failure }
        cacheCurrent(); noteDrafts.clear(); session = next; this.project = project
        refresh(); projects = listing()
        return project
    }
    fun create(name: String) = task { publish(DeckSession.create(JSONObject().put("title",name.trim().take(80).ifBlank { "Untitled Presentation" }).toString().toByteArray()),name) }
    fun open(project: Project) = task {
        cacheCurrent()
        val next = agentSession(project.id)
        noteDrafts.clear(); session = next; this.project = project; refresh()
    }
    fun import(uri: Uri) = task { importBlocking(uri) }
    private fun importBlocking(uri: Uri): Project {
        val resolver = getApplication<Application>().contentResolver
        val name = resolver.query(uri,arrayOf(android.provider.OpenableColumns.DISPLAY_NAME),null,null,null)?.use { if (it.moveToFirst()) it.getString(0) else null } ?: "Presentation.pptx" // l10n-ok: a file name for the imported document
        val bytes = resolver.openInputStream(uri)?.use(::bounded) ?: error("Could not read the chosen file.")
        return publish(DeckSession.open(bytes,name),name.substringBeforeLast('.'))
    }

    // Documents › Slides. Blocking, on this model's worker (callers use [office] from a background thread).
    /** Runs [block] on the engine worker and waits; an engine failure surfaces as its own message. */
    fun <T> office(block: DeckModel.() -> T): T = try { submit { block() }.get() } catch (e: java.util.concurrent.ExecutionException) { throw e.cause ?: e }
    fun officeList(): List<Project> = listing().also { projects = it }
    /**
     * A new presentation for Documents to open; the engine session stays cached for [agentOpen]. It and its file are named in
     * the app's language (S4 critique #8; iOS's default is DeckWorker's, a follow-up).
     */
    fun officeCreate(): Project {
        val name = appLanguage().getString(com.usesenko.app.R.string.deck_untitled_presentation)
        // The file takes the name too ("Untitled Presentation 2" when taken), so the title row and the list show it.
        return publish(DeckSession.create(JSONObject().put("title",name).toString().toByteArray()),name).also { closeCurrent() }
    }

    /** The application's resources in the app's language: the platform's per-app locale on Android 13+, LocaleWrap's below. */
    private fun appLanguage(): android.content.Context = com.usesenko.app.i18n.LocaleWrap.localized(getApplication<Application>())

    fun officeImport(uri: Uri): Project = importBlocking(uri).also { closeCurrent() }
    fun officeRename(project: Project, name: String) {
        val title = name.trim().take(80); require(title.isNotEmpty()) { "Enter a presentation name." }
        val renamed = store.rename(file(project.id), title)
        if (this.project?.id == project.id) { this.project = this.project?.copy(title = renamed.nameWithoutExtension, file = renamed); this.title = renamed.nameWithoutExtension }
        projects = listing()
    }
    fun officeDuplicate(project: Project): Project {
        ensureRoot()
        val copy = files.duplicate(file(project.id), UUID.randomUUID().toString())
        return Project(projectID(copy) ?: nameID(copy), copy.nameWithoutExtension, copy.lastModified(), copy).also { projects = listing() }
    }
    fun officeDelete(project: Project) {
        if (this.project?.id == project.id) closeCurrent()
        cachedSessions.remove(project.id)?.close()
        try { files.delete(file(project.id)) } catch (e: java.io.IOException) { error("Could not remove presentation file.") }
        projects = listing()
    }
    private fun closeCurrent() { cacheCurrent(); session = null; project = null; opened = false; preview = null; formatState = null; noteDrafts.clear(); dropStaleAsk() }
    private fun updateAudio() {
        if(mediaState.optBoolean("playing")) audio.start { queued,valid -> submit {
            if(!valid()) return@submit ByteArray(4800*2*4)
            (session ?: error("Presentation closed.")).call(20,JSONObject().put("frames",4800).put("rate",48000).put("queuedFrames",queued).toString().toByteArray())
        }.get() } else audio.stop()
    }
    fun media(action: String, id: Long? = null, ms: Double? = null) = task {
        audio.stop()
        val params = JSONObject().put("action",action); if(id != null) params.put("id",id); if(ms != null) params.put("ms",ms).put("from",ms)
        mediaState = JSONObject((session ?: error("Presentation closed.")).call(19,params.toString().toByteArray()).toString(Charsets.UTF_8))
        if(action == "seek") audio.stop(); updateAudio()
    }
    private var pollingMedia = false
    fun pollMedia() {
        if(busy || presenting || suspended || pollingMedia || (!mediaState.optBoolean("playing") && state.optJSONObject("canvas")?.optBoolean("hasGifs")!=true)) return
        pollingMedia = true
        viewModelScope.launch {
            try { withContext(worker) {
                val current = session ?: return@withContext
                if(mediaState.optBoolean("playing") || state.optJSONObject("canvas")?.optBoolean("hasGifs")==true) preview=current.call(8,JSONObject().put("maxSide",1200).toString().toByteArray())
                mediaState = JSONObject(current.call(19,JSONObject().put("action","status").toString().toByteArray()).toString(Charsets.UTF_8))
                updateAudio()
            } } catch(e: Exception) { error = e.message }
            finally { pollingMedia = false }
        }
    }
    fun beginTable() = task { tableData=query("ui.table") as JSONObject; tableEditing=true }
    fun refreshTable() = task { tableData=query("ui.table",JSONObject().put("id",tableData.optLong("id"))) as JSONObject }
    fun beginText(request: JSONObject = JSONObject()) = task { textRequest = request; textDraft = query("ui.textDraft",request) as JSONObject; textEditing = true }
    fun refreshText() = task { textDraft = query("ui.textDraft",textRequest) as JSONObject }
    /**
     * Saves the text editor's [text] with its selection, and [format] when given. [on] is the format's explicit On/Off (the
     * keyboard bar and Ctrl+B/I/U send it, as the ribbon does); null is the engine's own toggle. Returns whether the save went
     * out: false while busy (nothing is sent), so a caller records what it sent only when it really sent it.
     */
    fun saveText(text: String, start: Int, length: Int, format: String? = null, on: Boolean? = null): Boolean {
        if (busy) return false
        saveTextTask(text, start, length, format, on)
        return true
    }
    private fun saveTextTask(text: String, start: Int, length: Int, format: String?, on: Boolean?) = task(mutating = true) {
        val current = session ?: error("Open a presentation first."); val project = project ?: error("Open a presentation first.")
        require(current.revision == textDraft.optLong("revision")) { "stale_revision: These slides changed. Reopen the text editor." }
        val params = JSONObject().put("shape",textDraft.get("shape")).put("oldText",textDraft.optString("text")).put("newText",text).put("selection",JSONArray(listOf(start,length)))
        if(textRequest.has("cell")) params.put("cell",textRequest.get("cell"))
        if(format != null) params.put("format",JSONObject().put("id",format).put("params",JSONObject().apply { if(on != null) put("on",on) }))
        val prepared = current.call(18,params.toString().toByteArray())
        try { saveDeck(file(project.id),prepared,project.id) } catch(e: Exception) { current.call(7); throw e }
        val committed = JSONObject(current.call(6).toString(Charsets.UTF_8)); val next = project.copy(modified = System.currentTimeMillis()); this.project = next
        refresh(committed); textDraft = query("ui.textDraft",textRequest) as JSONObject
    }
    fun importMedia(uri: Uri, id: String, media: Long? = null, expected: Long) = task {
        // Every check runs before the large read, in the order it always did.
        val current = session ?: error("Open a presentation first.")
        require(current.revision == expected) { "Presentation changed. Choose the media file again." }
        val project = project ?: error("Open a presentation first.")
        val resolver = getApplication<Application>().contentResolver
        val name = resolver.query(uri,arrayOf(android.provider.OpenableColumns.DISPLAY_NAME),null,null,null)?.use { if(it.moveToFirst()) it.getString(0) else null } ?: "Media" // l10n-ok: the media's name, written into the document
        val meta = mediaMeta(id, name, media)
        val data = resolver.openInputStream(uri)?.use(::bounded) ?: error("Could not read the chosen file.")
        importPacket(current, project, meta, data)
    }

    /** The import's metadata (`{id, name, media?, params?}`), at most 2,048 bytes. */
    private fun mediaMeta(id: String, name: String, media: Long?, params: JSONObject? = null): ByteArray {
        val meta = JSONObject().put("id",id).put("name",name); if(media != null) meta.put("media",media); if(params != null) meta.put("params",params)
        val encoded = meta.toString().toByteArray(); require(encoded.size <= 2048)
        return encoded
    }

    /**
     * Imports [data] with [meta] ([mediaMeta]) into [current], the open deck [project]: SD_IMPORT_MEDIA, the atomic write
     * (SD_CANCEL when it fails), SD_COMMIT and the refresh. The callers check the session and revision first. Returns the
     * state SD_COMMIT answered. With [tolerant], a failing refresh after the commit can't turn the landed import into an
     * error (as askAgentEdit). Worker thread.
     */
    private fun importPacket(current: DeckSession, project: Project, meta: ByteArray, data: ByteArray, tolerant: Boolean = false): JSONObject {
        val packet = byteArrayOf((meta.size and 255).toByte(),(meta.size shr 8).toByte()) + meta + data
        val prepared = current.call(16,packet)
        try { saveDeck(file(project.id),prepared,project.id) } catch(failure: Exception) { current.call(7); throw failure }
        val committed = JSONObject(current.call(6).toString(Charsets.UTF_8))
        val next = project.copy(modified = System.currentTimeMillis()); this.project = next
        if (tolerant) runCatching { refresh(committed) } else refresh(committed)
        return committed
    }

    /**
     * Ask Senko's picture (senko_image): the user's own picture import with these bytes, at the [revision] and [version]
     * Senko last read (as agentEdit checks them); a deck that moved on refuses it with the stale-revision error, changing
     * nothing. Answers from this one worker call: the current slide's shape ids just before the import, and the state its
     * SD_COMMIT answered (its revision is the squash's), so a step another writer adds around it is never taken for
     * Senko's. Worker thread.
     */
    internal fun askImport(bytes: ByteArray, name: String, revision: Long, version: String): Pair<Set<Long>, JSONObject> {
        val current = session ?: error("Open a presentation first.")
        require(current.revision == revision && version(current) == version) { "stale_revision: Presentation changed. Inspect again before editing." }
        val project = project ?: error("Open a presentation first.")
        val shapes = JSONObject(current.call(3).toString(Charsets.UTF_8)).optJSONObject("slide")?.optJSONArray("shapes")
        val before = (0 until (shapes?.length() ?: 0)).mapNotNull { shapes?.optJSONObject(it)?.optLong("id") }.toSet()
        return before to importPacket(current, project, mediaMeta("insert.picture", name, null), bytes, tolerant = true)
    }
    /** A presentation the user picked for Reuse Slides: its file name and bytes, kept until its slides are inserted. */
    class PickedFile(val name: String, val bytes: ByteArray)

    /**
     * [uri]'s name and bytes for a tool that reads a picked presentation before importing it (Reuse Slides lists its
     * slides first), read off the main thread. Null when it is larger than [limit]: the file's own size when the provider
     * gives one, else the read stops one byte past the limit.
     */
    suspend fun pickedFile(uri: Uri, limit: Long): PickedFile? = withContext(Dispatchers.IO) {
        val resolver = getApplication<Application>().contentResolver
        var name = "Presentation.pptx" // l10n-ok: a file name for the engine when the provider gives none
        var size = -1L
        resolver.query(uri,arrayOf(android.provider.OpenableColumns.DISPLAY_NAME,android.provider.OpenableColumns.SIZE),null,null,null)?.use {
            if(it.moveToFirst()) { it.getString(0)?.let { given -> name = given }; if(!it.isNull(1)) size = it.getLong(1) }
        }
        if(size > limit) return@withContext null
        val bytes = resolver.openInputStream(uri)?.use { input ->
            val output = java.io.ByteArrayOutputStream(); val block = ByteArray(65536)
            while(true) { val count = input.read(block); if(count < 0) break; if(output.size().toLong() + count > limit) return@withContext null; output.write(block,0,count) }
            output.toByteArray()
        } ?: error("Could not read the chosen file.")
        PickedFile(name,bytes)
    }

    /**
     * Imports a presentation already read ([file]) under [id] with [params]: Reuse Slides' `slide.reuse` with the ticked
     * slides. The same path as [importMedia], at the revision the tool opened on.
     */
    fun importFile(id: String, file: PickedFile, params: JSONObject, expected: Long) = task {
        val current = session ?: error("Open a presentation first.")
        require(current.revision == expected) { "Presentation changed. Reopen this tool." }
        val project = project ?: error("Open a presentation first.")
        importPacket(current, project, mediaMeta(id, file.name, null, params), file.bytes)
    }

    /** Reuse Slides' picked file and its slides, while its sheet is open. */
    class Reuse(val file: PickedFile, val slides: List<com.usesenko.app.decks.office.SlideReuse.Slide>)
    var reuse by mutableStateOf<Reuse?>(null)
        private set
    /** The picked file is being read and listed. */
    var reuseLoading by mutableStateOf(false)
        private set
    /** The picked file is over Reuse Slides' size limit: its sheet says so. */
    var reuseTooLarge by mutableStateOf(false)
        private set
    private var reuseJob: Job? = null

    /** Reads [uri] and lists its slides (`slide.reuseList`) for the Reuse Slides sheet; a file the engine can't read reports in [error]. */
    fun loadReuse(uri: Uri) {
        reuseJob?.cancel(); reuse = null; reuseTooLarge = false; reuseLoading = true
        reuseJob = viewModelScope.launch {
            try {
                val file = pickedFile(uri, com.usesenko.app.decks.office.SlideReuse.MAX_BYTES)
                if (file == null) reuseTooLarge = true
                else {
                    val answer = lookUp("slide.reuseList", com.usesenko.app.decks.office.SlideReuse.listQuery(file.name, java.util.Base64.getEncoder().encodeToString(file.bytes)))
                    reuse = Reuse(file, com.usesenko.app.decks.office.SlideReuse.slides(answer))
                }
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (failure: Exception) { error = failure.message }
            finally { reuseLoading = false }
        }
    }
    fun closeReuse() { reuseJob?.cancel(); reuse = null; reuseTooLarge = false; reuseLoading = false }

    /** Photo Album's chosen photos, while its sheet is open. */
    var albumPhotos by mutableStateOf(emptyList<Uri>())
        private set
    /** More photos were chosen than an album takes: its sheet says some were left out. */
    var albumLeftOut by mutableStateOf(false)
        private set
    fun addAlbumPhotos(uris: List<Uri>) {
        val all = (albumPhotos + uris).distinct()
        albumLeftOut = albumLeftOut || all.size > com.usesenko.app.decks.office.SlideAlbum.MAX_PHOTOS
        albumPhotos = all.take(com.usesenko.app.decks.office.SlideAlbum.MAX_PHOTOS)
    }
    fun clearAlbum() { albumPhotos = emptyList(); albumLeftOut = false }

    /** Compare's open changes (`review.revisions`); none when no comparison is active or the query fails. */
    suspend fun revisions(): List<com.usesenko.app.decks.office.SlideCompare.Change> =
        try { com.usesenko.app.decks.office.SlideCompare.changes(lookUp("review.revisions")) }
        catch (cancelled: CancellationException) { throw cancelled }
        catch (_: Exception) { emptyList() }

    /** One query on the engine worker for a sheet that reads as it goes (Find's matches, a file's slides, a review's changes). */
    suspend fun lookUp(id: String, params: JSONObject = JSONObject()): Any = withContext(worker) { query(id, params) }

    /** The Icons gallery's icons (`ui.icons`), read once per editor session when the gallery first opens. */
    var icons by mutableStateOf<JSONArray?>(null)
        private set
    fun loadIcons() {
        if (icons != null) return
        viewModelScope.launch {
            try { icons = lookUp("ui.icons") as? JSONArray ?: JSONArray() }
            catch (cancelled: CancellationException) { throw cancelled }
            catch (failure: Exception) { error = failure.message }
        }
    }

    /**
     * Insert › Photo Album: the picked photos re-encoded within the album's limits ([DeckAlbumPhotos]) and sent as one
     * `insert.photoAlbum` command, all on the worker, so the editor shows it working while the photos are read.
     */
    fun photoAlbum(uris: List<Uri>, layout: com.usesenko.app.decks.office.SlideAlbum.Layout, frame: com.usesenko.app.decks.office.SlideAlbum.Frame, captions: Boolean, grayscale: Boolean) = task(mutating = true) {
        val photos = DeckAlbumPhotos.read(getApplication<Application>().contentResolver, uris)
        if (photos.isEmpty()) error("Could not read the chosen file.")
        val params = com.usesenko.app.decks.office.SlideAlbum.params(photos, layout, frame, captions, grayscale) { java.util.Base64.getEncoder().encodeToString(it) }
        edit(JSONArray().put(JSONObject().put("id","insert.photoAlbum").put("params",params)))
    }

    /** Bumped by [endReview]: a review that started earlier, waiting or in flight, never publishes (S2 final review N1). */
    private var reviewToken = 0L

    /**
     * Runs a review query once the model is free (a busy model used to drop it; final review M6). The check and the start
     * happen on the main thread with no suspension between them; a review ended meanwhile neither starts nor publishes:
     * not its result, not its error, and it doesn't clear an error either (iOS twin: DeckModel.review). Called on the main
     * thread with the model free, the query is already on the worker when this returns. The dialog cancels the returned
     * job when it closes (a review still waiting then never starts). The job ends once the query starts, so cancelling it
     * can't stop a running query: the token keeps that one from publishing, and `busy` clears when it finishes.
     */
    fun review(id: String): Job {
        val token = ++reviewToken
        return viewModelScope.launch {
            while (busy && token == reviewToken) delay(50)
            if (busy || token != reviewToken) return@launch
            claim(live = { token == reviewToken }, fallback = { getApplication<Application>().getString(com.usesenko.app.R.string.office_error_generic) },
                work = { query(id) as JSONArray }, publish = { result -> reviewResult = result; reviewKind = id })
        }
    }
    /** The review closed: an earlier review never publishes, and later snapshots stop re-running its query. */
    fun endReview() { reviewToken++; reviewKind = ""; reviewResult = JSONArray() }
    /** Selects [index] then runs [id] as one batch on the worker, so a dropped selection can never aim [id] at another slide. */
    fun slideCommand(index: Int, id: String, params: JSONObject = JSONObject()) = task(mutating = true) {
        edit(JSONArray().put(JSONObject().put("id","slide.go").put("params",JSONObject().put("index",index))).put(JSONObject().put("id",id).put("params",params)))
    }
    fun command(id: String, params: JSONObject = JSONObject(), expected: Long? = null) { commandJob(id, params, expected) }

    /**
     * [command]'s task, or null when another task runs (Ask Senko's Undo waits for its outcome). With [projectID], the
     * worker refuses it unless that deck is the open one. Main thread.
     */
    private fun commandJob(id: String, params: JSONObject, expected: Long?, projectID: String? = null): Job? = if (busy) null else claim(mutating = true, work = {
        check(projectID == null || project?.id == projectID) { "Another presentation is open." }
        require(expected == null || expected == session?.revision) { "Presentation changed. Reopen this tool." }
        val input=JSONObject(params.toString())
        val clipboard=getApplication<Application>().getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
        if(id in listOf("edit.paste","edit.pasteText") && !input.has("text")) {
            val clip=withContext(Dispatchers.Main) {clipboard.primaryClip}
            val item=clip?.takeIf {it.itemCount>0}?.getItemAt(0)
            if(id=="edit.paste" && clip?.description?.hasMimeType("application/vnd.senko.deckcraft.clipboard")==true && item?.uri!=null) {
                val bytes=getApplication<Application>().contentResolver.openInputStream(item.uri)?.use(::bounded) ?: error("Could not read the copied Slides objects.")
                (session ?: error("Presentation closed.")).call(26,bytes)
            } else if(item?.text != null) input.put("text",item.text.toString())
        }
        edit(JSONArray().put(JSONObject().put("id",id).put("params",input)))
        if(id in listOf("edit.copy","edit.cut")) {
            val current=session ?: error("Presentation closed.")
            val folder=File(getApplication<Application>().cacheDir,"DeckExports/Clipboard"); folder.mkdirs()
            val destination=File(folder,"${UUID.randomUUID()}.deckcraft");atomic(destination,current.call(25))
            val uri=androidx.core.content.FileProvider.getUriForFile(getApplication(),"${getApplication<Application>().packageName}.fileprovider",destination)
            val text=(query("ui.clipboardText") as JSONObject).optString("text")
            withContext(Dispatchers.Main) {clipboard.setPrimaryClip(android.content.ClipData("Slides objects",arrayOf("application/vnd.senko.deckcraft.clipboard","text/plain"),android.content.ClipData.Item(text,null,null,uri)))}
        }
    })
    fun toggleSlide(id:Long) {
        val selected=state.optJSONObject("document")?.optJSONObject("selection")?.optJSONArray("slides") ?: JSONArray()
        val ids=(0 until selected.length()).map {selected.optLong(it)}.toMutableList()
        if(id in ids) ids.remove(id) else ids.add(id)
        command("slide.selectSlides",JSONObject().put("ids",JSONArray(ids)))
    }
    fun setView(mode: String) {
        viewMode = mode
        if(mode == "Outline") task { outline = query("ui.outline") as JSONArray }
        if(mode == "Reading") { reading = true; show("start",from = state.optJSONObject("document")?.optJSONObject("selection")?.optInt("slide") ?: 0) }
    }
    fun refreshOutline() = task { outline = query("ui.outline") as JSONArray }
    fun outlineText(index: Int,id: Long) = task {
        edit(JSONArray().put(JSONObject().put("id","slide.go").put("params",JSONObject().put("index",index))).put(JSONObject().put("id","edit.select").put("params",JSONObject().put("ids",JSONArray(listOf(id))))))
        textRequest = JSONObject().put("id",id); textDraft = query("ui.textDraft",textRequest) as JSONObject; textEditing = true
    }
    fun loadPreferences() = task { preferences = query("ui.prefs") as JSONObject; showingPreferences = true }
    fun savePreferences(values: JSONObject) = task {
        (session ?: error("Open a presentation first.")).call(22,values.toString().toByteArray())
        settings.edit().putString("preferences",values.toString()).apply()
        preferences = values; showingPreferences = false
    }
    suspend fun thumbnail(index: Int): ByteArray = withContext(worker) { (session ?: error("Open a presentation first.")).call(8,JSONObject().put("slide",index).put("maxSide",480).put("edit",false).toString().toByteArray()) }
    internal fun query(id: String, params: JSONObject = JSONObject()): Any {
        val bytes = (session ?: error("Open a presentation first.")).call(11,JSONObject().put("id",id).put("params",params).toString().toByteArray())
        return org.json.JSONTokener(bytes.toString(Charsets.UTF_8)).nextValue()
    }
    private fun gestureOps(points: List<Pair<Double,Double>>, tolerance: Double, complete: Boolean): JSONArray =
        gestureOps(touchTool, drawPreset, multiselect, points, tolerance, complete)
    /** A context-menu press selects what the engine's Select-tool tap would: pointer down and up at the point with the Select tool and multiselect off. Unlike [gesture] it never begins text editing; [touchTool] is left alone.
     * Returns false when nothing was sent (the model is busy), so the caller does not open a menu for a press that selected nothing. [expected] is the revision the press was made against (default: the current one). */
    fun selectAt(x: Double, y: Double, tolerance: Double, expected: Long? = null): Boolean {
        if(busy) return false
        val ops = selectAtOps(x, y, tolerance); val revision = expected ?: state.optLong("revision"); clearGesturePreview()
        task(mutating = true) { require(session?.revision == revision) { "Presentation changed during this gesture." }; edit(ops) }
        return true
    }
    fun previewGesture(points: List<Pair<Double,Double>>,tolerance: Double,expected: Long) {
        if(busy || points.isEmpty() || touchTool in listOf("Pan","Pen","Highlighter","Eraser")) return
        previewPending = gestureOps(points,tolerance,false) to expected
        if(previewJob?.isActive == true) return
        val token = previewGeneration
        previewJob = viewModelScope.launch {
            while(isActive) {
                val request = previewPending ?: break; previewPending = null
                try {
                    val next = withContext(worker) {
                        val current=session ?: error("Open a presentation first."); require(current.revision==request.second) { "Presentation changed during this gesture." }
                        val png=current.call(23,JSONObject().put("ops",request.first).put("maxSide",640).toString().toByteArray())
                        png to JSONObject(current.call(24).toString(Charsets.UTF_8))
                    }
                    if(token==previewGeneration) {gesturePreview=next.first; gestureState=next.second}
                } catch(cancelled: CancellationException) { throw cancelled } catch(e: Exception) { if(token==previewGeneration) error=e.message }
                delay(70)
            }
        }
    }
    fun clearGesturePreview() { previewGeneration++; previewJob?.cancel(); previewJob=null; previewPending=null; gesturePreview=null; gestureState=null }
    fun gesture(points: List<Pair<Double,Double>>,tolerance: Double,expected: Long? = null) {
        val ops=gestureOps(points,tolerance,true); val revision=expected ?: state.optLong("revision"); clearGesturePreview()
        task { require(session?.revision==revision) { "Presentation changed during this gesture." }; edit(ops)
            if(touchTool=="Select" && state.optJSONObject("document")?.optJSONObject("selection")?.optJSONObject("text")!=null) {textRequest=JSONObject();textDraft=query("ui.textDraft") as JSONObject;textEditing=true}
        }
    }
    fun finishPath(closed: Boolean = false,cancel: Boolean = false) {
        clearGesturePreview(); batch(JSONArray().put(JSONObject().put("kind","finish").put("closed",closed).put("cancel",cancel))); touchTool="Select"
    }
    fun batch(ops: JSONArray) = task(mutating = true) { edit(ops) }
    private fun edit(ops: JSONArray) {
        val current = session ?: error("Open a presentation first.")
        val project = project ?: error("Open a presentation first.")
        require(current.revision == state.optLong("revision")) { "Presentation changed. Refresh these slides before editing." }
        val bytes = current.call(5,ops.toString().toByteArray())
        try { saveDeck(file(project.id),bytes,project.id) }
        catch (failure: Exception) { current.call(7); throw failure }
        val committed = JSONObject(current.call(6).toString(Charsets.UTF_8))
        val next = project.copy(modified = System.currentTimeMillis()); this.project = next
        refresh(committed)
    }
    fun enabled(id: String): Boolean = !busy && (0 until commands.length()).any { i -> commands.optJSONObject(i)?.let { it.optString("id") == id && it.optBoolean("enabled") } == true }

    /**
     * The commands the engine enabled in the last snapshot, whether or not a task runs: the keys pass [busy] to
     * SlideKeys.outcome themselves, so a key the editor would take is swallowed mid-task instead of leaking (ruling 22).
     * [enabled] stays false while busy for buttons and menus.
     */
    val enabledCommands: Set<String>
        get() = (0 until commands.length()).mapNotNull { i ->
            commands.optJSONObject(i)?.takeIf { it.optBoolean("enabled") }?.optString("id")
        }.toSet()

    /** The current slide's index (the selection's). */
    val currentSlide: Int get() = state.optJSONObject("document")?.optJSONObject("selection")?.optInt("slide") ?: 0
    fun export(format: String, options: JSONObject = JSONObject(), purpose: String = "share") = task {
        val current = session ?: error("Open a presentation first.")
        val bytes = current.call(9,JSONObject().put("format",format).put("options",options).toString().toByteArray())
        val folder = File(getApplication<Application>().cacheDir,"DeckExports/${UUID.randomUUID()}"); check(folder.mkdirs())
        val ext = if(format in listOf("png","jpeg") && (options.optBoolean("all") || options.optJSONArray("slides") != null)) "zip" else if(format == "outline") "txt" else format
        val destination = File(folder,"Presentation.$ext")
        atomic(destination,bytes); exportPurpose = purpose; export = destination
    }
    fun delete(project: Project) = task { officeDelete(project) }
    fun rename(project: Project, name: String) = task(mutating = true) { officeRename(project, name) }

    /**
     * Runs a command that needs the presentation once the task running now is done (bounded); [otherwise] when it isn't free
     * then, is closing, or Ask Senko holds it. Main thread.
     */
    fun whenAvailable(otherwise: () -> Unit = {}, command: () -> Unit) {
        fun ready() = opened && !closing && !busy
        if (ready()) return command()
        if (!opened || closing || askHolding) return otherwise()
        viewModelScope.launch {
            withTimeoutOrNull(10_000) { while (busy && !askHolding) delay(30) }
            if (ready()) command() else otherwise()
        }
    }

    /** Counts the names that couldn't be given, so the Document menu's field goes back to the presentation's own. */
    var renamesRefused by mutableIntStateOf(0)
        private set

    /** A new name from the Document menu; why it was refused is in [error]. */
    fun renameFromMenu(name: String) = whenAvailable({ renamesRefused++ }) {
        val current = project ?: return@whenAvailable
        val rename = claim(mutating = true, work = { officeRename(current, name) })
        viewModelScope.launch { rename.join(); if (saveFailed) renamesRefused++ }
    }

    /** The name of the copy [duplicateOpen] made, until the screen has said so. */
    var copied by mutableStateOf<String?>(null)

    /** Copy: the saved file duplicated beside the original as "‹name› copy", with its own identity. The original stays open. */
    fun duplicateOpen() {
        val current = project ?: return
        claim(work = { officeDuplicate(current) }, publish = { copied = it.title })
    }
    fun show(action: String, from: Int? = null, slide: Int? = null, params: JSONObject = JSONObject()) {
        val input = JSONObject(params.toString()).put("action",action)
        if(from != null) input.put("from",from)
        if(slide != null) input.put("slide",slide)
        if(busy) { if(presenting && action != "tick") pendingShow.addLast(input); return }
        val request = if(action == "tick" && pendingShow.isNotEmpty()) pendingShow.removeFirst() else input
        task {
            val current = session ?: error("Open a presentation first.")
            val state = JSONObject(current.call(14,request.toString().toByteArray()).toString(Charsets.UTF_8))
            showPreview = current.call(15,JSONObject().put("maxSide",1200).toString().toByteArray())
            val next = if(state.isNull("next")) -1 else state.optInt("next",-1)
            if(next != nextShowSlide || action == "start") {
                nextShowSlide = next
                nextPreview = if(next >= 0) current.call(8,JSONObject().put("slide",next).put("maxSide",360).put("edit",false).toString().toByteArray()) else null
            }
            showState = state; presenting = state.optBoolean("active")
            state.optString("openUrl").takeIf { it.isNotEmpty() && it != "null" }?.let { showURL = it }
            if(!presenting && state.optBoolean("rehearse")) rehearsalTimings = state.optJSONArray("timings").objects()
            mediaState = state.optJSONObject("media") ?: JSONObject()
        if(mediaState.optBoolean("reset")) {audio.stop();mediaState=JSONObject(current.call(19,JSONObject().put("action","flush").toString().toByteArray()).toString(Charsets.UTF_8))}
        updateAudio()
            if(!presenting) { pendingShow.clear(); audio.stop(); if(reading) viewMode = "Normal"; reading = false; refresh() }
        }
    }
    fun saveRehearsal() {
        val timings = rehearsalTimings; rehearsalTimings = emptyList()
        batch(JSONArray(timings.map { JSONObject().put("id","transition.timing").put("params",JSONObject().put("index",it.optInt("index")).put("after",it.optLong("ms")).put("onClick",true)) }))
    }
    fun interruptPlayback() {
        audio.stop()
        val captured = project?.id
        viewModelScope.launch {
            try { while(busy) delay(50); withContext(worker) {
                if(project?.id==captured) mediaState=JSONObject(session?.call(19,JSONObject().put("action","pauseAll").toString().toByteArray())?.toString(Charsets.UTF_8) ?: "{}")
            } } catch(cancelled: CancellationException) {throw cancelled} catch(failure: Exception) {error=failure.message}
        }
    }
    fun suspendPlayback() {
        // Ask isn't stopped here: the editor's own activity stops for the panel's pickers and a link's browser too. The app
        // going to the background stops it (DeckScreen's process observer → askPanel.backgrounded()).
        suspended=true;audio.stop();clearGesturePreview()
        viewModelScope.launch {try {while(busy) delay(50);if(presenting) {show("end");while(busy) delay(50)};withContext(worker) {session?.call(19,JSONObject().put("action","stopAll").toString().toByteArray());mediaState=JSONObject()}} catch(cancelled: CancellationException) {throw cancelled} catch(failure: Exception) {error=failure.message}}
    }
    /**
     * Done and Back. [closing] is set for the whole run. A live Ask Senko message stops, squashes and lets go first (its
     * host is then abandoned); then the close waits, bounded, for a task that took the deck in between (plan ruling 4;
     * Review Focus 2; review I2). No recursion: one pass, as iOS DeckModel.back. With no Ask panel it claims the deck at
     * once, as before.
     */
    fun back() {
        if (closing) return
        closing = true
        viewModelScope.launch {
            try {
                if (askPanel.host != null || askHolding) {
                    askPanel.stopForClose()
                    withTimeoutOrNull(10_000) { while (busy) delay(30) }
                }
                if (busy) return@launch
                claim(work = { audio.stop(); session?.call(19,JSONObject().put("action","stopAll").toString().toByteArray()); cacheCurrent(); session = null; project = null; opened = false; preview = null; formatState = null; noteDrafts.clear(); projects = listing() }).join()
                askPanel.forget()
            } finally {
                closing = false
            }
        }
    }
    private fun cacheCurrent() {
        val id = project?.id; val current = session
        if(id != null && current != null) cachedSessions[id] = current
        while(cachedSessions.size > 5) { val key = cachedSessions.keys.firstOrNull { it != id } ?: break; cachedSessions.remove(key)?.close() }
    }
    private fun agentSession(id: String): DeckSession {
        if(project?.id == id) session?.let { return it }
        val source = file(id)
        val bytes = try { files.read(source) } catch (e: com.usesenko.app.office.core.TooLargeException) { error("Presentations must be 128 MiB or smaller.") }
        cachedSessions[id]?.let { if(it.call(10).contentEquals(bytes)) return it else { cachedSessions.remove(id)?.close() } }
        cacheCurrent()
        val next = DeckSession.open(bytes,source.name); cachedSessions[id] = next; return next
    }
    private fun version(current: DeckSession) = java.security.MessageDigest.getInstance("SHA-256").digest(current.call(10)).joinToString("") { "%02x".format(it.toInt() and 255) }
    private fun result(current: DeckSession, project: Project): JSONObject {
        val state = JSONObject(current.call(3).toString(Charsets.UTF_8))
        val path = agentPath(project.id)
        val card = JSONObject().put("path",path).put("title",project.title).put("slides",state.optJSONObject("document")?.optJSONArray("slides")?.length() ?: 0)
        return JSONObject().put("project",project.id).put("path",path).put("file",guestFile(project.file)).put("revision",current.revision).put("version",version(current)).put("document",state).put("card","```slide-project\n$card\n```")
    }
    fun <T> submit(block: () -> T): java.util.concurrent.Future<T> = executor.submit<T> { block() }
    private fun guestFile(file: File) = "/var/senko/shared/Documents/" + file.name
    fun agentList() = JSONArray(listing().map { JSONObject().put("project",it.id).put("title",it.title).put("path",agentPath(it.id)).put("file",guestFile(it.file)) })
    fun agentCreate(title: String): JSONObject {
        val next = DeckSession.create(JSONObject().put("title",title.trim().take(80).ifBlank { "Untitled Presentation" }).toString().toByteArray())
        val project = try { store(next.call(10),title) } catch(e: Exception) { next.close(); throw e }
        cachedSessions[project.id] = next; cacheCurrent(); projects = listing(); return result(next,project)
    }
    fun agentRead(id: String, action: String, query: String? = null, params: JSONObject = JSONObject(), filter: String? = null, slide: Int? = null): Any {
        val project = listing().firstOrNull { it.id == id } ?: error("Presentation no longer exists.")
        val current = agentSession(id)
        if (action == "tools") {
            val all = JSONArray(current.call(4).toString(Charsets.UTF_8))
            val needle = filter?.trim()?.lowercase().orEmpty()
            if (needle.isEmpty()) return all
            val matched = JSONArray()
            for (i in 0 until all.length()) {
                val item = all.optJSONObject(i) ?: continue
                if (item.optString("id").lowercase().contains(needle) ||
                    item.optString("label").lowercase().contains(needle) ||
                    item.optString("name").lowercase().contains(needle)
                ) {
                    matched.put(item)
                }
            }
            return matched
        }
        if (query != null) return org.json.JSONTokener(current.call(11, JSONObject().put("id", query).put("params", params).toString().toByteArray()).toString(Charsets.UTF_8)).nextValue()
        val out = result(current, project)
        if (slide != null) {
            require(slide >= 1) { "Slide numbers start at 1." }
            val slideInfo = JSONObject(current.call(11, JSONObject().put("id", "slide.inspect").put("params", JSONObject().put("index", slide - 1)).toString().toByteArray()).toString(Charsets.UTF_8))
            out.put("slide", slideInfo)
        }
        return out
    }
    fun agentPlace(id: String, revision: Long, expectedVersion: String, fileName: String, imageBytes: ByteArray, slide: Int? = null, rect: DoubleArray? = null): JSONObject {
        val ops = JSONArray()
        if (slide != null) {
            require(slide >= 1) { "Slide numbers start at 1." }
            ops.put(JSONObject().put("id", "slide.go").put("params", JSONObject().put("index", slide - 1)))
        }
        val params = JSONObject()
            .put("name", fileName)
            .put("data", java.util.Base64.getEncoder().encodeToString(imageBytes))
        if (rect != null) {
            val r = JSONArray()
            for (v in rect) r.put(v)
            params.put("rect", r)
        }
        ops.put(JSONObject().put("id", "insert.picture").put("params", params))
        return agentEdit(id, revision, expectedVersion, ops)
    }
    fun agentEdit(id: String, revision: Long, expectedVersion: String, ops: JSONArray): JSONObject = agentEdit(id, revision, expectedVersion, ops, false)

    /**
     * Ask Senko's edit: [agentEdit], except that once the edit has committed, a failing refresh, listing or answer can't
     * turn it into an error (review M3; iOS askStep publishes with `try?`). With no answer it still carries the committed
     * revision and no version, and the Slides host then reads the deck again before its next edit. Worker thread.
     */
    internal fun askAgentEdit(id: String, revision: Long, expectedVersion: String, ops: JSONArray): JSONObject = agentEdit(id, revision, expectedVersion, ops, true)

    private fun agentEdit(id: String, revision: Long, expectedVersion: String, ops: JSONArray, tolerant: Boolean): JSONObject {
        val project = listing().firstOrNull { it.id == id } ?: error("Presentation no longer exists.")
        val current = agentSession(id)
        require(current.revision == revision && version(current) == expectedVersion) { "stale_revision: Presentation changed. Inspect again before editing." }
        val prepared = current.call(5,ops.toString().toByteArray())
        try { saveDeck(file(id),prepared,id) } catch(e: Exception) { current.call(7); throw e }
        val committed=JSONObject(current.call(6).toString(Charsets.UTF_8));
        if (!tolerant) {
            if(this.project?.id == id) { this.project = project; refresh(committed) }; projects = listing()
            return result(current,project)
        }
        val landed = current.revision
        if(this.project?.id == id) { this.project = project; runCatching { refresh(committed) } }
        runCatching { projects = listing() }
        return runCatching { result(current,project) }.getOrElse { JSONObject().put("revision", landed) }
    }
    /** SD_HISTORY_MARK on the open deck: an Ask Senko request starts changing it. Returns the revision. Worker thread. */
    fun historyMark(): Long {
        val current = session ?: error("Open a presentation first.")
        current.call(DeckSession.HISTORY_MARK)
        return current.revision
    }

    /**
     * SD_HISTORY_SQUASH at [revision] (the revision after Ask Senko's last change): true when the steps since the mark were
     * merged into one "Senko edit" step. Refreshes the editor. Throws, changing nothing, when the deck moved on. Worker thread.
     * Like [historyMark], it acts on the open deck only: Ask Senko runs on the open deck (one Slides host per open deck).
     * Once the squash has landed, a failing refresh doesn't hide it: the result still comes back and the next refresh catches up.
     */
    fun historySquash(revision: Long): Boolean = historySquashResult(revision).first

    /**
     * [historySquash] with the revision from the squash's own reply (`{"squashed", "revision"}`; the session's revision
     * right after the call when the reply has none), read before the refresh: Ask Senko guards its Undo by it, so a step
     * another writer adds after the squash is never taken for Senko's (review I1). Worker thread.
     */
    fun historySquashResult(revision: Long): Pair<Boolean, Long> {
        val current = session ?: error("Open a presentation first.")
        val reply = JSONObject(current.callAt(DeckSession.HISTORY_SQUASH, revision).toString(Charsets.UTF_8))
        val after = if (reply.has("revision")) reply.optLong("revision") else current.revision
        runCatching { refresh() }
        return reply.optBoolean("squashed") to after
    }
    fun agentExport(id: String, format: String, options: JSONObject): ByteArray {
        val current = agentSession(id)
        ensureFonts(current)
        return current.call(9, JSONObject().put("format", format).put("options", options).toString().toByteArray())
    }
    fun openID(id: String) = task { agentOpen(id) }
    fun agentOpen(id: String) {
        val project = listing().firstOrNull { it.id == id } ?: error("Presentation no longer exists.")
        cacheCurrent(); session = agentSession(id); this.project = project; refresh()
    }
    override fun onCleared() {
        audio.stop()
        executor.execute { runCatching { session?.close() } }
        executor.shutdown()
        super.onCleared()
    }
    companion object {
        /** Whether DeckCanvas draws the raw finger trail under [touchTool]: only the ink tools, which get no engine preview
         * (the ink tools of [previewGesture]'s guard, which also skips Pan). Every other tool shows the engine's live preview instead. */
        fun drawsTrail(touchTool: String): Boolean = touchTool in listOf("Pen", "Highlighter", "Eraser")
        /** The ops for a gesture under [touchTool]; [forceSelect] sends the Select tool with multiselect off whatever the tool is. */
        internal fun gestureOps(touchTool: String, drawPreset: String, multiselect: Boolean, points: List<Pair<Double,Double>>, tolerance: Double, complete: Boolean, forceSelect: Boolean = false): JSONArray {
            val shift = multiselect && !forceSelect
            if(points.isEmpty()) return JSONArray()
            val tool = when(if(forceSelect) "Select" else touchTool) {
                "Curve","Freeform","Scribble" -> JSONObject().put("kind","shape").put("preset",when(touchTool) { "Curve" -> "curve"; "Freeform" -> "freeform"; else -> "scribble" })
                "Shape" -> JSONObject().put("kind","shape").put("preset",drawPreset)
                "Text" -> JSONObject().put("kind","textBox")
                "Pen","Highlighter","Eraser" -> JSONObject().put("kind","ink").put("mode",if(touchTool == "Eraser") "eraser" else if(touchTool == "Highlighter") "highlighter" else "pen").put("width",if(touchTool == "Highlighter") 12 else 2).put("color",JSONObject().put("r",194).put("g",103).put("b",66).put("a",255))
                else -> JSONObject().put("kind","select")
            }
            fun pointer(kind: String, point: Pair<Double,Double>) = JSONObject().put("kind","pointer").put("event",JSONObject().put("kind",kind).put("x",point.first).put("y",point.second).put("tol",tolerance).put("mods",JSONObject().put("shift",shift)))
            val ops = JSONArray().put(JSONObject().put("kind","tool").put("tool",tool).put("resume",tool.optString("preset") in listOf("curve","freeform","scribble"))).put(pointer("down",points.first()))
            if(points.size > 2) {
                val count = minOf(96,points.size-2)
                for(i in 0 until count) ops.put(pointer("drag",points[1+i*(points.size-2)/count]))
            }
            ops.put(pointer("drag",points.last())); if(complete) ops.put(pointer("up",points.last()))
            return ops
        }
        internal fun selectAtOps(x: Double, y: Double, tolerance: Double): JSONArray = gestureOps("Select", "rect", false, listOf(x to y), tolerance, true, forceSelect = true)
        @Volatile private var shared: DeckModel? = null
        fun get(application: Application): DeckModel = shared ?: synchronized(this) { shared ?: DeckModel(application).also { shared = it } }
        const val EXTENSION = "deckcraft"
        /** The agent's stable name for a presentation (chat cards keep working after a rename). The file
         *  itself is in `/var/senko/shared/Documents`. */
        const val AGENT_PREFIX = "/var/senko/shared/Presentations/"
        fun agentPath(id: String) = "$AGENT_PREFIX$id.$EXTENSION"
        /** A presentation's project id rides on its file (an extended attribute), so a rename keeps it. */
        private const val ID_ATTRIBUTE = "user.senko.deck.id"
        fun projectID(file: File): String? = runCatching {
            android.system.Os.getxattr(file.path, ID_ATTRIBUTE).toString(Charsets.UTF_8).also { UUID.fromString(it) }
        }.getOrNull()
        /** Storage without extended attributes: an id from the name, stable until a rename. */
        private fun nameID(file: File) = UUID.nameUUIDFromBytes(file.name.toByteArray()).toString()
        /** The id [listing] gives [file]. */
        fun idOf(file: File): String = projectID(file) ?: nameID(file)
        internal fun setProjectID(file: File, id: String): Boolean =
            runCatching { android.system.Os.setxattr(file.path, ID_ATTRIBUTE, id.toByteArray(), 0) }.isSuccess
        fun bounded(input: InputStream): ByteArray {
            val output = java.io.ByteArrayOutputStream()
            val block = ByteArray(65536)
            while (true) {
                val count = input.read(block); if (count < 0) break
                require(output.size().toLong() + count <= 128 * 1024 * 1024) { "Presentations must be 128 MiB or smaller." }
                output.write(block,0,count)
            }
            return output.toByteArray()
        }
    }
}
