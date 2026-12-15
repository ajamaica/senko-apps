package com.usesenko.app.data.repository

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import java.io.File
import java.io.InputStream
import java.util.UUID
import java.util.concurrent.TimeUnit

/** An import named a bundled or managed skill: the app's own skills are not replaced by an import. */
class SkillNameReserved : IllegalStateException("A built-in skill already has this name")

/** The user was asked whether an import may replace their own skill of the same name, and said no. Nothing was written. */
class SkillImportDeclined : IllegalStateException("The import would replace a skill and was not confirmed")

/** Connect skill documents, the persistent registry and session-specific selections. */
class SkillRepository(private val context: Context) {
    companion object {
        val SENKO_MANAGED_IDS = setOf("typesafe-ai")
        fun isSenkoManaged(id: String): Boolean = id in SENKO_MANAGED_IDS
        /** The skills the app installs itself from its own package. */
        val BUNDLED_IDS = setOf("skill-creator")
        /** An id only the app may give a skill: a managed one, installed or not, or one the app bundles. */
        fun isReservedId(id: String): Boolean = isSenkoManaged(id) || id in BUNDLED_IDS

        /**
         * Where an archive with the skill document [text] is imported in [skills]: the folder of the skill it names, or
         * null when it is not a skill, or when it would replace one of the user's skills ([replacedBy] names one)
         * and [replaceAllowed] is false. Throws [SkillNameReserved] for a bundled or managed skill's name. The archive
         * import asks it before planning and again under the lock, so a skill that appears in between is not replaced.
         */
        internal fun archiveDestination(
            text: String, skills: File, replaceAllowed: Boolean,
            isReserved: (String) -> Boolean, replacedBy: (String) -> String?,
        ): File? {
            if (isReserved(text)) throw SkillNameReserved()
            val id = SkillDocumentCodec.decode(text)?.let { SkillMutations.idForName(it.name) }?.takeIf(String::isNotEmpty)
                ?: return null
            if (!replaceAllowed && replacedBy(text) != null) return null
            return File(skills, id)
        }
    }
    enum class ImportSource(val value: String) {
        URL("url"), FILE("file"), BUNDLED("bundled"), SESSION("session");
        companion object { fun from(value: String): ImportSource = entries.firstOrNull { it.value == value } ?: FILE }
    }
    data class Skill(
        val id: String = UUID.randomUUID().toString(), val name: String, val description: String = "",
        val version: String = "1.0.0", val importSource: ImportSource = ImportSource.FILE,
        val isEnabled: Boolean = true, val installedAt: Long = System.currentTimeMillis(),
        val updatedAt: Long = System.currentTimeMillis(), val body: String = "",
        val sourceURL: String? = null, val useCount: Double = 0.0,
    ) { val isSenkoManaged: Boolean get() = Companion.isSenkoManaged(id) }
    data class ParsedSkill(val name: String, val description: String, val version: String = "1.0.0", val body: String)
    data class GitHubInfo(val user: String, val repo: String, val branch: String, val dirPath: String)
    sealed class UpdateResult {
        data class Success(val skill: Skill) : UpdateResult()
        data class PartialSuccess(val skill: Skill, val reason: String) : UpdateResult()
        /** Why an update failed; the screen words it in the user's language. [detail] is an address or an error text, already redacted. */
        data class Failure(val reason: UpdateFailure, val detail: String? = null) : UpdateResult()
    }
    enum class UpdateFailure {
        /** The skill is not (or no longer) in the list. */
        GONE,
        /** The skill was not imported from an address, or its address is not on file. */
        NO_ADDRESS,
        /** No download address can be made from the stored one ([UpdateResult.Failure.detail]: the address). */
        BAD_ADDRESS,
        /** The download could not be made ([UpdateResult.Failure.detail]: the error, redacted). */
        NETWORK,
        /** The server answered without the document ([UpdateResult.Failure.detail]: the address). */
        REFUSED,
        /** The downloaded document is not a skill. */
        INVALID_DOCUMENT,
        /** The updated document could not be written. */
        WRITE_FAILED,
    }
    data class SiblingDownloadOutcome(val filesWritten: Int, val filesFailed: Int, val reason: String?) {
        val isComplete: Boolean get() = filesFailed == 0 && reason == null
    }

