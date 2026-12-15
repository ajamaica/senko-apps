package com.usesenko.app.code.core

import com.usesenko.app.code.senko.cards.CodeVisibleText
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put

// The engine's answers for a running language server's completion, signature help, hover and diagnostics (senko_code.h,
// SE_LSP_REQUEST and SE_LSP_DIAGNOSTICS; task-4a5a-report.md "Shapes"), as the editor reads them. Only the named fields
// are read. Every text field holds the server's text: untrusted, shown plain where nothing acts ([CodeUntrustedText]),
// never logged (no toString here prints any of it), and none of it reaches Senko except a diagnostic's message on the
// chip, fenced as data (CodeContext). iOS twin: Code/Core/CodeIntelligenceTypes.swift.

private fun JsonElement?.text(): String? = (this as? JsonPrimitive)?.takeIf { it.isString }?.content
private fun JsonElement?.int(): Int? = (this as? JsonPrimitive)?.takeIf { !it.isString }?.intOrNull
private fun JsonElement?.long(): Long? = (this as? JsonPrimitive)?.takeIf { !it.isString }?.longOrNull
private fun JsonElement?.bool(): Boolean? = (this as? JsonPrimitive)?.takeIf { !it.isString }?.booleanOrNull

/** A range of `{"line","character"}` points (UTF-16), as SE_LSP_WAIT results carry them; null when it doesn't read. */
data class CodeLspRange(val start: CodePos, val end: CodePos) {
    companion object {
        fun of(element: JsonElement?): CodeLspRange? {
            val obj = element as? JsonObject ?: return null
            fun point(e: JsonElement?): CodePos? {
                val p = e as? JsonObject ?: return null
                val line = p["line"].int()?.takeIf { it >= 0 } ?: return null
                val character = p["character"].int()?.takeIf { it >= 0 } ?: return null
                return CodePos(line, character)
            }
            return CodeLspRange(point(obj["start"]) ?: return null, point(obj["end"]) ?: return null)
        }
    }
}

/** `{"range","newText"}`: an auto-import edit in the request's own file (clamped by the engine). */
data class CodeLspEdit(val range: CodeLspRange, val newText: String) {
    override fun toString(): String = "CodeLspEdit(redacted)"

    val edit: CodeTextEdit get() = CodeTextEdit(range.start, range.end, newText)
}

/** What the editor asks a running server (SE_LSP_REQUEST's `kind`). */
sealed interface CodeLspKind {
    data object Completion : CodeLspKind
    /** An item's `resolve` handle (the engine keeps the item behind it). */
    data class CompletionResolve(val handle: String) : CodeLspKind {
        override fun toString(): String = "CompletionResolve(redacted)"
    }
    data object Hover : CodeLspKind
    data object SignatureHelp : CodeLspKind
    // Phase 5 Tasks 7c–9c: the person's own lookups and edits (never Senko's tools or the model).
    data object Definition : CodeLspKind
    data class References(val includeDeclaration: Boolean) : CodeLspKind
    data object PrepareRename : CodeLspKind
    /** The person's text exactly. */
    data class Rename(val newName: String) : CodeLspKind {
        override fun toString(): String = "Rename(redacted)"
    }
    /** The actions for the range from the request's `pos` to [end]. */
    data class CodeActions(val end: CodePos, val only: List<String> = emptyList()) : CodeLspKind
    data class CodeActionResolve(val handle: String) : CodeLspKind {
        override fun toString(): String = "CodeActionResolve(redacted)"
    }
    data class Format(val tabSize: Int, val insertSpaces: Boolean) : CodeLspKind
    data object OrganizeImports : CodeLspKind

    /** The request's `kind` value. */
    fun json(): JsonElement = when (this) {
        Completion -> JsonPrimitive("completion")
        is CompletionResolve -> buildJsonObject { put("completionResolve", buildJsonObject { put("handle", handle) }) }
        Hover -> JsonPrimitive("hover")
        SignatureHelp -> JsonPrimitive("signatureHelp")
        Definition -> JsonPrimitive("definition")
        is References -> buildJsonObject { put("references", buildJsonObject { put("includeDeclaration", includeDeclaration) }) }
        PrepareRename -> JsonPrimitive("prepareRename")
        is Rename -> buildJsonObject { put("rename", buildJsonObject { put("newName", newName) }) }
        is CodeActions -> buildJsonObject {
            put("codeActions", buildJsonObject {
                put("end", buildJsonObject { put("line", end.line); put("col", end.col) })
                put("only", JsonArray(only.map(::JsonPrimitive)))
            })
        }
        is CodeActionResolve -> buildJsonObject { put("codeActionResolve", buildJsonObject { put("handle", handle) }) }
        is Format -> buildJsonObject { put("format", buildJsonObject { put("tabSize", tabSize); put("insertSpaces", insertSpaces) }) }
        OrganizeImports -> JsonPrimitive("organizeImports")
    }
}

