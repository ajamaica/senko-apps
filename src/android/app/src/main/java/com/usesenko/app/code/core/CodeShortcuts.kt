package com.usesenko.app.code.core

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/**
 * Everything a Senko Code shortcut, keyboard-bar key or palette row can run: one id per shortcut and bar key (spec
 * §4.3; Phase 2 Task 9). [raw] values are the `command`s of src/shared/code/shortcuts/cases.json and the bar's ids in
 * src/shared/code/ui/keyboard-bar.json. The palette lists them in this order. iOS twin: Code/Core/CodeShortcuts.swift.
 */
enum class CodeCommandID(val raw: String) {
    QUICK_OPEN("quickOpen"), COMMAND_PALETTE("commandPalette"), PROJECT_SEARCH("projectSearch"), FIND("find"), REPLACE("replace"),
    TOGGLE_COMMENT("toggleComment"), MOVE_LINE_UP("moveLineUp"), MOVE_LINE_DOWN("moveLineDown"), DUPLICATE_LINE("duplicateLine"),
    SELECT_NEXT_MATCH("selectNextMatch"), INDENT("indent"), OUTDENT("outdent"),
    SAVE("save"), CLOSE_TAB("closeTab"), NEXT_TAB("nextTab"), PREVIOUS_TAB("previousTab"), UNDO("undo"), REDO("redo"),
    GO_TO_DEFINITION("goToDefinition"), CODE_ACTIONS("codeActions"), ASK_SENKO("askSenko"),
    // Phase 5: the file's outline (on this device) and the language-server sheet.
    OUTLINE("outline"), LANGUAGE_SERVER("languageServer"),
    // The hover card at the caret (the keyboard bar's Info key) and Problems.
    HOVER("hover"), PROBLEMS("problems"),
    // Phase 5 Tasks 7c–9c: references and this window's back and forward through definitions; rename, formatting and
    // organize imports (code actions are above).
    FIND_REFERENCES("findReferences"), NAVIGATE_BACK("navigateBack"), NAVIGATE_FORWARD("navigateForward"), RENAME("rename"),
    FORMAT_DOCUMENT("formatDocument"), ORGANIZE_IMPORTS("organizeImports"),
    // The keyboard bar's own keys (Tab, inserts through SE_COMMAND, caret moves).
    TAB("tab"), BRACE_OPEN("braceOpen"), BRACE_CLOSE("braceClose"), PAREN_OPEN("parenOpen"), PAREN_CLOSE("parenClose"),
    BRACKET_OPEN("bracketOpen"), BRACKET_CLOSE("bracketClose"), QUOTE("quote"), SEMICOLON("semicolon"),
    CARET_LEFT("caretLeft"), CARET_RIGHT("caretRight"), CARET_UP("caretUp"), CARET_DOWN("caretDown");

    companion object {
        fun of(raw: String): CodeCommandID? = entries.firstOrNull { it.raw == raw }
    }
}

/** What runs now, and how shortcuts are written and repeat. iOS twin: CodeShortcuts. */
object CodeShortcuts {
    /** [PRIMARY] is Ctrl here and ⌘ on iOS; [ALT] is Alt (⌥ there). */
    enum class Modifier(val raw: String) { PRIMARY("primary"), SHIFT("shift"), ALT("alt") }

    data class Shortcut(
        val id: String,
        /** The key's own character, lowercase, or a name: up, down, left, right, f2, f12. */
        val key: String,
        val modifiers: Set<Modifier>,
        val command: CodeCommandID,
        /** A working alternate that the helper and the palette don't list. */
        val hidden: Boolean = false,
        val platforms: Set<String> = setOf("ios", "android"),
        /** Platforms whose own key handling runs it (iOS's ⌘Z); none on Android. */
        val system: Set<String> = emptySet(),
    )

    /** The Senko Code phase this build ships (bar keys of a later phase stay hidden, and so do keys whose command is unavailable yet). */
    const val PHASE = 5

    /**
     * The one place that decides what runs now (listed, shown disabled while in it). Empty since Phase 5's last editor
     * commands landed (Android-C); a command that needs a running server says so when it runs without one.
     */
    val UNAVAILABLE: Set<CodeCommandID> = emptySet()

    fun isAvailable(id: CodeCommandID): Boolean = id !in UNAVAILABLE

    /** A held key repeats; these run once per press (opening a sheet, saving, closing, a toggle). */
    fun repeats(id: CodeCommandID): Boolean = id !in setOf(CodeCommandID.QUICK_OPEN, CodeCommandID.COMMAND_PALETTE,
        CodeCommandID.PROJECT_SEARCH, CodeCommandID.FIND, CodeCommandID.REPLACE, CodeCommandID.TOGGLE_COMMENT, CodeCommandID.SAVE,
        CodeCommandID.CLOSE_TAB, CodeCommandID.GO_TO_DEFINITION, CodeCommandID.CODE_ACTIONS, CodeCommandID.ASK_SENKO,
        CodeCommandID.OUTLINE, CodeCommandID.LANGUAGE_SERVER, CodeCommandID.HOVER, CodeCommandID.PROBLEMS, CodeCommandID.FIND_REFERENCES,
        CodeCommandID.RENAME, CodeCommandID.FORMAT_DOCUMENT, CodeCommandID.ORGANIZE_IMPORTS)

