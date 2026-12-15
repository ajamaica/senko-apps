package com.usesenko.app.office.docs.core

import android.os.Debug
import java.io.File

/**
 * The host's font files for WordCraft (`WD_ADD_FONT`, design §7.2; iOS: DocsFontFeed.swift).
 * WordCraft shapes and draws text itself, so it needs font files; with Senko's patch it never scans
 * a font folder on Android. [DocsEngine] runs [feed] once per process on its core thread, before the
 * first document.
 *
 * Android feeds every font file in [FONT_DIRS] (`/data/fonts` for updatable fonts, `/product/fonts`
 * for OEM fonts, `/system/fonts`; whichever exist and are readable; 84 MB in 209 files on the API 37
 * emulator, where only `/system/fonts` holds fonts), except color emoji (WordCraft draws outlines)
 * and any file over the core's 64 MiB cap. Files the per-file cap or the core's 192 MiB total refuse
 * are named in [Report.refused] and logged. The order: the families documents name (Roboto, Noto
 * Serif, metric-compatible Carlito…), then the scripts of Senko's languages (Thai, CJK), then
 * everything else smallest first, so the total cap refuses the least needed files.
 *
 * CJK files (one collection holds Japanese, Korean and both Chinese) are fed at startup only when one
 * of the user's languages is written with CJK (D2 gate a); otherwise [feedScripts] feeds them the
 * first time a document's text needs Han, kana, hangul or bopomofo (`WD_FONT_NEEDS`). WordCraft
 * picks the face for Han characters by the text's language (Senko patch 0003, given the user's
 * languages through `WD_SET_LANGUAGES`), so the collection's Japanese, Chinese or Korean face draws
 * them, not whichever loaded first.
 */
object DocsFontFeed {
    /** A font file: its name, size and path. */
    data class FontFile(val name: String, val size: Long, val path: String = name)

    class Sample(val script: String, val language: String, val text: String)

    /** What one feed did: what it sent, what the core kept, how long it took and the memory it added. */
    class Report(
        /** Files sent to the core, and their bytes. */
        val files: Int,
        val bytes: Long,
        /** Faces the core added, and the files that added at least one. */
        val faces: Int,
        val keptFiles: Int,
        /** Candidates found, and the ones skipped with why (`unreadable`, or what was thrown). */
        val candidates: Int,
        val skipped: List<String>,
        val milliseconds: Double,
        /** Native heap allocated after minus before, in bytes (the core's copies of the fonts). */
        val nativeHeapDelta: Long,
        /** Files refused by a cap: over [MAX_FILE_BYTES], or over the core's total (`limit`). */
        val refused: List<String> = emptyList(),
    ) {
        val summary: String
            get() = "files $files ($keptFiles kept), bytes $bytes (${"%.1f".format(bytes / 1_048_576.0)} MiB), faces $faces, " +
                "candidates $candidates, ms ${milliseconds.toLong()}, native heap +${"%.1f".format(nativeHeapDelta / 1_048_576.0)} MiB, " +
                "refused ${refused.size} [${refused.joinToString(", ")}], skipped [${skipped.joinToString(", ")}]"
    }

    /** The core's cap on one font file. */
    const val MAX_FILE_BYTES = 64L shl 20

    /** A document family /system/fonts has; the tests check text set in it uses it. */
    const val DOCUMENT_FONT_PROBE = "Noto Serif"

    /** Where Android keeps font files: updatable fonts (Android 12+, in nested folders), OEM fonts,
     *  the system's. For a file name in more than one, the first folder's copy is fed. */
    val FONT_DIRS = listOf(File("/data/fonts"), File("/product/fonts"), File("/system/fonts"))

    /** One sample per script of Senko's 17 languages (Latin first; Greek too, as Word documents often
     *  hold it). Avoid ASCII punctuation: the tests match glyph runs to samples by text. */
    val SCRIPT_SAMPLES = listOf(
        Sample("Latin", "en", "Quick brown fox Zażółć ğüşı ăîșț ñç"),
        Sample("Greek", "el", "Καλημέρα κόσμε"),
        Sample("Cyrillic", "ru", "Привет мир"),
        Sample("Thai", "th", "สวัสดีชาวโลก"),
        Sample("Japanese", "ja", "こんにちは世界"),
        Sample("Korean", "ko", "안녕하세요 세계"),
        Sample("Simplified Chinese", "zh-Hans", "你好世界这是中文"),
        Sample("Traditional Chinese", "zh-Hant", "你好世界這是繁體中文"),
    )

    /** File-name prefixes of the Latin families documents name or WordCraft substitutes for them. */
    private val DOCUMENT_FAMILIES = listOf(
        "Roboto", "NotoSerif-", "NotoSans-", "Carlito", "Caladea", "Arimo", "Tinos", "Cousine", "Liberation",
        "SourceSans", "DroidSans", "DroidSerif", "CutiveMono",
    )

    /** The scripts of Senko's languages beyond Latin, Greek and Cyrillic: Thai, and CJK. */
    private val SENKO_SCRIPTS = Regex("CJK|Thai|Noto(Sans|Serif)(JP|KR|SC|TC|HK)", RegexOption.IGNORE_CASE)

    private val FONT_FILE = Regex(".*\\.(ttf|otf|ttc|otc)", RegexOption.IGNORE_CASE)

    /** CJK font files: the Noto CJK collections and the per-language Noto families. */
    private val CJK_FILES = Regex("CJK|Noto(Sans|Serif)(JP|KR|SC|TC|HK)", RegexOption.IGNORE_CASE)

