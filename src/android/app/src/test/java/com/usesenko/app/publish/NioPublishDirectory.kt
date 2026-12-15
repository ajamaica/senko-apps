package com.usesenko.app.publish

import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.Path
import java.nio.file.StandardOpenOption
import java.nio.file.attribute.BasicFileAttributes

/**
 * [PublishDirectory] for unit tests only. The app uses [DescriptorPublishDirectory], which needs
 * `android.system.Os` and so cannot run on the machine these tests run on. This one works on
 * paths: it stands in for the descriptor one by checking, at every step, that the real path of
 * what it is about to touch is still the path it holds, and reporting a change when it is not.
 * It lives with the tests so the app can never fall back to it.
 */
internal class NioPublishDirectory private constructor(private val path: Path) : PublishDirectory {
    private fun stillHere(target: Path = path) {
        if (target.toRealPath() != target) throw IOException("Moved: $target")
    }

    override fun names(): List<String> {
        stillHere()
        return Files.newDirectoryStream(path).use { stream -> stream.map { it.fileName.toString() } }
    }

    override fun stat(name: String): PublishDirectory.Stat {
        val attributes = Files.readAttributes(path.resolve(name), BasicFileAttributes::class.java, LinkOption.NOFOLLOW_LINKS)
        val kind = when {
            attributes.isSymbolicLink -> PublishDirectory.Kind.LINK
            attributes.isDirectory -> PublishDirectory.Kind.DIRECTORY
            attributes.isRegularFile -> PublishDirectory.Kind.FILE
            else -> PublishDirectory.Kind.OTHER
        }
        return PublishDirectory.Stat(kind, attributes.size(), attributes.lastModifiedTime().toMillis())
    }

    override fun directory(name: String): PublishDirectory? {
        if (stat(name).kind != PublishDirectory.Kind.DIRECTORY) return null
        return NioPublishDirectory(path.resolve(name).also(::stillHere))
    }

    override fun read(name: String, limit: Int): PublishDirectory.Contents? {
        val before = stat(name)
        // Never opened unless it is a regular file: opening a pipe here would wait forever.
        if (before.kind != PublishDirectory.Kind.FILE) return null
        val file = path.resolve(name)
        val data = Files.newByteChannel(file, setOf(StandardOpenOption.READ, LinkOption.NOFOLLOW_LINKS)).use { channel ->
            val buffer = ByteBuffer.allocate(limit)
            while (buffer.hasRemaining() && channel.read(buffer) >= 0) Unit
            buffer.array().copyOf(buffer.position())
        }
        stillHere(file)
        return PublishDirectory.Contents(before, data, stat(name))
    }

    override fun close() = Unit

    companion object {
        /** Null when [file] is a link or not a directory. */
        fun open(file: File): PublishDirectory? {
            if (Files.isSymbolicLink(file.toPath()) || !file.isDirectory) return null
            return NioPublishDirectory(file.toPath().toRealPath())
        }
    }
}
