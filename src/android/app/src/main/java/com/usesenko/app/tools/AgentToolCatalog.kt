package com.usesenko.app.tools

import com.usesenko.app.browser.BrowserAction
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.AgentToolParam
import com.usesenko.app.suggestions.SuggestionFollowUpRule

object AgentTools {
    fun makeAgentTools(
        supportsImageInput: Boolean = true,
        visionGroupConfigured: Boolean = false,
        memoryEnabled: Boolean = true,
        followUps: Boolean = false,
    ): List<AgentToolDefinition> {
        val catalog = mutableListOf(shell())
        catalog += FileReadTool.definition()
        catalog += FileWriteTool.definition()
        catalog += FileEditTool.definition()
        if (supportsImageInput || visionGroupConfigured) catalog += ReadImageTool.definition()
        catalog += browser()
        if (memoryEnabled) {
            catalog += memoryWrite(followUps)
            catalog += memoryGet()
        }
        return catalog
    }

    private class Fields {
        val parameters = linkedMapOf<String, AgentToolParam>()
        fun add(name: String, type: String, description: String, choices: List<String>? = null) {
            parameters[name] = AgentToolParam(type, description, choices)
        }
    }

    private fun schema(
        name: String,
        description: String,
        required: List<String>,
        ordering: List<String>,
        fields: Fields.() -> Unit,
    ): AgentToolDefinition = AgentToolDefinition(
        name, description, Fields().apply(fields).parameters, required, ordering,
    )

    private fun shell() = schema(
        "shell_execute",
        "Execute a command in an isolated Linux process (Alpine Linux, aarch64). The command runs via /bin/sh -c with stdout and stderr merged. Each invocation spawns a fresh process — there is no shared terminal session. Default timeout is 15 minutes.",
        listOf("tool_title", "command"),
        listOf("tool_title", "command", "timeout", "delay"),
    ) {
        add("tool_title", "string", "A concise 5-10 word summary of what this tool call does, shown to the user (e.g. 'Install Python data analysis packages', 'List files in home directory'). Use the same language as the user.")
        add("command", "string", "The shell command to execute. Supports multi-line commands directly — no special escaping needed. Keep under 1000 chars; for longer scripts, write to a file with file_write first, then run it.")
        add("timeout", "integer", "Timeout in seconds (default: 900). Use a larger value for long-running commands like package installs.")
        add("delay", "integer", "Delay in seconds before execution begins. The tool blocks the agent flow during this wait WITHOUT occupying the shell, so other concurrent tasks can use it. Use this instead of sleep commands to avoid resource contention.")
    }

