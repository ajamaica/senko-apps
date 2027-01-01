package com.usesenko.app.images

import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING
import java.util.UUID
import java.security.MessageDigest
import com.usesenko.app.office.core.DocsFolder
import com.usesenko.app.office.core.PathFolder

data class ImageProject(val id: UUID, val title: String, val modified: Long)
data class ImageIdentity(val project: UUID, val session: Long, val revision: Long)
data class ImageSaveReceipt(val identity: ImageIdentity)

/** Worker-only, app-private UUID paths. User titles are metadata, never path components. */
class ImagesStore(private val root: File, private val openFolder: (() -> DocsFolder)? = null) {
    companion object {
        const val MAX_BYTES = 128 * 1024 * 1024
        fun fingerprint(bytes: ByteArray): String = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it.toInt() and 255) }
        fun title(value: String): String {
            val clean = value.trim()
            require(clean.isNotEmpty() && clean.length <= 80 && clean.none {
                it.isISOControl() || it == '/' || it == '\\' || it in '\u202a'..'\u202e' || it in '\u2066'..'\u2069'
            }) { "Use 1–80 characters without slashes or control characters." }
            require(clean != "." && clean != "..") { "Choose a different title." }
            return clean
        }
        /** A title no project in [taken] has: [base], else "base 2", "base 3"… The base gives way to the number at the limit. */
        fun uniqueTitle(base: String, taken: Collection<String>): String {
            val used = taken.toSet()
            var title = base; var number = 1
            while (title in used) {
                number += 1
                val suffix = " $number"
                title = base.take(80 - suffix.length).trimEnd() + suffix
            }
            return title
        }
        fun readBounded(input: InputStream): ByteArray {
            val output = java.io.ByteArrayOutputStream()
            val buffer = ByteArray(65536)
            while (true) {
                val n = input.read(buffer)
                if (n < 0) break
                require(output.size().toLong() + n <= MAX_BYTES) { "Images must be 128 MiB or smaller." }
                output.write(buffer, 0, n)
            }
            return output.toByteArray()
        }
    }
    private fun checkedRoot() {
        // Inspect every ancestor without following symlinks, including a replaced root.
        var path: File? = root.absoluteFile
        while (path != null) {
            require(!Files.isSymbolicLink(path.toPath())) { "Symbolic links are not allowed." }
            path = path.parentFile
        }
        if (!root.exists()) check(root.mkdirs()) { "Could not create Images storage." }
        require(root.isDirectory)
    }
    private fun <T> folder(block: (DocsFolder) -> T): T {
        if (openFolder != null) return openFolder.invoke().use(block)
        checkedRoot()
        return PathFolder(root).use(block)
    }
    private fun filename(id: UUID, extension: String) = "$id.$extension"
    private fun regular(folder: DocsFolder, name: String, mustExist: Boolean = true) {
        val kind = folder.kind(name)
        require(kind == DocsFolder.Kind.FILE || (!mustExist && kind == null)) { "Invalid project file." }
    }
    private fun replace(folder: DocsFolder, name: String, bytes: ByteArray, beforeMove: () -> Unit = {}) {
        require(bytes.size <= MAX_BYTES)
        regular(folder,name,false)
        val temporary = ".images-${UUID.randomUUID()}.tmp"
        folder.create(temporary,bytes)
        try {
            beforeMove()
            regular(folder,name,false)
            folder.rename(temporary,name)
        } finally { runCatching { folder.delete(temporary) } }
    }
    internal fun replace(target: File, bytes: ByteArray, beforeMove: () -> Unit = {}) {
        require(target.absoluteFile.parentFile == root.absoluteFile)
        folder { replace(it,target.name,bytes,beforeMove) }
    }
    fun create(bytes: ByteArray, name: String): ImageProject = folder { folder ->
        val safe = title(name)
        val id = UUID.randomUUID()
        replace(folder,filename(id,"pcraft"),bytes)
        // The editable file is canonical; metadata failure must not roll it back.
        runCatching { replace(folder,filename(id,"title"),safe.toByteArray(Charsets.UTF_8)) }
        ImageProject(id,safe,System.currentTimeMillis())
    }
    fun list(): List<ImageProject> = folder { folder ->
        folder.list().filter { it.endsWith(".pcraft") }.mapNotNull { entry ->
            runCatching {
                val id = UUID.fromString(entry.removeSuffix(".pcraft"))
                regular(folder,entry)
                val title = if (folder.kind(filename(id,"title")) == DocsFolder.Kind.FILE) title(folder.read(filename(id,"title"),1024).toString(Charsets.UTF_8)) else "Imported image"
                ImageProject(id,title,File(root,entry).lastModified())
            }.getOrNull()
        }.sortedByDescending { it.modified }
    }
    fun read(id: UUID): ByteArray = folder { folder ->
        regular(folder,filename(id,"pcraft"))
        folder.read(filename(id,"pcraft"),MAX_BYTES.toLong())
    }
    /** The project file's size in bytes; null when it isn't there. */
    fun size(id: UUID): Long? = folder { folder ->
        filename(id,"pcraft").takeIf { folder.kind(it) == DocsFolder.Kind.FILE }?.let { File(root,it).length() }
    }
    fun save(identity: ImageIdentity, bytes: ByteArray, expectedFingerprint: String? = null): ImageSaveReceipt = folder { folder ->
        regular(folder,filename(identity.project,"pcraft"))
        replace(folder,filename(identity.project,"pcraft"),bytes) {
            if (expectedFingerprint != null) require(fingerprint(folder.read(filename(identity.project,"pcraft"),MAX_BYTES.toLong())) == expectedFingerprint) {
                "stale_revision: the project file changed. Reopen it before saving."
            }
        }
        ImageSaveReceipt(identity)
    }
    fun rename(id: UUID, title: String) = folder { folder ->
        regular(folder,filename(id,"pcraft"))
        replace(folder,filename(id,"title"),Companion.title(title).toByteArray(Charsets.UTF_8))
    }
    fun delete(id: UUID) = folder { folder ->
        regular(folder,filename(id,"pcraft"))
        regular(folder,filename(id,"title"),false)
        folder.delete(filename(id,"pcraft"))
        runCatching { folder.delete(filename(id,"title")) }
    }
}
