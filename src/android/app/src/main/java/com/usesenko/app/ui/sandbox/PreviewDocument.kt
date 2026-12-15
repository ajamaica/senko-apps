package com.usesenko.app.ui.sandbox

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.InputStream
import java.util.zip.ZipFile

internal enum class PreviewKind(val printable: Boolean = false) {
    GALLERY, PROJECT, MARKDOWN(true), HTML(true), AUDIO, VIDEO, PDF, TABLE(true), JSON(true), PACKAGE, ARCHIVE, OFFICE, TEXT(true), INFO;
    companion object {
        fun of(item: FileItem): PreviewKind = when {
            item.isImageFile -> GALLERY
            item.file.extension.equals("pcraft", true) -> PROJECT
            item.isMarkdownFile -> MARKDOWN
            item.isHtmlFile -> HTML
            item.isAudioFile -> AUDIO
            item.isVideoFile -> VIDEO
            item.isPdfFile -> PDF
            item.isCsvFile -> TABLE
            item.isJsonFile -> JSON
            item.isApkFile -> PACKAGE
            item.isArchiveFile -> ARCHIVE
            item.isOfficeFile -> OFFICE
            item.isTextFile -> TEXT
            else -> INFO
        }
    }
}

internal data class PreviewText(val value: String, val truncated: Boolean)
internal data class PreviewTable(val rows: List<List<String>>, val moreRows: Boolean, val byteLimit: Boolean)
internal data class PreviewEntry(val name: String, val bytes: Long, val directory: Boolean)

/** Bounded data for presentation only; neither file management nor document editing. */
internal object PreviewDocument {
    const val TEXT_LIMIT = 512_000
    fun text(file: File): PreviewText = file.inputStream().use(::readText)
    fun readText(input: InputStream): PreviewText {
        val buffer = ByteArray(TEXT_LIMIT + 1)
        var used = 0
        while (used < buffer.size) {
            val count = input.read(buffer, used, buffer.size - used)
            if (count < 0) break
            if (count == 0) { val next = input.read(); if (next < 0) break; buffer[used++] = next.toByte() }
            else used += count
        }
        return PreviewText(buffer.decodeToString(0, minOf(used, TEXT_LIMIT)), used > TEXT_LIMIT)
    }
    fun json(text: PreviewText): PreviewText = text.copy(value = runCatching {
        when (text.value.trimStart().firstOrNull()) {
            '[' -> JSONArray(text.value).toString(2)
            '{' -> JSONObject(text.value).toString(2)
            else -> text.value
        }
    }.getOrDefault(text.value))

    fun table(text: PreviewText, separator: Char): PreviewTable {
        val rows = mutableListOf<List<String>>()
        var row = mutableListOf<String>()
        val cell = StringBuilder()
        var quoted = false
        var cursor = 0
        while (cursor < text.value.length && rows.size <= 200) {
            val ch = text.value[cursor++]
            when {
                ch == '"' && quoted && text.value.getOrNull(cursor) == '"' -> { cell.append('"'); cursor++ }
                ch == '"' -> quoted = !quoted
                ch == separator && !quoted -> { row.add(cell.toString()); cell.clear() }
                (ch == '\n' || ch == '\r') && !quoted -> {
                    if (ch == '\r' && text.value.getOrNull(cursor) == '\n') cursor++
                    row.add(cell.toString()); rows.add(row); row = mutableListOf(); cell.clear()
                }
                else -> cell.append(ch)
            }
        }
        if ((cell.isNotEmpty() || row.isNotEmpty() || (cursor > 0 && text.value[cursor - 1] !in "\r\n")) && rows.size <= 200) { row.add(cell.toString()); rows.add(row) }
        return PreviewTable(rows.take(200), rows.size > 200 || cursor < text.value.length, text.truncated)
    }
    fun archive(file: File): List<PreviewEntry> = ZipFile(file).use { zip ->
        zip.entries().asSequence().take(2000).map { PreviewEntry(it.name, it.size, it.isDirectory) }.sortedBy { it.name }.toList()
    }
    fun gallery(item: FileItem): Pair<List<File>, Int> {
        if (item.guestPath != null) return listOf(item.file) to 0
        val siblings = item.file.parentFile?.listFiles().orEmpty().filter {
            it.isFile && item.copy(file = it).isImageFile
        }
        val files = (siblings + item.file).distinctBy { it.absolutePath }.sortedBy { it.name.lowercase() }
        return files to files.indexOfFirst { it.absolutePath == item.file.absolutePath }
    }
    fun printMarkup(text: String): String = "<html><head><meta charset=\"utf-8\"></head>" +
        "<body><pre style=\"white-space:pre-wrap;overflow-wrap:anywhere\">" +
        text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;") + "</pre></body></html>"
}
