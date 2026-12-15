package com.usesenko.app.data.repository

import com.usesenko.app.data.repository.SkillRepository.GitHubInfo
import com.usesenko.app.data.repository.SkillRepository.SiblingDownloadOutcome
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import org.json.JSONArray
import java.io.File

/** Ordered, depth-limited Contents API traversal with one installation root. */
internal class SkillSiblingDownloader(
    private val http: SkillDownloadHttp,
    private val info: (String) -> Unit = {},
    private val warn: (String) -> Unit = {},
    /** The most files and folders one import fetches beside its document: the archive's entry limit. */
    internal val maxEntries: Int = SkillArchiveReader.ENTRY_LIMIT,
    /** The most those files may weigh in sum: what an archive may expand to. */
    internal val maxBytes: Long = SkillArchiveReader.EXPANDED_LIMIT.toLong(),
) {
    private fun sizeText(bytes: Long): String = if (bytes >= 1024 * 1024) "${bytes / (1024 * 1024)} MB" else "$bytes bytes"

    suspend fun download(source: GitHubInfo, directory: File): SiblingDownloadOutcome {
        val root = directory.canonicalFile
        var written = 0
        var failed = 0
        var firstReason: String? = null
        var entries = 0
        var bytes = 0L
        // Set when a limit is passed: the walk ends there, with the reason, and fetches nothing more.
        var stopped = false
        fun stop(reason: String) {
            stopped = true
            firstReason = reason
            warn("[siblings] $reason")
        }
        fun report(reason: String, fileFailure: Boolean = false) {
            if (fileFailure) failed++
            if (firstReason == null) firstReason = reason
            warn("[siblings] $reason")
        }
        fun contained(file: File): Boolean {
            // A skill folder the guest replaced with a link would resolve somewhere else entirely.
            if (java.nio.file.Files.isSymbolicLink(directory.toPath())) return false
            val resolved = file.canonicalFile
            return resolved != root && resolved.toPath().startsWith(root.toPath())
        }

        suspend fun visit(remote: String, relative: String, depth: Int) {
            currentCoroutineContext().ensureActive()
            if (depth > 5) {
                report("Max recursion depth (5) at $remote — stopping")
                return
            }
            // Built from its parts, so that an owner, a path or a branch can never change what the address means.
            val url = okhttp3.HttpUrl.Builder().scheme("https").host("api.github.com")
                .addPathSegment("repos").addPathSegment(source.user).addPathSegment(source.repo).addPathSegment("contents")
                .apply { remote.split('/').filter(String::isNotEmpty).forEach { addPathSegment(it) } }
                .addQueryParameter("ref", source.branch).build().toString()
            val body = http.contents(url) { if (firstReason == null) firstReason = it } ?: return
            val items = try { JSONArray(body) } catch (_: Exception) {
                report("GitHub contents API returned non-array JSON for $remote: ${body.lineSequence().firstOrNull()?.take(160) ?: "(empty)"}")
                return
            }
            for (index in 0 until items.length()) {
                if (stopped) return
                currentCoroutineContext().ensureActive()
                val item = items.optJSONObject(index) ?: continue
                val name = item.optString("name")
                val type = item.optString("type")
                if (name.isEmpty() || (type != "dir" && type != "file")) continue
                val path = if (relative.isEmpty()) name else "$relative/$name"
                if (type == "file" && relative.isEmpty() && name.equals("SKILL.md", ignoreCase = true)) continue
                if (++entries > maxEntries) {
                    stop("More than $maxEntries files and folders beside the skill document; the rest was not fetched")
                    return
                }
                // API names are single path components. Also reject pre-existing symlinks that escape the root.
                val target = File(root, path)
                if (name == "." || name == ".." || '/' in name || '\u0000' in name ||
                    !contained(target)) {
                    report("Unsafe sibling path: $path", fileFailure = true)
                    continue
                }
                if (type == "dir") {
                    visit(if (remote.isEmpty()) name else "$remote/$name", path, depth + 1)
                    continue
                }
                val downloadURL = item.optString("download_url")
                if (downloadURL.isEmpty()) {
                    report("Missing download_url for $path", fileFailure = true)
                    continue
                }
                val data = http.bytes(downloadURL)
                if (data == null) {
                    report("Failed to download $path from ${com.usesenko.app.util.SecretRedaction.address(downloadURL)}", fileFailure = true)
                    continue
                }
                currentCoroutineContext().ensureActive()
                bytes += data.size
                if (bytes > maxBytes) {
                    stop("The files beside the skill document are larger than ${sizeText(maxBytes)} in sum; the rest was not fetched")
                    return
                }
                // The request suspended; a local edit may have replaced a directory with a symlink.
                if (!contained(target)) {
                    report("Unsafe sibling path: $path", fileFailure = true)
                    continue
                }
                target.parentFile?.mkdirs()
                val changed = !target.exists() || !target.readBytes().contentEquals(data)
                if (changed) target.writeBytes(data)
                info("[siblings] ${if (changed) "wrote" else "kept"} $path (${if (changed) "" else "unchanged, "}${data.size}B)")
                written++
            }
        }

        visit(source.dirPath, "", 0)
        if (stopped) failed = maxOf(failed, 1)
        return SiblingDownloadOutcome(written, failed, firstReason)
    }
}
