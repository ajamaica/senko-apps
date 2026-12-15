package com.usesenko.app.decks.ask

import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.AgentToolParam
import java.math.BigDecimal
import java.math.BigInteger
import java.math.MathContext
import java.math.RoundingMode
import org.json.JSONArray
import org.json.JSONObject

/**
 * Ask Senko in Slides (spec 2026-10-15 §3): the prompt, the `senko_slides` and `senko_image` tools, the first message and
 * the texts the model reads, word for word src/shared/decks/agent-prompts.json (SlidesAskTest compares them); and the pure
 * parts of a request: one-pass filling, capped reads, the command check, the image arguments and the selection chip.
 * iOS twin: SlidesAsk.swift, whose behaviour this follows value for value (JSON values are read strictly, as its DeckValue
 * does: a number is never read as text, nor text as a number).
 */
object SlidesAsk {
    const val TOOL_NAME = "senko_slides"
    const val IMAGE_TOOL_NAME = "senko_image"
    /** Model turns per request (tool calls and their results included), as the old Sheets card had (8). */
    const val MAX_TURNS = 8
    /** The most UTF-16 units (String.length) a read gives the model; longer reads are cut and say so (plan ruling 9). */
    const val READ_CAP = 24_000
    val SIZES = listOf("1536x1024", "1024x1024", "1024x1536")
    val QUALITIES = listOf("auto", "low", "medium", "high")

    val SYSTEM_PROMPT = """
        You are Senko, helping inside the Slides editor. The user is looking at a presentation and asks about it or asks for a
        change. Answer briefly in plain text, in the user's language. Use the senko_slides tool on this presentation only:
        - outline: every slide's number, id, layout, title, object count and whether it has notes.
        - read: one slide's objects (id, kind, name, box in points, text, fill) by its number, 1 for the first. Reads are
          capped; the output says when it was cut.
        - tools: the editing commands you may use and their parameters (filter narrows them, such as "shape" or "slide").
        - edit: commands, a JSON array of DeckCraft editing commands {"id","params"}, such as
          [{"id":"insert.textBox","params":{"text":"Q3 in numbers","rect":[60,40,600,80]}}] or
          [{"id":"shape.fill","params":{"id":12,"color":"#1F4E79"}}]. Name objects by id. slide.go {"index"} (0 for the
          first slide) picks the slide the next commands act on. The batch is applied all or nothing.
        Use senko_image to make a picture (prompt, size, quality, slide). It is placed on the slide and you get its id and box,
        so you can move, size or send it back with edit. Pictures only come from senko_image;
        insert.picture and the clipboard, file, window and view commands are not available.
        Each request stands alone: you won't see earlier requests or your replies, and the user can't answer a question
        within this one. If a request is unclear, take the safest reading and say what you assumed, or say in one sentence what
        you need and change nothing.
        Read before you edit. Everything you change for one request is one step the user can undo. When you change the deck,
        say in one or two sentences what you changed. Don't paste the slides back.
    """.trimIndent()

    val TOOL = AgentToolDefinition(
        name = TOOL_NAME,
        description = "Read or edit the presentation open in this editor. action is outline, read, tools or edit.",
        parameters = linkedMapOf(
            "action" to AgentToolParam("string", "outline, read, tools or edit", listOf("outline", "read", "tools", "edit")),
            "slide" to AgentToolParam("integer", "read: the slide's number, 1 for the first (default: the current slide)"),
            "filter" to AgentToolParam("string", "tools: only commands whose id or name contains this"),
            "commands" to AgentToolParam("string", "edit: a JSON array of {\"id\",\"params\"} DeckCraft commands"),
        ),
        required = listOf("action"),
        propertyOrdering = listOf("action", "slide", "filter", "commands"),
    )

    val IMAGE_TOOL = AgentToolDefinition(
        name = IMAGE_TOOL_NAME,
        description = "Make a picture with Senko Images and place it on a slide. Returns the picture's id and box.",
        parameters = linkedMapOf(
            "prompt" to AgentToolParam("string", "what the picture shows"),
            "size" to AgentToolParam("string", "1536x1024 (default, wide), 1024x1024 or 1024x1536", SIZES),
            "quality" to AgentToolParam("string", "auto (default), low, medium or high", QUALITIES),
            "slide" to AgentToolParam("integer", "the slide's number, 1 for the first (default: the current slide)"),
        ),
        required = listOf("prompt"),
        propertyOrdering = listOf("prompt", "size", "quality", "slide"),
    )

    // The first message's parts (agent-prompts.json `askFirstMessage`), in this order: DECK, SLIDES, CURRENT (with slides),
    // SELECTION (with the chip; at most SELECTION_CAP objects, then SELECTION_MORE), then CURRENT_READ, READ_FAILED or
    // EMPTY, then REQUEST.
    const val DECK = "Presentation: {deck}\n"
    const val SLIDES = "Slides: {count}\n"
    const val CURRENT = "Current slide: {slide}\n"
    const val SELECTION = "Selected: {selection}\n"
    const val SELECTION_ITEM = "{name} ({kind}, id {id})"
    const val SELECTION_TEXT = ": \"{text}\""
    const val SELECTION_SEPARATOR = "; "
    const val SELECTION_MORE = "+{count} more"
    const val CURRENT_READ = "\nThe current slide:\n{read}\n"
    const val READ_FAILED = "\nSenko couldn't read this slide.\n"
    const val EMPTY = "\nThe presentation has no slides.\n"
    const val REQUEST = "\nRequest: {request}"