    /**
     * One lock for every change of the skills: the registry row, the document, the files and the published list
     * are read, changed and published as one step, whichever thread asks. Imports run off the main thread, the
     * catalogue installs from its own, and a URL import completes in the background; none may interleave with
     * another. The main thread takes it too (a toggle, a reload), so nothing slow runs under it: no download, no
     * suspend call, and of an archive import only the final moves and the registry write (reading, decoding,
     * validating and staging the archive happen before it is taken). It is re-entrant.
     */
    private val lock = java.util.concurrent.locks.ReentrantLock()
    private fun <T> locked(work: () -> T): T {
        lock.lock()
        try { return work() } finally { lock.unlock() }
    }

    private val folder = File(context.filesDir, "senko-global/skills").apply { mkdirs() }
    /** A skill's registry row as JSON, for an archive import to keep and, after a death, put back. */
    private val registryRows = object : SkillArchiveFiles.Registry {
        private val columns = SkillRegistryRow.columns
        override fun isValid(id: String, row: String): Boolean = SkillRegistryRow.isValid(id, row)
        override fun rebuild(id: String) {
            // As a rescan does: the row's name, description and version come from the document on disk. Without a
            // document, the loader prunes the row when it reads the list next.
            // The guest can write the skills folder: the document is read without following a link.
            val text = com.usesenko.app.sandbox.GuestFolderFiles.readText(folder, File(folder, "$id/SKILL.md")) ?: return
            val parsed = SkillDocumentCodec.decode(text) ?: return
            database.execSQL("UPDATE skills SET name=?, description=?, version=?, updated_at=? WHERE id=?",
                arrayOf(parsed.name, parsed.description, parsed.version, System.currentTimeMillis(), id))
        }
        override fun row(id: String): String? = database.rawQuery("SELECT * FROM skills WHERE id=?", arrayOf(id)).use { rows ->
            if (!rows.moveToFirst()) return@use null
            org.json.JSONObject().apply {
                for (column in columns) {
                    val at = rows.getColumnIndex(column)
                    if (at < 0 || rows.isNull(at)) continue
                    when (rows.getType(at)) {
                        android.database.Cursor.FIELD_TYPE_INTEGER -> put(column, rows.getLong(at))
                        android.database.Cursor.FIELD_TYPE_FLOAT -> put(column, rows.getDouble(at))
                        else -> put(column, rows.getString(at))
                    }
                }
            }.toString()
        }
        override fun restore(id: String, row: String?) {
            if (row == null) { database.execSQL("DELETE FROM skills WHERE id=?", arrayOf(id)); return }
            val values = org.json.JSONObject(row)
            // Only the skill's own row is ever written back, whatever the text says.
            val present = columns.filter { it != "id" && values.has(it) }
            val arguments: Array<Any> = (listOf<Any>(id) + present.map { values.get(it) }).toTypedArray()
            database.execSQL("INSERT OR REPLACE INTO skills (id, ${present.joinToString()}) VALUES (?${", ?".repeat(present.size)})", arguments)
        }
    }
    private val database by lazy { Registry(context).writableDatabase }
    private val state = MutableStateFlow<List<Skill>>(emptyList())
    val skills: StateFlow<List<Skill>> = state.asStateFlow()
    val userSkills: List<Skill> get() = state.value.filterNot { it.isSenkoManaged }
    private fun snapshot() = state.value
    private fun publish(value: List<Skill>) { state.value = value }
    private val documents = SkillDocuments { folder }
    private val mutationSql = SkillMutationSql { sql, values -> database.execSQL(sql, values) }
    private val mutations = SkillMutations(::snapshot, ::publish, mutationSql, documents::write, documents::remove)
    private val loader = SkillRegistryLoader(folder, { database.rawQuery(it, null) }, { sql, args -> database.execSQL(sql, args) }, mutationSql::insert,
        reserved = Companion::isReservedId)
    private val installation = SkillInstallation(::snapshot, ::publish, mutations,
        { File(folder, "$it/SKILL.md").exists() }, documents::write, { sql, args -> database.execSQL(sql, args) })
    private val eligibility = SkillSessionEligibility { sql, args -> database.rawQuery(sql, args) }
    private val usage = SkillUsage(::snapshot, ::publish, SkillUsageSql(
        { sql, args -> database.execSQL(sql, args) }, { database.beginTransaction() }, { database.setTransactionSuccessful() }, { database.endTransaction() }))
    private val editor = SkillFileEditor({ folder }, ::snapshot, ::publish,
        { mutationSql.update(it, false) }, mutations::delete)
    private val archives = SkillArchiveFiles(
        warn = { android.util.Log.w("SkillRepository", it) }, info = { android.util.Log.i("SkillRepository", it) },
        staging = { File(context.cacheDir, "skill-import") }, registry = registryRows,
        // Not in senko-global, which the sandbox and the file provider see; the platform never backs up or
        // transfers the no-backup folder, and it sits on the same volume as the skills, so moves stay renames.
        workspaces = { File(context.noBackupFilesDir, "skill-imports") },
        // Where this branch first kept them, inside the backed-up files folder: swept, never read.
        earlierWorkspaces = { File(context.filesDir, "skill-imports") })
    private val background = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val http = SkillDownloadHttp(
        // Redirects are followed by the download policy itself, which checks every hop before it is made.
        OkHttpClient.Builder().followRedirects(false).followSslRedirects(false)
            .connectTimeout(15, TimeUnit.SECONDS).readTimeout(30, TimeUnit.SECONDS).build())
    private val siblings = SkillSiblingDownloader(http)
    private val sync = SkillSync(::snapshot, ::publish, SkillGitHubUrls(), http::document,
        { content, url ->
            if (isReservedSkillDocument(content)) throw SkillNameReserved()
            importFromContent(content, ImportSource.URL, url)
        }, { id, document -> locked { mutations.updateDocument(id, document) } },
        { location, skill -> siblings.download(location, File(folder, skill.id)) }, background,
        { id, time -> database.execSQL("UPDATE skills SET updated_at=? WHERE id=?", arrayOf(time, id)) },
        atomically = { step -> locked(step) }, replaced = { userSkillReplacedBy(it) })