    /**
     * The modifier keys' names as this locale's keyboards print them (string resources: "Ctrl" in English, "Strg" in
     * German, and so on).
     */
    data class KeyNames(val primary: String, val alt: String, val shift: String)

    /** How Android writes a chord: Ctrl+Alt+Shift+key in [names] (arrows as arrows, F12, letters uppercase). */
    fun label(shortcut: Shortcut, names: KeyNames): String = buildList {
        if (Modifier.PRIMARY in shortcut.modifiers) add(names.primary)
        if (Modifier.ALT in shortcut.modifiers) add(names.alt)
        if (Modifier.SHIFT in shortcut.modifiers) add(names.shift)
        add(when (shortcut.key) {
            "up" -> "↑"
            "down" -> "↓"
            "left" -> "←"
            "right" -> "→"
            "f12" -> "F12"
            "f2" -> "F2"
            else -> shortcut.key.uppercase()
        })
    }.joinToString("+")
}

/**
 * The hardware-keyboard shortcuts, read from the app's assets (`code/shortcuts/cases.json`, copied from
 * src/shared/code/shortcuts/cases.json by the build; one file for both apps, CodeShortcutsTest holds them equal).
 */
class CodeShortcutTable(val all: List<CodeShortcuts.Shortcut>) {
    /** The command for a key on [platform] ("ios" / "android"); the modifiers must match exactly. Alternates match. */
    fun match(key: String, modifiers: Set<CodeShortcuts.Modifier>, platform: String): CodeCommandID? {
        val lower = key.lowercase()
        return all.firstOrNull { it.key == lower && it.modifiers == modifiers && platform in it.platforms }?.command
    }

    /** The listed shortcut of [id] on [platform] (what the palette and the helper show), if it has one. */
    fun listed(id: CodeCommandID, platform: String = "android"): CodeShortcuts.Shortcut? =
        all.firstOrNull { it.command == id && !it.hidden && platform in it.platforms }

    companion object {
        const val ASSET = "code/shortcuts/cases.json"

        @Volatile private var instance: CodeShortcutTable? = null

        fun shared(context: Context): CodeShortcutTable = instance ?: synchronized(this) {
            instance ?: parse(runCatching {
                context.applicationContext.assets.open(ASSET).use { it.readBytes().toString(Charsets.UTF_8) }
            }.getOrNull()).also { instance = it }
        }

        /** The `shortcuts` of a cases file; an entry naming an unknown command or modifier is left out. */
        fun parse(json: String?): CodeShortcutTable {
            val entries = json?.let { runCatching { JSONObject(it).getJSONArray("shortcuts") }.getOrNull() } ?: return CodeShortcutTable(emptyList())
            val out = ArrayList<CodeShortcuts.Shortcut>()
            for (i in 0 until entries.length()) {
                val entry = entries.optJSONObject(i) ?: continue
                val command = CodeCommandID.of(entry.optString("command")) ?: continue
                val names = strings(entry.optJSONArray("modifiers"))
                val modifiers = names.mapNotNull { name -> CodeShortcuts.Modifier.entries.firstOrNull { it.raw == name } }
                if (modifiers.size != names.size || !entry.has("key") || !entry.has("id")) continue
                out += CodeShortcuts.Shortcut(entry.getString("id"), entry.getString("key"), modifiers.toSet(), command,
                    entry.optBoolean("hidden", false), strings(entry.optJSONArray("platforms")).ifEmpty { listOf("ios", "android") }.toSet(),
                    strings(entry.optJSONArray("system")).toSet())
            }
            return CodeShortcutTable(out)
        }

        private fun strings(array: JSONArray?): List<String> = array?.let { a -> List(a.length()) { a.getString(it) } } ?: emptyList()
    }
}

/**
 * One keyboard-bar key (src/shared/code/ui/keyboard-bar.json): its test id `code.keys.<id>`, its icon on each platform,
 * and what it does: [insert] through SE_COMMAND Insert (with [close], both through insertPair), or [command].
 */
data class CodeBarKey(
    val id: String,
    val ios: String,
    val android: String,
    val insert: String?,
    /** The closer an opening key puts in with [insert], the caret between them. */
    val close: String? = null,
    val command: CodeCommandID,
    val phase: Int,
    /** A thin line before the key (between the punctuation, the arrows and the history keys). */
    val divider: Boolean,
)

/** The keyboard bar's keys, in order, from the app's assets (`code/keyboard-bar.json`). iOS twin: CodeKeyboardBarLayout. */
object CodeKeyboardBarLayout {
    const val ASSET = "code/keyboard-bar.json"

    @Volatile private var instance: List<CodeBarKey>? = null

