package com.usesenko.app.agent

import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest

/** Stateless fingerprints shared by preflight checks and completed-call records. */
internal object ToolLoopFingerprint {
    fun arguments(tool: String, params: Map<String, Any?>): String = digest { emit ->
        emit(tool)
        emit(":")
        CanonicalWriter(emit).map(params, omitTitle = true)
    }

    // Android keeps both fields, including their whitespace and volatile values.
    fun outcome(output: String?, error: String?): String = digest { emit ->
        emit("err=")
        emit(error.orEmpty())
        emit("\u0001out=")
        emit(output.orEmpty())
    }

    fun unknownTool(error: String?): String? =
        error?.let { text -> missingToolPatterns.firstNotNullOfOrNull { it.find(text)?.groupValues?.get(1) } }

    private val missingToolPatterns = listOf(
        """unknown tool[:\s]+["']?([a-zA-Z0-9_.\-]+)["']?""",
        """tool\s+["']?([a-zA-Z0-9_.\-]+)["']?\s+(?:not found|is not available)""",
    ).map { Regex(it, RegexOption.IGNORE_CASE) }

    private fun digest(write: ((String) -> Unit) -> Unit): String {
        val hash = MessageDigest.getInstance("SHA-256")
        write {
            if (it.length == 1 && it[0].code < 128) hash.update(it[0].code.toByte())
            else if (it.isNotEmpty()) hash.update(it.toByteArray(Charsets.UTF_8))
        }
        val alphabet = "0123456789abcdef"
        return buildString(64) {
            for (byte in hash.digest()) {
                val value = byte.toInt() and 255
                append(alphabet[value / 16])
                append(alphabet[value % 16])
            }
        }
    }

    /** Emits canonical JSON directly into the digest, without copying JSON containers. */
    private class CanonicalWriter(private val emit: (String) -> Unit) {
        fun map(values: Map<*, *>, omitTitle: Boolean = false) {
            val entries = values.entries.filterNot { omitTitle && it.key == "tool_title" }
                .map { it.key?.toString().orEmpty() to it.value }.sortedBy { it.first }
            sequence("{", "}", entries) { entry ->
                emit(JSONObject.quote(entry.first))
                emit(":")
                value(entry.second)
            }
        }

        private fun value(item: Any?) {
            when (item) {
                null -> emit("null")
                is Map<*, *> -> map(item)
                is List<*> -> sequence("[", "]", item, ::value)
                is Array<*> -> sequence("[", "]", item.asIterable(), ::value)
                is JSONObject -> sequence("{", "}", item.keys().asSequence().sorted().asIterable()) { key ->
                    emit(JSONObject.quote(key))
                    emit(":")
                    jsonValue(item.get(key))
                }
                is JSONArray -> sequence("[", "]", 0 until item.length()) { jsonValue(item.get(it)) }
                is Number, is Boolean -> emit(item.toString())
                else -> emit(JSONObject.quote(item.toString()))
            }
        }

        // org.json null is unwrapped only inside org.json containers. A sentinel
        // passed directly in a Kotlin map retains its historical string encoding.
        private fun jsonValue(item: Any?) = value(if (item == JSONObject.NULL) null else item)

        private fun <T> sequence(open: String, close: String, items: Iterable<T>, write: (T) -> Unit) {
            emit(open)
            var separator = ""
            for (item in items) {
                emit(separator)
                write(item)
                separator = ","
            }
            emit(close)
        }
    }
}