/** What a request came to. */
sealed interface CodeLspAnswer {
    /** The server's answer for [revision] ([stale]: the buffer has moved past it; never applied at its old place). */
    class Result(val json: JsonElement, val revision: Long, val stale: Boolean) : CodeLspAnswer {
        override fun toString(): String = "Result($revision, $stale)"
    }
    /** The server failed, timed out, or the file closed; or the request was cancelled. */
    data object Failed : CodeLspAnswer
    /** The engine refused the request (its code: "noServer", "badRequest" for an evicted handle, …). */
    data class Refused(val code: String) : CodeLspAnswer
    /** The revision asked for is not the buffer's any more (SE_STALE); [revision] is the buffer's now. */
    data class NotCurrent(val revision: Long) : CodeLspAnswer
}

/**
 * One completion item, as the engine shaped it: [insert] is plain text (a snippet already made plain, [select] the UTF-16
 * range in it to select), [range] (on the caret's line, holding the caret) what it replaces, else the word at the caret;
 * [additional] the auto-import edits for the same file. The item's command and data stay in the engine behind [resolve]:
 * nothing here can run one.
 */
data class CodeCompletionItem(
    val label: String,
    val kind: Int? = null,
    val detail: String? = null,
    val documentation: String? = null,
    val sortText: String? = null,
    val filterText: String? = null,
    val insert: String = label,
    val snippet: Boolean = false,
    val select: Pair<Int, Int>? = null,
    val range: CodeLspRange? = null,
    val additional: List<CodeLspEdit> = emptyList(),
    val resolve: String? = null,
) {
    override fun toString(): String = "CodeCompletionItem(redacted)"

    companion object {
        /** An item, tolerant of optional fields; null without a label, or with a range or edit that doesn't read. */
        fun of(element: JsonElement?): CodeCompletionItem? {
            val obj = element as? JsonObject ?: return null
            val label = obj["label"].text() ?: return null
            val range = obj["range"]?.takeIf { it !is JsonNull }?.let { CodeLspRange.of(it) ?: return null }
            val additional = (obj["additional"] as? JsonArray)?.map { e ->
                val edit = e as? JsonObject ?: return null
                CodeLspEdit(CodeLspRange.of(edit["range"]) ?: return null, edit["newText"].text() ?: return null)
            } ?: if (obj["additional"] == null || obj["additional"] is JsonNull) emptyList() else return null
            val select = (obj["select"] as? JsonArray)?.takeIf { it.size == 2 }?.let { pair ->
                val a = pair[0].int() ?: return@let null
                val b = pair[1].int() ?: return@let null
                a to b
            }
            return CodeCompletionItem(label, obj["kind"].int(), obj["detail"].text(), obj["documentation"].text(), obj["sortText"].text(),
                obj["filterText"].text(), obj["insert"].text() ?: label, obj["snippet"].bool() ?: false, select, range, additional,
                obj["resolve"].text())
        }
    }
}

/** `{"incomplete","items"}`: a list cut by the engine (2,000 items, the answer cap, the snippet budget) says so. */
data class CodeCompletionList(val incomplete: Boolean, val items: List<CodeCompletionItem>) {
    override fun toString(): String = "CodeCompletionList(${items.size})"

    companion object {
        /** Items that don't read are dropped; the rest of the list survives. Null when the answer isn't a list. */
        fun of(element: JsonElement?): CodeCompletionList? {
            val obj = element as? JsonObject ?: return null
            val items = obj["items"] as? JsonArray ?: return null
            return CodeCompletionList(obj["incomplete"].bool() ?: false, items.mapNotNull(CodeCompletionItem::of))
        }
    }
}

/**
 * `null | {"parts","range"?}`: a server's hover as plain text parts and code parts (the engine never hands over Markdown
 * to trust: a fence, `**`, a link or `<img>` in a part is just its text).
 */