    fun shared(context: Context): List<CodeBarKey> = instance ?: synchronized(this) {
        instance ?: parse(runCatching {
            context.applicationContext.assets.open(ASSET).use { it.readBytes().toString(Charsets.UTF_8) }
        }.getOrNull()).also { instance = it }
    }

    /** The keys this phase shows. */
    fun shown(keys: List<CodeBarKey>): List<CodeBarKey> =
        keys.filter { it.phase <= CodeShortcuts.PHASE && CodeShortcuts.isAvailable(it.command) }

    fun parse(json: String?): List<CodeBarKey> {
        val keys = json?.let { runCatching { JSONObject(it).getJSONArray("keys") }.getOrNull() } ?: return emptyList()
        return (0 until keys.length()).mapNotNull { i ->
            val row = keys.optJSONObject(i) ?: return@mapNotNull null
            val id = row.optString("id").ifEmpty { return@mapNotNull null }
            val command = CodeCommandID.of(row.optString("command").ifEmpty { id }) ?: return@mapNotNull null
            CodeBarKey(id, row.optString("ios"), row.optString("android"), if (row.has("insert")) row.getString("insert") else null,
                if (row.has("close")) row.getString("close") else null, command, row.optInt("phase", 0), row.optBoolean("divider", false))
        }
    }
}

/**
 * The command palette's filter: a case-insensitive subsequence match scored with the engine's quick-open bonus rules
 * (the engine scores project paths only, and the bridge has no scorer for other strings, so this is its title twin).
 * Pinned by cases.json's `palette` for both apps. iOS twin: CodePaletteFilter.
 */
object CodePaletteFilter {
    private const val MATCH = 16
    private const val CONSECUTIVE = 24
    private const val WORD_START = 16
    private const val SHORT = 64

    data class Score(val score: Int, val hits: List<Int>)

    /**
     * The score and the UTF-16 indexes of the matched characters, or null when [query] (whitespace skipped) isn't a
     * subsequence of [title]. An empty query matches with score 0.
     */
    fun score(query: String, title: String): Score? {
        val q = query.codePoints().toArray().filter { !Character.isWhitespace(it) }.map(::fold)
        if (q.isEmpty()) return Score(0, emptyList())
        val chars = title.codePoints().toArray()
        val folded = chars.map(::fold)
        var next = 0
        for (c in folded) if (next < q.size && c == q[next]) next += 1
        if (next < q.size) return null
        val m = q.size
        val n = chars.size
        // scores[i * n + j]: best score with q[i] matched at j (0 = impossible); from: where q[i - 1] was, plus one.
        val scores = IntArray(m * n)
        val from = IntArray(m * n)
        for (i in 0 until m) {
            var best = 0
            var bestAt = 0
            for (j in 0 until n) {
                if (i > 0 && j >= 2 && scores[(i - 1) * n + j - 2] > best) {
                    best = scores[(i - 1) * n + j - 2]
                    bestAt = j - 1
                }
                if (folded[j] != q[i]) continue
                val b = bonus(chars, j)
                if (i == 0) { scores[j] = b; continue }
                var s = 0
                var at = 0
                if (best != 0) { s = best + b; at = bestAt }
                if (j >= 1) {
                    val prev = scores[(i - 1) * n + j - 1]
                    if (prev != 0 && prev + b + CONSECUTIVE > s) { s = prev + b + CONSECUTIVE; at = j }
                }
                scores[i * n + j] = s
                from[i * n + j] = at
            }
        }
        var j = 0
        var total = 0
        for (k in 0 until n) if (scores[(m - 1) * n + k] > total) { total = scores[(m - 1) * n + k]; j = k }
        if (total == 0) return null
        val at = IntArray(m)
        for (i in m - 1 downTo 0) {
            at[i] = j
            if (i > 0) j = from[i * n + j] - 1
        }
        total += maxOf(0, SHORT - n)
        val utf16 = IntArray(n)
        var offset = 0
        for (k in 0 until n) { utf16[k] = offset; offset += Character.charCount(chars[k]) }
        return Score(total, at.map { utf16[it] })
    }

    /** [ids] whose titles match [query], best first (ties keep [ids]' order); all of them for an empty query. */
    fun filter(query: String, ids: List<CodeCommandID>, title: (CodeCommandID) -> String): List<CodeCommandID> =
        ids.mapIndexedNotNull { index, id -> score(query, title(id))?.let { Triple(id, it.score, index) } }
            .sortedWith(compareByDescending<Triple<CodeCommandID, Int, Int>> { it.second }.thenBy { it.third }).map { it.first }

    private fun fold(c: Int): Int = Character.toLowerCase(c)

    private fun bonus(chars: IntArray, j: Int): Int {
        if (j == 0) return MATCH + WORD_START
        val p = chars[j - 1]
        val c = chars[j]
        return when {
            p in " _-./".map { it.code } -> MATCH + WORD_START
            Character.isLowerCase(p) && Character.isUpperCase(c) -> MATCH + WORD_START
            !Character.isLetterOrDigit(p) && Character.isLetterOrDigit(c) -> MATCH + WORD_START
            else -> MATCH
        }
    }
}
