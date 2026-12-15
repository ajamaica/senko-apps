package com.usesenko.app.publish

import org.json.JSONObject
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction

/** One file of an app, by its `/`-separated path inside the folder. */
internal class PublishFile(val path: String, val data: ByteArray)

/** What a folder holds once packed. [skipped] lists what was left out, so the agent can tell the person. */
internal class PublishPackage(
    val name: String,
    val files: List<PublishFile>,
    val bytes: Long,
    val skipped: List<String>,
)

/** Folder → the files to publish. Contract: src/shared/publish/README.md, "Packing a folder". */
internal object PublishPacker {
    const val SKIPPED_LIMIT = 100
    const val MAX_BYTES = 20_000_000L
    const val MAX_FILES = 1_000
    const val MAX_NAME = 80

    /** Code point order, which is also UTF-8 byte order: the order iOS sorts in. */
    val byCodePoint = Comparator<String> { a, b ->
        var i = 0
        var j = 0
        while (i < a.length && j < b.length) {
            val x = a.codePointAt(i)
            val y = b.codePointAt(j)
            if (x != y) return@Comparator x.compareTo(y)
            i += Character.charCount(x)
            j += Character.charCount(y)
        }
        (a.length - i).compareTo(b.length - j)
    }

    private data class Stat(val size: Long, val modified: Long)

    /** One look at the folder: what would be published, and what would be left out. */
    private class Listing {
        val files = HashMap<String, Stat>()
        val skipped = HashSet<String>()
        val data = HashMap<String, ByteArray>()
        fun same(other: Listing) = files == other.files && skipped == other.skipped
    }

    /**
     * [root] is the folder, already opened; every listing and every read goes through it.
     * [beforeRead] runs just before each file is read; tests use it to change the folder at the
     * moment the agent would. [name] is `--name`, when given.
     */
    fun pack(root: PublishDirectory, fallbackName: String, name: String? = null, beforeRead: (String) -> Unit = {}): PublishPackage {
        val listed = scan(root, null, beforeRead)
        val paths = listed.files.keys.sortedWith(byCodePoint)
        val skipped = listed.skipped.sortedWith(byCodePoint)

        if ("index.html" !in listed.files) {
            throw PublishException.refused("missing_index", "The folder has no index.html at its top level.")
        }
        if (paths.size > MAX_FILES) {
            throw PublishException.refused("too_many_files", "An app can have at most $MAX_FILES files; this folder has ${paths.size}.")
        }
        val total = listed.files.values.sumOf { it.size }
        if (total > MAX_BYTES) {
            throw PublishException.refused("too_large", "An app can be at most $MAX_BYTES bytes; this folder is $total.")
        }

        val read = scan(root, listed, beforeRead)
        // Listed once more after the last read: a file added, removed or rewritten in the meantime
        // means the agent is still writing, and half an app must not go out.
        if (!read.same(listed) || !scan(root, null, beforeRead).same(listed)) throw changed()

        val files = paths.map { PublishFile(it, read.data[it] ?: throw changed()) }
        val chosen = cleanName(name) ?: cleanName(read.data["senko.app.json"]?.let(::manifestName)) ?: cleanName(fallbackName) ?: "App"
        // Enough to tell the person what was left out; a .git folder would otherwise list thousands.
        return PublishPackage(chosen, files, total, skipped.take(SKIPPED_LIMIT))
    }

