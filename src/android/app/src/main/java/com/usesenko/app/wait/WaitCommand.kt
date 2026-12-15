package com.usesenko.app.wait

/**
 * Pure parts of senko-wait: durations, argument parsing and validation, and the token scan used to
 * refuse check commands that need an offload permission. Mirrors iOS WaitCommand.swift.
 */
internal object WaitCommand {
    const val MIN_IN = 30L
    const val MAX_SPAN = 7L * 86_400
    const val MIN_EVERY = 5L * 60
    const val MAX_EVERY = 86_400L
    const val MAX_NOTE = 200

    private val UNIT = mapOf('s' to 1L, 'm' to 60L, 'h' to 3_600L, 'd' to 86_400L)
    private val PART = Regex("""(\d{1,9})([smhd])""")
    private val VALUE_FLAGS = setOf("note", "every", "for", "until")
    private val OUTPUT_FLAGS = setOf("compact", "q", "quiet")
    private val SEPARATORS = Regex("""[\s;|&()`$<>'"={}\\]+""")

    sealed interface Request {
        data class In(val seconds: Long, val note: String) : Request
        data class Watch(val everySec: Long, val forSec: Long, val until: String, val note: String) : Request
        data object ListAll : Request
        data class Cancel(val id: String?) : Request
    }

    sealed interface Parse {
        data class Ok(val request: Request) : Parse
        data class Invalid(val message: String, val showHelp: Boolean = false) : Parse
    }

    /** Seconds for `90m`, `1d12h`…; null when malformed, zero, or absurdly large. */
    fun parseDuration(text: String): Long? {
        val t = text.trim().lowercase()
        if (t.isEmpty()) return null
        var pos = 0
        var total = 0L
        while (pos < t.length) {
            val m = PART.matchAt(t, pos) ?: return null
            total += m.groupValues[1].toLong() * UNIT.getValue(m.groupValues[2][0])
            if (total > 100L * 365 * 86_400) return null
            pos = m.range.last + 1
        }
        return total.takeIf { it > 0 }
    }

    fun parse(argv: List<String>): Parse {
        var sub: String? = null
        val positional = mutableListOf<String>()
        val values = mutableMapOf<String, String>()
        var all = false
        var i = 0
        while (i < argv.size) {
            val a = argv[i]
            if (!a.startsWith("-") || a.length == 1) {
                if (sub == null) sub = a else positional += a
                i++
                continue
            }
            val name = a.trimStart('-')
            val eq = name.indexOf('=')
            val key = if (eq >= 0) name.substring(0, eq) else name
            when {
                key in OUTPUT_FLAGS && eq < 0 -> {}
                key == "all" && eq < 0 -> all = true
                key in VALUE_FLAGS -> {
                    val v = if (eq >= 0) name.substring(eq + 1) else argv.getOrNull(++i)
                        ?: return Parse.Invalid("senko-wait: --$key needs a value")
                    values[key] = v
                }
                else -> return Parse.Invalid("senko-wait: unknown option '$a'")
            }
            i++
        }
        fun note(): String? = values["note"]?.trim()?.takeIf { it.isNotEmpty() && it.length <= MAX_NOTE }
        val noteError = "senko-wait: --note is required (1 to $MAX_NOTE characters)"
        return when (sub) {
            "in" -> {
                val secs = positional.firstOrNull()?.let(::parseDuration)
                    ?: return Parse.Invalid("senko-wait in: give a duration such as 10m, 2h or 1d")
                if (secs < MIN_IN || secs > MAX_SPAN) return Parse.Invalid("senko-wait in: the duration must be between 30s and 7d")
                val n = note() ?: return Parse.Invalid(noteError)
                Parse.Ok(Request.In(secs, n))
            }
            "watch" -> {
                val every = values["every"]?.let(::parseDuration)
                    ?: return Parse.Invalid("senko-wait watch: --every needs a duration such as 10m")
                if (every < MIN_EVERY || every > MAX_EVERY) return Parse.Invalid("senko-wait watch: --every must be between 5m and 24h")
                val span = values["for"]?.let(::parseDuration)
                    ?: return Parse.Invalid("senko-wait watch: --for needs a duration such as 6h")
                if (span < every || span > MAX_SPAN) return Parse.Invalid("senko-wait watch: --for must be at least --every and at most 7d")
                val until = values["until"]?.trim()?.takeIf { it.isNotEmpty() }
                    ?: return Parse.Invalid("senko-wait watch: --until needs a shell command that exits 0 when done")
                val n = note() ?: return Parse.Invalid(noteError)
                Parse.Ok(Request.Watch(every, span, until, n))
            }
            "list" -> Parse.Ok(Request.ListAll)
            "cancel" -> when {
                all -> Parse.Ok(Request.Cancel(null))
                positional.isNotEmpty() -> Parse.Ok(Request.Cancel(positional.first()))
                else -> Parse.Invalid("senko-wait cancel: give a wait id or --all")
            }
            null -> Parse.Invalid("senko-wait: missing command", showHelp = true)
            else -> Parse.Invalid("senko-wait: unknown command '$sub'", showHelp = true)
        }
    }

    /** Basenames of every word in a shell command, split on whitespace and shell separators. */
    fun checkTokens(command: String): Set<String> =
        command.split(SEPARATORS).filter { it.isNotEmpty() }.map { it.substringAfterLast('/') }.filter { it.isNotEmpty() }.toSet()

    private val SEGMENTS = Regex("""[;|&()`\n]+|\$\(""")
    private val WORDS = Regex("""[\s'"{}<>\\]+""")

    /** Every command invocation in [command]: from each word on (its basename), up to the next shell separator. */
    fun invocations(command: String): List<List<String>> = command.split(SEGMENTS).flatMap { segment ->
        val words = segment.split(WORDS).filter { it.isNotEmpty() }
        words.indices.map { index -> listOf(words[index].substringAfterLast('/')) + words.drop(index + 1) }
            .filter { it.first().isNotEmpty() }
    }

    fun newId(random: java.util.Random = java.util.Random()): String =
        "w_" + (0 until 6).joinToString("") { Integer.toHexString(random.nextInt(16)) }
}
