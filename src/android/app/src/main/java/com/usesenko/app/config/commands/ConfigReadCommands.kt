package com.usesenko.app.config

import org.json.JSONArray
import org.json.JSONObject
import com.usesenko.app.config.CommandResults.failure
import com.usesenko.app.config.CommandResults.isEnabled
import com.usesenko.app.config.CommandResults.disabledErrorEnvelope
import com.usesenko.app.config.CommandResults.unavailableErrorEnvelope
import com.usesenko.app.config.CommandResults.unknown
import com.usesenko.app.config.CommandResults.accessDenied
import java.util.Locale

internal object ConfigReadCommands {
    fun allTopics(): JSONArray = JSONArray(ConfigRegistry.get().topics())
    fun fieldsForTopic(topic: String): JSONArray = JSONArray(ConfigRegistry.get().fields(topic).map { field ->
        JSONObject().put("path", field.path).put("display_name", field.displayName).put("description", field.description)
            .put("schema", field.valueSchema.helpDescription).put("access", field.access.name.lowercase(Locale.ROOT))
            .put("risk", field.risk.name.lowercase(Locale.ROOT)).put("revertable", field.revertable)
    })
    fun readField(path: String, filter: String? = null, page: Int = 0, pageSize: Int = 0): JSONObject {
        val query = filter?.trim()
        if (!isEnabled()) return disabledErrorEnvelope()
        val field = ConfigRegistry.get().resolveField(path) ?: return unknown(path)
        field.unavailableReason?.let { return unavailableErrorEnvelope(path, it) }
        if (field.access == ConfigAccess.HIDDEN) return accessDenied(field)
        return try {
            // The assistant is handed an address the way the confirmation and the history show it: without what it may hide.
            var value = field.read().redactingUrls()
            val out = JSONObject().put("ok", true).put("schema", field.valueSchema.helpDescription).put("display_name", field.displayName)
            if (!query.isNullOrEmpty()) {
                val total = if (value is ConfigValue.Arr) value.value.size else 1
                // Every word of the filter must appear; the words need not be adjacent.
                val terms = query.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }
                fun matches(candidate: ConfigValue) = candidate.jsonString().let { text -> terms.all { text.contains(it, ignoreCase = true) } }
                value = if (value is ConfigValue.Arr) ConfigValue.Arr(value.value.filter(::matches))
                    else if (matches(value)) value else ConfigValue.Null
                val matched = when (value) { is ConfigValue.Arr -> value.value.size; ConfigValue.Null -> 0; else -> 1 }
                out.put("filtered", true).put("filter", query).put("total", total).put("matched", matched)
            }
            if (value is ConfigValue.Arr && (page > 0 || pageSize > 0)) {
                val entries = value.value
                val size = (if (pageSize > 0) pageSize else 20).coerceIn(1, 100)
                val current = page.coerceAtLeast(1)
                val pages = ((entries.size + size - 1) / size).coerceAtLeast(1)
                val start = ((current.toLong() - 1) * size).coerceAtMost(entries.size.toLong()).toInt()
                val selected = entries.drop(start).take(size)
                value = ConfigValue.Arr(selected)
                out.put("pagination", JSONObject().put("page", current).put("page_size", size).put("total", entries.size)
                    .put("total_pages", pages).put("has_next", current < pages).put("has_prev", current > 1))
                val hint = if (entries.isEmpty() && !query.isNullOrEmpty()) "No items match filter '$query' under '$path'."
                    else if (entries.isEmpty()) "No items under '$path'."
                    else if (current > pages) "Page $current is out of range (only $pages ${if (pages == 1) "page" else "pages"} available). Try: senko-config get $path --page $pages"
                    else if (pages == 1) "Showing all ${entries.size} ${if (entries.size == 1) "item" else "items"} (1 page)."
                    else "Showing page $current of $pages (${selected.size} of ${entries.size} items). " +
                        if (current < pages) "To get more, use: senko-config get $path --page ${current + 1} --page-size $size" + (if (!query.isNullOrEmpty()) " --filter \"$query\"" else "")
                        else "This is the last page."
                out.put("agent_hint", hint)
            }
            out.put("value", value.jsonString())
        } catch (error: Exception) {
            failure(if (error is ConfigError.PermissionDenied) "permission_denied" else "read_failed", error.message ?: error.toString())
        }
    }

}