data class CodeHover(val parts: List<Part>, val range: CodeLspRange? = null) {
    sealed interface Part {
        class Text(val text: String) : Part {
            override fun toString(): String = "Text(redacted)"
            override fun equals(other: Any?) = other is Text && other.text == text
            override fun hashCode() = text.hashCode()
        }
        class Code(val code: String, val language: String?) : Part {
            override fun toString(): String = "Code(redacted)"
            override fun equals(other: Any?) = other is Code && other.code == code && other.language == language
            override fun hashCode() = code.hashCode()
        }
    }

    override fun toString(): String = "CodeHover(${parts.size})"

    companion object {
        fun of(element: JsonElement?): CodeHover? {
            val obj = element as? JsonObject ?: return null
            val parts = (obj["parts"] as? JsonArray ?: return null).mapNotNull { raw ->
                val part = raw as? JsonObject ?: return@mapNotNull null
                part["code"].text()?.let { Part.Code(it, part["language"].text()) } ?: part["text"].text()?.let { Part.Text(it) }
            }
            return CodeHover(parts, CodeLspRange.of(obj["range"]))
        }
    }
}

/**
 * `null | {"signatures","activeSignature"?,"activeParameter"?}`: plain text; a parameter's `start`/`end` are UTF-16
 * offsets in its signature's label (absent when the server's text isn't in it). An index outside its list is absent.
 */
data class CodeSignatureHelp(val signatures: List<Signature>, val activeSignature: Int? = null, val activeParameter: Int? = null) {
    data class Parameter(val label: String, val start: Int? = null, val end: Int? = null) {
        override fun toString(): String = "Parameter($start, $end)"
    }

    data class Signature(val label: String, val documentation: String? = null, val parameters: List<Parameter> = emptyList(),
                         val activeParameter: Int? = null) {
        override fun toString(): String = "Signature(${parameters.size})"
    }

    override fun toString(): String = "CodeSignatureHelp(${signatures.size})"

    /** The signature to show and its bold parameter (the signature's own active parameter first, then the answer's; an
     * index outside its list means none is bold), or null with no signature. */
    val shown: Pair<Signature, Parameter?>?
        get() {
            if (signatures.isEmpty()) return null
            val index = activeSignature?.takeIf { it in signatures.indices } ?: 0
            val signature = signatures[index]
            val active = signature.activeParameter ?: activeParameter ?: 0
            return signature to signature.parameters.getOrNull(active)
        }

    companion object {
        fun of(element: JsonElement?): CodeSignatureHelp? {
            val obj = element as? JsonObject ?: return null
            val signatures = (obj["signatures"] as? JsonArray ?: return null).mapNotNull { raw ->
                val s = raw as? JsonObject ?: return@mapNotNull null
                val parameters = (s["parameters"] as? JsonArray)?.mapNotNull { p ->
                    val o = p as? JsonObject ?: return@mapNotNull null
                    Parameter(o["label"].text() ?: return@mapNotNull null, o["start"].int(), o["end"].int())
                }.orEmpty()
                Signature(s["label"].text() ?: return@mapNotNull null, s["documentation"].text(), parameters, s["activeParameter"].int())
            }
            return CodeSignatureHelp(signatures, obj["activeSignature"].int(), obj["activeParameter"].int())
        }
    }
}

/**
 * One diagnostic as SE_LSP_DIAGNOSTICS reads it: positions moved with edits and clamped into the open file's text,
 * [stale] once an edit touched it since the server sent it. [message], [source] and [code] are the server's text.
 */
data class CodeDiagnostic(
    val path: String,
    val start: CodePos,
    val end: CodePos,
    val severity: Severity,
    val message: String,
    val source: String? = null,
    val code: String? = null,
    val stale: Boolean = false,
) {
    /** Worst first: error < warning < info < hint. */
    enum class Severity(val raw: String) { ERROR("error"), WARNING("warning"), INFO("info"), HINT("hint") }

    override fun toString(): String = "CodeDiagnostic(${severity.raw}, ${start.line}:${start.col})"

    companion object {
        fun of(element: JsonElement?): CodeDiagnostic? {
            val obj = element as? JsonObject ?: return null
            fun pos(e: JsonElement?): CodePos? {
                val p = e as? JsonObject ?: return null
                return CodePos(p["line"].int()?.takeIf { it >= 0 } ?: return null, p["col"].int()?.takeIf { it >= 0 } ?: return null)
            }
            val severity = Severity.entries.firstOrNull { it.raw == obj["severity"].text() } ?: Severity.HINT
            return CodeDiagnostic(obj["path"].text() ?: return null, pos(obj["start"]) ?: return null, pos(obj["end"]) ?: return null,
                severity, obj["message"].text() ?: return null, obj["source"].text(), obj["code"].text(), obj["stale"].bool() ?: false)
        }
    }
}