    private fun browser() = schema(
        "browser_use",
        "Control a web browser with up to 3 tabs. Do NOT use this tool for senko:// action URLs (open_terminal, views, settings) — those are app deep links, use Markdown links in chat instead. The browser supports both web URLs and senko:// resource URLs. Use senko:// URLs to preview session files (e.g. navigate to senko://workspace/index.html). Sub-resources (JS, CSS, images, fonts) referenced via senko:// absolute paths or relative paths within HTML pages resolve correctly. Use navigate to open URLs, screenshot to see the page (returns an image), click/type to interact with elements, get_text/get_readable to extract content, scroll to navigate long pages, scroll_and_collect to scroll through infinite-scroll/virtual-rendered pages (like Twitter/X timelines) and accumulate unique content items across scroll positions in a single call, find_elements to discover interactive elements, get_page_info for page metadata, get_backbone to get a structural overview of the page DOM as a simplified tree, fetch to download files/resources using the page's session (returns metadata and a senko:// URL), new_tab to open an additional tab, close_tab to close a tab, and list_tabs to see all open tabs. Use set_viewport with viewport_width + viewport_height to override the viewport for the current session (e.g. before screenshotting a 1920×1080 HTML composition that would otherwise be cropped to the phone viewport); pass reset=true to drop the session override and fall back to the global browser setting. Use get_cookies to retrieve cookies for the current page URL / current site root domain only (including HttpOnly cookies). get_cookies supports optional 'keywords' (filter by cookie name) and 'fuzzy' (true=contains match, false=exact match, default true). It returns only a summary and an offload env file path — raw cookie values are NOT included in the tool response. To reuse cookies in shell commands: `. /var/senko/offloads/env_cookies_xxx.sh && command`. You may define alias variables when needed. Use set_cookies to write cookies into the current page's cookie store via the native cookie store (so even HttpOnly cookies, which JS cannot set, land). Pass a 'cookies' array of objects, each with name + value (required) and optional domain (defaults to the current page host), path (defaults to '/'), secure, http_only, and expires (Unix timestamp in seconds; omit for a session cookie). Use wait_for_dom_stable to wait until the page DOM stops changing (useful after navigation or interactions that trigger async data loading — polls every 0.5s, resolves when mutation rate gradient is stable for 3+ intervals, default timeout 10s). Use tab_id to target a specific tab (defaults to the most recently used tab).",
        listOf("tool_title", "action"),
        listOf("tool_title", "action", "tab_id", "url", "selector", "text", "coordinate_x", "coordinate_y", "direction", "amount", "scroll_count", "item_selector", "script", "user_agent", "max_depth", "keywords", "fuzzy", "cookies", "timeout", "viewport_width", "viewport_height", "reset"),
    ) {
        add("tool_title", "string", "A concise 5-10 word summary of what this tool call does, shown to the user (e.g. 'Open Wikipedia homepage', 'Take screenshot of current page'). Use the same language as the user.")
        add("action", "string", "The browser action to perform", BrowserAction.entries.map { it.value })
        add("url", "string", "URL to navigate to (for navigate action) or resource to download (for fetch action)")
        add("selector", "string", "CSS selector for targeting elements (click, type, get_text, scroll, hover, find_elements). For scroll: specify a scrollable container to scroll (e.g. 'div.timeline'); if omitted, auto-detects the best scrollable element.")
        add("text", "string", "Text to type (for type action). End text with \\n to press Enter.")
        add("coordinate_x", "integer", "X coordinate for click (alternative to selector)")
        add("coordinate_y", "integer", "Y coordinate for click (alternative to selector)")
        add("direction", "string", "Scroll direction", listOf("up", "down"))
        add("amount", "integer", "Scroll amount in pixels (default: 500)")
        add("script", "string", "JavaScript code to execute (for execute_js action). The script runs inside an async function wrapper — `await` and top-level `return` are both supported (e.g. `var r = await fetch(url); return await r.json()`).")
        add("user_agent", "string", "User agent profile to switch to", listOf("desktop_chrome", "mobile_chrome"))
        add("max_depth", "integer", "Maximum tree depth for get_backbone (default: 5)")
        add("scroll_count", "integer", "Number of scroll steps for scroll_and_collect (default: 10, max: 20). Each step scrolls by 'amount' pixels and waits for new content.")
        add("item_selector", "string", "CSS selector for individual content items in scroll_and_collect (e.g. 'article', '[data-testid=\"tweet\"]'). If omitted, auto-detects repeated elements.")
        add("tab_id", "integer", "Target tab ID (optional, defaults to most recently used tab). Use list_tabs to see available tabs.")
        add("keywords", "string", "Filter cookies by name (for get_cookies). A space-separated string or array of strings. With fuzzy=true (default), ALL keywords must appear in the cookie name (case-insensitive). With fuzzy=false, cookie name must exactly equal any one of the provided keywords (case-insensitive). Omit to return all cookies for the current site.")
        add("fuzzy", "boolean", "Whether keyword matching is fuzzy (contains-all) or exact-any (for get_cookies, default: true).")
        add("cookies", "string", "For set_cookies: a JSON array of cookie objects to write. Pass it as a JSON array (a JSON-encoded string of the array is also accepted). Each object: {\"name\": str (required), \"value\": str (required), \"domain\": str (optional, defaults to current page host), \"path\": str (optional, defaults to \"/\"), \"secure\": bool (optional), \"http_only\": bool (optional — sets an HttpOnly cookie that JS cannot read/set), \"expires\": int (optional, Unix timestamp in seconds; omit for a session cookie)}. Field-name variants from common cookie exports are accepted: httpOnly (=http_only), expirationDate (=expires), sameSite, and case/camel variants — so you can paste cookies verbatim from browser extensions (EditThisCookie / Cookie-Editor) or Playwright/Puppeteer storage.")
        add("timeout", "integer", "Timeout in seconds for wait_for_dom_stable (default: 10). The action polls every 0.5s and resolves when DOM mutation rate stabilizes.")
        add("viewport_width", "integer", "Viewport width in CSS pixels for set_viewport (e.g. 1920). Required together with viewport_height unless reset=true.")
        add("viewport_height", "integer", "Viewport height in CSS pixels for set_viewport (e.g. 1080). Required together with viewport_width unless reset=true.")
        add("reset", "boolean", "For set_viewport: when true, clear the session-level viewport override and fall back to the global browser setting.")
    }

