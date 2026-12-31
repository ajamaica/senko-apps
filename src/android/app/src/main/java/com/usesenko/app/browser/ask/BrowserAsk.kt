package com.usesenko.app.browser.ask

import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.AgentToolParam
import com.usesenko.app.browser.BrowserFillField
import com.usesenko.app.browser.BrowserFillResult
import com.usesenko.app.decks.ask.SlidesAsk
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener

/**
 * Ask Senko in the Browser (spec 2026-11-25 §4.1, §4.3): the `senko_browser` tool, its prompt section, the context note's
 * lines, the refusals, the results and the limits, word for word src/shared/browser/agent-prompts.json (BrowserAskTest
 * compares them; iOS: SenkoBrowser/Ask/BrowserAsk.swift). Said to the model, so not localized.
 */
object BrowserAsk {
    const val TOOL_NAME = "senko_browser"

    /** Every action, in the contract's order. */
    val ACTIONS = listOf(
        "list_tabs", "switch_tab", "new_tab", "close_tab", "close_other_tabs", "open", "back", "forward", "reload", "stop",
        "list_favorites", "add_favorite", "remove_favorite", "open_favorite", "search_history", "open_history",
        "clear_history", "find", "zoom", "set_site_mode", "fill_form", "clear_browsing_data",
    )

    private val ORDER = listOf(
        "action", "id", "url", "url_or_query", "title", "new_tab", "query", "days", "text", "percent", "mode", "fields",
    )

    val TOOL = AgentToolDefinition(
        name = TOOL_NAME,
        description = "Control the user's browser: tabs, navigation, favorites, history, find, zoom, site mode, form filling " +
            "and clearing data. action is list_tabs, switch_tab, new_tab, close_tab, close_other_tabs, open, back, forward, " +
            "reload, stop, list_favorites, add_favorite, remove_favorite, open_favorite, search_history, open_history, " +
            "clear_history, find, zoom, set_site_mode, fill_form or clear_browsing_data.",
        parameters = linkedMapOf(
            "action" to AgentToolParam(
                "string",
                "list_tabs, switch_tab, new_tab, close_tab, close_other_tabs, open, back, forward, reload, stop, " +
                    "list_favorites, add_favorite, remove_favorite, open_favorite, search_history, open_history, " +
                    "clear_history, find, zoom, set_site_mode, fill_form or clear_browsing_data",
                ACTIONS,
            ),
            "id" to AgentToolParam(
                "integer",
                "switch_tab, close_tab: the tab id from list_tabs or the context note (close_tab defaults to the front tab)",
            ),
            "url" to AgentToolParam(
                "string",
                "new_tab, add_favorite, remove_favorite, open_favorite, open_history: a page address " +
                    "(add_favorite defaults to the front page)",
            ),
            "url_or_query" to AgentToolParam("string", "open: an address, or words to search for"),
            "title" to AgentToolParam("string", "add_favorite: the favorite's name (defaults to the page title)"),
            "new_tab" to AgentToolParam("boolean", "open_favorite, open_history: open in a new tab instead of the front tab"),
            "query" to AgentToolParam("string", "search_history: words to look for in titles and addresses"),
            "days" to AgentToolParam("integer", "search_history: only visits from the last this many days"),
            "text" to AgentToolParam("string", "find: the text to find on the page"),
            "percent" to AgentToolParam("integer", "zoom: 50 to 300"),
            "mode" to AgentToolParam("string", "set_site_mode: desktop or mobile sites, for every tab", listOf("desktop", "mobile")),
            "fields" to AgentToolParam(
                "string",
                "fill_form: a JSON array of {\"field\":\"Email\",\"value\":\"a@b.co\"}; field is a label, placeholder, name or " +
                    "CSS selector",
            ),
        ),
        required = listOf("action"),
        propertyOrdering = ORDER,
    )

    val PROMPT_SECTION = listOf(
        "You are in the user's browser. The front tab is the one they mean unless they name another.",
        "- senko_browser: tabs, navigation, favorites, history, find, zoom, site mode and clearing data.",
        "- browser_use: reading and acting on the page.",
        "- senko_browser fill_form fills several fields at once. It never submits the form.",
        "- Never type passwords or card numbers. Ask the user to enter them.",
        "- To buy something: fill the cart, go to checkout as a guest and stop before a payment method is chosen, then show a checkout card. Fill contact and delivery details only if the user gave them or they are in memory. Never tap pay, buy or place order, never choose a wallet, never sign in. After a checkout card, leave the browser alone until the user answers.",
        "- Submitting a form, paying, signing in, running scripts, sending data, closing other tabs and clearing history " +
            "or data need the user's OK. The tool shows the user a confirmation itself: call it, don't ask in chat first.",
        "- If the result says the user declined or didn't answer, say so and don't retry.",
        "- Tab ids come from list_tabs or the context note.",
    ).joinToString("\n")