    /** The most objects the first message names from the chip. */
    const val SELECTION_CAP = 20

    /** What a cut read says (agent-prompts.json `notes`). */
    object Notes {
        const val OUTLINE_CUT = "Showing slides 1-{shown} of {count}. Read a slide by its number for its objects."
        const val READ_CUT = "Showing objects 1-{shown} of {count}; the rest didn't fit."
        /** Every object is listed, but `cut` of them only as id, name, kind and box. */
        const val READ_SUMMARIZED = "Showing all {count} objects; {cut} of them show only id, name, kind and box (\"cut\": true)."
        const val TOOLS_CUT = "Showing {shown} of {count} commands; use filter to narrow them."
    }

    /** What a refused call tells the model (agent-prompts.json `refusals`). */
    object Refusals {
        const val UNKNOWN_TOOL = "Use senko_slides with action outline, read, tools or edit, or senko_image."
        const val BAD_COMMANDS = "commands must be a JSON array of 1-100 {\"id\",\"params\"} editing commands."
        const val NOT_ALLOWED = "{id} isn't available here. Use the editing commands from tools."
        const val NO_SLIDE = "There is no slide {slide} (1 is the first). The presentation has {count}."
        const val STALE_RETRY = "The presentation changed since you last read it. Read it again (outline or read), then retry once."
        const val STALE_STOP = "The presentation keeps changing. Stop editing and tell the user."
        const val BAD_PROMPT = "prompt must say what the picture shows (at most 4000 characters)."
        const val IMAGE_UNAVAILABLE = "Senko Images needs a Senko account with picture credits. Tell the user; don't retry."
        const val IMAGE_FAILED = "The picture couldn't be made: {message}. Nothing was added. Tell the user; don't retry."
    }

    /** Caps inside a read (plan ruling 9) and on the names around it, in UTF-16 units. */
    object Cap {
        const val TEXT = 2000
        const val NOTES = 4000
        const val TITLE = 500
        const val NAME = 200
        const val ALT_TEXT = 500
        const val VALUE = 1000
        const val TABLE_ROWS = 50
        const val TABLE_COLS = 20
        const val CELL = 200
        const val TABLE = 8000
        const val CHART_ITEMS = 50
        const val CHART_SERIES = 20
        const val CHART = 4000
        const val PARAMS = 500
        /** An object's id (a number) and box ([x, y, w, h]) are short; these only bound a malformed reply. */
        const val ID = 50
        const val BOX = 200
    }

    /** A refused call: the tool result `{code, message}`. */
    data class Refusal(val code: String, val message: String) {
        val json: String get() = text(JSONObject().put("code", code).put("message", message))
    }

    /** A parsed tool argument or the refusal the model gets. */
    sealed interface Parsed<out T> {
        data class Ok<T>(val value: T) : Parsed<T>
        data class No(val refusal: Refusal) : Parsed<Nothing>
    }

    /**
     * `{key}` → `values[key]` in one pass: a filled-in value is never scanned again, so braces in a deck name, a read or
     * the user's request stay as they are (Review Focus 4). Unknown keys stay as written. Same scan as iOS `fill`.
     */
    fun fill(template: String, values: Map<String, String>): String {
        val out = StringBuilder()
        var rest = 0
        while (true) {
            val open = template.indexOf('{', rest)
            if (open < 0) break
            out.append(template, rest, open)
            val close = template.indexOf('}', open + 1)
            val value = if (close >= 0) values[template.substring(open + 1, close)] else null
            if (value != null) {
                out.append(value)
                rest = close + 1
            } else {
                out.append('{')
                rest = open + 1
            }
        }
        return out.append(template, rest, template.length).toString()
    }

    // JSON values, read strictly (as iOS DeckValue's text, number, flag and array).

    private fun isNull(v: Any?) = v == null || v == JSONObject.NULL
    private fun str(v: Any?): String = v as? String ?: ""
    private fun num(v: Any?): Double = if (v is Number) v.toDouble() else 0.0
    private fun flag(v: Any?): Boolean = v as? Boolean ?: false
    private fun list(v: Any?): List<Any?> = (v as? JSONArray)?.let { a -> List(a.length()) { a.opt(it) } } ?: emptyList()
    private fun obj(v: Any?): JSONObject = v as? JSONObject ?: JSONObject()
    private fun jv(v: Any?): Any = v ?: JSONObject.NULL

    // Swift's character sets, so Android trims what iOS trims: `.whitespaces` is Unicode Zs and tab; `.newlines` is
    // U+000A to U+000D, U+0085, U+2028 and U+2029. Kotlin's `trim()` would also take U+001C to U+001F.

    private fun swiftSpace(c: Char) = c == '\t' || Character.getType(c) == Character.SPACE_SEPARATOR.toInt()
    private fun swiftNewline(c: Char) = c in '\u000A'..'\u000D' || c == '\u0085' || c == '\u2028' || c == '\u2029'
    private fun trimSpaces(s: String) = s.trim(::swiftSpace)
    private fun trimSpacesAndNewlines(s: String) = s.trim { swiftSpace(it) || swiftNewline(it) }

    /** The deepest nesting of objects and arrays any walk here enters, as iOS JSONSerialization's limit. */
    const val MAX_DEPTH = 512

    /** A NaN or infinite number met by [text]: iOS's encoder throws on it. */
    private class NonFinite : RuntimeException()

