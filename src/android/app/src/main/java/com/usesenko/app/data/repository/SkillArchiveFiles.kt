package com.usesenko.app.data.repository

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.SimpleFileVisitor
import java.nio.file.FileVisitResult
import java.nio.file.LinkOption
import java.nio.file.attribute.BasicFileAttributes
import java.util.UUID

/** Archive planning and filesystem work; the repository owns document import and metadata writes. */
internal class SkillArchiveFiles(
    private val warn: (String) -> Unit = {},
    private val info: (String) -> Unit = {},
    private val now: () -> Long = System::currentTimeMillis,
    private val newId: () -> String = { UUID.randomUUID().toString() },
    /** Where older versions staged an import (in the cache); swept by [recover]. */
    private val staging: () -> File = { File(System.getProperty("java.io.tmpdir"), "senko-skill-import") },
    /** Called at each step of an import with the step's name; a test throws here to stand for a process death. */
    private val fault: (String) -> Unit = {},
    /** A rename, or a copy and a delete where the two folders are on different volumes. */
    private val move: (File, File) -> Boolean = ::moveFile,
    /** The registry's row of a skill, kept in a workspace before the document is written and put back by [recover]. */
    private val registry: Registry = Registry.None,
    /**
     * The app-private folder imports work in (the app gives `noBackupFilesDir/skill-imports`): on the skills
     * folder's file system, so every move is a rename, but outside every folder the sandbox sees and every backup.
     */
    private val workspaces: () -> File = { File(System.getProperty("java.io.tmpdir"), "senko-skill-imports") },
    /** Where an earlier layout kept the workspaces; swept by [recover], never read. */
    private val earlierWorkspaces: () -> File? = { null },
) {
    /** What an import keeps of a skill's registry row: its text, and how to put it back (null: there was none). */
    interface Registry {
        fun row(id: String): String?
        fun restore(id: String, row: String?)
        /** Whether a saved [row] may be written back for skill [id]. */
        fun isValid(id: String, row: String): Boolean = true
        /** Makes skill [id]'s row describe the document now on disk again, as a rescan does. */
        fun rebuild(id: String) = Unit
        object None : Registry {
            override fun row(id: String): String? = null
            override fun restore(id: String, row: String?) = Unit
        }
    }

    companion object {
        /**
         * What an import's folder was called when it sat in the skills folder, earlier on this branch. Such a folder
         * found there now is a leftover or something the sandbox planted: removed at start, never read.
         */
        const val WORKSPACE_PREFIX = ".import-"
        private const val JOURNAL = "journal"
        private const val COMMIT = "commit"
        private const val SKILL_LINE = "skill"
        private const val ROW = "row"
        private const val DONE = "done"
        private const val ATTEMPTS = "attempts"
        /** How many starts try to finish a workspace before it is dropped. */
        const val RECOVERY_ATTEMPTS = 3
        private const val BACK = "back"
        private const val HELD = "held"
        private val STEP_KINDS = setOf("dir", "old", "new", "row", "back")

        /** Workspaces an import of this process is using right now; any other one was left by a process that died. */
        private val live: MutableSet<String> = java.util.concurrent.ConcurrentHashMap.newKeySet()

        private fun moveFile(from: File, to: File): Boolean = from.renameTo(to) || runCatching {
            from.copyTo(to, overwrite = true)
            check(from.delete())
        }.isSuccess

        /** The archive's skill document: a `SKILL.md` at the top or one folder down, the first one listed. */
        private fun documentEntry(entries: List<SkillArchiveReader.ZipEntryData>) = entries.firstOrNull {
            it.name == "SKILL.md" || (it.name.endsWith("/SKILL.md") && it.name.count { char -> char == '/' } == 1)
        }

        /**
         * The text of the skill document an archive holds, read without writing anything, or null when the
         * bytes are not a readable archive or hold no document. An import reads the same document.
         */
        fun documentIn(archive: ByteArray): String? {
            val entries = try { SkillArchiveReader.read(archive.inputStream()) } catch (_: Exception) { return null }
            return documentEntry(entries)?.data?.toString(Charsets.UTF_8)?.takeUnless(String::isBlank)
        }
    }

    /**
     * Imports an archive as one step: either the skill's files and its document are all in place afterwards, or
     * the skill is exactly as it was and the registry was never touched.
     *
     * Outside [atomically]: the archive is read and decoded, [destination] says from its document which folder
     * the skill has (null: not a skill), every file's destination is validated (inside the folder through its real
     * path, no file where a folder is needed and no folder where a file is), and all files are written to a
     * workspace beside the skill's folder (`.import-…`, on the same volume). Inside [atomically] (the repository's
     * lock) the destination, the plan and the workspace are checked again (the sandbox can write to the skills
     * folder, so a staged file may have been swapped for a link), the files are moved into place with the files they
     * replace set aside in the workspace, and [importDocument] writes the registry row and the document. Each move
     * is written to the workspace's journal before it is made. When a move or [importDocument] fails, or
     * [importDocument] refuses, every moved file is put back; a backup that cannot be put back stays in the
     * workspace, and [recover] finishes it at the next start, as it does an import the process died in. Nothing
     * here follows a link inside the workspace or deletes through one.
     */
    fun <T> importArchive(
        input: InputStream, destination: (String) -> File?, atomically: (() -> T?) -> T? = { it() }, importDocument: (String) -> T?,
    ): T? {
        val entries = try { SkillArchiveReader.read(input) } catch (error: Exception) {
            warn("Failed to read zip archive: ${error.message}")
            return null
        }
        val document = documentEntry(entries) ?: return null
        val content = document.data.toString(Charsets.UTF_8).takeUnless(String::isBlank) ?: return null
        val root = destination(content)?.let(::resolve) ?: return null
        val prefix = document.name.removeSuffix("SKILL.md")
        val siblings = entries.asSequence().filter { !it.isDirectory && it.name.startsWith(prefix) }
            .map { it.name.removePrefix(prefix) to it.data }
            .filter { (path, _) -> path.isNotEmpty() && path != "SKILL.md" && !path.startsWith('.') && ".." !in path }
            .toList()
        val paths = siblings.map { it.first }
        plan(root, paths) ?: return null

        val imports = workspaces().also { it.mkdirs() }.let(::resolve)?.takeIf(::isPlainFolder) ?: return null
        val workspace = File(imports, newId())
        live += workspace.path
        var keep = false
        try {
            try {
                check(workspace.mkdir() && isOwnWorkspace(imports, workspace)) { "no staging folder" }
                siblings.forEachIndexed { index, (_, data) -> File(workspace, "new-$index").writeBytes(data) }
            } catch (error: Exception) {
                warn("Skill archive files could not be staged: ${error.message}")
                return null
            }
            fault("staged")
            return atomically {
                // What may have changed since the plan was made: the skill's folder, what stands in it, the workspace.
                val targets = if (destination(content)?.let(::resolve) == root) plan(root, paths) else null
                if (targets == null) {
                    warn("Skill archive destination changed before the import")
                    return@atomically null
                }
                val document = File(root, "SKILL.md")
                val documentIndex = targets.size
                val untouched = isOwnWorkspace(imports, workspace) && targets.indices.all { index ->
                    isPlainFile(File(workspace, "new-$index")) && !exists(File(workspace, "old-$index"))
                } && !exists(File(workspace, "old-$documentIndex")) && (!exists(document) || isPlainFile(document))
                if (!untouched) {
                    warn("Skill archive staging folder was changed before the import")
                    return@atomically null
                }
                val journal = Journal(workspace, root.name)
                // The row this process read; its own undo puts back this one, the file is for the next start only.
                var held: Saved? = null
                fun undo() {
                    val left = rollback(workspace, root, journal.steps, held)
                    if (left.isNotEmpty()) {
                        keep = true
                        keepProgress(workspace, root.name, left)
                    }
                }
                try {
                    try {
                        targets.forEachIndexed { index, target ->
                            generateSequence(target.parentFile) { it.parentFile }.takeWhile { !it.exists() }.toList().asReversed().forEach {
                                journal.add("dir", index, it)
                                check((it == root || isSafeAt(root, it)) && (it.mkdir() || isPlainFolder(it))) { "no folder" }
                            }
                            fault("folder:$index")
                            if (target.exists()) {
                                journal.add("old", index, target)
                                check(isSafeAt(root, target) && move(target, File(workspace, "old-$index"))) { "could not set the old file aside" }
                                fault("aside:$index")
                            } else journal.add("new", index, target)
                            check(isSafeAt(root, target) && move(File(workspace, "new-$index"), target)) { "could not move the file into place" }
                            fault("placed:$index")
                        }
                        // The row and the document are written down like the files before they change, so that a
                        // death at any point before `commit` leaves the folder, the document and the row as they were.
                        val row = registry.row(root.name)
                        held = Saved(row)
                        File(workspace, ROW).writeText(row?.let { "$ROW\n$it" } ?: "none\n")
                        journal.add(ROW, 0, root)
                        fault("row")
                        if (!exists(root)) {
                            journal.add("dir", documentIndex, root)
                            check(root.mkdir()) { "no folder" }
                        }
                        if (exists(document)) {
                            journal.add("old", documentIndex, document)
                            check(isSafeAt(root, document) && move(document, File(workspace, "old-$documentIndex"))) { "could not set the old document aside" }
                        } else journal.add("new", documentIndex, document)
                    } catch (error: Exception) {
                        warn("Skill archive files could not be written: ${error.message}")
                        undo()
                        return@atomically null
                    }
                    fault("document")
                    val imported = try { importDocument(content) } catch (error: Exception) {
                        undo()
                        throw error
                    }
                    if (imported == null) undo() else {
                        fault("written")
                        // The import is done whether or not its end can be written: when `commit` cannot be, a
                        // `done` file, or failing that the journal's removal, tells the next start to finish it.
                        if (runCatching { fault("commit"); journal.commit() }.isFailure) {
                            warn("Could not mark a finished skill import as done; the next start finishes it")
                            if (runCatching { File(workspace, DONE).writeText("") }.isFailure && !deleteEntry(File(workspace, JOURNAL))) {
                                warn("Could not mark a finished skill import as done in any way")
                            }
                        }
                    }
                    imported
                } finally { journal.close() }
            }
        } catch (crash: Throwable) {
            // An error that is not an exception stands for a process going down: the next start finishes the import.
            if (crash !is Exception) keep = true
            throw crash
        } finally {
            live -= workspace.path
            if (!keep) fault("cleanup")
            if (!keep && !deleteTree(workspace)) warn("Could not remove a skill import's staging folder")
        }
    }

    /**
     * Where each of [paths] really goes under [root]; null when any of them is unsafe (outside the folder through
     * its real path) or impossible (a file where a folder is needed, a folder where a file is).
     */
    private fun plan(root: File, paths: List<String>): List<File>? = paths.map { path ->
        // A journal holds one step per line, its fields split by tabs: no name may break a line or a field.
        if (path.any(Char::isISOControl)) {
            warn("Skill archive entry name holds a control character")
            return null
        }
        val target = File(root, path)
        if (!contained(root, target)) {
            warn("Unsafe skill archive destination: $path")
            return null
        }
        val real = resolve(target) ?: return null
        if (real.isDirectory || generateSequence(real.parentFile) { it.parentFile }.takeWhile { it != root }.any { it.isFile }) {
            warn("Skill archive destination is taken: $path")
            return null
        }
        real
    }

    /** One step of an import: a folder made (`dir`), a file set aside (`old`), a file put where none was (`new`). */
    private data class Step(val kind: String, val index: Int, val path: File)

    /** What a journal says: the skill's folder and the steps, in the order they were made. */
    private class Parsed(val folder: File, val steps: List<Step>)

    /**
     * A workspace's journal: a first line naming the skill (`skill`, its folder's name), then one line per step,
     * handed to the system before the step is made.
     */
    private class Journal(workspace: File, skill: String) : java.io.Closeable {
        private val out = java.io.FileOutputStream(File(workspace, JOURNAL), true)
        val steps = mutableListOf<Step>()
        init { line("$SKILL_LINE\t$skill") }
        private fun line(text: String) { out.write("$text\n".toByteArray()); out.flush() }
        fun add(kind: String, index: Int, path: File) {
            line("$kind\t$index\t${path.path}")
            steps += Step(kind, index, path)
        }
        fun commit() = line(COMMIT)
        override fun close() = out.close()
    }

    /**
     * Puts back what [steps] changed, last step first: a file put where none was is removed, a file set aside is
     * moved back, a folder made for the import is removed when empty. No link is followed: a link where a file was
     * put is removed itself, and a backup that is not a plain file is left alone. False when a file set aside could
     * not be put back: the workspace, which holds its only copy, must then stay.
     */
    private fun rollback(workspace: File, folder: File, steps: List<Step>, held: Saved? = null): List<Step> {
        val left = ArrayList<Step>()
        var folderInTheWay = 0
        var notDeleted = 0
        for (step in steps.asReversed()) {
            // Checked again at the moment of acting: a folder above it may have been swapped for a link meanwhile.
            val path = place(folder, step.path, folderItself = step.kind == "dir" || step.kind == ROW)
                ?.takeIf { step.kind == ROW || it == folder || isSafeAt(folder, it) }
            if (path == null) {
                warn("A step of a skill import names a place outside its skill; it is not undone")
                left += step
                continue
            }
            when (step.kind) {
                // Tried once: a deletion is never repeated on a later start, where the file could be a new one.
                "new" -> when {
                    isPlainFolder(path) -> folderInTheWay++
                    !deleteEntry(path) -> notDeleted++
                }
                "old", BACK -> {
                    val backup = File(workspace, "old-${step.index}")
                    if (!exists(backup)) continue
                    // The first time, what the import put there is removed; a retry only fills an empty place.
                    val cleared = if (step.kind == "old") !isPlainFolder(path) && deleteEntry(path) else !exists(path)
                    if (!isPlainFile(backup) || !cleared || !move(backup, path)) {
                        warn("Could not put back a skill file an import had set aside; it is kept for the next start")
                        left += step.copy(kind = BACK)
                    }
                }
                // A folder the import made that has since become a link: the link is removed, never followed.
                "dir" -> if (isPlainFolder(path)) path.delete() else if (Files.isSymbolicLink(path.toPath())) deleteEntry(path)
                ROW -> {
                    val saved = held ?: savedRow(workspace)
                    // Not written back yet, so it is tried again; once written, it is never written again.
                    if (saved == null || runCatching { registry.restore(folder.name, saved.value) }.isFailure) {
                        warn("Could not put back a skill's registry row; the import is kept for the next start")
                        left += step
                    }
                }
            }
        }
        if (folderInTheWay + notDeleted > 0) {
            // Counts and kinds only; these are not tried again.
            warn("${folderInTheWay + notDeleted} file(s) a skill import had put in place not removed: " +
                "$folderInTheWay where a folder now stands, $notDeleted that could not be deleted")
        }
        return left.asReversed()
    }

    /**
     * After a pass that could not finish: the journal becomes the steps still left, written to a new file and
     * renamed over the old one, so a later start never repeats what this pass did. When that cannot be written,
     * the journal is renamed to `held`, which a later start reads in a restricted way: only the restores of files
     * set aside, and only into an empty place; no row, no removal. When even the rename fails, nothing more can be
     * done and a later start reads the journal as it is.
     */
    private fun keepProgress(workspace: File, skill: String, left: List<Step>) {
        val journal = File(workspace, JOURNAL)
        val written = runCatching {
            val next = File(workspace, "$JOURNAL.next")
            java.io.FileOutputStream(next).use { out ->
                out.write((listOf("$SKILL_LINE\t$skill") + left.map { "${it.kind}\t${it.index}\t${it.path.path}" }).joinToString("\n", postfix = "\n").toByteArray())
                // On the disk before the rename: a power loss must never leave a journal that lists no step.
                out.fd.sync()
            }
            Files.move(next.toPath(), journal.toPath(), java.nio.file.StandardCopyOption.REPLACE_EXISTING, java.nio.file.StandardCopyOption.ATOMIC_MOVE)
            deleteEntry(File(workspace, HELD))
        }.isSuccess
        if (written) return
        val held = runCatching { Files.move(journal.toPath(), File(workspace, HELD).toPath(), java.nio.file.StandardCopyOption.ATOMIC_MOVE) }.isSuccess
        warn(if (held) "Could not record a skill import's progress; later starts only retry its restores"
            else "Could not record a skill import's progress in any way")
    }

    /**
     * At the start of the app: finishes every import in [skills] that a process left behind. A workspace whose
     * journal says the import finished, or that never moved a file, is removed; any other one is rolled back, so
     * the skill is as it was before that import, and removed once every file is back. The folders older versions
     * staged in, in the cache, are removed.
     *
     * The sandbox can write to the skills folder, so nothing found there is trusted: a workspace that is a link, or
     * whose real folder is not in [skills], is left alone; a journal acts only when every step names a place in its
     * own skill's folder (the folder itself for a folder it made), reached without a link above it; and every
     * removal deletes a link itself, never what it points to.
     */
    fun recover(skills: File) {
        val root = resolve(skills) ?: return
        // Never read: the sandbox can write here, so a journal found in the skills folder could name any skill's row.
        val planted = root.listFiles().orEmpty().filter { it.name.startsWith(WORKSPACE_PREFIX) }
        val removed = planted.count(::deleteTree)
        if (planted.isNotEmpty()) warn("Removed $removed of ${planted.size} import folders found in the skills folder, unread")
        val imports = resolve(workspaces()) ?: return
        for (workspace in imports.listFiles().orEmpty()) {
            if (workspace.path in live) continue
            if (!isOwnWorkspace(imports, workspace)) {
                warn("A skill import's staging folder is not a plain folder in its own folder; left alone")
                continue
            }
            // A journal whose progress could not be written was renamed `held`: only its restores are retried.
            val restricted = !isPlainFile(File(workspace, JOURNAL)) && isPlainFile(File(workspace, HELD))
            val lines = runCatching { File(workspace, if (restricted) HELD else JOURNAL).takeIf(::isPlainFile)?.readText() }.getOrNull()
                ?.let(::completeLines).orEmpty()
            // Finished: the journal ends with `commit`, or a `done` file says so where `commit` could not be written.
            val finished = lines.lastOrNull() == COMMIT || isPlainFile(File(workspace, DONE))
            val parsed = if (lines.isEmpty() || finished) null else parse(root, lines)
            if (lines.isNotEmpty() && !finished && parsed == null) {
                failed(workspace, "its journal does not check out; nothing is undone")
                continue
            }
            // A saved row is written back only when it checks out; otherwise the files and the document still go back.
            val rowChecksOut = parsed == null || parsed.steps.none { it.kind == ROW } ||
                savedRow(workspace)?.let { saved -> saved.value == null || registry.isValid(parsed.folder.name, saved.value) } == true
            if (!rowChecksOut) warn("An interrupted skill import's saved registry row does not check out; it is not written back")
            val steps = parsed?.steps?.filter { rowChecksOut || it.kind != ROW }
                ?.let { all -> if (restricted) all.filter { it.kind == "old" || it.kind == BACK }.map { it.copy(kind = BACK) } else all }
            if (parsed != null && parsed.steps.isEmpty() && workspace.listFiles().orEmpty().any { it.name.startsWith("old-") }) {
                // A journal that lists no step cannot have set a file aside: it is not what it seems, and the file stays.
                failed(workspace, "its journal lists no step but it holds a file set aside")
                continue
            }
            val left = if (parsed == null) emptyList() else rollback(workspace, parsed.folder, steps.orEmpty())
            if (left.isEmpty()) {
                if (parsed != null && parsed.steps.isNotEmpty()) info("Undid an interrupted skill import")
                // A row that was not written back is made to describe the restored document, as a rescan does: one
                // that did not check out, and one a restricted (held) recovery leaves out.
                if ((!rowChecksOut || restricted) && parsed != null) runCatching { registry.rebuild(parsed.folder.name) }
                    .onFailure { warn("Could not rebuild a skill's registry row after an interrupted import") }
                if (!deleteTree(workspace)) warn("Could not remove a skill import's staging folder")
            } else {
                keepProgress(workspace, parsed!!.folder.name, left)
                failed(workspace, "not everything could be put back")
            }
        }
        for (old in staging().listFiles().orEmpty()) if (old.name.startsWith("skill-import-")) deleteTree(old)
        earlierWorkspaces()?.takeIf(::exists)?.let { if (!deleteTree(it)) warn("Could not remove the earlier folder of skill imports") }
    }

    /** The row a workspace kept: its text, or null inside when there was none; null when the file does not read as one. */
    private fun savedRow(workspace: File): Saved? {
        val file = File(workspace, ROW)
        val text = if (isPlainFile(file)) runCatching { file.readText() }.getOrNull() else null
        return when {
            text == "none\n" -> Saved(null)
            text != null && text.startsWith("$ROW\n") -> Saved(text.removePrefix("$ROW\n"))
            else -> null
        }
    }
    private class Saved(val value: String?)

    /**
     * A start that could not finish [workspace]: it is kept for the next start. One that has nothing left to put
     * back (no `old-*` file) is tried at most [RECOVERY_ATTEMPTS] starts in all, and then dropped with one warning,
     * so it is not tried and warned about on every start for ever. One that still holds an `old-*` file (the only
     * copy of a user's file) is never dropped, and neither is one whose counter cannot be written: a full disk must
     * not cost the user a file.
     */
    private fun failed(workspace: File, why: String) {
        val holdsAnOldFile = workspace.listFiles().orEmpty().any { it.name.startsWith("old-") }
        val counter = File(workspace, ATTEMPTS)
        val attempts = (if (isPlainFile(counter)) runCatching { counter.readText().trim().toInt() }.getOrDefault(0) else 0) + 1
        val counted = !holdsAnOldFile && runCatching { counter.writeText(attempts.toString()) }.isSuccess
        if (counted && attempts >= RECOVERY_ATTEMPTS) {
            drop(workspace, "after $attempts starts ($why)")
        } else {
            warn("An interrupted skill import could not be finished ($why); it is kept for the next start")
        }
    }

    private fun drop(workspace: File, why: String) {
        deleteTree(workspace)
        warn("Gave up on an interrupted skill import $why; its staging folder was removed")
    }

    /** The lines of a journal that were written whole: one the process died in has no line end and is not a step. */
    private fun completeLines(text: String): List<String> = text.split('\n').dropLast(1)

    /**
     * The steps of a journal, each with the place it names as it is really reached; null when any line does not
     * check out (no skill line first, an unknown kind or index, a place outside the skill's own folder or reached
     * through a link).
     */
    private fun parse(skills: File, lines: List<String>): Parsed? {
        val header = lines.first().split('\t')
        val id = header.getOrNull(1)
        if (header.size != 2 || header[0] != SKILL_LINE || id.isNullOrEmpty() || id.startsWith('.') || '/' in id || id.any(Char::isISOControl)) {
            return null
        }
        val folder = File(skills, id)
        if (Files.isSymbolicLink(folder.toPath())) return null
        return Parsed(folder, lines.drop(1).map { line ->
            val parts = line.split('\t')
            if (parts.size != 3 || parts[0] !in STEP_KINDS) return null
            val index = parts[1].toIntOrNull()?.takeIf { it >= 0 } ?: return null
            Step(parts[0], index, place(folder, File(parts[2]), folderItself = parts[0] == "dir" || parts[0] == ROW) ?: return null)
        })
    }

    /**
     * Where [path] really is, its last part not followed: inside [folder] through the real path of its parent, or
     * [folder] itself when [folderItself]; null anywhere else.
     */
    private fun place(folder: File, path: File, folderItself: Boolean): File? {
        val name = path.name
        if (name.isEmpty() || name == "." || name == "..") return null
        val parent = path.parentFile?.let(::resolve) ?: return null
        val real = File(parent, name)
        return when {
            real == folder -> real.takeIf { folderItself }
            real.toPath().startsWith(folder.toPath()) -> real
            else -> null
        }
    }

    /**
     * Checked right before each rename, removal or new folder in a skill: [path] is under the skill's [folder],
     * which is not a link, and no folder between them is a link. A guest command running at the same moment can
     * still change a path in its own skill's folder between this check and the act; that is inherent to writing
     * into a folder the sandbox can write to, and it cannot reach outside that folder through it.
     */
    private fun isSafeAt(folder: File, path: File): Boolean {
        if (Files.isSymbolicLink(folder.toPath()) || !path.toPath().startsWith(folder.toPath()) || path == folder) return false
        return generateSequence(path.parentFile) { it.parentFile }.takeWhile { it != folder }.none { Files.isSymbolicLink(it.toPath()) }
    }

    /** A plain folder, not a link, whose real parent is [imports]: the only kind of workspace anything is done in. */
    private fun isOwnWorkspace(imports: File, workspace: File): Boolean = isPlainFolder(workspace) &&
        runCatching { workspace.toPath().toRealPath().parent == imports.toPath().toRealPath() }.getOrDefault(false)

    private fun exists(file: File) = Files.exists(file.toPath(), LinkOption.NOFOLLOW_LINKS)
    private fun isPlainFile(file: File) = Files.isRegularFile(file.toPath(), LinkOption.NOFOLLOW_LINKS)
    private fun isPlainFolder(file: File) = Files.isDirectory(file.toPath(), LinkOption.NOFOLLOW_LINKS)
    /** Removes a file or a link (the link itself); true when nothing is left there. */
    private fun deleteEntry(file: File): Boolean = runCatching { Files.deleteIfExists(file.toPath()) }.isSuccess && !exists(file)

    /** Preserve filename filtering and ordering, while excluding escapes and directory-link cycles. */
    fun inventory(directory: File): List<String> {
        if (!directory.isDirectory) return emptyList()
        val root = resolve(directory) ?: return emptyList()
        data class Pending(val directory: File, val ancestors: Set<File>)
        val pending = ArrayDeque<Pending>()
        pending.add(Pending(directory, setOf(root)))
        val files = mutableListOf<String>()
        while (pending.isNotEmpty()) {
            val current = pending.removeLast()
            for (child in current.directory.listFiles().orEmpty()) {
                val resolved = resolve(child) ?: continue
                if (!contained(root, resolved)) continue
                if (child.isDirectory) {
                    if (resolved !in current.ancestors) pending.add(Pending(child, current.ancestors + resolved))
                } else if (child.isFile && !child.name.startsWith('.')) {
                    files += child.relativeTo(directory).path
                }
            }
        }
        return files.sortedWith(compareBy({ !it.equals("SKILL.md", ignoreCase = true) }, { it }))
    }

    fun export(directory: File, shareDirectory: File, displayName: String): File? {
        val root = resolve(directory) ?: return null
        val paths = inventory(directory)
        if (paths.isEmpty()) {
            warn("exportSkillToZip: ${directory.name} has no files to export")
            return null
        }
        expireExports(shareDirectory)
        val exportDirectory = File(shareDirectory, "skill-export-${newId()}")
        if (!exportDirectory.mkdirs() && !exportDirectory.isDirectory) {
            warn("exportSkillToZip: could not create $exportDirectory")
            return null
        }
        val safeName = displayName.map { if (it in "/:\\") '-' else it }.joinToString("").trim().ifEmpty { "skill" }
        val archive = File(exportDirectory, "$safeName.zip")
        return try {
            require(paths.size <= 2048) { "Too many skill archive entries" }
            var remaining = 40 * 1024 * 1024
            val files = paths.mapNotNull { path ->
                val source = File(directory, path)
                if (!source.isFile) return@mapNotNull null
                require(contained(root, source)) { "Unsafe skill export source: $path" }
                val data = SkillArchiveReader.run {
                    source.inputStream().buffered().use { it.readBytesBounded(remaining) }
                }
                remaining -= data.size
                path.replace(File.separatorChar, '/') to data
            }
            archive.writeBytes(SkillArchiveReader.encode(files))
            val written = files.size
            check(written > 0 && archive.isFile && archive.length() > 0L) { "No files were exported" }
            info("exportSkillToZip: ${directory.name} -> ${archive.name} (${archive.length()} bytes, $written files)")
            archive
        } catch (error: Exception) {
            warn("exportSkillToZip failed for ${directory.name}: ${error.message}")
            runCatching { archive.delete() }
            null
        }
    }

    private fun contained(root: File, file: File): Boolean {
        val resolved = resolve(file) ?: return false
        return resolved != root && resolved.toPath().startsWith(root.toPath())
    }

    private fun resolve(file: File): File? = try {
        file.canonicalFile
    } catch (error: IOException) {
        warn("Could not resolve skill path $file: ${error.message}")
        null
    }

    private fun expireExports(directory: File) {
        val cutoff = now()
        for (entry in directory.listFiles().orEmpty()) {
            if (!entry.isDirectory || !entry.name.startsWith("skill-export-") ||
                cutoff - entry.lastModified() < 24L * 3600 * 1000) continue
            // The walk does not follow symlinks, including links inside an expired export.
            runCatching { check(deleteTree(entry)) }.onFailure { warn("sweepStaleExports: could not delete ${entry.name}") }
        }
    }

    /**
     * Removes [file] and, when it is a folder, everything under it, without following a link anywhere: a link is
     * removed itself, never what it points to. True when nothing is left.
     */
    private fun deleteTree(file: File): Boolean {
        if (!exists(file)) return true
        runCatching {
            Files.walkFileTree(file.toPath(), object : SimpleFileVisitor<Path>() {
                override fun visitFile(path: Path, attrs: BasicFileAttributes): FileVisitResult {
                    Files.delete(path)
                    return FileVisitResult.CONTINUE
                }
                override fun postVisitDirectory(dir: Path, error: IOException?): FileVisitResult {
                    if (error != null) throw error
                    Files.delete(dir)
                    return FileVisitResult.CONTINUE
                }
            })
        }
        return !exists(file)
    }
}
