package com.usesenko.app.sandbox.offload

import org.json.JSONArray
import org.json.JSONObject

/** Shared CLI rendering retains the platform JSON library's wire representation. */
internal object OffloadOutput {
    val OUTPUT_FLAGS: Set<String> = setOf("compact", "q", "quiet")

    fun formatBody(body: String, args: OffloadArgs): String {
        val compact = args.hasFlag("compact")
        val quiet = args.hasFlag("quiet", "q")
        if (!compact && !quiet) return body
        val text = body.trim()
        return runCatching {
            val parsed: Any = when (text.firstOrNull()) {
                '{' -> JSONObject(text)
                '[' -> JSONArray(text)
                else -> return body
            }
            val selected = if (quiet && parsed is JSONObject) {
                when {
                    parsed.has("error") -> parsed.get("error")
                    parsed.has("data") -> parsed.get("data")
                    else -> parsed
                }
            } else parsed
            when (selected) {
                is JSONObject -> if (compact) selected.toString() else selected.toString(2)
                is JSONArray -> if (compact) selected.toString() else selected.toString(2)
                else -> selected.toString()
            }
        }.getOrElse { body }
    }
}