/** SE_LSP_DIAGNOSTICS' answer: worst first, at most 2,000 (1,000 per file). A diagnostic that doesn't read is dropped. */
data class CodeDiagnosticsAnswer(val diagnostics: List<CodeDiagnostic>, val truncated: Boolean = false) {
    override fun toString(): String = "CodeDiagnosticsAnswer(${diagnostics.size}, $truncated)"

    companion object {
        fun of(bytes: ByteArray): CodeDiagnosticsAnswer? {
            val obj = runCatching { codeJson.parseToJsonElement(String(bytes, Charsets.UTF_8)) }.getOrNull() as? JsonObject ?: return null
            val list = obj["diagnostics"] as? JsonArray ?: return null
            return CodeDiagnosticsAnswer(list.mapNotNull(CodeDiagnostic::of), obj["truncated"].bool() ?: false)
        }
    }
}

/** SE_LSP_REQUEST's answer: the ticket, or null when it doesn't read. */
internal fun codeLspTicket(bytes: ByteArray): Long? =
    ((runCatching { codeJson.parseToJsonElement(String(bytes, Charsets.UTF_8)) }.getOrNull() as? JsonObject)?.get("ticket")).long()

/**
 * A server's text as the editor shows it: cut to the engine's cap (a host-side bound too, never trusting the answer's
 * size), then every hidden, bidi or control character drawn as a visible escape ([CodeVisibleText], the exact-text rule),
 * and every run of right-to-left letters set apart by left-to-right marks so it can't reorder the punctuation and digits
 * around it. Shown as a plain `Text(String)`: no Markdown, no link, no HTML, no `Linkify`, nothing acts. Never logged.
 * iOS twin: CodeServerText (Android's CodeServerText is the language-server sheet's sentences).
 */
object CodeUntrustedText {
    /** The engine's caps: 1 KiB for completion and signature text, 4 KiB for a diagnostic, 64 KiB for a hover. */
    const val ITEM_BYTES = 1_024
    const val DIAGNOSTIC_BYTES = 4_096
    const val HOVER_BYTES = 65_536
    const val SOURCE_BYTES = 256
    const val CUT_MARKER = "…"

    /**
     * [text] cut at [bytes] UTF-8 bytes (on a character boundary, with a marker), hidden characters made visible as
     * [CodeVisibleText] escapes them, except that line breaks stay plain breaks, trailing spaces stay spaces and tabs are
     * four spaces: this is reading text, not a command to compare glyph by glyph.
     */
    fun shown(text: String, bytes: Int): String {
        val kept = prefix(text, bytes)
        val cut = kept.replace("\r\n", "\n").replace("\t", "    ")
        val out = StringBuilder(cut.length + 16)
        for (piece in CodeVisibleText.pieces(cut)) {
            // The command view's markers for a break and trailing spaces go (the text itself never holds one unescaped:
            // they are symbols, which escape as `\u{…}`); everything else stays escaped.
            if (piece.escape) out.append(piece.text.replace("↵", "").replace("␠", " "))
            else out.append(CodeVisibleText.isolatingRightToLeft(piece.text))
        }
        // The marker is Senko's, added after the escapes (it is a symbol, which would show as one).
        if (kept.length < text.length) out.append(CUT_MARKER)
        return out.toString()
    }

    /** The longest start of [text] within [bytes] UTF-8 bytes, on a code point boundary. */
    fun prefix(text: String, bytes: Int): String {
        // Quick: at most 3 bytes per UTF-16 unit, so a text of bytes / 3 units fits.
        if (text.length <= bytes / 3) return text
        var count = 0
        var i = 0
        while (i < text.length) {
            val cp = text.codePointAt(i)
            val size = when {
                cp < 0x80 -> 1
                cp < 0x800 -> 2
                cp < 0x10000 -> 3
                else -> 4
            }
            if (count + size > bytes) return text.substring(0, i)
            count += size
            i += Character.charCount(cp)
        }
        return text
    }
}
