package com.usesenko.app.code.core

import android.content.Context
import com.usesenko.app.office.core.OfficeDocumentId
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.util.UUID
import kotlinx.serialization.Serializable

/**
 * Code's records in app data: the registry of recent projects (`registry.json`) and each project's editor state
 * (`<id>/state.json`), never inside a project folder. Projects live in [library] (`filesDir/senko-global/shared/Code`,
 * the runtime's /var/senko/shared/Code) or in a folder the user opened (its POSIX path, from a SAF tree).
 *
 * A project's id is an extended attribute on its folder ([OfficeDocumentId.codeProjects]: `user.senko.code.id`, stamped
 * `user.senko.code.inode`): a rename or a move keeps it, a copy gets a new one. Storage that can't hold attributes keeps
 * the id only here, with the project's location. The store writes no file inside a project: it makes and names project
 * folders, and moves deleted ones to the trash. Plain JVM code (no engine), so it is unit-tested on the host. iOS twin:
 * Code/Core/CodeStore.swift.
 */
class CodeStore(
    val library: File,
    val appData: File,
    val trash: File,
    /**
     * When an entry was moved into a project's trash (ms): its status-change time on the device (a move keeps the
     * modification time); the modification time on the host, where tests set it.
     */
    private val movedAt: (File) -> Long = { it.lastModified() },
) {
    private val registryFile get() = File(appData, "registry.json")

    // Recents

    /**
     * Every recent project, most recently opened first. A folder renamed or moved within its parent or into the library
     * is found by its id; one whose folder is gone is dropped.
     */
    fun recents(): List<CodeRecent> {
        val saved = load()
        val current = saved.mapNotNull(::reconcile)
        if (current != saved) save(current)
        return current.sortedByDescending { it.lastOpened }
    }

    /** Every visible library folder no recent names, recorded as a recent (after a registry was lost). */
    private fun adoptLibraryFolders() {
        val named = load().mapNotNull { (it.location as? CodeProjectLocation.Library)?.name }.toSet()
        for (folder in library.listFiles().orEmpty().sortedBy { it.name }) {
            if (!folder.isDirectory || folder.name.startsWith(".") || folder.name in named) continue
            runCatching { remember(folder, CodeProjectLocation.Library(folder.name)) }
        }
    }

    fun recent(id: CodeProjectId): CodeRecent? = load().firstOrNull { it.id == id }

    /** The names already used in the library (folders, the library recents, and the names they wait to take), so a clone suggests a free one. */
    fun libraryNames(): Set<String> =
        (library.list()?.toSet() ?: emptySet()) + load().flatMap { recent ->
            val folder = (recent.location as? CodeProjectLocation.Library)?.name
            if (folder == null) emptyList() else listOfNotNull(folder, recent.pendingName)
        }

    /** A new empty project folder in the library. */
    fun create(name: String): CodeRecent {
        checkName(name)
        makeLibrary()
        val folder = File(library, name)
        if (folder.exists() || load().any { it.pendingName == name }) codeFail(CodeFailure.NameTaken)
        if (!folder.mkdir()) codeFail(CodeFailure.Storage("create failed"))
        return remember(folder, CodeProjectLocation.Library(name))
    }

    /** A folder already in the library (a finished clone or copy) as a recent. */
    fun addLibraryFolder(name: String): CodeRecent {
        val folder = File(library, name)
        if (!folder.isDirectory) codeFail(CodeFailure.Storage("missing folder"))
        return remember(folder, CodeProjectLocation.Library(name))
    }

    /**
     * A picked SAF tree, by its POSIX path ([com.usesenko.app.data.MountedFoldersStore.resolvePosixPath]). Null (a tree
     * with no POSIX path) can't be opened in place: [CodeOpenFolder.CopyNeeded]. One directly in the library is kept by name.
     */
    fun openFolder(posixPath: String?): CodeOpenFolder {
        if (posixPath == null) return CodeOpenFolder.CopyNeeded
        val folder = File(posixPath).canonicalFile
        if (!folder.isDirectory) codeFail(CodeFailure.InvalidPath)
        val location = if (folder.parentFile == library.canonicalFile) {
            CodeProjectLocation.Library(folder.name)
        } else {
            CodeProjectLocation.Folder(folder.path)
        }
        return CodeOpenFolder.Opened(remember(folder, location))
    }

    /** The project's folder now, found by id when it moved. */
    fun resolve(recent: CodeRecent): File {
        val found = locate(recent) ?: codeFail(CodeFailure.Storage("missing folder"))
        if (found.second != recent.location) update(recent.id) { it.copy(location = found.second, title = found.first.name) }
        return found.first
    }

    fun projectId(folder: File): CodeProjectId? = ids.stored(folder)?.let(::CodeProjectId)

    /** Marks the project opened now. */
    fun touch(id: CodeProjectId, isGit: Boolean? = null) =
        update(id) { it.copy(lastOpened = System.currentTimeMillis(), isGit = isGit ?: it.isGit) }

    /** Renames a library project's folder (and its title); an opened folder keeps its name and changes title only. */
    fun renameProject(id: CodeProjectId, name: String) {
        checkName(name)
        val recent = recent(id) ?: codeFail(CodeFailure.NotOpen)
        if (recent.location !is CodeProjectLocation.Library) {
            update(id) { it.copy(title = name) }
            return
        }
        val from = resolve(recent)
        val to = File(library, name)
        if (to.exists()) codeFail(CodeFailure.NameTaken)
        if (!from.renameTo(to)) codeFail(CodeFailure.Storage("rename failed"))
        update(id) { it.copy(location = CodeProjectLocation.Library(name), title = name) }
    }

    /**
     * Renames a project from its own workspace: the title now, and a library project's folder once nobody holds it
     * ([settleName]). An opened folder keeps its name.
     */
    fun renameOpenProject(id: CodeProjectId, name: String) {
        checkName(name)
        val recent = recent(id) ?: codeFail(CodeFailure.NotOpen)
        val folder = (recent.location as? CodeProjectLocation.Library)?.name
        if (folder == null) {
            update(id) { it.copy(title = name) }
            return
        }
        if (name != folder && name != recent.pendingName && name in libraryNames()) codeFail(CodeFailure.NameTaken)
        update(id) { it.copy(title = name, pendingName = name.takeIf { it != folder }) }
    }

    /**
     * Gives a library project's folder the name it took while open (nobody holds it now). A name taken since leaves the
     * folder's own.
     */
    fun settleName(id: CodeProjectId) {
        val recent = recent(id) ?: return
        val name = recent.pendingName ?: return
        runCatching {
            update(id) { it.copy(pendingName = null) }
            runCatching { renameProject(id, name) }.onFailure {
                val folder = (recent.location as? CodeProjectLocation.Library)?.name ?: return
                update(id) { it.copy(title = folder) }
            }
        }
    }

    /**
     * Deletes a library project: its folder is moved out of the library at once (so it is gone from every list), then
     * removed; a removal cut short is finished by [purgeTrash]. An opened folder is only forgotten (it is the user's).
     */
    fun deleteProject(id: CodeProjectId) {
        val recent = recent(id) ?: return
        if (recent.location is CodeProjectLocation.Library) {
            locate(recent)?.first?.let { folder ->
                val bin = File(trash, "Projects").apply { mkdirs() }
                val moved = File(bin, "${id.raw}-${folder.name}")
                if (!folder.renameTo(moved)) codeFail(CodeFailure.Storage("delete failed"))
                moved.deleteRecursively()
            }
        }
        forget(id)
    }

    /** Drops the recent, its state and recovery copies, and its own trash (files deleted in it); the folder stays. */
    fun forget(id: CodeProjectId) {
        save(load().filterNot { it.id == id })
        stateFolder(id).deleteRecursively()
        File(trash, id.raw).deleteRecursively()
    }

    /**
     * The library's load: deleted projects whose removal was cut short go, and so do files deleted in a project more
     * than [TRASH_DAYS] ago (by when they were moved there), except in projects open now ([keeping]). A project's trash
     * that belongs to no recent goes too, but only while the registry reads: with none, nothing is known to be unused.
     */
    fun purgeTrash(keeping: Set<CodeProjectId> = emptySet(), now: Long = System.currentTimeMillis()) {
        File(trash, "Projects").deleteRecursively()
        val registry = read()
        val known = (registry as? Registry.Read)?.recents?.map { it.id.raw }?.toSet()
        val keep = keeping.map { it.raw }.toSet()
        val cutoff = now - TRASH_DAYS * 86_400_000L
        for (bin in trash.listFiles().orEmpty()) {
            val name = bin.name
            if (!bin.isDirectory || runCatching { UUID.fromString(name) }.isFailure || name in keep) continue
            if (known != null && name !in known) { bin.deleteRecursively(); continue }
            // The engine moves a deleted entry to <trash>/<id>/<project folder name>/<entry>.
            for (folder in bin.listFiles().orEmpty()) {
                for (entry in folder.listFiles().orEmpty()) {
                    if (runCatching { movedAt(entry) }.getOrDefault(now) < cutoff) entry.deleteRecursively()
                }
            }
        }
    }

    // Recovery copies (one lock: the workspace and the coordinator's worker both reach the index)

    /** A file or folder moved in the project: copies at or under [from] are recorded under [to]. */
    @Synchronized
    fun moveRecoveries(from: String, to: String, id: CodeProjectId) {
        val index = recoveryIndex(id)
        if (index.values.none { codePathIsWithin(it, from) }) return
        saveRecoveryIndex(index.mapValues { (_, path) -> if (codePathIsWithin(path, from)) to + path.substring(from.length) else path }, id)
    }

    /** A file or folder deleted in the project: copies at or under [path] go. */
    @Synchronized
    fun removeRecoveries(under: String, id: CodeProjectId) {
        val index = recoveryIndex(id).toMutableMap()
        val names = index.filterValues { codePathIsWithin(it, under) }.keys
        if (names.isEmpty()) return
        for (name in names) { File(recoveryFolder(id), name).delete(); index -= name }
        saveRecoveryIndex(index, id)
    }

    /**
     * A project's recovery copies (SE_SAVE_COPY of edits a close or the app going away couldn't save):
     * `<app data>/<id>/recovery/`, outside every project and never shown in Files, with `index.json` naming each copy's
     * project-relative path. Named to the engine when the project opens: the one folder SE_SAVE_COPY may write to.
     */
    fun recoveryFolder(id: CodeProjectId): File = File(stateFolder(id), "recovery")

    /** The index's paths; one that can't be read is kept aside (its copies stay on disk), never written over. */
    private fun recoveryIndex(id: CodeProjectId): Map<String, String> {
        val file = File(recoveryFolder(id), "index.json")
        if (!file.exists()) return emptyMap()
        return runCatching { codeJson.decodeFromString(RecoveryIndex.serializer(), file.readText()).copies }.getOrElse {
            file.renameTo(File(recoveryFolder(id), "index-unreadable-${System.currentTimeMillis()}.json"))
            emptyMap()
        }
    }

    private fun saveRecoveryIndex(index: Map<String, String>, id: CodeProjectId) {
        val folder = recoveryFolder(id)
        if (index.isEmpty()) { folder.deleteRecursively(); return }
        writeAtomically(File(folder, "index.json"), codeJson.encodeToString(RecoveryIndex.serializer(), RecoveryIndex(index)))
    }

    /** Where [path]'s recovery copy goes (the folder made), recorded in the index; the same file each time. */
    @Synchronized
    fun recoveryFile(path: String, id: CodeProjectId): File {
        val index = recoveryIndex(id).toMutableMap()
        val name = index.entries.firstOrNull { it.value == path }?.key ?: "${UUID.randomUUID()}.txt"
        index[name] = path
        saveRecoveryIndex(index, id)
        return File(recoveryFolder(id), name)
    }

    /** Every recovery copy that exists, by project-relative path. */
    @Synchronized
    fun recoveries(id: CodeProjectId): Map<String, File> =
        recoveryIndex(id).mapNotNull { (name, path) -> File(recoveryFolder(id), name).takeIf { it.isFile }?.let { path to it } }.toMap()

    /** [path]'s recovery copy goes (its edits were saved or discarded by the person). */
    @Synchronized
    fun removeRecovery(path: String, id: CodeProjectId) {
        val index = recoveryIndex(id).toMutableMap()
        val names = index.filterValues { it == path }.keys
        if (names.isEmpty()) return
        for (name in names) { File(recoveryFolder(id), name).delete(); index -= name }
        saveRecoveryIndex(index, id)
    }

    /**
     * The project's own trash folder, made on first use. It is on the library's volume; for an opened folder on shared
     * storage the engine copies into it and removes the original.
     */
    fun trashFor(id: CodeProjectId): File {
        val folder = File(trash, id.raw)
        if (!folder.isDirectory && !folder.mkdirs()) codeFail(CodeFailure.Storage("trash failed"))
        return folder
    }

    // State

    fun state(id: CodeProjectId): CodeProjectState = runCatching {
        codeJson.decodeFromString(CodeProjectState.serializer(), File(stateFolder(id), "state.json").readText())
    }.getOrElse { CodeProjectState() }

    fun saveState(state: CodeProjectState, id: CodeProjectId) {
        val folder = stateFolder(id)
        writeAtomically(File(folder, "state.json"), codeJson.encodeToString(CodeProjectState.serializer(), state))
    }

    // Plumbing

    @Serializable
    private data class RegistryFile(val version: Int = 1, val recents: List<CodeRecent> = emptyList())

    @Serializable
    private data class RecoveryIndex(val copies: Map<String, String> = emptyMap())

    private sealed interface Registry {
        data class Read(val recents: List<CodeRecent>) : Registry
        data object Missing : Registry
    }

    private fun stateFolder(id: CodeProjectId) = File(appData, id.raw)

    /**
     * The registry as it is on disk. One that exists but can't be read (a write cut short, a newer build's) is moved
     * aside to `registry-unreadable-<time>.json`, never written over, and the library's own folders come back as recents.
     */
    private fun read(): Registry {
        if (!registryFile.exists()) return Registry.Missing
        val text = runCatching { registryFile.readText() }.getOrNull()
        val decoded = text?.let { runCatching { codeJson.decodeFromString(RegistryFile.serializer(), it).recents }.getOrNull() }
        if (decoded != null) return Registry.Read(decoded)
        // Unreadable now, but it exists: kept aside, so no write of an empty list replaces what may still be recovered.
        if (text == null) codeFail(CodeFailure.Storage("registry unreadable"))
        // One per unreadable registry: a second never deletes the first.
        val aside = File(appData, "registry-unreadable-${System.currentTimeMillis()}.json")
        if (!registryFile.renameTo(aside)) codeFail(CodeFailure.Storage("registry unreadable"))
        adoptLibraryFolders()
        return (read() as? Registry.Read) ?: Registry.Missing
    }

    private fun load(): List<CodeRecent> = (read() as? Registry.Read)?.recents ?: emptyList()

    private fun save(recents: List<CodeRecent>) =
        writeAtomically(registryFile, codeJson.encodeToString(RegistryFile.serializer(), RegistryFile(recents = recents)))

    private fun update(id: CodeProjectId, change: (CodeRecent) -> CodeRecent) {
        val recents = load()
        if (recents.none { it.id == id }) return
        save(recents.map { if (it.id == id) change(it) else it })
    }

    /**
     * Reads (or assigns) [folder]'s id and records the recent, opened now. A folder already recorded keeps its entry. An
     * id that a different, still existing folder is registered under (a copy made away from its original, which
     * [OfficeDocumentId] can't tell from a move) is replaced by a new one; a folder whose old location is gone was moved
     * and keeps it. On storage without attributes, a folder recorded at the same place keeps its registry id.
     */
    private fun remember(folder: File, location: CodeProjectLocation): CodeRecent {
        val recents = load()
        val here = key(folder)
        val stored = ids.stored(folder)
        val raw = when {
            stored != null && recents.any { it.id.raw == stored && isElsewhere(it, here) } -> fresh(folder)
            stored != null -> ids.id(folder)
            else -> recents.firstOrNull { recent -> currentFolder(recent)?.let(::key) == here }?.id?.raw
                ?.also { ids.store(it, folder) } ?: fresh(folder)
        }
        val id = CodeProjectId(raw)
        val renamed = recents.firstOrNull { it.id == id && it.pendingName != null }
        val recent = CodeRecent(id, renamed?.title ?: folder.name, location, System.currentTimeMillis(), isGit(folder), renamed?.pendingName)
        save(if (recents.any { it.id == id }) recents.map { if (it.id == id) recent else it } else recents + recent)
        return recent
    }

    /** A new id, written on [folder]; on storage without attributes it lives only in the registry. */
    private fun fresh(folder: File): String {
        val id = UUID.randomUUID().toString()
        ids.store(id, folder)
        return id
    }

    /** Whether [recent]'s folder still exists somewhere other than [path], carrying its id. */
    private fun isElsewhere(recent: CodeRecent, path: String): Boolean {
        val folder = currentFolder(recent) ?: return false
        return key(folder) != path && ids.stored(folder) == recent.id.raw
    }

    /** [recent]'s folder at its recorded location, when it exists there (no search, no registry change). */
    private fun currentFolder(recent: CodeRecent): File? = when (val location = recent.location) {
        is CodeProjectLocation.Library -> File(library, location.name)
        is CodeProjectLocation.Folder -> File(location.path)
    }.takeIf { it.isDirectory }

    private fun key(folder: File): String = runCatching { folder.canonicalPath }.getOrDefault(folder.absolutePath)

    private fun reconcile(recent: CodeRecent): CodeRecent? {
        val (folder, location) = locate(recent) ?: return null
        return recent.copy(location = location, title = if (location == recent.location) recent.title else folder.name, isGit = isGit(folder))
    }

    /** Where [recent]'s folder is now: at its location, else carrying its id in the old parent or the library. */
    private fun locate(recent: CodeRecent): Pair<File, CodeProjectLocation>? {
        val at = when (val location = recent.location) {
            is CodeProjectLocation.Library -> File(library, location.name)
            is CodeProjectLocation.Folder -> File(location.path)
        }
        val stored = if (at.isDirectory) ids.stored(at) else null
        if (at.isDirectory && stored == recent.id.raw) return at to recent.location
        val parents = listOfNotNull(at.parentFile, library).distinctBy { it.absolutePath }
        for (parent in parents) {
            val found = ids.fileFor(recent.id.raw, parent) ?: continue
            if (ids.stored(found) != recent.id.raw) continue
            val location = if (found.parentFile?.absolutePath == library.absolutePath) {
                CodeProjectLocation.Library(found.name)
            } else {
                CodeProjectLocation.Folder(found.path)
            }
            return found to location
        }
        // Storage without attributes: the id is the registry's.
        if (at.isDirectory && stored == null) return at to recent.location
        return null
    }

    private fun makeLibrary() {
        if (!library.isDirectory && !library.mkdirs()) codeFail(CodeFailure.Storage("library not made"))
    }

    private fun writeAtomically(file: File, text: String) {
        val folder = file.parentFile ?: codeFail(CodeFailure.Storage("no folder"))
        try {
            folder.mkdirs()
            val temp = File(folder, ".${file.name}.${UUID.randomUUID()}.saving")
            try {
                // On disk before the rename: power lost after it never leaves an empty or partial file in its place.
                FileOutputStream(temp).use { out ->
                    out.write(text.toByteArray(Charsets.UTF_8))
                    out.fd.sync()
                }
                if (!temp.renameTo(file)) throw IOException("replace failed")
            } finally {
                temp.delete()
            }
        } catch (_: IOException) {
            codeFail(CodeFailure.Storage("not saved"))
        }
    }

    companion object {
        val ids: OfficeDocumentId get() = OfficeDocumentId.codeProjects
        const val MAX_NAME_BYTES = 128
        /** How long a file deleted in a project stays in its trash. */
        const val TRASH_DAYS = 30

        /** The app's: the shared `Code` folder, `filesDir/code` for app data, and `filesDir/code-trash` for the trash. */
        fun application(context: Context): CodeStore {
            val files = context.filesDir
            val library = File(files, "senko-global/shared/Code")
            runtimeLibrary = library
            return CodeStore(library, File(files, "code"), File(files, "code-trash"),
                movedAt = { file -> android.system.Os.lstat(file.path).st_ctime * 1000 })
        }

        /**
         * The app's library folder, the one the on-device runtime mounts (`/var/senko/shared/Code`): set once the app's
         * store is made. A project in another store's library (a test's) isn't visible to the runtime.
         */
        @Volatile var runtimeLibrary: File? = null
            private set

        /** A project name: a new top-level folder's (as SE_CLONE_START): not empty, not hidden, no slashes, at most 128 bytes. */
        fun checkName(name: String) {
            val bytes = name.toByteArray(Charsets.UTF_8).size
            if (bytes == 0 || bytes > MAX_NAME_BYTES || name.startsWith(".") || '/' in name || '\u0000' in name || name.trim() != name) {
                codeFail(CodeFailure.InvalidName)
            }
        }

        fun isGit(folder: File) = File(folder, ".git").exists()

        /** The branch a `.git/HEAD` names (`ref: refs/heads/<branch>`), or a detached HEAD's short hash. */
        fun branch(head: String): String? {
            val line = head.trim()
            if (line.startsWith("ref:")) {
                val ref = line.removePrefix("ref:").trim()
                return ref.removePrefix("refs/heads/").ifEmpty { null }
            }
            if (line.length < 7 || !line.all { it.isDigit() || it.lowercaseChar() in 'a'..'f' }) return null
            return line.take(7)
        }
    }
}