    /**
     * `name` from a manifest, or null when the file is not strict JSON holding an object with a
     * string name. Strict, because the other platform's reader is: a manifest with a comment or
     * single quotes must not name the app on one phone and not on the other.
     */
    fun manifestName(manifest: ByteArray): String? {
        val text = try {
            Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT).decode(ByteBuffer.wrap(manifest)).toString()
        } catch (_: CharacterCodingException) { return null }
        if (!StrictJson.isValid(text)) return null
        return runCatching { JSONObject(text).opt("name") as? String }.getOrNull()
    }

    /** Text as it may be shown next to a button: without characters that hide or reorder what is there. */
    fun visible(text: String): String {
        val shown = StringBuilder()
        var index = 0
        while (index < text.length) {
            val point = text.codePointAt(index)
            index += Character.charCount(point)
            val type = Character.getType(point)
            if (type != Character.CONTROL.toInt() && type != Character.FORMAT.toInt()) shown.appendCodePoint(point)
        }
        return shown.toString()
    }

    /**
     * A name as one plain line, or null when nothing is left of it. Invisible characters go: a
     * right-to-left mark or a line break could make the sheet show something other than what is sent.
     */
    fun cleanName(raw: String?): String? {
        if (raw == null) return null
        val cleaned = StringBuilder()
        var space = false
        var index = 0
        while (index < raw.length) {
            val point = raw.codePointAt(index)
            index += Character.charCount(point)
            val type = Character.getType(point)
            when {
                isWhiteSpace(point) -> space = true
                type == Character.CONTROL.toInt() || type == Character.FORMAT.toInt() -> Unit
                else -> {
                    if (space && cleaned.isNotEmpty()) cleaned.append(' ')
                    space = false
                    cleaned.appendCodePoint(point)
                }
            }
        }
        if (cleaned.isEmpty()) return null
        val points = cleaned.codePointCount(0, cleaned.length)
        val cut = if (points <= MAX_NAME) cleaned.toString() else cleaned.substring(0, cleaned.offsetByCodePoints(0, MAX_NAME))
        return cut.trimEnd(' ').ifEmpty { null }
    }

    /** Unicode White_Space, spelled out so both platforms agree on it. */
    private fun isWhiteSpace(point: Int): Boolean = when (point) {
        in 0x09..0x0D, 0x20, 0x85, 0xA0, 0x1680, in 0x2000..0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000 -> true
        else -> false
    }

    /** Lists the folder; with [expected], also reads every file of that first listing. */
    private fun scan(root: PublishDirectory, expected: Listing?, beforeRead: (String) -> Unit): Listing {
        val listing = Listing()
        try {
            walk(root, "", false, listing, expected, beforeRead)
        } catch (_: IOException) {
            throw changed()
        }
        return listing
    }

    private fun walk(
        directory: PublishDirectory, prefix: String, hidden: Boolean,
        listing: Listing, expected: Listing?, beforeRead: (String) -> Unit,
    ) {
        for (name in directory.names()) {
            val path = prefix + name
            val entryHidden = hidden || name.startsWith(".")
            if (expected != null && !entryHidden && path in expected.files) beforeRead(path)
            val stat = directory.stat(name)
            when (stat.kind) {
                // A link is reported and left alone, whatever it points at: it could name memory,
                // another chat or a system file, and none of that belongs on the web.
                PublishDirectory.Kind.LINK -> listing.skipped.add(path)
                // A pipe, socket or device is never opened.
                PublishDirectory.Kind.OTHER -> listing.skipped.add(path)
                PublishDirectory.Kind.DIRECTORY ->
                    // Null: it stopped being a directory between the look and the open.
                    (directory.directory(name) ?: throw changed()).use { walk(it, "$path/", entryHidden, listing, expected, beforeRead) }
                PublishDirectory.Kind.FILE -> if (entryHidden) listing.skipped.add(path) else {
                    val listed = Stat(stat.size, stat.modified)
                    listing.files[path] = listed
                    if (expected != null) {
                        if (expected.files[path] != listed) throw changed()
                        listing.data[path] = read(directory, name, listed)
                    }
                }
            }
        }
    }

    /**
     * The file's bytes, or `folder_changed` when it is not the file that was listed: another size or
     * time, or something that is no longer a regular file once it is open. Half-written files are
     * never published.
     */
    private fun read(directory: PublishDirectory, name: String, listed: Stat): ByteArray {
        // One byte more than listed, so a file that grew is seen to have grown.
        val contents = directory.read(name, listed.size.toInt() + 1) ?: throw changed()
        fun same(stat: PublishDirectory.Stat) = stat.kind == PublishDirectory.Kind.FILE && Stat(stat.size, stat.modified) == listed
        if (!same(contents.before) || !same(contents.after) || contents.data.size.toLong() != listed.size) throw changed()
        return contents.data
    }

    private fun changed() = PublishException.refused(
        "folder_changed", "The folder changed while it was being read. Finish writing the files, then publish again.",
    )
}

/** RFC 8259 and nothing more: no comments, no single quotes, no trailing commas, no bare words. */
internal object StrictJson {
    fun isValid(text: String): Boolean {
        val reader = Reader(text)
        return try {
            reader.space(); reader.value(0); reader.space()
            reader.at == text.length
        } catch (_: IllegalArgumentException) { false }
    }

    private class Reader(val text: String) {
        var at = 0
        fun fail(): Nothing = throw IllegalArgumentException()
        fun peek(): Char = if (at < text.length) text[at] else fail()
        fun take(char: Char) { if (at < text.length && text[at] == char) at++ else fail() }
        fun space() { while (at < text.length && text[at] in " \t\n\r") at++ }

        fun value(depth: Int) {
            if (depth > 64) fail()
            when (val char = peek()) {
                '{' -> {
                    at++; space()
                    if (peek() == '}') { at++; return }
                    while (true) {
                        space(); string(); space(); take(':'); space(); value(depth + 1); space()
                        if (peek() == ',') at++ else { take('}'); return }
                    }
                }
                '[' -> {
                    at++; space()
                    if (peek() == ']') { at++; return }
                    while (true) {
                        space(); value(depth + 1); space()
                        if (peek() == ',') at++ else { take(']'); return }
                    }
                }
                '"' -> string()
                't' -> word("true")
                'f' -> word("false")
                'n' -> word("null")
                else -> if (char == '-' || char in '0'..'9') number() else fail()
            }
        }

        fun word(word: String) { if (text.startsWith(word, at)) at += word.length else fail() }

        fun string() {
            take('"')
            while (true) {
                val char = peek(); at++
                when {
                    char == '"' -> return
                    char < ' ' -> fail()
                    char == '\\' -> when (peek().also { at++ }) {
                        '"', '\\', '/', 'b', 'f', 'n', 'r', 't' -> Unit
                        'u' -> repeat(4) { if (peek().also { at++ }.digitToIntOrNull(16) == null) fail() }
                        else -> fail()
                    }
                }
            }
        }

        fun digits() { if (peek() !in '0'..'9') fail(); while (at < text.length && text[at] in '0'..'9') at++ }

        fun number() {
            if (peek() == '-') at++
            if (peek() == '0') at++ else digits()
            if (at < text.length && text[at] == '.') { at++; digits() }
            if (at < text.length && (text[at] == 'e' || text[at] == 'E')) {
                at++
                if (peek() == '+' || peek() == '-') at++
                digits()
            }
        }
    }
}
