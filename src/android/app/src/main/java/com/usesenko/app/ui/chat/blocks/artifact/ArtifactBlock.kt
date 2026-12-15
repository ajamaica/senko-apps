package com.usesenko.app.ui.chat.blocks.artifact

import com.usesenko.app.ui.chat.blocks.agenda.blockVersionIsV1
import com.usesenko.app.ui.chat.blocks.contact.ContactBlock
import com.usesenko.app.ui.chat.blocks.strictJsonObject
import com.usesenko.app.ui.chat.blocks.track.TrackBlock
import com.usesenko.app.ui.chat.blocks.trimmedTruncated
import java.util.Locale

enum class ArtifactKind(val wire: String) {
    WEB("web"), IMAGE("image"), VIDEO("video"), AUDIO("audio"), DOCUMENT("document"), TEXT("text"), CODE("code"), FILE("file");

    companion object {
        private val BY_EXTENSION: Map<String, ArtifactKind> = buildMap {
            fun put(kind: ArtifactKind, list: String) = list.split(' ').forEach { put(it, kind) }
            put(WEB, "html htm")
            put(IMAGE, "png jpg jpeg gif webp heic svg")
            put(VIDEO, "mp4 mov m4v webm")
            put(AUDIO, "mp3 m4a wav aac ogg flac")
            put(DOCUMENT, "pdf doc docx xls xlsx ppt pptx key pages numbers csv")
            put(TEXT, "md markdown txt json log")
            put(CODE, "py js ts swift kt sh css c cpp h java go rs rb")
        }

        /** Kind from the text after the last `.` of [fileName], lower-cased; FILE without a known extension. */
        fun forFile(fileName: String): ArtifactKind {
            val dot = fileName.lastIndexOf('.')
            if (dot < 0) return FILE
            return BY_EXTENSION[fileName.substring(dot + 1).lowercase(Locale.ROOT)] ?: FILE
        }
    }
}

/** Parsed ```artifact block (model-authored, untrusted). Contract and limits: src/shared/blocks/artifact/README.md. */
data class ArtifactBlock(
    val title: String,
    val description: String?,
    /** Valid sandbox path; when set, [url] is null. */
    val path: String?,
    val url: String?,
) {
    private val segments: List<String>? get() = path?.removePrefix(PATH_PREFIX)?.split('/')

    val kind: ArtifactKind get() = segments?.let { ArtifactKind.forFile(it.last()) } ?: ArtifactKind.WEB

    /** Last path segment, or the URL's host (with `:port`). */
    val subtitle: String
        get() = segments?.last() ?: url!!.substringAfter("://").let { rest ->
            rest.substring(0, rest.indexOfFirst { it == '/' || it == '?' || it == '#' }.let { if (it < 0) rest.length else it })
        }

    /** What "Open" hands to openURL: `senko://<dir>/<encoded segments>` or the URL. */
    val openUrl: String
        get() = segments?.let { s -> "senko://" + s.first() + "/" + s.drop(1).joinToString("/") { ContactBlock.percentEncode(it) } } ?: url!!

    companion object {
        const val LANGUAGE = "artifact"
        const val MAX_BYTES = 4096
        const val MAX_TITLE = 80
        const val MAX_DESCRIPTION = 200
        const val MAX_PATH = 512
        const val PATH_PREFIX = "/var/senko/"
        private val ROOTS = setOf("workspace", "attachments", "shared", "mounts")

        fun parse(text: String): ArtifactBlock? {
            val o = strictJsonObject(text, MAX_BYTES) ?: return null
            if (!blockVersionIsV1(o)) return null
            val title = (o.opt("title") as? String)?.trimmedTruncated(MAX_TITLE) ?: return null
            val path = (o.opt("path") as? String)?.takeIf(::isValidPath)
            val url = if (path == null) TrackBlock.safeUrl(o.opt("url") as? String) else null
            if (path == null && url == null) return null
            return ArtifactBlock(title, (o.opt("description") as? String)?.trimmedTruncated(MAX_DESCRIPTION), path, url)
        }

        /** Contract "Path". */
        fun isValidPath(p: String): Boolean {
            if (p.codePointCount(0, p.length) > MAX_PATH || !p.startsWith(PATH_PREFIX)) return false
            val segments = p.removePrefix(PATH_PREFIX).split('/')
            if (segments.size < 2 || segments.first() !in ROOTS) return false
            return segments.all { s -> s.isNotEmpty() && s != "." && s != ".." && s.none { it == '\\' || it.code < 0x20 || it.code == 0x7F } }
        }
    }
}
