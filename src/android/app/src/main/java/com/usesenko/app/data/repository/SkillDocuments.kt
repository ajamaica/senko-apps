package com.usesenko.app.data.repository

import com.usesenko.app.data.repository.SkillRepository.ParsedSkill
import com.usesenko.app.data.repository.SkillRepository.Skill
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.FileVisitResult
import java.nio.file.Path
import java.nio.file.SimpleFileVisitor
import java.nio.file.attribute.BasicFileAttributes

/** Skill-owned file writes and deletion that does not traverse directory symlinks. */
internal class SkillDocuments(private val directory: () -> File) {
    private fun child(root: File, id: String): File {
        require(id.isNotEmpty() && id != "." && id != ".." && '/' !in id) { "Invalid skill id: $id" }
        return File(root, id)
    }

    fun write(skill: Skill) {
        val root = directory().canonicalFile
        val folder = child(root, skill.id)
        fun destination(): File {
            val resolved = folder.canonicalFile
            require(resolved != root && resolved.toPath().startsWith(root.toPath())) { "Skill directory escapes its root" }
            val target = File(folder, "SKILL.md")
            val path = target.canonicalFile.toPath()
            require(path != resolved.toPath() && path.startsWith(resolved.toPath())) { "Skill document escapes its directory" }
            return target
        }
        destination()
        folder.mkdirs()
        val content = SkillDocumentCodec.encode(ParsedSkill(skill.name, skill.description, skill.version, skill.body))
        destination().writeText(content)
    }

    fun remove(id: String) {
        val target = child(directory().canonicalFile, id).toPath()
        // Keep best-effort deletion, but unlink symlinks instead of deleting their targets.
        fun delete(path: Path) { try { Files.deleteIfExists(path) } catch (_: IOException) { } }
        try {
            Files.walkFileTree(target, object : SimpleFileVisitor<Path>() {
                override fun visitFile(file: Path, attrs: BasicFileAttributes): FileVisitResult {
                    delete(file)
                    return FileVisitResult.CONTINUE
                }
                override fun visitFileFailed(file: Path, error: IOException) = FileVisitResult.CONTINUE
                override fun postVisitDirectory(dir: Path, error: IOException?): FileVisitResult {
                    delete(dir)
                    return FileVisitResult.CONTINUE
                }
            })
        } catch (_: IOException) { }
    }
}
