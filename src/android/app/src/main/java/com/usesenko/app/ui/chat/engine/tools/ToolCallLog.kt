package com.usesenko.app.ui.chat.engine.tools

import org.json.JSONArray
import org.json.JSONObject

/**
 * App-log lines about a repaired or refused tool call. The app log may be
 * shared by the user, and a call's arguments are text the model wrote from
 * the chat and from files. So a line names the tool and, per argument, its
 * name, its type and its length ([shapeOf]); of a streamed snapshot it gives
 * the size only. No argument value and no piece of a snapshot appears.
 */
internal object ToolCallLog {

    /**
     * The arguments as `[name:type(length),…]`, sorted by name. The length is
     * the characters of a string, the elements of an array, the fields of an
     * object, the characters a number or a boolean is written with, and 0 for
     * null. Only the top-level names appear.
     */
    fun shapeOf(args: JSONObject): String = args.keys().asSequence().toList().sorted().joinToString(",", "[", "]") { name ->
        val value = args.opt(name)
        val (type, length) = when (value) {
            null, JSONObject.NULL -> "null" to 0
            is String -> "string" to value.length
            is JSONArray -> "array" to value.length()
            is JSONObject -> "object" to value.length()
            is Boolean -> "boolean" to value.toString().length
            is Number -> "number" to value.toString().length
            else -> "other" to value.toString().length
        }
        "$name:$type($length)"
    }

    private fun sizeOf(snapshot: String?): String = if (snapshot == null) "(none)" else "${snapshot.length} chars, ${parseState(snapshot)}"

    /**
     * Whether a snapshot parses and, when it does not, the class of the failure and its position
     * ([SecretRedaction.parseFailure]): where the model's JSON broke, never the text around it.
     */
    private fun parseState(snapshot: String): String =
        try { JSONObject(snapshot); "parses" } catch (error: Exception) { com.usesenko.app.util.SecretRedaction.parseFailure(error) }

    /** The repair line: what was repaired, the shape of the arguments and the size of the latest snapshot. */
    fun repaired(name: String, id: String, changes: List<String>, args: JSONObject, latestSnapshot: String?): String =
        "repaired $name ($id): ${changes.joinToString()} args=${shapeOf(args)} latest=${sizeOf(latestSnapshot)}"

    /**
     * The preflight refusal, one line: name, id, reason, the shape of the
     * arguments, how many snapshots are held and the size of each in UTF-8
     * bytes.
     */
    fun refused(name: String, id: String, reason: String, args: JSONObject, snapshots: List<String>): List<String> = listOf(
        "preflight refused $name ($id): $reason args=${shapeOf(args)} snapshots=${snapshots.size} " +
            "sizes=${snapshots.joinToString(",", "[", "]") { "${it.toByteArray(Charsets.UTF_8).size} B" }} " +
            "last=${snapshots.lastOrNull()?.let(::parseState) ?: "(none)"}",
    )
}