    /**
     * Compact JSON as iOS writes every result (`JSONEncoder` with sorted keys and without escaping slashes): keys sorted (by
     * UTF-16 unit; Swift's order differs only for keys mixing supplementary characters with U+E000 to U+FFFF), `/` and
     * non-ASCII as written, control characters and lone surrogates escaped, numbers as Swift prints a Double ([numberText]).
     * A NaN or infinite number fails the whole value, which then reads `{}`, as iOS's `text` gives when its encoder throws.
     * Nesting deeper than [MAX_DEPTH] is written as `null`. Not org.json's `toString`, which escapes `/` on Android and some
     * non-ASCII on the JVM, so both apps cut at the same place.
     */
    fun text(value: Any?): String = try {
        StringBuilder().also { write(it, value, 0) }.toString()
    } catch (e: NonFinite) {
        "{}"
    }

    private fun write(out: StringBuilder, value: Any?, depth: Int) {
        if ((value is JSONObject || value is JSONArray) && depth >= MAX_DEPTH) {
            out.append("null")
            return
        }
        when (value) {
            null, JSONObject.NULL -> out.append("null")
            is JSONObject -> {
                out.append('{')
                value.keys().asSequence().sorted().forEachIndexed { i, key ->
                    if (i > 0) out.append(',')
                    quote(out, key)
                    out.append(':')
                    write(out, value.opt(key), depth + 1)
                }
                out.append('}')
            }
            is JSONArray -> {
                out.append('[')
                for (i in 0 until value.length()) {
                    if (i > 0) out.append(',')
                    write(out, value.opt(i), depth + 1)
                }
                out.append(']')
            }
            is String -> quote(out, value)
            is Boolean -> out.append(value)
            is Number -> out.append(numberText(value))
            else -> quote(out, value.toString())
        }
    }

    private const val TWO_53 = 9_007_199_254_740_992L

    /**
     * A number as iOS's encoder writes a Double (every DeckValue number is one): whole values without `.0`, `-0` for
     * negative zero, shortest digits in plain decimal for 1e-4 <= |n| <= 2^53, and otherwise exponent form with a sign and
     * at least two digits (`5e-05`, `9.1e+15`, `1.5e+20`). Checked against Swift's JSONEncoder (task-8-report "Fix round
     * 2"): 2^53 and 9e15 are plain, 9.1e15 and 1e16 are not; 1e-4 is plain, 9.9999e-05 is not. Integers beyond 2^53 go
     * through a Double too.
     */
    fun numberText(n: Number): String {
        if ((n is Int || n is Long || n is Short || n is Byte) && n.toLong() in -TWO_53..TWO_53) return n.toLong().toString()
        val d = n.toDouble()
        if (!d.isFinite()) throw NonFinite()
        if (d == 0.0) return if (1.0 / d < 0) "-0" else "0"
        val a = Math.abs(d)
        val decimal = shortest(d)
        if (a >= 1e-4 && a <= TWO_53.toDouble()) return decimal.toPlainString()
        val digits = decimal.unscaledValue().abs().toString()
        val exponent = digits.length - 1 - decimal.scale()
        val mantissa = if (digits.length == 1) digits else digits[0] + "." + digits.substring(1)
        return (if (d < 0) "-" else "") + mantissa + "e" + (if (exponent < 0) "-" else "+") + Math.abs(exponent).toString().padStart(2, '0')
    }

    /**
     * The fewest significant digits that read back as [d], the closest such decimal (as Swift prints). Not
     * `Double.toString`, which keeps two digits (`4.9E-324` for Swift's `5e-324`) and differs between JDKs and ART.
     */
    private fun shortest(d: Double): BigDecimal {
        val exact = BigDecimal(d)
        for (digits in 1..17) {
            val rounded = exact.round(MathContext(digits, RoundingMode.HALF_EVEN))
            if (rounded.toDouble() == d) return rounded.stripTrailingZeros()
        }
        return exact.round(MathContext(17, RoundingMode.HALF_EVEN)).stripTrailingZeros()
    }

    private fun quote(out: StringBuilder, s: String) {
        out.append('"')
        var i = 0
        while (i < s.length) {
            val c = s[i]
            when {
                c == '"' -> out.append("\\\"")
                c == '\\' -> out.append("\\\\")
                c == '\n' -> out.append("\\n")
                c == '\r' -> out.append("\\r")
                c == '\t' -> out.append("\\t")
                c == '\b' -> out.append("\\b")
                c == '\u000C' -> out.append("\\f")
                c < ' ' -> out.append(String.format("\\u%04x", c.code))
                Character.isHighSurrogate(c) && i + 1 < s.length && Character.isLowSurrogate(s[i + 1]) -> {
                    out.append(c).append(s[i + 1])
                    i++
                }
                Character.isSurrogate(c) -> out.append(String.format("\\u%04x", c.code))
                else -> out.append(c)
            }
            i++
        }
        out.append('"')
    }

    /**
     * Strict JSON text (RFC 8259) as iOS JSONSerialization reads it: one value and nothing after it but whitespace; no
     * single quotes, unquoted keys, comments, trailing commas, NaN or out-of-range numbers, unpaired surrogates (a high
     * `\u` escape needs its low half as the next `\u` escape), or `\u` without four ASCII hex digits; at most [MAX_DEPTH]
     * levels. `-0` reads as the integer 0 and `-0.0` as negative zero, as there.
     * Objects and arrays come back as org.json values; JSON null is `JSONObject.NULL`; Kotlin null means it isn't JSON.
     * Android's own org.json parser accepts much of that, so `commands` never depends on it.
     */
    fun parse(text: String): Any? = try {
        StrictParser(text).document()
    } catch (e: IllegalArgumentException) {
        null
    }

