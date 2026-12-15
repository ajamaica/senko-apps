package com.usesenko.app.data

import com.usesenko.app.data.FileMentionIndex.Entry
import com.usesenko.app.data.FileMentionIndex.Scope
import java.io.File

/** One scan owns one shared budget, consumed in session/shared/mount order. */
internal class FileMentionScanner(
    budget: Int,
    private val checkpoint: () -> Unit = {},
) {
    data class Root(val directory: File, val linuxPath: String, val scope: Scope, val mountName: String? = null)

    private var remaining = budget.coerceAtLeast(0)

    fun local(root: Root): List<Entry> {
        checkpoint()
        if (remaining == 0 || !root.directory.isDirectory) return emptyList()
        remaining--
        return listOf(entry(root, root.directory, root.linuxPath)) + descendants(root, Int.MAX_VALUE)
    }

    fun mount(root: Root, maxDirectoryDepth: Int): List<Entry> {
        checkpoint()
        // Mount roots remain selectable even if absent or the shared budget is spent.
        return listOf(entry(root, root.directory, root.linuxPath)) + descendants(root, maxDirectoryDepth)
    }

    private fun descendants(root: Root, maxDirectoryDepth: Int): List<Entry> {
        val found = ArrayList<Entry>()
        val rootPath = root.directory.absolutePath
        val pending = ArrayDeque<Pair<File, Int>>()
        if (remaining > 0 && maxDirectoryDepth >= 0) pending.add(root.directory to 0)
        while (remaining > 0 && pending.isNotEmpty()) {
            checkpoint()
            val (directory, depth) = pending.removeFirst()
            for (child in directory.listFiles().orEmpty()) {
                checkpoint()
                if (remaining == 0) break
                if (child.name.startsWith(".")) continue
                val isDirectory = child.isDirectory
                if (isDirectory && child.name in excludedDirectories) continue
                val relative = child.absolutePath.removePrefix(rootPath).removePrefix("/")
                if (relative.isEmpty()) continue
                found += Entry(
                    "${root.linuxPath}/$relative", root.scope, root.mountName,
                    child.lastModified(), isDirectory,
                )
                remaining--
                // Preserve Android's existing depth convention: 0 includes root
                // children; depth 3 includes children of third-level directories.
                if (isDirectory && depth < maxDirectoryDepth) pending.add(child to depth + 1)
            }
        }
        return found
    }

    private fun entry(root: Root, file: File, path: String) =
        Entry(path, root.scope, root.mountName, file.lastModified(), isDirectory = true)

    private companion object {
        val excludedDirectories = setOf(
            ".git", ".svn", ".hg", "node_modules", ".venv", "venv", "__pycache__",
            ".build", ".gradle", ".idea", ".tox", ".mypy_cache", ".pytest_cache", ".ruff_cache",
        )
    }
}
