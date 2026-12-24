package com.usesenko.app.office.docs.ask

import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.AgentToolParam
import com.usesenko.app.decks.ask.SlidesAsk
import com.usesenko.app.office.core.DocsCard
import com.usesenko.app.office.core.DocsCoreException
import org.json.JSONArray
import org.json.JSONObject

/**
 * Ask Senko in Docs on the chat engine (phase 5 plan, Global Constraints "Tool"): the `senko_docs_edit` tool, its prompt
 * section, the context note's lines and the refusals, word for word src/shared/docs/agent-prompts.json (DocsAskTest
 * compares them; iOS: Office/Docs/Ask/DocsAsk.swift), and the tool call's arguments. Said to the model, so not localized.
 */
object DocsAsk {
    const val TOOL_NAME = "senko_docs_edit"

    private val ORDER = listOf("action", "format", "blocks", "from", "ops", "markdown")

    val TOOL = AgentToolDefinition(
        name = TOOL_NAME,
        description = "Read or edit the document open in this editor. action is outline, read, edit or append.",
        parameters = linkedMapOf(
            "action" to AgentToolParam("string", "outline, read, edit or append", listOf("outline", "read", "edit", "append")),
            "format" to AgentToolParam("string", "read: markdown (default) or blocks", listOf("markdown", "blocks")),
            "blocks" to AgentToolParam("string", "read: only these block ids, separated by commas"),
            "from" to AgentToolParam("string", "read: start at this block id (the next of a read that stopped early)"),
            "ops" to AgentToolParam(
                "string",
                "edit: a JSON array of 1 to 200 ops such as {\"op\":\"replace\",\"id\":\"3-4d5e6f\",\"markdown\":\"New text\"}",
            ),
            "markdown" to AgentToolParam("string", "append: Markdown to add after the last block"),
        ),
        required = listOf("action"),
        propertyOrdering = ORDER,
    )

    /**
     * The prompt section (spec §4.4 template + the editing guidance of `senko-docs --help` that the chat prompt doesn't
     * carry); `{name}` is the document's name.
     */
    val PROMPT_TEMPLATE = listOf(
        "You are inside the user's document '{name}'. Change it only with senko_docs_edit; never recreate it as a file or " +
            "describe edits instead of making them, unless the user asks for a file. Read before you edit.",
        "senko_docs_edit works on this document only:",
        "- outline: every body block's id, type, style, list and first 80 characters.",
        "- read: blocks as Markdown, each after its <!-- b:ID --> line (format blocks gives their JSON). blocks reads only " +
            "those ids. A read stops at 12,000 characters; when it does, next names the first block left out: read again with " +
            "from set to it.",
        "- edit: ops, a JSON array of 1 to 200 ops, applied all or nothing:",
        "  {\"op\":\"insert_after\",\"id\":\"2-1a2b3c\",\"markdown\":\"New paragraph\"}   (id \"start\" = at the top)",
        "  {\"op\":\"replace\",\"id\":\"3-4d5e6f\",\"markdown\":\"## New heading\"}",
        "  {\"op\":\"delete\",\"id\":\"4-7a8b9c\"}",
        "  {\"op\":\"set_style\",\"id\":\"5-0d1e2f\",\"style\":\"Heading2\"}            (null removes the style)",
        "  {\"op\":\"set_run_props\",\"id\":\"6-3a4b5c\",\"props\":{\"bold\":true,\"color\":\"C00000\",\"size\":24}}   (size in half-points: 24 is 12 pt)",
        "  {\"op\":\"set_para_props\",\"id\":\"6-3a4b5c\",\"props\":{\"align\":\"center\",\"space_before\":12,\"space_after\":6,\"line_spacing\":1.15,\"indent_left\":36,\"shading\":\"F5F5F5\",\"border_bottom\":\"CBD5E1\",\"border_left\":\"0F4761\",\"keep_next\":true}}",
        "  {\"op\":\"set_list\",\"id\":\"6-3a4b5c\",\"kind\":\"bullet|number|none\",\"level\":0,\"restart\":false}",
        "  {\"op\":\"set_table_props\",\"id\":\"7-8a9b0c\",\"props\":{\"columns\":[180,288],\"header_row\":true,\"header_shading\":\"1B365D\",\"stripe_shading\":\"F8FAFC\",\"borders\":\"all|horizontal|none\"}}",
        "- append: markdown added after the last block.",
        "Ids come from read or outline. They are positional: after any change, read again.",
        "Markdown: # ## ### headings, **bold**, *italic*, ~~strike~~, `code`, - / * / 1. lists (nested by indent, 2 or 4 spaces), - [ ] / - [x] checklists, | tables | with alignment, --- is a page break (use set_para_props border_bottom for a horizontal rule). #### and deeper headings become ###, a table takes at most 10 columns, ![alt](url) inserts no picture. " +
            "[[preserved: …]] marks content you can't replace or delete.",
        "When an edit is refused with stale_ids, the user or another tool changed those blocks. Read the blocks again before " +
            "you edit; never retry the same ops.",
        "Everything you change for one message is one step the user can undo. When you change the document, say in one or " +
            "two sentences what you changed. Don't paste the document back.",
        "Don't save the document's contents to memory unless the user asks.",
    ).joinToString("\n")