    /** The context note's lines (agent-prompts.json `contextNote`): front, tabs, form, then selection, one per line. */
    object Note {
        const val FRONT = "Front tab {id}: {title} — {url}{loading}"
        const val TABS = "Open tabs ({count}): {list}"
        const val LOADING = " (loading)"
        const val FORM = "This page has a form."
        const val SELECTION = "Selected on the page: \"{text}\""
        const val CLOSED = "The Browser is closed."
        /** Follows the tenth entry of [TABS] when more tabs are open. */
        const val MORE_TABS = ", …"
    }

    /** The tool's refusals (agent-prompts.json `refusals`). */
    object Refusal {
        const val UNKNOWN_ACTION = "Unknown action. Use list_tabs, switch_tab, new_tab, close_tab, close_other_tabs, open, " +
            "back, forward, reload, stop, list_favorites, add_favorite, remove_favorite, open_favorite, search_history, " +
            "open_history, clear_history, find, zoom, set_site_mode, fill_form or clear_browsing_data."
        const val NO_SUCH_TAB = "No tab has that id. Use list_tabs."
        const val TOO_MANY_TABS = "No more tabs can open. Close one first with close_tab."
        const val BAD_URL = "That isn't a page address I can open. Use open with a full address or search words."
        const val BAD_FIELDS = "fill_form needs fields: a JSON array of {\"field\":…,\"value\":…}."
        const val PASSWORD_FIELD = "{field} is a password field, which I can't fill. Ask the user to type it."
        const val PAYMENT_FIELD = "{field} is a payment card field, which I can't fill. Ask the user to enter them."
        const val NOT_FOUND = "Nothing matched {what}."
        const val NO_EARLIER_PAGE = "Tab {id} has no earlier page."
        const val NO_LATER_PAGE = "Tab {id} has no later page."
        const val FIELD_NOT_FOUND = "No field matched {field}."
        const val MISSING_PARAM = "{action} needs {param}."
        const val ZOOM_RANGE = "zoom needs percent from 50 to 300."
        const val CLOSED = "The Browser is closed. Ask the user to open it."
    }

    /** The tool's results (agent-prompts.json `results`). */
    object Outcome {
        const val DECLINED = "The user didn't allow this."
        const val UNANSWERED = "The user didn't answer, so this didn't happen."
        const val LIST_TABS = "{count} open tabs. Front tab {frontId}.\n{list}"
        const val TAB_LINE = "Tab {id}: {title} — {url}{loading}"
        const val LIST_LINE = "{title} — {url}"
        const val SWITCH_TAB = "Switched to tab {id}: {title}."
        const val NEW_TAB = "Opened tab {id}: {title}."
        const val CLOSE_TAB = "Closed tab {id}. Front tab is now {frontId}: {frontTitle}."
        const val CLOSE_TAB_LAST = "Closed tab {id}. No tabs are open."
        const val CLOSE_OTHER_TABS = "Closed {count} other tabs. Front tab is {frontId}: {frontTitle}."
        const val OPEN = "Opened {url} in tab {id}: {title}."
        const val BACK = "Went back to {url} in tab {id}: {title}."
        const val FORWARD = "Went forward to {url} in tab {id}: {title}."
        const val RELOAD = "Reloaded tab {id}: {title}."
        const val STOP = "Stopped loading tab {id}."
        const val LIST_FAVORITES = "{count} favorites.\n{list}"
        const val ADD_FAVORITE = "Added {title} ({url}) to favorites."
        const val REMOVE_FAVORITE = "Removed {url} from favorites."
        const val OPEN_FAVORITE = "Opened favorite {url} in tab {id}: {title}."
        const val SEARCH_HISTORY = "{count} history matches.\n{list}"
        const val OPEN_HISTORY = "Opened {url} from history in tab {id}: {title}."
        const val CLEAR_HISTORY = "Cleared the browsing history."
        const val FIND = "Found {count} matches for \"{text}\" on the page."
        const val ZOOM = "Set zoom to {percent}% on tab {id}."
        const val SET_SITE_MODE = "Switched all tabs to {mode} sites and reloaded them."
        const val FILL_FORM = "Filled {count} fields: {list}. Not submitted."
        const val FILL_FORM_PROBLEMS = "Not filled: {problems}"
        const val CLEAR_BROWSING_DATA = "Cleared history, cookies and site data."

