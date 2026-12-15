package com.usesenko.app.data.repository

import com.usesenko.app.data.repository.SkillRepository.ImportSource
import com.usesenko.app.data.repository.SkillRepository.ParsedSkill
import com.usesenko.app.data.repository.SkillRepository.Skill

/** Coordinate database, document and snapshot changes in their established order. */
internal class SkillMutations(
    private val snapshot: () -> List<Skill>,
    private val publish: (List<Skill>) -> Unit,
    private val store: Store,
    private val writeDocument: (Skill) -> Unit,
    private val removeDirectory: (String) -> Unit,
    private val clock: () -> Long = System::currentTimeMillis,
    private val info: (String) -> Unit = {},
) {
    interface Store {
        fun insert(skill: Skill)
        fun update(skill: Skill, includeSource: Boolean)
        fun delete(id: String)
        fun enable(id: String, enabled: Boolean)
    }

    fun add(name: String, description: String, body: String, version: String,
            source: ImportSource, sourceURL: String?): Skill? {
        val id = idForName(name)
        if (id.isEmpty() || snapshot().any { it.id == id }) return null
        val created = Skill(id = id, name = name, description = description, body = body,
            version = version, importSource = source, sourceURL = sourceURL,
            installedAt = clock(), updatedAt = clock())
        store.insert(created)
        try { writeDocument(created) } catch (error: Exception) {
            // Neither the registry nor the list may keep a skill whose document was never written.
            runCatching { store.delete(created.id) }.exceptionOrNull()?.let(error::addSuppressed)
            throw error
        }
        publish(snapshot() + created)
        info("Added skill: $id")
        return created
    }

    fun update(id: String, name: String?, description: String?, body: String?): Boolean {
        val current = snapshot().firstOrNull { it.id == id } ?: return false
        val changed = current.copy(name = name ?: current.name, description = description ?: current.description,
            body = body ?: current.body, updatedAt = clock())
        replace(changed, includeSource = false, before = current)
        return true
    }

    fun updateDocument(id: String, document: ParsedSkill): Boolean {
        val current = snapshot().firstOrNull { it.id == id } ?: return false
        replace(current.copy(name = document.name, description = document.description, version = document.version,
            body = document.body, updatedAt = clock()), includeSource = false, before = current)
        return true
    }

    /**
     * Whether the name [id] belongs to the app: a managed skill (installed or not), or a skill the app itself
     * installed. A user's import can neither create nor replace such a skill.
     */
    fun isReserved(id: String): Boolean =
        SkillRepository.isSenkoManaged(id) || snapshot().any { it.id == id && it.importSource == ImportSource.BUNDLED }

    fun importContent(content: String, source: ImportSource, sourceURL: String?): Skill? {
        val document = SkillDocumentCodec.decode(content) ?: return null
        val id = idForName(document.name)
        // A managed name is the app's whether or not that skill is installed right now.
        if (source != ImportSource.BUNDLED && SkillRepository.isSenkoManaged(id)) return null
        if (id.isEmpty() || snapshot().none { it.id == id }) {
            return add(document.name, document.description, document.body, document.version, source, sourceURL)
        }
        // Keep the repository's fresh read after deciding whether this is a replacement.
        val current = snapshot().first { it.id == id }
        // A skill the app installed is not replaced by a user's import.
        if (source != ImportSource.BUNDLED && current.importSource == ImportSource.BUNDLED) return null
        val changed = current.copy(name = document.name, description = document.description,
            version = document.version, body = document.body, importSource = source,
            sourceURL = sourceURL ?: current.sourceURL, updatedAt = clock())
        replace(changed, includeSource = true, before = current)
        return changed
    }

    private fun replace(skill: Skill, includeSource: Boolean, before: Skill) {
        store.update(skill, includeSource)
        try { writeDocument(skill) } catch (error: Exception) {
            // The row goes back to what it was, so it still describes the document on disk.
            runCatching { store.update(before, includeSource) }.exceptionOrNull()?.let(error::addSuppressed)
            throw error
        }
        publish(snapshot().map { if (it.id == skill.id) skill else it })
    }

    fun delete(id: String) {
        store.delete(id)
        removeDirectory(id)
        publish(snapshot().filterNot { it.id == id })
        info("Deleted skill: $id")
    }

    fun setEnabled(id: String, enabled: Boolean) {
        store.enable(id, enabled)
        publish(snapshot().map { if (it.id == id) it.copy(isEnabled = enabled) else it })
    }

    companion object {
        fun idForName(name: String): String = buildString {
            var separator = false
            for (char in name.lowercase()) {
                if (char in 'a'..'z' || char in '0'..'9') {
                    if (separator && isNotEmpty()) append('-')
                    append(char)
                    separator = false
                } else separator = true
            }
        }
    }
}