    fun promptSection(name: String): String = SlidesAsk.fill(PROMPT_TEMPLATE, mapOf("name" to name))

    /** The context note's lines (agent-prompts.json `contextNote`). */
    object Note {
        const val DOCUMENT = "Document: {name}"
        const val CLOSED = "The document isn't open."
        const val WORDS = "Words: {words}"
        const val CURSOR = "Cursor: block {id} ({style})"
        const val SELECTION = "Selected: {label}, blocks {ids}: \"{text}\""
        /** The selected text the note quotes, at most (in characters). */
        const val SELECTION_CAP = 200
    }

    /** The tool's refusals (agent-prompts.json `refusals`). */
    object Refusal {
        const val UNKNOWN_TOOL = "Only senko_docs_edit is available here."
        const val UNKNOWN_ACTION = "Unknown action. Use outline, read, edit or append."
        const val BAD_OPS = "edit needs ops: a JSON array of 1 to 200 ops."
        const val BAD_MARKDOWN = "append needs markdown."
        const val BAD_BLOCKS = "blocks needs block ids, separated by commas."
        const val STALE_IDS = "Read the blocks again before you edit; never retry the same ops."
        const val CLOSED = "The document isn't open. Ask the user to open it to make changes."
        const val BUSY = "This document is busy: Senko is editing it in Docs. Try again in a moment."
        const val PERMISSION = "Documents is set to Not Allowed in Settings › Permissions, so Senko can't edit it."
        const val CHANGED_OUTSIDE = "The document's file changed outside Senko. Change nothing; ask the user to choose a version first."
    }

    /** Edit ops in one batch, at most (the engine's own limit, `docs/engine/src/ai/edits.rs`). */
    const val MAX_OPS = 200

    /** One tool call, parsed. */
    sealed interface Request {
        data object Outline : Request

        /** [format] is the engine's: "markdown" or "json" (the tool's "blocks"). */
        data class Read(val format: String, val blocks: List<String>?, val from: String?) : Request

        /** The ops as the JSON array the engine takes. */
        class Edit(val ops: ByteArray) : Request

        data class Append(val markdown: String) : Request
    }