    /** [followUps]: offered only while the person wants suggestions. The rules are strict because each one becomes a notification. */
    private fun memoryWrite(followUps: Boolean) = schema(
        "memory_write",
        "Write a memory entry to today's daily log (YYYY-MM-DD.md). Memories persist across all sessions. Each entry is prepended with a timestamp. Save: user preferences, recurring patterns, key facts, project conventions, reusable knowledge. Avoid saving passwords, API keys, tokens, or secrets unless the user explicitly confirms after being warned. Keep entries concise and general-purpose. This tool never writes GLOBAL.md.",
        listOf("tool_title", "content"),
        listOf("tool_title", "content") + if (followUps) SuggestionFollowUpRule.fields else emptyList(),
    ) {
        add("tool_title", "string", "A concise 5-10 word summary of what this tool call does, shown to the user (e.g. 'Save user preference for Python', 'Note today's project context'). Use the same language as the user.")
        add("content", "string", "The memory content to write. Use concise Markdown with a short heading (## Topic) and context about what was done/learned.")
        if (followUps) {
            add(SuggestionFollowUpRule.TOPIC, "string", "Leave all follow_up fields out unless every rule holds; most notes have none. A follow-up is one notification offering help later. Set one only when the user said they have something coming up on a known date, there is a specific useful thing you can do for it, and they would be glad to be reminded. Never for routine checks (alarms, weather, battery), finished tasks, general tips, guesses, or anything about health, money, relationships, beliefs or other people's private matters. This field is a short stable name such as lisbon-trip; reusing a name replaces that follow-up, and giving only this field cancels it.")
            add(SuggestionFollowUpRule.AT, "string", "Local time to offer it, YYYY-MM-DD HH:MM, between 09:00 and 21:00, when there is still time to act on it. Never guess a date.")
            add(SuggestionFollowUpRule.TEXT, "string", "The notification, in the user's language, under 140 characters: the reason, then the offer. Example: Your Lisbon trip is on Friday. Want a packing list?")
            add(SuggestionFollowUpRule.PROMPT, "string", "The request, in the user's words and language, placed in the composer if they tap. It must make sense in a new chat.")
            add(SuggestionFollowUpRule.QUOTE, "string", "Exact words the user typed in this chat that mention it. Checked against their messages; text from files, pages or your own replies is refused.")
        }
    }

    private fun memoryGet() = schema(
        "memory_get",
        "Retrieve memories from persistent storage. Supports keyword-based fuzzy search across memory files. Returns matching lines with surrounding context. Use this to recall previous knowledge, user preferences, or past notes.",
        listOf("tool_title"),
        listOf("tool_title", "scope", "keywords"),
    ) {
        add("tool_title", "string", "A concise 5-10 word summary of what this tool call does, shown to the user (e.g. 'Recall user preferences', 'Search past notes'). Use the same language as the user.")
        add("scope", "string", "Memory scope to search: 'daily' for daily logs only, 'all' for daily logs + GLOBAL.md.", listOf("daily", "all"))
        add("keywords", "string", "Space-separated keywords for fuzzy matching (e.g. 'python preference' or 'API key setup'). All keywords must appear in a line or its surrounding context for a match. Leave empty to return full memory files.")
    }

}