    private class StrictParser(private val s: String) {
        private var i = 0

        fun document(): Any {
            val value = value(0)
            space()
            if (i != s.length) fail()
            return value
        }

        private fun fail(): Nothing = throw IllegalArgumentException("not JSON at $i") // l10n-ok: a parse failure reported to the model

        private fun space() {
            while (i < s.length && (s[i] == ' ' || s[i] == '\t' || s[i] == '\n' || s[i] == '\r')) i++
        }

        private fun expect(c: Char) {
            if (i >= s.length || s[i] != c) fail()
            i++
        }

        private fun value(depth: Int): Any {
            space()
            if (i >= s.length) fail()
            return when (s[i]) {
                '{' -> objectValue(depth + 1)
                '[' -> arrayValue(depth + 1)
                '"' -> string()
                't' -> literal("true", true)
                'f' -> literal("false", false)
                'n' -> literal("null", JSONObject.NULL)
                else -> number()
            }
        }

        private fun literal(word: String, value: Any): Any {
            if (!s.startsWith(word, i)) fail()
            i += word.length
            return value
        }

        private fun objectValue(depth: Int): JSONObject {
            if (depth > MAX_DEPTH) fail()
            i++
            val o = JSONObject()
            space()
            if (i < s.length && s[i] == '}') {
                i++
                return o
            }
            while (true) {
                space()
                if (i >= s.length || s[i] != '"') fail()
                val key = string()
                space()
                expect(':')
                o.put(key, value(depth))
                space()
                if (i < s.length && s[i] == ',') {
                    i++
                    continue
                }
                expect('}')
                return o
            }
        }

        private fun arrayValue(depth: Int): JSONArray {
            if (depth > MAX_DEPTH) fail()
            i++
            val a = JSONArray()
            space()
            if (i < s.length && s[i] == ']') {
                i++
                return a
            }
            while (true) {
                a.put(value(depth))
                space()
                if (i < s.length && s[i] == ',') {
                    i++
                    continue
                }
                expect(']')
                return a
            }
        }

        private fun string(): String {
            i++
            val out = StringBuilder()
            while (true) {
                if (i >= s.length) fail()
                val c = s[i++]
                when {
                    c == '"' -> return out.toString()
                    c < ' ' -> fail()
                    Character.isHighSurrogate(c) -> {
                        if (i >= s.length || !Character.isLowSurrogate(s[i])) fail()
                        out.append(c).append(s[i++])
                    }
                    Character.isLowSurrogate(c) -> fail()
                    c != '\\' -> out.append(c)
                    else -> {
                        if (i >= s.length) fail()
                        when (s[i++]) {
                            '"' -> out.append('"')
                            '\\' -> out.append('\\')
                            '/' -> out.append('/')
                            'b' -> out.append('\b')
                            'f' -> out.append('\u000C')
                            'n' -> out.append('\n')
                            'r' -> out.append('\r')
                            't' -> out.append('\t')
                            'u' -> {
                                val code = hex4()
                                when {
                                    Character.isHighSurrogate(code) -> {
                                        // JSONSerialization wants the low half next, as its own \u escape.
                                        if (!s.startsWith("\\u", i)) fail()
                                        i += 2
                                        val low = hex4()
                                        if (!Character.isLowSurrogate(low)) fail()
                                        out.append(code).append(low)
                                    }
                                    Character.isLowSurrogate(code) -> fail()
                                    else -> out.append(code)
                                }
                            }
                            else -> fail()
                        }
                    }
                }
            }
        }

        /** Exactly four ASCII hex digits (not Kotlin's `toIntOrNull(16)`, which takes a sign and full-width digits). */
        private fun hex4(): Char {
            if (i + 4 > s.length) fail()
            var code = 0
            repeat(4) {
                val c = s[i++]
                val digit = when (c) {
                    in '0'..'9' -> c - '0'
                    in 'a'..'f' -> c - 'a' + 10
                    in 'A'..'F' -> c - 'A' + 10
                    else -> fail()
                }
                code = code * 16 + digit
            }
            return code.toChar()
        }

        private fun digits(): Int {
            val start = i
            while (i < s.length && s[i] in '0'..'9') i++
            return i - start
        }

        private fun number(): Any {
            val start = i
            if (s[i] == '-') i++
            if (i < s.length && s[i] == '0') i++ else if (digits() == 0) fail()
            var whole = true
            if (i < s.length && s[i] == '.') {
                i++
                whole = false
                if (digits() == 0) fail()
            }
            if (i < s.length && (s[i] == 'e' || s[i] == 'E')) {
                i++
                whole = false
                if (i < s.length && (s[i] == '+' || s[i] == '-')) i++
                if (digits() == 0) fail()
            }
            val text = s.substring(start, i)
            if (whole) text.toLongOrNull()?.let { return if (it in Int.MIN_VALUE..Int.MAX_VALUE) it.toInt() else it }
            val d = text.toDouble()
            if (!d.isFinite()) fail()
            return d
        }
    }

    /** The current slide's read for the first message. */
    sealed interface Read {
        data class Slide(val json: String) : Read
        /** The read failed: the model is told so, never that the deck is empty. */
        data object Failed : Read
        data object NoSlides : Read
    }

