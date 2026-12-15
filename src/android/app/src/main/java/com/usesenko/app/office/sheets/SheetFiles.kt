package com.usesenko.app.office.sheets

import com.usesenko.app.office.sheets.core.SheetWarning
import java.io.File

/**
 * The spreadsheet files Senko Sheets opens, and the rules that depend only on the file:
 * which format a save writes, whether the screen may edit it, and what a save would drop (U-3). No Android types (JVM tests).
 */
object SheetFiles {
    const val XLSX_MIME = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
    const val XLSM_MIME = "application/vnd.ms-excel.sheet.macroEnabled.12"
    const val CSV_MIME = "text/csv"
    const val TSV_MIME = "text/tab-separated-values"
    const val XLS_MIME = "application/vnd.ms-excel"

    /**
     * What Import offers in the system picker. Some providers label CSV as text/comma-separated-values or plain text,
     * and TSV as text/tsv (R5).
     */
    val IMPORT_MIMES = arrayOf(XLSX_MIME, XLSM_MIME, CSV_MIME, "text/comma-separated-values", "application/csv", TSV_MIME, "text/tsv", XLS_MIME)

    /** A blank workbook's first title (then "Spreadsheet 2", …, by DocumentStore's rules). */
    const val NEW_TITLE = "Spreadsheet"

    fun isSheet(name: String): Boolean = extension(name) != null

    /** `xlsx`, `xlsm`, `csv`, `tsv`, or (R5 wave 2) `xls` and `xlt` (lowercase); null for any other file. */
    fun extension(name: String): String? =
        name.substringAfterLast('.', "").lowercase().takeIf { it in EXTENSIONS && name.length > it.length + 1 }

    private val EXTENSIONS = setOf("xlsx", "xlsm", "csv", "tsv", "xls", "xlt")

    /**
     * An Excel 97-2003 workbook or template (R5 wave 2): it opens through the engine, and editing it saves a new `.xlsx`
     * beside it ([xlsxTitle]), never over it.
     */
    fun isXls(name: String): Boolean = extension(name).let { it == "xls" || it == "xlt" }

    /**
     * The files `senko-sheets` takes: every Sheets file. An `.xls` or `.xlt` is read and exported, and edited only with
     * `--copy` (its copy saved as `.xlsx`), never in place.
     */
    fun isAgentSheet(name: String): Boolean = isSheet(name)

    /**
     * The title of the `.xlsx` an `.xls` saves as: its own stem ("Budget" for "Budget.xls"), which DocumentStore makes
     * unique ("Budget 2.xlsx" when "Budget.xlsx" exists).
     */
    fun xlsxTitle(file: File): String = file.nameWithoutExtension.ifBlank { NEW_TITLE }

    /** CSV or TSV text (R5): one sheet, saved as the same text; Import offers to make a workbook of it instead. */
    fun isText(name: String): Boolean = extension(name).let { it == "csv" || it == "tsv" }

    /** The format `SS_SAVE_AS` writes back over [file]: a CSV stays CSV (a TSV, TSV), a macro workbook keeps its macros. */
    fun saveFormat(file: File): String = when (extension(file.name)) {
        "csv" -> "csv"
        "tsv" -> "tsv"
        "xlsm" -> "xlsm"
        else -> "xlsx"
    }

    fun mime(file: File): String = when (extension(file.name)) {
        "csv" -> CSV_MIME
        "tsv" -> TSV_MIME
        "xlsm" -> XLSM_MIME
        "xls", "xlt" -> XLS_MIME
        else -> XLSX_MIME
    }

    /** The extension a file from another app gets from its MIME type when its name has none. */
    fun extensionForMime(mime: String?): String? = when (mime?.lowercase()) {
        XLSX_MIME -> "xlsx"
        XLSM_MIME.lowercase() -> "xlsm"
        CSV_MIME, "text/comma-separated-values", "application/csv" -> "csv"
        TSV_MIME, "text/tsv" -> "tsv"
        XLS_MIME -> "xls"
        else -> null
    }

    /** Why the screen opens a file read-only, or null when it can edit it. */
    enum class ReadOnly {
        /** Another Senko window has the same file open; two engines would overwrite each other. */
        OPEN_ELSEWHERE,
    }

    /**
     * Read-only only when another window has the file open. A file whose open warned edits too, after the
     * U-3 prompt ([droppedList]); R2's read-only rule for warnings is gone.
     */
    fun readOnly(openElsewhere: Boolean = false): ReadOnly? = if (openElsewhere) ReadOnly.OPEN_ELSEWHERE else null

    /** GridCraft's code for a workbook's VBA project, kept but not run (warnings.md). */
    const val MACROS_KEPT = "macros_kept"

    /** The engine's code for the macros an `.xlsx` save leaves out (warnings.md, On save). */
    const val MACROS_LEFT_OUT = "macros_left_out"

    fun hasMacros(warnings: List<SheetWarning>): Boolean = warnings.any { it.code == MACROS_KEPT }