    /** The script codes (`WD_FONT_NEEDS`, ISO 15924) the CJK files cover. */
    val CJK_SCRIPTS = setOf("Hani", "Jpan", "Kore", "Bopo", "Hans", "Hant")

    /** Whether a BCP 47 language is written with CJK (Japanese, Korean, Chinese, Cantonese). */
    fun isCjkLanguage(tag: String): Boolean = tag.trim().lowercase().replace('_', '-').substringBefore('-') in setOf("ja", "ko", "zh", "yue")

    fun isCjkFile(name: String): Boolean = CJK_FILES.containsMatchIn(name)

    /** Files already sent in this process (core thread only). */
    private val sentFiles = HashSet<String>()

    private fun isFont(f: FontFile) = FONT_FILE.matches(f.name) && !f.name.contains("emoji", ignoreCase = true)

    /** The files to feed, in order: no emoji, no non-fonts, nothing empty or over [MAX_FILE_BYTES];
     *  the document families, then Senko's scripts (each by name), then the rest smallest first. */
    fun order(files: List<FontFile>, cjk: Boolean = true): List<FontFile> {
        val fonts = files.filter { isFont(it) && it.size in 1..MAX_FILE_BYTES && (cjk || !isCjkFile(it.name)) }
        val (families, rest) = fonts.partition { f -> DOCUMENT_FAMILIES.any { f.name.startsWith(it) } }
        val (scripts, others) = rest.partition { SENKO_SCRIPTS.containsMatchIn(it.name) }
        return families.sortedBy { it.name } + scripts.sortedBy { it.name } + others.sortedWith(compareBy({ it.size }, { it.name }))
    }

    /** The font files [order] leaves out because they are over [MAX_FILE_BYTES]. */
    fun overCap(files: List<FontFile>): List<FontFile> = files.filter { isFont(it) && it.size > MAX_FILE_BYTES }

    /** Every readable file under [dirs] (a few levels deep: `/data/fonts/files/<id>/<file>`), once per
     *  file name, the first folder's copy winning. Missing or unreadable folders are skipped. */
    fun listFonts(dirs: List<File> = FONT_DIRS): List<FontFile> {
        val byName = LinkedHashMap<String, FontFile>()
        for (dir in dirs) {
            if (!dir.isDirectory || !dir.canRead()) continue
            dir.walkTopDown().maxDepth(4).onFail { _, _ -> }.filter { it.isFile && it.canRead() }.forEach {
                byName.putIfAbsent(it.name, FontFile(it.name, it.length(), it.path))
            }
        }
        return byName.values.toList()
    }

    /** [order] over [listFonts]. */
    fun candidates(dirs: List<File> = FONT_DIRS): List<FontFile> = order(listFonts(dirs))

    /**
     * Reads each candidate of [listed] and hands it to [add], which returns the faces the core added.
     * Like iOS, any failure (a file that can't be read, the core refusing one, anything thrown, out of
     * memory included) is recorded and the feed goes on: it never throws, so a document opens with
     * whatever fonts made it, and the feed isn't retried. Runs on [DocsEngine]'s core thread.
     */
    internal fun feed(
        listed: () -> List<FontFile> = { listFonts() },
        read: (FontFile) -> ByteArray = { File(it.path).readBytes() },
        /** Feed the CJK files now (one of the user's languages is CJK), or leave them for [feedScripts]. */
        cjk: Boolean = true,
        add: (ByteArray) -> Int,
    ): Report = send(listed, read, add) { order(it, cjk) }

    /**
     * Fonts on demand (D2 gate a): when a document needs scripts no fed font covers ([codes], from
     * `WD_FONT_NEEDS`), feeds the CJK files for CJK codes. Every other script's files are fed at
     * startup. Files sent before are never sent again. Never throws, like [feed].
     */
    internal fun feedScripts(
        codes: Collection<String>,
        listed: () -> List<FontFile> = { listFonts() },
        read: (FontFile) -> ByteArray = { File(it.path).readBytes() },
        add: (ByteArray) -> Int,
    ): Report = send(listed, read, add) { all ->
        if (codes.none { it in CJK_SCRIPTS }) emptyList() else order(all).filter { isCjkFile(it.name) }
    }

    private fun send(
        listed: () -> List<FontFile>,
        read: (FontFile) -> ByteArray,
        add: (ByteArray) -> Int,
        choose: (List<FontFile>) -> List<FontFile>,
    ): Report {
        val before = Debug.getNativeHeapAllocatedSize()
        val start = System.nanoTime()
        val skipped = mutableListOf<String>()
        val all = try {
            listed()
        } catch (t: Throwable) {
            skipped += "font folders: ${t.javaClass.simpleName}"
            emptyList()
        }
        val files = choose(all).filter { it.path !in sentFiles }
        val refused = overCap(all).map { it.name }.toMutableList()
        var sent = 0
        var bytes = 0L
        var faces = 0
        var kept = 0
        for (file in files) {
            val data = try {
                read(file)
            } catch (t: Throwable) {
                skipped += "${file.name}: unreadable (${t.javaClass.simpleName})"
                continue
            }
            try {
                val added = add(data)
                sentFiles += file.path
                sent += 1
                bytes += data.size
                faces += added
                if (added > 0) kept += 1
            } catch (e: DocsEngine.BridgeException) {
                if (e.code == "limit") refused += file.name else skipped += "${file.name}: ${e.code}"
            } catch (t: Throwable) {
                skipped += "${file.name}: ${t.javaClass.simpleName}"
            }
        }
        val milliseconds = (System.nanoTime() - start) / 1e6
        return Report(sent, bytes, faces, kept, files.size, skipped, milliseconds, Debug.getNativeHeapAllocatedSize() - before, refused)
    }
}