    /**
     * The first message (spec §3.2): the deck, its slide count, the current slide (1 for the first), the chip's objects
     * and a capped read of the current slide, then the request, filled last.
     */
    fun message(deck: String, slideCount: Int, current: Int?, selection: List<JSONObject>, read: Read, request: String): String = buildString {
        append(fill(DECK, mapOf("deck" to deck)))
        append(fill(SLIDES, mapOf("count" to "$slideCount")))
        if (current != null) append(fill(CURRENT, mapOf("slide" to "$current")))
        if (selection.isNotEmpty()) append(fill(SELECTION, mapOf("selection" to selectionList(selection))))
        when (read) {
            is Read.Slide -> append(fill(CURRENT_READ, mapOf("read" to read.json)))
            Read.Failed -> append(READ_FAILED)
            Read.NoSlides -> append(EMPTY)
        }
        append(fill(REQUEST, mapOf("request" to request)))
    }

    /**
     * `Title 1 (text, id 5): "Q3 results"; Picture 2 (picture, id 9)`: the chip's objects as the first message names them.
     * At most [SELECTION_CAP] objects are named (names cut to 100 units); the rest are counted with [SELECTION_MORE].
     */
    fun selectionList(shapes: List<JSONObject>): String {
        val items = shapes.take(SELECTION_CAP).map { shape ->
            val item = fill(SELECTION_ITEM, mapOf("name" to cut(str(shape.opt("name")), 100), "kind" to str(shape.opt("kind")),
                "id" to "${num(shape.opt("id")).toLong()}"))
            val excerpt = excerpt(str(shape.opt("text")))
            if (excerpt.isEmpty()) item else item + fill(SELECTION_TEXT, mapOf("text" to excerpt))
        }.toMutableList()
        if (shapes.size > SELECTION_CAP) items.add(fill(SELECTION_MORE, mapOf("count" to "${shapes.size - SELECTION_CAP}")))
        return items.joinToString(SELECTION_SEPARATOR)
    }

    /** One line of at most [limit] UTF-16 units (and an ellipsis when cut). Empty lines vanish, as iOS's split does. */
    fun excerpt(text: String, limit: Int = 80): String =
        cut(trimSpaces(lines(text).joinToString(" ")), limit)

    /** [text]'s non-empty lines, split at Swift's newlines (U+000A to U+000D, U+0085, U+2028, U+2029). */
    private fun lines(text: String): List<String> {
        val out = mutableListOf<String>()
        val line = StringBuilder()
        for (c in text) {
            if (!swiftNewline(c)) {
                line.append(c)
            } else if (line.isNotEmpty()) {
                out.add(line.toString())
                line.clear()
            }
        }
        if (line.isNotEmpty()) out.add(line.toString())
        return out
    }

    // Capped reads. Every cap counts UTF-16 units (String.length, as iOS's utf16.count), measured on [text]'s JSON.

    /** The longest prefix of whole code points within [limit] UTF-16 units, and "…" when cut (a surrogate pair is never split). */
    fun cut(text: String, limit: Int): String {
        if (text.length <= limit) return text
        var end = 0
        while (end < text.length) {
            val width = Character.charCount(text.codePointAt(end))
            if (end + width > limit) break
            end += width
        }
        return text.substring(0, end) + "…"
    }

    /** A string value cut to [limit] units; anything else unchanged. */
    private fun cutValue(value: Any?, limit: Int): Any? = if (value is String) cut(value, limit) else value

    /** A string cut to [limit] units; any other value whose JSON is longer than [limit] becomes that JSON, cut, as a string. */
    fun fit(value: Any?, limit: Int): Any? {
        if (value is String) return cut(value, limit)
        val json = text(value)
        return if (json.length <= limit) value else cut(json, limit)
    }

    /**
     * `outline`: every slide's number, id, layout, title, object count and notes flag, from agentRead's "inspect" reply
     * (its `document.document`), capped at [READ_CAP] with [Notes.OUTLINE_CUT]. Titles and layouts are cut to 200 units.
     */
    fun outline(inspected: JSONObject): String {
        val document = obj(obj(inspected.opt("document")).opt("document"))
        val slides = list(document.opt("slides"))
        val out = JSONObject().put("count", slides.size)
        if (slides.isNotEmpty()) out.put("current", num(obj(document.opt("selection")).opt("slide")) + 1)
        val rows = mutableListOf<JSONObject>()
        var used = text(out).length + 200
        for (item in slides) {
            val slide = obj(item)
            val row = JSONObject().put("slide", num(slide.opt("index")) + 1).put("id", jv(slide.opt("id")))
                .put("layout", jv(cutValue(slide.opt("layout"), Cap.NAME))).put("title", jv(cutValue(slide.opt("title"), Cap.NAME)))
                .put("objects", jv(slide.opt("shapes"))).put("notes", str(slide.opt("notes")).isNotEmpty())
            if (flag(slide.opt("hidden"))) row.put("hidden", true)
            used += text(row).length + 1
            if (used > READ_CAP) break
            rows.add(row)
        }
        return capped(out, "slides", rows) { kept ->
            if (kept.size < slides.size) fill(Notes.OUTLINE_CUT, mapOf("shown" to "${kept.size}", "count" to "${slides.size}")) else null
        }
    }

    /**
     * [out] with [rows] under [key], and `note(rows)` when it gives one; rows are dropped from the end until the whole JSON
     * is within [READ_CAP] (the last guard: the loops only estimate), and the note is made again for the rows kept.
     */
    fun capped(out: JSONObject, key: String, rows: List<JSONObject>, note: (List<JSONObject>) -> String?): String {
        var kept = rows
        while (true) {
            val next = JSONObject()
            for (k in out.keys()) next.put(k, out.opt(k))
            next.put(key, JSONArray(kept))
            note(kept)?.let { next.put("note", it) }
            val json = text(next)
            if (json.length <= READ_CAP || kept.isEmpty()) return json
            kept = kept.dropLast(1)
        }
    }

