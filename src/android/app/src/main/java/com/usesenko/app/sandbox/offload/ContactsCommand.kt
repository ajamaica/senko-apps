package com.usesenko.app.sandbox.offload

import java.text.Normalizer

/**
 * Pure parts of android-contacts, shared with tests: argument parsing and the phone/email
 * matchers. Mirrors apple-contacts' ContactsCommand.swift.
 */
internal object ContactsCommand {
    const val DEFAULT_LIST_MAX = 50
    const val DEFAULT_SEARCH_MAX = 20

    /** Shortest number treated as the same line when one number ends with the other. */
    private const val MIN_SUFFIX_DIGITS = 7

    private val VALUE_FLAGS = setOf(
        "max", "n", "given", "family", "org", "note",
        "phone", "email", "add-phone", "remove-phone", "add-email", "remove-email",
    )
    private val OUTPUT_FLAGS = setOf("compact", "q", "quiet")
    private val ISO_DATE = Regex("""^\d{4}-\d{2}-\d{2}""")
    private val NO_YEAR_DATE = Regex("""^--\d{2}-\d{2}$""")
    private val COMBINING_MARKS = Regex("\\p{Mn}+")

    /** Scalars: null = unchanged, "" = clear. */
    data class Fields(
        val given: String? = null,
        val family: String? = null,
        val org: String? = null,
        val note: String? = null,
        val phones: List<String> = emptyList(),
        val emails: List<String> = emptyList(),
    )

    data class Removals(val phones: List<String> = emptyList(), val emails: List<String> = emptyList())

    sealed interface Request {
        data class ListAll(val max: Int) : Request
        data class Search(val query: String, val max: Int) : Request
        data class Get(val id: Long) : Request
        data class Create(val fields: Fields) : Request
        data class Update(val id: Long, val fields: Fields, val removals: Removals) : Request
        data class Delete(val id: Long) : Request
    }

    sealed interface Parse {
        data class Ok(val request: Request) : Parse
        data class Invalid(val message: String, val unknownSubcommand: Boolean = false) : Parse
    }

    /** [argv] excludes argv[0], e.g. `["search", "ana", "--max", "5"]`. */
    fun parse(argv: List<String>): Parse {
        var sub: String? = null
        val positional = mutableListOf<String>()
        val values = mutableMapOf<String, MutableList<String>>()
        var i = 0
        while (i < argv.size) {
            val a = argv[i]
            if (!a.startsWith("-") || a.length == 1) {
                if (sub == null) sub = a else positional += a
                i++
                continue
            }
            val label = "android-contacts" + (sub?.let { " $it" } ?: "")
            val name = a.trimStart('-')
            val eq = name.indexOf('=')
            val key = if (eq >= 0) name.substring(0, eq) else name
            when {
                key in OUTPUT_FLAGS && eq < 0 -> {}
                key in VALUE_FLAGS -> {
                    val value = if (eq >= 0) name.substring(eq + 1) else argv.getOrNull(++i)
                        ?: return Parse.Invalid("$label: --$key needs a value")
                    values.getOrPut(key) { mutableListOf() } += value
                }
                else -> return Parse.Invalid("$label: unknown option '$a'")
            }
            i++
        }
        val cmd = sub ?: return Parse.Invalid("android-contacts: missing subcommand", unknownSubcommand = true)

        fun last(k: String) = values[k]?.last()
        fun all(vararg ks: String) = ks.flatMap { values[it].orEmpty() }

        val maxRaw = last("max") ?: last("n")
        val max = if (maxRaw == null) null else maxRaw.toIntOrNull()?.takeIf { it > 0 }
            ?: return Parse.Invalid("android-contacts $cmd: --max must be a positive number")
        val fields = Fields(
            given = last("given"),
            family = last("family"),
            org = last("org"),
            note = last("note"),
            phones = all("phone", "add-phone"),
            emails = all("email", "add-email"),
        )
        val removals = Removals(phones = all("remove-phone"), emails = all("remove-email"))
        if ((fields.phones + fields.emails + removals.phones + removals.emails).any { it.isBlank() }) {
            return Parse.Invalid("android-contacts $cmd: phone and email values must not be empty")
        }
        val id = positional.firstOrNull()?.toLongOrNull()

        return when (cmd) {
            "list" -> Parse.Ok(Request.ListAll(max ?: DEFAULT_LIST_MAX))
            "search" -> {
                val query = positional.joinToString(" ").trim()
                if (query.isEmpty()) Parse.Invalid("android-contacts search: missing <query>")
                else Parse.Ok(Request.Search(query, max ?: DEFAULT_SEARCH_MAX))
            }
            "get" -> id?.let { Parse.Ok(Request.Get(it)) } ?: Parse.Invalid("android-contacts get: missing or invalid <id>")
            "delete" -> id?.let { Parse.Ok(Request.Delete(it)) } ?: Parse.Invalid("android-contacts delete: missing or invalid <id>")
            "create" ->
                if (listOf(fields.given, fields.family, fields.org).all { it.isNullOrBlank() }) {
                    Parse.Invalid("android-contacts create: needs --given, --family or --org")
                } else {
                    Parse.Ok(Request.Create(fields))
                }
            "update" -> when {
                id == null -> Parse.Invalid("android-contacts update: missing or invalid <id>")
                fields == Fields() && removals == Removals() -> Parse.Invalid("android-contacts update: nothing to change")
                else -> Parse.Ok(Request.Update(id, fields, removals))
            }
            else -> Parse.Invalid("android-contacts: unknown subcommand '$cmd'", unknownSubcommand = true)
        }
    }

    /** Case- and accent-insensitive substring match ("jose" finds "José"). */
    fun textMatches(query: String, text: String): Boolean = fold(text).contains(fold(query.trim()))

    private fun fold(s: String): String =
        Normalizer.normalize(s, Normalizer.Form.NFD).replace(COMBINING_MARKS, "").lowercase()

    fun digits(s: String): String = s.filter { it in '0'..'9' }

    /** Digits to match phone numbers against, or null when the query has fewer than 3. */
    fun searchDigits(query: String): String? = digits(query).takeIf { it.length >= 3 }

    /**
     * Search match on [phone] for query digits [wanted]: the phone contains them, or the query
     * is a fuller form of the phone (country code typed, local number stored, 7+ digits).
     */
    fun phoneMatches(wanted: String, phone: String): Boolean {
        val d = digits(phone)
        return d.contains(wanted) || (d.length >= MIN_SUFFIX_DIGITS && wanted.endsWith(d))
    }

    /** Same line: equal digits, or one ends with the other (7+ digits, so a country code may be missing). */
    fun samePhone(a: String, b: String): Boolean {
        val x = digits(a)
        val y = digits(b)
        if (x.isEmpty() || y.isEmpty()) return false
        if (x == y) return true
        val (short, long) = if (x.length <= y.length) x to y else y to x
        return short.length >= MIN_SUFFIX_DIGITS && long.endsWith(short)
    }

    fun sameEmail(a: String, b: String): Boolean = a.trim().equals(b.trim(), ignoreCase = true)

    /** `YYYY-MM-DD` or `--MM-DD` from a ContactsContract birthday, null when unparseable. */
    fun birthday(raw: String): String? {
        val t = raw.trim()
        if (NO_YEAR_DATE.matches(t)) return t
        return ISO_DATE.find(t)?.value
    }

    fun singleLine(s: String): String = s.lines().map { it.trim() }.filter { it.isNotEmpty() }.joinToString(", ")
}
