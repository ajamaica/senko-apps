package com.usesenko.app.ui.sandbox

import java.io.File
import java.nio.file.FileVisitResult
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.Path
import java.nio.file.SimpleFileVisitor
import java.nio.file.attribute.BasicFileAttributes

/** Transfers never overwrite existing items or traverse symbolic links. */
internal object FileTransfer {
    /** Same no-overwrite rule for guest files, including links and mounted directories. */
    fun guestCommand(source: String, directory: String, move: Boolean): String {
        require(source.startsWith('/') && directory.startsWith('/') && source != "/")
        require('\u0000' !in source && '\u0000' !in directory)
        val target = "${directory.trimEnd('/')}/${source.substringAfterLast('/')}"
        require(target != source && !directory.startsWith("$source/")) { "A folder cannot be placed inside itself." }
        fun quote(value: String) = "'" + value.replace("'", "'\"'\"'") + "'"
        val from = quote(source)
        val to = quote(target)
        val absent = "[ ! -e $to ] && [ ! -L $to ] || exit 1; "
        return if (move) {
            absent + "mv -T -n -- $from $to; [ ! -e $from ] && [ ! -L $from ]"
        } else {
            absent + "stage=$(mktemp -d ${quote(directory.trimEnd('/') + "/.senko-copy-XXXXXX")}) || exit; " +
                "trap 'rm -rf -- \"\$stage\"' EXIT; " +
                "cp -a -- $from \"\$stage/item\" && mv -T -n -- \"\$stage/item\" $to && " +
                "[ ! -e \"\$stage/item\" ] && [ ! -L \"\$stage/item\" ]"
        }
    }

    /** True when no link at or below [root] has an absolute target or a `..` in its target. */
    internal fun movableLinksOnly(root: Path): Boolean {
        var safe = true
        Files.walkFileTree(root, object : SimpleFileVisitor<Path>() {
            override fun visitFile(file: Path, attrs: BasicFileAttributes): FileVisitResult {
                if (attrs.isSymbolicLink) {
                    val target = Files.readSymbolicLink(file).toString()
                    if (target.startsWith('/') || target.split('/').any { it == ".." }) safe = false
                }
                return if (safe) FileVisitResult.CONTINUE else FileVisitResult.TERMINATE
            }
        })
        return safe
    }

    fun transfer(source: File, destinationDirectory: File, move: Boolean) {
        val from = source.toPath()
        val directory = destinationDirectory.toPath().toRealPath()
        val resolvedSource = from.toRealPath()
        require(Files.isDirectory(directory)) { "Choose a destination folder." }
        require(!directory.startsWith(resolvedSource)) { "A folder cannot be placed inside itself." }
        val target = directory.resolve(source.name)
        require(!Files.exists(target, NOFOLLOW_LINKS)) { "${source.name} already exists in this folder." }
        // A link is moved or copied as it is, never followed. One whose target is absolute or
        // climbs with `..` would point somewhere else from its new place, possibly out of the
        // guest's folders, so nothing that holds one is moved or copied by the app.
        require(movableLinksOnly(from)) { "${source.name} holds a link that points outside its folder, so it cannot be moved or copied here." }
        if (move) {
            // A failed move leaves the source in place; do not fall back to deleting a partial copy.
            Files.move(from, target)
            return
        }
        val stagingDirectory = Files.createTempDirectory(directory, ".senko-copy-")
        val staged = stagingDirectory.resolve(source.name)
        try {
            Files.walkFileTree(from, object : SimpleFileVisitor<Path>() {
                override fun preVisitDirectory(dir: Path, attrs: BasicFileAttributes): FileVisitResult {
                    Files.createDirectory(staged.resolve(from.relativize(dir)))
                    return FileVisitResult.CONTINUE
                }

                override fun visitFile(file: Path, attrs: BasicFileAttributes): FileVisitResult {
                    Files.copy(file, staged.resolve(from.relativize(file)), NOFOLLOW_LINKS)
                    return FileVisitResult.CONTINUE
                }
            })
            Files.move(staged, target)
        } finally {
            Files.walkFileTree(stagingDirectory, object : SimpleFileVisitor<Path>() {
                override fun visitFile(file: Path, attrs: BasicFileAttributes): FileVisitResult {
                    Files.delete(file)
                    return FileVisitResult.CONTINUE
                }
                override fun postVisitDirectory(dir: Path, error: java.io.IOException?): FileVisitResult {
                    Files.delete(dir)
                    return FileVisitResult.CONTINUE
                }
            })
        }
    }
}
