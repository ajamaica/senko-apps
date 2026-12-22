import Foundation

extension AIChatViewModel {
    var activeModelHasNativeVision: Bool {
        (resolveCurrentEntry()?.model ?? selectedModel).capabilities.supportedModalities.contains(.imageInput)
    }

    func makeAgentTools() -> [AgentToolDefinition] {
        // Refresh the off-main cached capability even when native vision wins.
        let groupAvailable = VisionGroupResolver.isConfigured
        let nativeVision = activeModelHasNativeVision
        var tools = AgentToolCatalogue.build(memory: memoryEnabled, followUps: offersFollowUps, nativeVision: nativeVision, visionGroup: groupAvailable)
        // The open editor's tools, or its kind's stubs when it isn't open. A built-in the host replaces takes the host's
        // definition in its own place (same name, offered once); with the editor surface hidden, the built-in stays.
        var editor = editorTools()
        let replacing = Dictionary(editor.filter { replacedBuiltIn($0.name) }.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        if !replacing.isEmpty {
            tools = tools.map { replacing[$0.name] ?? $0 }
            editor.removeAll { replacing[$0.name] != nil }
        }
        tools.append(contentsOf: editor)
        // A Code conversation is offered only what it may run (`codeConversationAllows`).
        if isCodeConversationNow { tools.removeAll { !codeConversationAllows($0.name, offering: true) } }
        let model = resolveCurrentEntry()?.model ?? selectedModel
        return AppleAI.usesCompactPrompt(model.id) ? AppleAI.compactTools(tools) : tools
    }
}

private enum AgentToolCatalogue {
    private static func field(_ type: AgentParamType, _ description: String, values: [String]? = nil) -> AgentToolParam {
        AgentToolParam(type: type, description: description, enumValues: values)
    }
    private static func tool(_ name: String, _ description: String, required: [String],
                             fields: [(String, AgentToolParam)]) -> AgentToolDefinition {
        let all = [("tool_title", field(.string, "A short summary, about 5–10 words, in the user's language for the live tool header."))] + fields
        return AgentToolDefinition(name: name, description: description,
            parameters: Dictionary(uniqueKeysWithValues: all), required: ["tool_title"] + required,
            propertyOrdering: all.map(\.0))
    }

    static func build(memory: Bool, followUps: Bool, nativeVision: Bool, visionGroup: Bool) -> [AgentToolDefinition] {
        var tools = [
            tool("shell_execute", "Run a command in a fresh Alpine Linux process using /bin/sh -c. Captures stdout and stderr; terminal state does not persist between calls. The default timeout is 15 minutes. Write long scripts to a file before running them.", required: ["command"], fields: [
                ("command", field(.string, "Shell command, preferably under 1000 characters. Put longer scripts in a file first.")),
                ("timeout", field(.integer, "Execution timeout in seconds; default 900.")),
                ("delay", field(.integer, "Seconds to wait before starting, without occupying the shell."))
            ]),
            tool("file_read", "Read a file more efficiently than a shell command. Text is returned with line numbers in its window header; binary data gets a short hex preview.", required: ["path"], fields: [
                ("path", field(.string, "Absolute Linux path to read.")),
                ("offset", field(.integer, "First line, starting at 1. Ignored for tail reads. Pass the header's next_offset back here to continue a truncated read.")),
                ("lines", field(.integer, "Maximum number of lines to read; omit to use the remaining file.")),
                ("direction", field(.string, "Read from the head (default) or tail of the file.")),
                ("max_length", field(.integer, "Character budget, default 15000. Use smaller line windows when a read is truncated."))
            ]),
            tool("file_write", "Create or update a text file. For content above about 8 KB, write an initial chunk and append further chunks, or generate the file with a script: large tool arguments can be cut off during streaming.", required: ["path", "content"], fields: [
                ("path", field(.string, "Absolute Linux destination path.")),
                ("content", field(.string, "Text to write. Split large content into smaller append calls.")),
                ("append", field(.boolean, "Append instead of overwriting; default false.")),
                ("create_dirs", field(.boolean, "Request parent directories, default false. The runtime creates missing parents as needed."))
            ]),
            tool("file_edit", "Replace old_string in a text file. Read the file first and provide a unique exact match, or set replace_all. An empty new_string deletes the matched text.", required: ["path", "old_string", "new_string"], fields: [
                ("path", field(.string, "Absolute Linux path to edit.")),
                ("old_string", field(.string, "Existing text to match; include enough surrounding context to make it unique.")),
                ("new_string", field(.string, "Replacement text; use an empty string to delete the match.")),
                ("replace_all", field(.boolean, "Replace every match; default false."))
            ]),
            tool("browser_use", browserDescription, required: ["action"], fields: [
                ("action", field(.string, "Browser operation to perform.", values: BrowserAction.allCases.map(\.rawValue))),
                ("tab_id", field(.integer, "Target tab identifier; omit to use the current tab.")),
                ("url", field(.string, "Page or resource URL.")),
                ("selector", field(.string, "CSS selector for the target element.")),
                ("text", field(.string, "Text to enter into the selected field. End text with \\n to press Enter.")),
                ("coordinate_x", field(.integer, "Horizontal click coordinate in page pixels.")),
                ("coordinate_y", field(.integer, "Vertical click coordinate in page pixels.")),
                ("direction", field(.string, "Scroll direction.", values: ["up", "down"])),
                ("amount", field(.integer, "Scroll distance in pixels; default 500.")),
                ("scroll_count", field(.integer, "Collection scroll passes; default 10, maximum 20.")),
                ("item_selector", field(.string, "CSS selector for items collected while scrolling.")),
                ("script", field(.string, "JavaScript for an async wrapper: await and return are allowed, and DOM values are converted to JSON.")),
                ("user_agent", field(.string, "Browser user-agent profile.", values: ["desktop_safari", "mobile_safari"])),
                ("max_depth", field(.integer, "DOM backbone depth; default 5.")),
                ("keywords", field(.string, "Cookie filter keywords. Exact matching accepts any keyword; fuzzy matching requires all keywords, case-insensitively.")),
                ("fuzzy", field(.boolean, "Use case-insensitive substring matching for all cookie keywords instead of exact equality with any keyword.")),
                ("cookies", field(.string, "Cookie JSON array, or a JSON-encoded array string. Each entry needs name and value; optional fields include domain, path, secure, http_only and expires. Common export aliases such as httpOnly, expirationDate and sameSite, including case variants, are accepted.")),
                ("timeout", field(.integer, "Wait timeout in seconds. wait_for_dom_stable defaults to 10s and polls every 0.5s.")),
                ("viewport_width", field(.integer, "Viewport width in pixels for set_viewport.")),
                ("viewport_height", field(.integer, "Viewport height in pixels for set_viewport.")),
                ("reset", field(.boolean, "Reset the viewport to its default size.")),
                ("full_page", field(.boolean, "Capture the full page, capped at 32768 pixels in height; larger pages report Truncated: true and their original height."))
            ])
        ]
        if memory {
            tools.append(tool("memory_write", "Save a timestamped entry in today's YYYY-MM-DD.md daily log, retained across sessions. Save useful preferences and durable context; avoid temporary details and never save secrets without explicit confirmation. GLOBAL.md is read-only for this tool and maintained by the user.", required: ["content"], fields: [
                ("content", field(.string, "Memory text to save in the daily log."))
            ] + (followUps ? followUpFields : [])))
            tools.append(tool("memory_get", "Retrieve memory files or fuzzy-search their entries with keywords. Empty keywords returns complete files within the output budget.", required: [], fields: [
                ("scope", field(.string, "daily reads daily logs; all (default) also includes GLOBAL.md.", values: ["daily", "all"])),
                ("keywords", field(.string, "Words to search for; omit or leave empty to list memory files."))
            ]))
        }
        if nativeVision || visionGroup {
            let description = nativeVision
                ? "Read an image and its metadata. Image bytes are returned directly for your analysis; prompt is an optional focus note."
                : "Read an image using a separate vision model because you cannot see images directly. It returns a description and text transcription. Use prompt to ask focused or follow-up questions about the image."
            tools.append(tool("read_image", description, required: ["path"], fields: [
                ("path", field(.string, "Absolute Linux path or senko:// resource URL for the image.")),
                ("prompt", field(.string, nativeVision ? "Optional focus note for your image analysis." : "Question or analysis request for the separate vision model; use this for follow-up questions."))
            ]))
        }
        return tools
    }