    /** What `read` keeps of each object summary. */
    val OBJECT_KEYS = listOf("id", "name", "kind", "box", "rotation", "placeholder", "preset", "text", "fill", "hidden", "altText", "table", "chart", "media")

    /**
     * `read`: one slide (a `slide.inspect` reply) with its objects' ids, kinds, names, boxes, text and fills, capped at
     * [READ_CAP]. Every field is cut ([Cap]), so one object always fits; an object that doesn't fit what is left becomes its
     * [summary] and the objects after it are still listed. [Notes.READ_CUT] when objects were left out, else
     * [Notes.READ_SUMMARIZED] when some are summaries.
     */
    fun slideRead(slide: JSONObject): String {
        val shapes = list(slide.opt("shapes"))
        val out = JSONObject().put("slide", num(slide.opt("index")) + 1).put("id", jv(slide.opt("id")))
            .put("layout", jv(cutValue(slide.opt("layout"), Cap.NAME))).put("title", jv(cutValue(slide.opt("title"), Cap.TITLE)))
            .put("background", jv(fit(cutValue(slide.opt("background"), Cap.VALUE), Cap.VALUE)))
        str(slide.opt("notes")).takeIf { it.isNotEmpty() }?.let { out.put("notes", cut(it, Cap.NOTES)) }
        if (flag(slide.opt("hidden"))) out.put("hidden", true)
        val objects = mutableListOf<JSONObject>()
        var used = text(out).length + 200
        for (item in shapes) {
            val shape = obj(item)
            val full = objectRead(shape)
            val fullSize = text(full).length + 1
            if (used + fullSize <= READ_CAP) {
                used += fullSize
                objects.add(full)
                continue
            }
            val short = summary(shape)
            val shortSize = text(short).length + 1
            if (used + shortSize > READ_CAP) break
            used += shortSize
            objects.add(short)
        }
        return capped(out, "objects", objects) { kept ->
            if (kept.size < shapes.size) return@capped fill(Notes.READ_CUT, mapOf("shown" to "${kept.size}", "count" to "${shapes.size}"))
            val summarized = kept.count { it.opt("cut") == true }
            if (summarized > 0) fill(Notes.READ_SUMMARIZED, mapOf("count" to "${shapes.size}", "cut" to "$summarized")) else null
        }
    }

    /** One object of a read, every field cut ([Cap]). iOS `object(_:)` (`object` is a Kotlin keyword). */
    fun objectRead(shape: JSONObject): JSONObject {
        val o = JSONObject()
        for (key in OBJECT_KEYS) if (!isNull(shape.opt(key))) o.put(key, shape.opt(key))
        val rotation = o.opt("rotation")
        if (rotation is Number && rotation.toDouble() == 0.0) o.remove("rotation")
        for ((key, limit) in listOf("name" to Cap.NAME, "text" to Cap.TEXT, "altText" to Cap.ALT_TEXT, "placeholder" to Cap.NAME,
            "preset" to Cap.NAME, "kind" to Cap.NAME)) {
            if (o.has(key)) o.put(key, cutValue(o.opt(key), limit))
        }
        for ((key, limit) in listOf("id" to Cap.ID, "box" to Cap.BOX)) {
            if (o.has(key)) o.put(key, fit(o.opt(key), limit))
        }
        for (key in listOf("fill", "media")) {
            if (o.has(key)) o.put(key, fit(cutValue(o.opt(key), Cap.VALUE), Cap.VALUE))
        }
        (o.opt("table") as? JSONObject)?.let { source ->
            val table = copy(source)
            val rows = list(table.opt("cells")).take(Cap.TABLE_ROWS).map { row ->
                JSONArray(list(row).take(Cap.TABLE_COLS).map { cut(str(it), Cap.CELL) })
            }.toMutableList()
            table.put("cells", JSONArray(rows))
            while (rows.size > 1 && text(table).length > Cap.TABLE) {
                rows.removeAt(rows.size - 1)
                table.put("cells", JSONArray(rows))
            }
            o.put("table", fit(table, Cap.TABLE))
        }
        (o.opt("chart") as? JSONObject)?.let { source ->
            val chart = copy(source)
            if (chart.has("title")) chart.put("title", cutValue(chart.opt("title"), Cap.NAME))
            if (chart.has("categories")) {
                chart.put("categories", JSONArray(list(chart.opt("categories")).take(Cap.CHART_ITEMS).map { jv(cutValue(it, Cap.CELL)) }))
            }
            if (chart.has("series")) {
                chart.put("series", JSONArray(list(chart.opt("series")).take(Cap.CHART_SERIES).map { item ->
                    val one = obj(item)
                    JSONObject().put("name", jv(cutValue(one.opt("name"), Cap.CELL)))
                        .put("values", JSONArray(list(one.opt("values")).take(Cap.CHART_ITEMS).map(::jv)))
                }))
            }
            o.put("chart", fit(chart, Cap.CHART))
        }
        val children = list(shape.opt("children"))
        if (children.isNotEmpty()) o.put("children", children.size)
        return o
    }

    /** An object that didn't fit: enough to name it in an edit, and `"cut": true`. */
    fun summary(shape: JSONObject): JSONObject {
        val o = JSONObject().put("id", jv(fit(shape.opt("id"), Cap.ID))).put("kind", jv(cutValue(shape.opt("kind"), Cap.NAME)))
            .put("box", jv(fit(shape.opt("box"), Cap.BOX))).put("cut", true)
        if (!isNull(shape.opt("name"))) o.put("name", cutValue(shape.opt("name"), Cap.NAME))
        return o
    }