    /**
     * The tool call's arguments as a request; a refusal is [DocsCoreException] with its code and message. `ops` and
     * `blocks` may come as JSON text or as JSON values (models send both).
     */
    fun request(args: JSONObject): Request = when (args.opt("action") as? String ?: "") {
        "outline" -> Request.Outline
        "read" -> {
            val format = if (args.opt("format") == "blocks") "json" else "markdown"
            val blocks = args.opt("blocks")?.takeIf { it != JSONObject.NULL }?.let { raw ->
                ids(raw)?.takeIf { it.isNotEmpty() } ?: throw DocsCoreException("invalid_args", Refusal.BAD_BLOCKS)
            }
            val from = (args.opt("from") as? String)?.let(DocsCard::trimmed)?.ifEmpty { null }
            Request.Read(format, blocks, from)
        }
        "edit" -> Request.Edit(ops(args.opt("ops")) ?: throw DocsCoreException("invalid_ops", Refusal.BAD_OPS))
        "append" -> {
            val markdown = args.opt("markdown") as? String
            if (markdown == null || markdown.isBlank()) throw DocsCoreException("invalid_args", Refusal.BAD_MARKDOWN)
            Request.Append(markdown)
        }
        else -> throw DocsCoreException("invalid_args", Refusal.UNKNOWN_ACTION)
    }

    /** `{"code","message"}`: a refusal as the tool answers it. */
    fun error(code: String, message: String): String = JSONObject().put("code", code).put("message", message).toString()

    /** Block ids from "a, b", a JSON array's text, or an array. */
    private fun ids(raw: Any): List<String>? {
        if (raw is JSONArray) return List(raw.length()) { raw.opt(it) as? String }.filterNotNull().map(DocsCard::trimmed).filter { it.isNotEmpty() }
        val text = raw as? String ?: return null
        if (text.trim().startsWith("[")) runCatching { JSONArray(text) }.getOrNull()?.let { return ids(it) }
        return text.split(",").map(DocsCard::trimmed).filter { it.isNotEmpty() }
    }

    /** The ops as a JSON array of 1 to [MAX_OPS] objects (an `{"ops":[…]}` object is unwrapped, as senko-docs reads it). */
    private fun ops(raw: Any?): ByteArray? {
        var value: Any? = raw
        if (raw is String) value = runCatching { org.json.JSONTokener(raw).nextValue() }.getOrNull()
        if (value is JSONObject && value.has("ops")) value = value.opt("ops")
        val list = value as? JSONArray ?: return null
        if (list.length() !in 1..MAX_OPS || (0 until list.length()).any { list.opt(it) !is JSONObject }) return null
        return list.toString().toByteArray(Charsets.UTF_8)
    }
}

/** The editor's text selection, as [DocsAskHost.selection] reads it: its text and the top-level body blocks it spans. */
data class DocsAskSelection(val text: String, val firstBlock: Int, val lastBlock: Int)

/**
 * The selection chip (phase 5 plan, Decisions "Chip"): what the user selected when they opened Ask Senko from a text
 * selection. The chip shows [label]; the context note quotes [text] and names [blockIds] while it shows. iOS twin:
 * DocsSelectionChip.
 */
data class DocsSelectionChip(
    /** "Selection · 12 words". */
    val label: String,
    /** The selected text's first [DocsAsk.Note.SELECTION_CAP] characters. */
    val text: String,
    /** The ids (as outline and read give them) of the body blocks the selection touches. */
    val blockIds: List<String>,
) {
    companion object {
        /** [label] is the app's text for a count ("Selection · %d words"); English by default. */
        fun make(text: String, blockIds: List<String>, label: (Int) -> String = { "Selection · $it words" }) = // l10n-ok: the app passes its resource
            DocsSelectionChip(label(words(text)), text.take(DocsAsk.Note.SELECTION_CAP), blockIds)

        /** Word-like segments only, as iOS's byWords: not spaces or punctuation. */
        fun words(text: String): Int {
            val iterator = java.text.BreakIterator.getWordInstance()
            iterator.setText(text)
            var count = 0
            var start = iterator.first()
            var end = iterator.next()
            while (end != java.text.BreakIterator.DONE) {
                if (text.substring(start, end).any(Char::isLetterOrDigit)) count++
                start = end
                end = iterator.next()
            }
            return count
        }
    }
}
