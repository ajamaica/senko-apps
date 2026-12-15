package com.usesenko.app.browser

import org.json.JSONObject

/** Decoded wire request; validation specific to an action belongs to its executor. */
data class BrowserActionInput(
    val action: BrowserAction,
    val url: String? = null,
    val selector: String? = null,
    val text: String? = null,
    val coordinateX: Int? = null,
    val coordinateY: Int? = null,
    val direction: ScrollDirection? = null,
    val amount: Int? = null,
    val script: String? = null,
    val userAgent: UserAgentProfile? = null,
    val maxDepth: Int? = null,
    val tabId: Int? = null,
    val viewportWidth: Int? = null,
    val viewportHeight: Int? = null,
    val reset: Boolean = false,
    val keywords: List<String>? = null,
    val fuzzy: Boolean = false,
    val itemSelector: String? = null,
    val scrollCount: Int? = null,
    val timeoutMs: Int? = null,
    val fullPage: Boolean = false,
    val cookies: List<Map<String, Any?>>? = null,
    /**
     * A `fetch`'s HTTP method, for the confirmations' non-GET rule. Never parsed (ruling R13): the tool schema has no
     * method and fetch only GETs, so the rule stays dormant until a fetch can send one. iOS twin: BrowserActionInput.method.
     */
    val method: String? = null,
) {
    companion object {
        fun parse(json: String): BrowserActionInput? {
            return try {
                val objectValue = JSONObject(json)
                val action = BrowserAction.fromString(objectValue.optString("action")) ?: return null
                fun string(key: String): String? = objectValue.optString(key).takeIf { it.isNotEmpty() }
                fun integer(key: String): Int? = if (objectValue.has(key)) objectValue.optInt(key) else null
                val words = objectValue.optJSONArray("keywords")?.let { values ->
                    (0 until values.length()).map { values.optString(it) }.filter { it.isNotBlank() }.takeIf { it.isNotEmpty() }
                }
                // The tool schema declares `cookies` as a string, so a JSON-encoded array is accepted too.
                val cookieArray = objectValue.optJSONArray("cookies")
                    ?: objectValue.optString("cookies").takeIf { it.isNotBlank() }?.let { runCatching { org.json.JSONArray(it) }.getOrNull() }
                val cookieRows = cookieArray?.let { values ->
                    (0 until values.length()).mapNotNull { values.optJSONObject(it) }.map { cookie ->
                        cookie.keys().asSequence().associateWith { cookie.opt(it) }
                    }.takeIf { it.isNotEmpty() }
                }
                BrowserActionInput(
                    action = action, url = string("url"), selector = string("selector"), text = string("text"),
                    coordinateX = integer("coordinate_x"), coordinateY = integer("coordinate_y"),
                    direction = string("direction")?.let(ScrollDirection::fromString), amount = integer("amount"),
                    script = string("script"), userAgent = string("user_agent")?.let(UserAgentProfile::fromString),
                    maxDepth = integer("max_depth"), tabId = integer("tab_id"),
                    viewportWidth = integer("viewport_width"), viewportHeight = integer("viewport_height"),
                    reset = objectValue.optBoolean("reset"), keywords = words, fuzzy = objectValue.optBoolean("fuzzy"),
                    itemSelector = string("item_selector"), scrollCount = integer("scroll_count"),
                    timeoutMs = integer("timeout"), fullPage = objectValue.optBoolean("full_page"), cookies = cookieRows,
                )
            } catch (_: Exception) { null }
        }
    }
}