    init {
        // Built in Application.onCreate: a bad skill folder, a full disk or a database that will
        // not open must leave the list empty, not crash every launch.
        // An archive import the process died in is undone first, so the old files of a skill are back in place.
        runCatching { archives.recover(folder) }.onFailure { android.util.Log.w("SkillRepository", "Could not finish an interrupted import", it) }
        runCatching { reloadFromDisk() }.onFailure { android.util.Log.w("SkillRepository", "Could not load skills", it) }
        runCatching { locked { installation.bundled("skill-creator", "2.0.0", BundledSkillDocument.content) } }
            .onFailure { android.util.Log.w("SkillRepository", "Could not install the bundled skill", it) }
    }

    fun add(name: String, description: String, body: String, version: String = "1.0.0", source: ImportSource = ImportSource.FILE, sourceURL: String? = null): Skill? =
        locked { mutations.add(name, description, body, version, source, sourceURL) }
    fun update(id: String, name: String? = null, description: String? = null, body: String? = null): Boolean = locked { mutations.update(id, name, description, body) }
    fun delete(id: String) {
        // Files still being fetched for the skill would only put its folder back.
        sync.cancel(id)
        locked { mutations.delete(id) }
    }
    fun setEnabled(id: String, enabled: Boolean) = locked { mutations.setEnabled(id, enabled) }
    fun installSenkoManagedSkill(assetPath: String) = locked { installation.managed { context.assets.open(assetPath).bufferedReader().use { it.readText() } } }
    fun removeSenkoManagedSkill(id: String) = locked { installation.removeManaged(id) }
    fun isEnabledForSession(skillId: String, sessionId: String): Boolean = eligibility.isEnabled(sessionId, skillId) {
        state.value.firstOrNull { it.id == skillId }?.isEnabled ?: false
    }
    fun setSessionOverride(sessionId: String, skillId: String, enabled: Boolean) {
        database.execSQL("INSERT OR REPLACE INTO session_skill_overrides (session_id, skill_id, is_enabled) VALUES (?, ?, ?)", arrayOf(sessionId, skillId, if (enabled) 1 else 0))
    }
    fun clearSessionOverrides(sessionId: String) { database.execSQL("DELETE FROM session_skill_overrides WHERE session_id=?", arrayOf(sessionId)) }
    fun renameSessionOverrides(fromDraft: String, toReal: String) {
        database.execSQL("UPDATE OR REPLACE session_skill_overrides SET session_id=? WHERE session_id=?", arrayOf(toReal, fromDraft))
    }
    fun skillPromptFragment(sessionId: String, usesSenko: Boolean = false): String? = SkillPrompt.render(eligibility.enabled(state.value, sessionId, usesSenko))
    fun recordSkillUse(skillId: String) = locked { usage.record(skillId) }
    fun skillIdFromPath(path: String): String? = SkillUsage.idFromPath(path) { id -> state.value.any { it.id == id } }
    fun importFromContent(content: String, source: ImportSource = ImportSource.FILE, sourceURL: String? = null): Skill? = locked { mutations.importContent(content, source, sourceURL) }

