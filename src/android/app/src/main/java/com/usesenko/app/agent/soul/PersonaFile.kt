package com.usesenko.app.agent

import android.content.Context
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.sandbox.GuestFolderFiles
import java.io.File
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

data class SoulMetadata(val name: String, val emoji: String, val icon: String, val style: String, val lang: String) {
    val displayEmoji: String get() = DISPLAY_EMOJI
    companion object {
        const val DISPLAY_EMOJI = "✨"
        val DEFAULT = SoulMetadata("Senko", "", "", "", "auto")
    }
}
data class SoulFile(val metadata: SoulMetadata, val body: String)

object SoulMDParser {
    fun parse(source: String): SoulFile {
        val leadingTrimmed = source.trimStart('\r', '\n')
        val lines = leadingTrimmed.lines()
        if (!leadingTrimmed.startsWith("---") || lines.first().trim() != "---") return SoulFile(SoulMetadata.DEFAULT, source)
        val end = (1 until lines.size).firstOrNull { lines[it].trim() == "---" }
            ?: return SoulFile(SoulMetadata.DEFAULT, source)
        val values = mutableMapOf<String, String>()
        for (line in lines.subList(1, end)) {
            val colon = line.indexOf(':')
            if (colon < 0) continue
            val key = line.substring(0, colon).trim().lowercase()
            val value = line.substring(colon + 1).trim().removeSurrounding("\"")
            if (value.isNotEmpty() || key !in setOf("name", "emoji", "lang")) values[key] = value
        }
        fun field(key: String, fallback: String = "") = values[key]?.takeIf { it.isNotEmpty() } ?: fallback
        val metadata = SoulMetadata(field("name", "Senko"), field("emoji"), field("icon"), field("style"), field("lang", "auto"))
        return SoulFile(metadata, lines.drop(end + 1).joinToString("\n").trimStart('\n', '\r'))
    }
    fun serialize(file: SoulFile): String = buildString {
        fun field(key: String, value: String) {
            append(key).append(": \"").append(value.replace("\\", "\\\\").replace("\"", "\\\"")).append("\"\n")
        }
        append("---\n")
        field("name", file.metadata.name)
        if (file.metadata.icon.isNotEmpty()) field("icon", file.metadata.icon)
        field("style", file.metadata.style)
        field("lang", file.metadata.lang)
        append("---\n\n").append(file.body)
        if (file.body.isNotEmpty() && !file.body.endsWith('\n')) append('\n')
    }
}

sealed class SoulBodyLimitCheck {
    object Ok : SoulBodyLimitCheck()
    data class OverLimitChinese(val chars: Int, val cap: Int) : SoulBodyLimitCheck()
    data class OverLimitEnglish(val words: Int, val cap: Int) : SoulBodyLimitCheck()
    val isOverLimit: Boolean get() = this !is Ok
}

object SoulStore {
    const val CJK_RATIO_THRESHOLD: Double = 0.3
    const val CHINESE_CHAR_LIMIT: Int = 1600
    const val ENGLISH_WORD_LIMIT: Int = 1000
    private val metadata = MutableStateFlow(SoulMetadata.DEFAULT)
    val cachedMetadata: StateFlow<SoulMetadata> = metadata.asStateFlow()
    /** The guest's `memory` folder: it can write here, so SOUL.md is never read or written through a link. */
    private fun folder(context: Context): File = File(context.filesDir, "senko-global/memory")
    fun fileLocation(context: Context): File = File(folder(context), "SOUL.md")
    fun isOverLimit(body: String): SoulBodyLimitCheck {
        val text = body.trim()
        if (text.isEmpty()) return SoulBodyLimitCheck.Ok
        val points = text.codePoints().toArray()
        val cjk = points.count { it in 4352..4607 || it in 12352..12543 || it in 12592..12687 || it in 12784..12799 || it in 13312..19903 || it in 19968..40959 || it in 44032..55215 || it in 0x20000..0x2A6DF || it in 0x2A700..0x2EBEF || it in 0x30000..0x323AF }
        if (cjk.toDouble() / points.size > CJK_RATIO_THRESHOLD) {
            return if (points.size > CHINESE_CHAR_LIMIT) SoulBodyLimitCheck.OverLimitChinese(points.size, CHINESE_CHAR_LIMIT) else SoulBodyLimitCheck.Ok
        }
        val words = text.split(Regex("\\s+")).size
        return if (words > ENGLISH_WORD_LIMIT) SoulBodyLimitCheck.OverLimitEnglish(words, ENGLISH_WORD_LIMIT) else SoulBodyLimitCheck.Ok
    }
    val DEFAULT_CONTENT: String = DEFAULT_PERSONA_TEXT
    fun ensureExists(context: Context) {
        val file = fileLocation(context)
        if (GuestFolderFiles.isPlainFile(folder(context), file)) return
        try {
            // Missing, or a link the guest left: a real file with the default replaces it.
            folder(context).mkdirs()
            GuestFolderFiles.writeText(folder(context), file, DEFAULT_CONTENT)
            AppLogger.info("SoulStore", "seeded SOUL.md")
        } catch (error: Exception) {
            AppLogger.warning("SoulStore", "ensureExists failed: ${error.message}")
        }
    }
    fun load(context: Context): SoulFile? {
        val file = fileLocation(context)
        if (!GuestFolderFiles.isPresent(file)) return null
        val text = GuestFolderFiles.readText(folder(context), file) ?: run {
            AppLogger.warning("SoulStore", "SOUL.md is not a plain file and was not read")
            return null
        }
        return try { SoulMDParser.parse(text) }
        catch (error: Exception) {
            AppLogger.warning("SoulStore", "SOUL.md load failed: ${error.message}")
            null
        }
    }
    fun save(context: Context, file: SoulFile) {
        folder(context).mkdirs()
        GuestFolderFiles.writeText(folder(context), fileLocation(context), SoulMDParser.serialize(file))
        metadata.value = file.metadata
    }
    fun refreshCache(context: Context) { metadata.value = load(context)?.metadata ?: SoulMetadata.DEFAULT }
}