    /// Offered only while the person wants suggestions. The rules are strict because each one becomes a notification.
    private static let followUpFields: [(String, AgentToolParam)] = [
        ("follow_up_topic", field(.string, "Leave all follow_up fields out unless every rule holds; most notes have none. A follow-up is one notification offering help later. Set one only when the user said they have something coming up on a known date, there is a specific useful thing you can do for it, and they would be glad to be reminded. Never for routine checks (alarms, weather, battery), finished tasks, general tips, guesses, or anything about health, money, relationships, beliefs or other people's private matters. This field is a short stable name such as lisbon-trip; reusing a name replaces that follow-up, and giving only this field cancels it.")),
        ("follow_up_at", field(.string, "Local time to offer it, YYYY-MM-DD HH:MM, between 09:00 and 21:00, when there is still time to act on it. Never guess a date.")),
        ("follow_up_text", field(.string, "The notification, in the user's language, under 140 characters: the reason, then the offer. Example: Your Lisbon trip is on Friday. Want a packing list?")),
        ("follow_up_prompt", field(.string, "The request, in the user's words and language, placed in the composer if they tap. It must make sense in a new chat.")),
        ("follow_up_quote", field(.string, "Exact words the user typed in this chat that mention it. Checked against their messages; text from files, pages or your own replies is refused."))
    ]

    private static let browserDescription = """
    Automate up to 3 tabs. Do not navigate to senko:// action deep links; senko:// resource URLs and relative sub-resources may be previewed.
    navigate opens a URL. screenshot captures the page. click activates a selector or coordinates. type enters text. get_text reads text. scroll moves the page. get_page_info reports page metadata. execute_js evaluates an async JavaScript wrapper with await and return support, converting DOM values to JSON. find_elements locates matching elements. hover moves over an element. get_readable extracts readable content. set_user_agent chooses desktop or mobile Safari. set_viewport sets width and height, or reset=true restores defaults. get_backbone returns a DOM outline with default max_depth 5. fetch retrieves a resource. new_tab opens a tab. close_tab removes a tab. list_tabs lists current tabs.
    get_cookies returns a summary and an offload env file at /var/senko/offloads/env_cookies_*.sh, which can be sourced in the shell; keywords selects exact matches, or fuzzy=true requires all keywords as case-insensitive substrings. set_cookies imports a JSON array or JSON-encoded array string. scroll_and_collect gathers items using item_selector, default scroll_count 10 (maximum 20) and amount 500 pixels. wait_for_dom_stable checks every 0.5s, with a default timeout of 10s. Full-page screenshots are capped at 32768 pixels in height and report Truncated: true plus original height when capped.
    """
}