    /**
     * Imports a single document like [importFromContent]. Without [replaceAllowed], a document that would replace one
     * of the user's own skills is refused with nothing written; the check runs under the lock, so a skill that appears
     * after the caller asked is not replaced either.
     */
    fun importDocument(content: String, source: ImportSource, replaceAllowed: Boolean): Skill? = locked {
        if (!replaceAllowed && userSkillReplacedBy(content) != null) null else mutations.importContent(content, source, null)
    }
    /** Whether [content] is a skill document whose name belongs to a bundled or managed skill. */
    fun isReservedSkillDocument(content: String): Boolean =
        SkillDocumentCodec.decode(content)?.let { mutations.isReserved(SkillMutations.idForName(it.name)) } == true

    /**
     * Imports a skill archive as one step (see [SkillArchiveFiles.importArchive]): null when it is not a usable
     * skill archive, with nothing written. Throws [SkillNameReserved] for the name of a bundled or managed skill.
     * Without [replaceAllowed] an archive that would replace one of the user's own skills is refused with nothing
     * written: the caller asks first (it reads the name with [archiveDocument]), never while the lock is held.
     */
    fun importFromArchive(input: InputStream, replaceAllowed: Boolean): Skill? = archives.importArchive(input, { text ->
        archiveDestination(text, folder, replaceAllowed, ::isReservedSkillDocument, ::userSkillReplacedBy)
    }, atomically = { step -> locked(step) }) { text -> importFromContent(text) }

    /** The skill document inside archive [bytes], read without importing anything; null when there is none. */
    fun archiveDocument(bytes: ByteArray): String? = SkillArchiveFiles.documentIn(bytes)
    /**
     * Fetches and imports the skill at [urlString]. When it would replace one of the user's own skills, [mayReplace] is
     * asked first with that skill's name; a no throws [SkillImportDeclined] with nothing written.
     */
    suspend fun importFromGitHub(urlString: String, mayReplace: suspend (String) -> Boolean = { true }): Skill? =
        withContext(Dispatchers.IO) { sync.importSkill(urlString, mayReplace) }

    /** The name of the user's own skill that importing the document [content] would replace, or null. */
    fun userSkillReplacedBy(content: String): String? {
        val id = SkillDocumentCodec.decode(content)?.let { SkillMutations.idForName(it.name) }?.takeIf(String::isNotEmpty) ?: return null
        return state.value.firstOrNull { it.id == id && it.importSource != ImportSource.BUNDLED && !it.isSenkoManaged }?.name
    }
    suspend fun updateFromURL(skillId: String): UpdateResult = withContext(Dispatchers.IO) { sync.updateSkill(skillId) }
    fun exportSkillToZip(skillId: String): File? = archives.export(
        File(folder, skillId), File(context.cacheDir, "share"), state.value.firstOrNull { it.id == skillId }?.name ?: skillId)
    fun listSkillFiles(skillId: String): List<String> = archives.inventory(File(folder, skillId))
    fun rescanFromDisk(skillId: String): Skill? = locked { editor.rescan(skillId) }
    fun readSkillFile(skillId: String, relativePath: String): String? = editor.read(skillId, relativePath)
    fun writeSkillFile(skillId: String, relativePath: String, content: String): Boolean = locked { editor.write(skillId, relativePath, content) }
    fun reloadFromDisk() { locked { publish(loader.load()) } }
    fun parseSkillMdPublic(content: String): ParsedSkill? = SkillDocumentCodec.decode(content)

    private class Registry(context: Context) : SQLiteOpenHelper(context, "skills.db", null, 3) {
        override fun onCreate(db: SQLiteDatabase) {
            db.execSQL("""CREATE TABLE skills (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                description TEXT NOT NULL DEFAULT '',
                version TEXT NOT NULL DEFAULT '1.0.0',
                import_source TEXT NOT NULL DEFAULT 'file',
                source_url TEXT,
                is_enabled INTEGER NOT NULL DEFAULT 1,
                installed_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL,
                use_count REAL NOT NULL DEFAULT 0
            )""")
            db.execSQL("""CREATE TABLE session_skill_overrides (
                session_id TEXT NOT NULL,
                skill_id TEXT NOT NULL,
                is_enabled INTEGER NOT NULL,
                PRIMARY KEY (session_id, skill_id)
            )""")
        }
        override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
            // The column may already be there after an interrupted upgrade.
            if (oldVersion < 2) runCatching { db.execSQL("ALTER TABLE skills ADD COLUMN source_url TEXT") }
            if (oldVersion < 3) runCatching { db.execSQL("ALTER TABLE skills ADD COLUMN use_count REAL NOT NULL DEFAULT 0") }
        }
    }
}