    /**
     * One warning as listed, by [code]. The screen words it in the user's language ([SheetWarningText]); [summary] is
     * the engine's English, shown only for a code the app has no words for (null for the macros an `.xlsx` save leaves
     * out, which [SheetWarningText] always names).
     */
    data class Listed(val code: String, val summary: String?)

    /**
     * U-3's list, "Saving will remove: …", by code: each open warning whose effect is `dropped`, once per code, in
     * the engine's order, with its summary (its message when it has none). A macro workbook saved as `.xlsx`
     * ([saveFormat]) also loses its macros (`macros_left_out`) unless a dropped macros warning already says so;
     * an `.xlsm` keeps them, so its kept warning adds nothing. Empty: the file edits without asking.
     */
    fun droppedList(warnings: List<SheetWarning>, saveFormat: String): List<Listed> {
        val out = ArrayList<Listed>()
        val codes = HashSet<String>()
        for (w in warnings) {
            if (w.effect != SheetWarning.Effect.DROPPED || !codes.add(w.code)) continue
            out += listed(w)
        }
        if (saveFormat == "xlsx" && hasMacros(warnings) && out.none { it.code in MACROS_DROPPED }) out += Listed(MACROS_LEFT_OUT, null)
        return out
    }

    /** The codes that already say the macros go (warnings.md). */
    private val MACROS_DROPPED = setOf("macros_missing", "macros_unreadable", MACROS_LEFT_OUT)

    /** A warning as listed: its code and the engine's summary (its message when it has none). */
    private fun listed(w: SheetWarning) = Listed(w.code, w.summary?.takeIf { it.isNotBlank() } ?: w.message)

    /**
     * A list as shown: each entry's words, [words] by code (the user's language) or else the engine's summary, each
     * text once. Never matched on English text.
     */
    fun shownText(items: List<Listed>, words: (String) -> String?): List<String> =
        items.mapNotNull { words(it.code) ?: it.summary }.distinct()

    /** Warnings by effect (warnings.md): what stays but isn't active, what a save changes, what it removes. */
    data class Summary(val kept: List<Listed>, val changed: List<Listed>, val dropped: List<Listed>) {
        val isEmpty: Boolean get() = kept.isEmpty() && changed.isEmpty() && dropped.isEmpty()

        companion object {
            val EMPTY = Summary(emptyList(), emptyList(), emptyList())
        }
    }

    /**
     * The warnings by effect, each deduplicated in the engine's order ([shownText] words them). Never matched on
     * English text. The CSV formula note has its own toast and is left out.
     */
    fun summary(warnings: List<SheetWarning>): Summary {
        fun of(effect: SheetWarning.Effect) = warnings.filter { it.effect == effect && it.code != SheetWarning.CSV_FORMULAS_AS_VALUES }
            .map(::listed).distinct()
        return Summary(of(SheetWarning.Effect.KEPT), of(SheetWarning.Effect.CHANGED), of(SheetWarning.Effect.DROPPED))
    }

    /**
     * What a save reported beyond the open's warnings and what the user already accepted ([accepted], the U-3
     * list's codes), by code and part, never by its words. The CSV formula note has its own toast.
     */
    fun newSaveWarnings(open: List<SheetWarning>, saved: List<SheetWarning>, accepted: Set<String>): List<SheetWarning> {
        val known = open.map { it.code to it.part }.toSet()
        return saved.filter {
            it.code != SheetWarning.CSV_FORMULAS_AS_VALUES && (it.code to it.part) !in known && it.code !in accepted
        }
    }

    /**
     * Whether a content URI's [authority] (as `Uri.getAuthority()` gives it, user info included) names one of
     * this app's providers: [packageName]'s own prefix, or what [resolve] says owns it. A `userId@` prefix is
     * stripped first (the ContentResolver ignores it for the provider), so `0@<package>.fileprovider` is ours.
     */
    fun isOwnAuthority(authority: String?, packageName: String, resolve: (String) -> String?): Boolean {
        val host = authority?.substringAfterLast('@')?.takeIf { it.isNotEmpty() } ?: return true
        if (host == packageName || host.startsWith("$packageName.")) return true
        return runCatching { resolve(host) }.getOrNull() == packageName
    }

    /** The title of a copy beside the file ("Budget copy", then "Budget copy 2", … by DocumentStore's rules). */
    fun copyTitle(file: File): String = file.nameWithoutExtension + " copy"

    /**
     * The format (and extension) of a copy, Make a Copy's and U-3's Edit a Copy: the file's own, except that a
     * macro workbook named `.xlsx` becomes `.xlsm`, so the copy keeps the macros the original's save would drop.
     */
    fun copyFormat(file: File, warnings: List<SheetWarning>): String {
        val own = saveFormat(file)
        return if (own == "xlsx" && hasMacros(warnings)) "xlsm" else own
    }

    /** Whether [file] is a CSV (or a TSV), whose save writes only the active sheet: one sheet, no Add, Duplicate or Unhide. */
    fun isCsv(file: File): Boolean = isText(file.name)
}
