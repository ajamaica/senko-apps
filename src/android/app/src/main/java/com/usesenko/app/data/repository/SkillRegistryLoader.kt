package com.usesenko.app.data.repository

import android.database.Cursor
import com.usesenko.app.data.repository.SkillRepository.ImportSource
import com.usesenko.app.data.repository.SkillRepository.Skill
import com.usesenko.app.sandbox.GuestFolderFiles
import java.io.File

/**
 * Reconcile registry rows with documents before exposing a new skill snapshot. The guest can
 * write the skills folder, and a skill's body goes into the system prompt, so SKILL.md is read
 * without following links: a link there reads as no document, and a skill folder that is a link
 * is never discovered.
 */
internal class SkillRegistryLoader(
    private val directory: File,
    private val query: (String) -> Cursor,
    private val execute: (String, Array<Any>) -> Unit,
    private val insert: (Skill) -> Unit,
    private val clock: () -> Long = System::currentTimeMillis,
    private val info: (String) -> Unit = {},
    private val unreadable: (Throwable) -> Unit = {},
    private val reserved: (String) -> Boolean = { false },
) {
    fun load(): List<Skill> {
        val loaded = mutableListOf<Skill>()
        query("SELECT * FROM skills ORDER BY installed_at DESC").use { rows ->
            while (rows.moveToNext()) {
                try {
                    readRow(rows)?.let(loaded::add)
                } catch (failure: Throwable) {
                    unreadable(failure)
                }
            }
        }

        // Membership is independent of output order; each successful discovery extends both.
        val known = loaded.mapTo(HashSet()) { it.id }
        // A dot-prefixed folder is an import's workspace, never a skill; a linked folder is never entered.
        val folders = directory.listFiles()?.filter { it.isDirectory && !it.name.startsWith('.') && !GuestFolderFiles.isLink(it) }.orEmpty()
        for (folder in folders) {
            val document = File(folder, "SKILL.md")
            // A folder named like a managed or bundled skill is the app's to install, never discovered as a user's.
            if (folder.name in known || reserved(folder.name)) continue
            // One unreadable SKILL.md (a folder, a file swapped mid-read) costs that skill only.
            val text = try {
                read(document)
            } catch (failure: Exception) {
                unreadable(failure)
                continue
            } ?: continue
            val parsed = SkillDocumentCodec.decode(text) ?: continue
            val discovered = Skill(
                id = folder.name, name = parsed.name, description = parsed.description, version = parsed.version,
                body = parsed.body, importSource = ImportSource.SESSION, installedAt = clock(), updatedAt = clock(),
            )
            insert(discovered)
            loaded.add(discovered)
            known.add(discovered.id)
            info("Auto-discovered skill: ${folder.name}")
        }
        return loaded
    }

    private fun readRow(row: Cursor): Skill? {
        fun text(column: String) = row.getString(row.getColumnIndexOrThrow(column))
        val id = text("id")
        val source = ImportSource.from(text("import_source"))
        val document = File(directory, "$id/SKILL.md")
        // A link at the name still counts as there (the row stays), but it is never read.
        if (source != ImportSource.BUNDLED && !GuestFolderFiles.isPresent(document)) {
            execute("DELETE FROM skills WHERE id=?", arrayOf(id))
            execute("DELETE FROM session_skill_overrides WHERE skill_id=?", arrayOf(id))
            info("Pruned orphan skill row (no SKILL.md on disk): $id")
            return null
        }

        // Body read failures skip the row; a later metadata-only reread is best effort.
        val body = read(document)?.let { SkillDocumentCodec.decode(it)?.body }.orEmpty()
        val urlColumn = row.getColumnIndex("source_url")
        val countColumn = row.getColumnIndex("use_count")
        val description = text("description")
        val stored = SkillMetadata(text("name"), description, text("version"))
        val repaired = stored.repair {
            runCatching { read(document) }.getOrNull()?.let(SkillDocumentCodec::decode)
        }
        if (repaired != null) {
            execute(
                "UPDATE skills SET name=?, description=?, version=?, updated_at=? WHERE id=?",
                arrayOf(repaired.name, repaired.description, repaired.version, clock(), id),
            )
            info("Self-healed skill name/description for $id")
        }
        // Preserve the row's timestamp and decode remaining fields after repair persistence.
        val metadata = repaired ?: stored
        return Skill(
            id = id,
            name = metadata.name,
            description = metadata.description,
            version = metadata.version,
            importSource = source,
            isEnabled = row.getInt(row.getColumnIndexOrThrow("is_enabled")) == 1,
            installedAt = row.getLong(row.getColumnIndexOrThrow("installed_at")),
            updatedAt = row.getLong(row.getColumnIndexOrThrow("updated_at")),
            body = body,
            sourceURL = if (urlColumn >= 0 && !row.isNull(urlColumn)) row.getString(urlColumn) else null,
            useCount = if (countColumn >= 0) row.getDouble(countColumn) else 0.0,
        )
    }

    /**
     * The text of a SKILL.md, or null when nothing or a link is at the name. Anything else that
     * is not a plain file (a folder, a file below a linked folder) throws, and the caller counts
     * that one skill as unreadable.
     */
    private fun read(document: File): String? {
        if (!GuestFolderFiles.isPresent(document) || GuestFolderFiles.isLink(document)) return null
        return GuestFolderFiles.readText(directory, document) ?: throw java.io.IOException("SKILL.md is not a plain file")
    }
}
