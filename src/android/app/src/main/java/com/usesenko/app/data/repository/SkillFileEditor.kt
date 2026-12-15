package com.usesenko.app.data.repository

import com.usesenko.app.data.repository.SkillRepository.ImportSource
import com.usesenko.app.data.repository.SkillRepository.Skill
import java.io.File
import java.io.IOException

/** File-editor access and metadata refreshes confined to a skill's resolved directory. */
internal class SkillFileEditor(
    private val directory: () -> File,
    private val snapshot: () -> List<Skill>,
    private val publish: (List<Skill>) -> Unit,
    private val persistMetadata: (Skill) -> Unit,
    private val remove: (String) -> Unit,
    private val clock: () -> Long = System::currentTimeMillis,
    private val info: (String) -> Unit = {},
) {
    fun rescan(id: String): Skill? {
        val current = snapshot().firstOrNull { it.id == id } ?: return null
        val document = target(id, "SKILL.md") ?: return null
        if (!document.exists()) {
            if (current.importSource != ImportSource.BUNDLED) {
                remove(id)
                info("Rescan found no SKILL.md — removed orphan skill: $id")
            }
            return null
        }
        val parsed = SkillDocumentCodec.decode(document.readText()) ?: return null
        val refreshed = current.copy(name = parsed.name, description = parsed.description,
            version = parsed.version, body = parsed.body, updatedAt = clock())
        persistMetadata(refreshed)
        publish(snapshot().map { if (it.id == id) refreshed else it })
        return refreshed
    }

    fun read(id: String, path: String): String? {
        val file = target(id, path) ?: return null
        if (!file.isFile) return null
        return try { file.readText() } catch (_: Exception) { null }
    }

    fun write(id: String, path: String, content: String): Boolean {
        val file = target(id, path) ?: return false
        file.parentFile?.mkdirs()
        return try {
            // Recheck after creating parents, before following any links during the write.
            val checked = target(id, path) ?: return false
            checked.writeText(content)
            if (path.equals("SKILL.md", ignoreCase = true)) rescan(id)
            true
        } catch (_: Exception) { false }
    }

    private fun target(id: String, path: String): File? {
        if (id.isEmpty() || id == "." || id == ".." || '/' in id ||
            path.isEmpty() || path.startsWith('/') || ".." in path) return null
        return try {
            val registry = directory()
            val root = registry.canonicalFile.toPath()
            val folder = File(registry, id)
            val resolvedFolder = folder.canonicalFile.toPath()
            if (resolvedFolder == root || !resolvedFolder.startsWith(root)) return null
            val file = File(folder, path)
            val resolvedFile = file.canonicalFile.toPath()
            file.takeIf { resolvedFile != resolvedFolder && resolvedFile.startsWith(resolvedFolder) }
        } catch (_: IOException) { null }
    }
}