        /** By the contract's keys. */
        val ALL: Map<String, String> = mapOf(
            "declined" to DECLINED, "unanswered" to UNANSWERED, "list_tabs" to LIST_TABS, "tabLine" to TAB_LINE,
            "listLine" to LIST_LINE, "switch_tab" to SWITCH_TAB, "new_tab" to NEW_TAB, "close_tab" to CLOSE_TAB,
            "close_tab_last" to CLOSE_TAB_LAST, "close_other_tabs" to CLOSE_OTHER_TABS, "open" to OPEN, "back" to BACK,
            "forward" to FORWARD, "reload" to RELOAD, "stop" to STOP, "list_favorites" to LIST_FAVORITES,
            "add_favorite" to ADD_FAVORITE, "remove_favorite" to REMOVE_FAVORITE, "open_favorite" to OPEN_FAVORITE,
            "search_history" to SEARCH_HISTORY, "open_history" to OPEN_HISTORY, "clear_history" to CLEAR_HISTORY,
            "find" to FIND, "zoom" to ZOOM, "set_site_mode" to SET_SITE_MODE, "fill_form" to FILL_FORM,
            "fill_form_problems" to FILL_FORM_PROBLEMS, "clear_browsing_data" to CLEAR_BROWSING_DATA,
        )
    }

    /** The contract's `limits`. */
    object Limits {
        /** The note's `tabs` lists at most this many entries. */
        const val TABS_CAP = 10
        /** The note quotes at most this many UTF-16 code units of the selection. */
        const val SELECTION_CAP = 500
        /** Lines a list result (favorites, history matches) shows, at most; its count is still the whole number. */
        const val LIST_CAP = 20
        /** Zoom percent the tool takes. */
        const val ZOOM_MIN = 50
        const val ZOOM_MAX = 300
        /** Longest wait for a page script (find's count, the note's form check), in seconds. */
        const val SCRIPT_DEADLINE_SECONDS = 2
    }

    val ZOOM_RANGE = Limits.ZOOM_MIN..Limits.ZOOM_MAX

    /**
     * [text]'s first [units] UTF-16 code units; a high surrogate left last is dropped, so no character is split
     * (contextNote `_selectionRule`; a Kotlin String counts the same units as Swift's `utf16`).
     */
    fun prefixUtf16(text: String, units: Int): String {
        val kept = text.take(units)
        return if (kept.isNotEmpty() && kept.last().isHighSurrogate()) kept.dropLast(1) else kept
    }

    /**
     * fill_form's `fields`: a JSON array of `{"field":…,"value":…}`, as text (the schema's type) or as an array; items
     * without a field are skipped. Null when it is missing, not a parseable array or has no usable item (`badFields`).
     */
    fun fillFields(value: Any?): List<BrowserFillField>? {
        val array = when (value) {
            is JSONArray -> value
            is String -> runCatching { JSONTokener(value).nextValue() as? JSONArray }.getOrNull()
            else -> null
        } ?: return null
        val fields = (0 until array.length()).mapNotNull { index ->
            val item = array.opt(index) as? JSONObject ?: return@mapNotNull null
            val field = scalarText(item.opt("field"))?.trim()?.ifEmpty { null } ?: return@mapNotNull null
            BrowserFillField(field, scalarText(item.opt("value")) ?: "")
        }
        return fields.ifEmpty { null }
    }

    private fun scalarText(value: Any?): String? = when (value) {
        is String -> value
        is Boolean -> value.toString()
        is Number -> value.toString()
        else -> null
    }

    /** The fill_form result (results `_fillFormRule`): the fill_form line, then the problems line when a field wasn't filled. */
    fun fillFormText(results: List<BrowserFillResult>): String {
        val filled = results.filter { it.result == BrowserFillResult.FILLED }
        val lines = mutableListOf(fill(Outcome.FILL_FORM, mapOf("count" to filled.size.toString(), "list" to filled.joinToString(", ") { it.field })))
        val problems = results.mapNotNull { r ->
            when (r.result) {
                BrowserFillResult.FILLED -> null
                BrowserFillResult.PASSWORD_FIELD -> fill(Refusal.PASSWORD_FIELD, mapOf("field" to r.field))
                BrowserFillResult.PAYMENT_FIELD -> fill(Refusal.PAYMENT_FIELD, mapOf("field" to r.field))
                else -> fill(Refusal.FIELD_NOT_FOUND, mapOf("field" to r.field))
            }
        }
        if (problems.isNotEmpty()) lines += fill(Outcome.FILL_FORM_PROBLEMS, mapOf("problems" to problems.joinToString(" ")))
        return lines.joinToString("\n")
    }

    /** `{key}` → `values[key]` in one pass (a filled-in value is never scanned again). */
    fun fill(template: String, values: Map<String, String>): String = SlidesAsk.fill(template, values)
}