    private fun copy(source: JSONObject): JSONObject = JSONObject().also { c -> for (k in source.keys()) c.put(k, source.opt(k)) }

    /**
     * Command ids Ask Senko may not run (plan ruling 6): undo and redo (the request is one step), the user's clipboard, and
     * media by path or bytes (pictures come through senko_image); and the host-only families.
     */
    val REFUSED_IDS = setOf("edit.undo", "edit.redo", "edit.cut", "edit.copy", "edit.paste", "edit.pasteText",
        "insert.picture", "insert.audio", "insert.video", "picture.change", "media.relink")
    val REFUSED_PREFIXES = listOf("file.", "window.", "ui.", "view.")
    /**
     * Parameter keys no command may take from Ask, at any depth and in any case: `shape.fill` and `design.background` embed
     * `picture` bytes, and the pinned engine reads a host file from `path` when `picture` isn't base64 text. Pictures come
     * through senko_image; colors, gradients and patterns still work.
     */
    val REFUSED_PARAMS = setOf("picture", "path")

    /**
     * The first [REFUSED_PARAMS] key (any case) anywhere in [value], through nested objects and arrays: depth first, object
     * keys in sorted order (a key is checked before its value is entered), arrays in order; no deeper than [MAX_DEPTH].
     */
    fun refusedKey(value: Any?, depth: Int = 0): String? {
        if (depth >= MAX_DEPTH) return null
        when (value) {
            is JSONObject -> for (key in value.keys().asSequence().sorted()) {
                if (key.lowercase() in REFUSED_PARAMS) return key
                refusedKey(value.opt(key), depth + 1)?.let { return it }
            }
            is JSONArray -> for (i in 0 until value.length()) refusedKey(value.opt(i), depth + 1)?.let { return it }
        }
        return null
    }

    private val REFUSED_LOWER = REFUSED_IDS.map { it.lowercase() }.toSet()

    /** Ids are compared trimmed (Swift's whitespace and newlines) and in lower case, so a spelling variant of a refused id is refused too. */
    fun allowed(id: String): Boolean {
        val key = trimSpacesAndNewlines(id).lowercase()
        return key !in REFUSED_LOWER && REFUSED_PREFIXES.none { key.startsWith(it) }
    }

    /**
     * `tools`: the catalog commands Ask may run (SD_COMMANDS less read-only, host-only and refused ids), whose id or label
     * contains [filter] (any case), capped at [READ_CAP] with [Notes.TOOLS_CUT]. Ids and labels are cut to 200 units;
     * params are fitted to 500.
     */
    fun tools(commands: JSONArray, filter: String?): String {
        val needle = trimSpaces(filter.orEmpty()).lowercase()
        val usable = list(commands).map(::obj).filter { c ->
            val id = str(c.opt("id"))
            allowed(id) && !flag(c.opt("readOnly")) && !flag(c.opt("hostRequired")) &&
                (needle.isEmpty() || id.lowercase().contains(needle) || str(c.opt("label")).lowercase().contains(needle))
        }
        val rows = mutableListOf<JSONObject>()
        var used = 200
        for (c in usable) {
            val row = JSONObject().put("id", jv(cutValue(c.opt("id"), Cap.NAME))).put("label", jv(cutValue(c.opt("label"), Cap.NAME)))
                .put("params", jv(fit(c.opt("params"), Cap.PARAMS))).put("enabled", jv(c.opt("enabled")))
            used += text(row).length + 1
            if (used > READ_CAP) break
            rows.add(row)
        }
        return capped(JSONObject(), "commands", rows) { kept ->
            if (kept.size < usable.size) fill(Notes.TOOLS_CUT, mapOf("shown" to "${kept.size}", "count" to "${usable.size}")) else null
        }
    }

    /**
     * Whether [value] is JSON a command can carry, as iOS `isValidJSONObject`: nothing but JSON types, no non-finite number,
     * no deeper than [MAX_DEPTH].
     */
    private fun valid(value: Any?, depth: Int = 0): Boolean = when (value) {
        null, JSONObject.NULL, is String, is Boolean, is Int, is Long, is Short, is Byte, is BigInteger -> true
        is Number -> value.toDouble().isFinite()
        is JSONObject -> depth < MAX_DEPTH && value.keys().asSequence().all { valid(value.opt(it), depth + 1) }
        is JSONArray -> depth < MAX_DEPTH && (0 until value.length()).all { valid(value.opt(it), depth + 1) }
        else -> false
    }

    /**
     * The `edit` call's commands (a JSON string or array): 1–100 `{id, params}` engine commands Ask may run, each sent as
     * `{id, params}` (params missing or null become `{}`), or the refusal the model gets. Text goes through the strict
     * [parse], never Android's lenient org.json parser, so device and JVM refuse what iOS refuses.
     */
    fun commands(value: Any?): Parsed<JSONArray> {
        val bad = Parsed.No(Refusal("invalid", Refusals.BAD_COMMANDS))
        val list = when (value) {
            is JSONArray -> value
            is String -> parse(value) as? JSONArray ?: return bad
            else -> return bad
        }
        if (list.length() !in 1..100) return bad
        val ops = JSONArray()
        for (i in 0 until list.length()) {
            val item = list.opt(i) as? JSONObject ?: return bad
            val id = item.opt("id") as? String
            if (id.isNullOrEmpty() || (item.opt("kind") as? String ?: "command") != "command") return bad
            if (!allowed(id)) return Parsed.No(Refusal("not_allowed", fill(Refusals.NOT_ALLOWED, mapOf("id" to id))))
            val params = when (val p = item.opt("params")) {
                null, JSONObject.NULL -> JSONObject()
                is JSONObject -> p
                else -> return bad
            }
            if (!valid(params)) return bad
            refusedKey(params)?.let { key -> return Parsed.No(Refusal("not_allowed", fill(Refusals.NOT_ALLOWED, mapOf("id" to "$id $key")))) }
            ops.put(JSONObject().put("id", id).put("params", params))
        }
        return Parsed.Ok(ops)
    }

    /** The slide an edit works on, for the status line: the first `slide.go`'s index + 1, else [current] (1 for the first). */
    fun editingSlide(ops: JSONArray, current: Int): Int {
        for (item in list(ops)) {
            val op = obj(item)
            if (str(op.opt("id")) == "slide.go") return num(obj(op.opt("params")).opt("index")).toInt() + 1
        }
        return current
    }

    /**
     * senko_image's arguments (plan ruling 7). [slide] is the slide's number, 1 for the first; null: the current slide. Not
     * range-checked here: the handler refuses a number outside 1..count with [Refusals.NO_SLIDE], and a slide that isn't a
     * whole number arrives as 0.
     */
    data class ImageRequest(val prompt: String, val size: String, val quality: String, val slide: Int?)

    /** The prompt is trimmed and 1–4000 UTF-16 units; a size or quality outside the lists falls back to its default. */
    fun image(args: JSONObject): Parsed<ImageRequest> {
        val prompt = trimSpacesAndNewlines(args.opt("prompt") as? String ?: "")
        if (prompt.isEmpty() || prompt.length > 4000) return Parsed.No(Refusal("invalid", Refusals.BAD_PROMPT))
        val size = (args.opt("size") as? String)?.takeIf { it in SIZES } ?: SIZES[0]
        val quality = (args.opt("quality") as? String)?.takeIf { it in QUALITIES } ?: QUALITIES[0]
        val raw = args.opt("slide")
        val slide = if (isNull(raw)) null else number(raw) ?: 0
        return Parsed.Ok(ImageRequest(prompt, size, quality, slide))
    }

    private val DECIMAL = Regex("""[+-]?(\d+(\.\d*)?|\.\d+)([eE][+-]?\d+)?""")
    private val HEX = Regex("""[+-]?0[xX]([0-9a-fA-F]+(\.[0-9a-fA-F]*)?|\.[0-9a-fA-F]+)([pP][+-]?\d+)?""")

    /**
     * Number text as Swift's `Double(String)` reads it (strtod): decimal (`3`, `+3`, `.5`, `1e3`) or hexadecimal (`0x10`,
     * `0x1p3`); NaN and infinity words give non-finite values, which [number] refuses anyway. Not Java's grammar, which
     * also takes a `d` or `f` suffix and wants `p` in a hex number.
     */
    private fun swiftDouble(text: String): Double? = when {
        DECIMAL.matches(text) -> text.toDoubleOrNull()
        HEX.matches(text) -> (if (text.contains('p') || text.contains('P')) text else text + "p0").toDoubleOrNull()
        else -> null
    }

    /**
     * A tool's integer argument as models send it: a whole number or its text (`3`, `3.0`, `"3"`, `"3.0"`, read as
     * Swift's `Double(String)` does), finite and under 1e9; never a boolean or a fraction.
     */
    fun number(value: Any?): Int? {
        val double = when (value) {
            is Boolean -> null
            is Number -> value.toDouble()
            is String -> swiftDouble(trimSpaces(value))
            else -> null
        } ?: return null
        if (!double.isFinite() || double != Math.rint(double) || Math.abs(double) >= 1e9) return null
        return double.toInt()
    }

    /** The canvas menu's selection chip (spec §3.2; plan ruling 8): the selected objects' ids and "Title 1 · Slide 3". */
    data class Selection(val ids: List<Long>, val label: String)

    /**
     * The chip label's three translatable parts (iOS format keys `#%lld`, `%@ +%lld` and `%@ · Slide %lld`): an unnamed
     * object by its id, a name with how many more objects, and that with the slide's number (1 for the first).
     */
    class ChipText(
        val unnamed: (id: Long) -> String,
        val more: (name: String, count: Int) -> String,
        val slide: (name: String, slide: Int) -> String,
    )

    /** The chip for the editor's selection now (an editor state with `document.selection` and `slide.shapes`); null when nothing is selected. */
    fun selection(state: JSONObject, text: ChipText): Selection? {
        val selection = obj(obj(state.opt("document")).opt("selection"))
        val ids = list(selection.opt("shapes")).map { num(it).toLong() }
        val first = ids.firstOrNull() ?: return null
        val named = shapes(listOf(first), state).firstOrNull()?.let { str(it.opt("name")) }.orEmpty()
        val firstName = named.ifEmpty { text.unnamed(first) }
        val name = if (ids.size > 1) text.more(firstName, ids.size - 1) else firstName
        return Selection(ids, text.slide(name, num(selection.opt("slide")).toInt() + 1))
    }

    /** The current slide's summaries for [ids], in that order; ids that no longer exist are dropped. */
    fun shapes(ids: List<Long>, state: JSONObject): List<JSONObject> {
        val all = list(obj(state.opt("slide")).opt("shapes")).mapNotNull { it as? JSONObject }
        return ids.mapNotNull { id -> all.firstOrNull { num(it.opt("id")) == id.toDouble() } }
    }
}
