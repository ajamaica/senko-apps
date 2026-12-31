import Foundation

/// Ask Senko in the Browser (spec 2026-11-25 §4.1, §4.3): the `senko_browser` tool, its prompt section, the context
/// note's lines, the refusals and the results, word for word src/shared/browser/agent-prompts.json (BrowserAskTests
/// compares them; Android: browser/ask/BrowserAsk.kt). Said to the model, so not localized.
enum BrowserAsk {
    static let toolName = "senko_browser"

    /// Every action, in the contract's order.
    static let actions = [
        "list_tabs", "switch_tab", "new_tab", "close_tab", "close_other_tabs", "open", "back", "forward", "reload", "stop",
        "list_favorites", "add_favorite", "remove_favorite", "open_favorite", "search_history", "open_history",
        "clear_history", "find", "zoom", "set_site_mode", "fill_form", "clear_browsing_data",
    ]

    static let tool = AgentToolDefinition(
        name: toolName,
        description: "Control the user's browser: tabs, navigation, favorites, history, find, zoom, site mode, form filling "
            + "and clearing data. action is list_tabs, switch_tab, new_tab, close_tab, close_other_tabs, open, back, forward, "
            + "reload, stop, list_favorites, add_favorite, remove_favorite, open_favorite, search_history, open_history, "
            + "clear_history, find, zoom, set_site_mode, fill_form or clear_browsing_data.",
        parameters: [
            "action": AgentToolParam(
                type: .string,
                description: "list_tabs, switch_tab, new_tab, close_tab, close_other_tabs, open, back, forward, reload, stop, "
                    + "list_favorites, add_favorite, remove_favorite, open_favorite, search_history, open_history, "
                    + "clear_history, find, zoom, set_site_mode, fill_form or clear_browsing_data",
                enumValues: actions),
            "id": AgentToolParam(
                type: .integer,
                description: "switch_tab, close_tab: the tab id from list_tabs or the context note (close_tab defaults to the front tab)"),
            "url": AgentToolParam(
                type: .string,
                description: "new_tab, add_favorite, remove_favorite, open_favorite, open_history: a page address "
                    + "(add_favorite defaults to the front page)"),
            "url_or_query": AgentToolParam(type: .string, description: "open: an address, or words to search for"),
            "title": AgentToolParam(type: .string, description: "add_favorite: the favorite's name (defaults to the page title)"),
            "new_tab": AgentToolParam(type: .boolean, description: "open_favorite, open_history: open in a new tab instead of the front tab"),
            "query": AgentToolParam(type: .string, description: "search_history: words to look for in titles and addresses"),
            "days": AgentToolParam(type: .integer, description: "search_history: only visits from the last this many days"),
            "text": AgentToolParam(type: .string, description: "find: the text to find on the page"),
            "percent": AgentToolParam(type: .integer, description: "zoom: 50 to 300"),
            "mode": AgentToolParam(type: .string, description: "set_site_mode: desktop or mobile sites, for every tab",
                                   enumValues: ["desktop", "mobile"]),
            "fields": AgentToolParam(
                type: .string,
                description: "fill_form: a JSON array of {\"field\":\"Email\",\"value\":\"a@b.co\"}; field is a label, "
                    + "placeholder, name or CSS selector"),
        ],
        required: ["action"],
        propertyOrdering: ["action", "id", "url", "url_or_query", "title", "new_tab", "query", "days", "text", "percent",
                           "mode", "fields"])

    static let promptSection = """
        You are in the user's browser. The front tab is the one they mean unless they name another.
        - senko_browser: tabs, navigation, favorites, history, find, zoom, site mode and clearing data.
        - browser_use: reading and acting on the page.
        - senko_browser fill_form fills several fields at once. It never submits the form.
        - Never type passwords or card numbers. Ask the user to enter them.
        - To buy something: fill the cart, go to checkout as a guest and stop before a payment method is chosen, then show a checkout card. Fill contact and delivery details only if the user gave them or they are in memory. Never tap pay, buy or place order, never choose a wallet, never sign in. After a checkout card, leave the browser alone until the user answers.
        - Submitting a form, paying, signing in, running scripts, sending data, closing other tabs and clearing history \
        or data need the user's OK. The tool shows the user a confirmation itself: call it, don't ask in chat first.
        - If the result says the user declined or didn't answer, say so and don't retry.
        - Tab ids come from list_tabs or the context note.
        """

    /// The context note's lines (agent-prompts.json `contextNote`): front, tabs, form, then selection, one per line.
    enum Note {
        static let front = "Front tab {id}: {title} — {url}{loading}"
        static let tabs = "Open tabs ({count}): {list}"
        static let loading = " (loading)"
        static let form = "This page has a form."
        static let selection = "Selected on the page: \"{text}\""
        static let closed = "The Browser is closed."
        /// Follows the tenth entry of `tabs` when more tabs are open.
        static let moreTabs = ", …"
    }

    /// The tool's refusals (agent-prompts.json `refusals`).
    enum Refusal {
        static let unknownAction = "Unknown action. Use list_tabs, switch_tab, new_tab, close_tab, close_other_tabs, open, "
            + "back, forward, reload, stop, list_favorites, add_favorite, remove_favorite, open_favorite, search_history, "
            + "open_history, clear_history, find, zoom, set_site_mode, fill_form or clear_browsing_data."
        static let noSuchTab = "No tab has that id. Use list_tabs."
        static let tooManyTabs = "No more tabs can open. Close one first with close_tab."
        static let badUrl = "That isn't a page address I can open. Use open with a full address or search words."
        static let badFields = "fill_form needs fields: a JSON array of {\"field\":…,\"value\":…}."
        static let passwordField = "{field} is a password field, which I can't fill. Ask the user to type it."
        static let paymentField = "{field} is a payment card field, which I can't fill. Ask the user to enter them."
        static let notFound = "Nothing matched {what}."
        static let noEarlierPage = "Tab {id} has no earlier page."
        static let noLaterPage = "Tab {id} has no later page."
        static let fieldNotFound = "No field matched {field}."
        static let missingParam = "{action} needs {param}."
        static let zoomRange = "zoom needs percent from 50 to 300."
        static let closed = "The Browser is closed. Ask the user to open it."
    }

    /// The tool's results (agent-prompts.json `results`).
    enum Outcome {
        static let declined = "The user didn't allow this."
        static let unanswered = "The user didn't answer, so this didn't happen."
        static let listTabs = "{count} open tabs. Front tab {frontId}.\n{list}"
        static let tabLine = "Tab {id}: {title} — {url}{loading}"
        static let listLine = "{title} — {url}"
        static let switchTab = "Switched to tab {id}: {title}."
        static let newTab = "Opened tab {id}: {title}."
        static let closeTab = "Closed tab {id}. Front tab is now {frontId}: {frontTitle}."
        static let closeTabLast = "Closed tab {id}. No tabs are open."
        static let closeOtherTabs = "Closed {count} other tabs. Front tab is {frontId}: {frontTitle}."
        static let open = "Opened {url} in tab {id}: {title}."
        static let back = "Went back to {url} in tab {id}: {title}."
        static let forward = "Went forward to {url} in tab {id}: {title}."
        static let reload = "Reloaded tab {id}: {title}."
        static let stop = "Stopped loading tab {id}."
        static let listFavorites = "{count} favorites.\n{list}"
        static let addFavorite = "Added {title} ({url}) to favorites."
        static let removeFavorite = "Removed {url} from favorites."
        static let openFavorite = "Opened favorite {url} in tab {id}: {title}."
        static let searchHistory = "{count} history matches.\n{list}"
        static let openHistory = "Opened {url} from history in tab {id}: {title}."
        static let clearHistory = "Cleared the browsing history."
        static let find = "Found {count} matches for \"{text}\" on the page."
        static let zoom = "Set zoom to {percent}% on tab {id}."
        static let setSiteMode = "Switched all tabs to {mode} sites and reloaded them."
        static let fillForm = "Filled {count} fields: {list}. Not submitted."
        static let fillFormProblems = "Not filled: {problems}"
        static let clearBrowsingData = "Cleared history, cookies and site data."

        /// By the contract's keys.
        static let all: [String: String] = [
            "declined": declined, "unanswered": unanswered, "list_tabs": listTabs, "tabLine": tabLine, "listLine": listLine, "switch_tab": switchTab,
            "new_tab": newTab, "close_tab": closeTab, "close_tab_last": closeTabLast, "close_other_tabs": closeOtherTabs,
            "open": open, "back": back, "forward": forward, "reload": reload, "stop": stop,
            "list_favorites": listFavorites, "add_favorite": addFavorite, "remove_favorite": removeFavorite,
            "open_favorite": openFavorite, "search_history": searchHistory, "open_history": openHistory,
            "clear_history": clearHistory, "find": find, "zoom": zoom, "set_site_mode": setSiteMode,
            "fill_form": fillForm, "fill_form_problems": fillFormProblems, "clear_browsing_data": clearBrowsingData,
        ]
    }

    /// The contract's `limits`.
    enum Limits {
        /// The note's `tabs` lists at most this many entries.
        static let tabsCap = 10
        /// The note quotes at most this many UTF-16 code units of the selection.
        static let selectionCap = 500
        /// Lines a list result (favorites, history matches) shows, at most; its count is still the whole number.
        static let listCap = 20
        /// Zoom percent the tool takes.
        static let zoomMin = 50
        static let zoomMax = 300
        /// Longest wait for a page script (find's count, the note's form check), in seconds.
        static let scriptDeadlineSeconds = 2
    }

    static var zoomRange: ClosedRange<Int> { Limits.zoomMin...Limits.zoomMax }

    /// `text`'s first `units` UTF-16 code units; a lead surrogate left last is dropped, so no character is split
    /// (contextNote `_selectionRule`; Kotlin's `take` counts the same units).
    static func prefixUTF16(_ text: String, _ units: Int) -> String {
        var kept = Array(text.utf16.prefix(units))
        if let last = kept.last, UTF16.isLeadSurrogate(last) { kept.removeLast() }
        return String(decoding: kept, as: UTF16.self)
    }

    // MARK: fill_form

    /// fill_form's `fields`: a JSON array of `{"field":…,"value":…}`, as text (the schema's type) or as an array; items
    /// without a field are skipped. nil when it is missing, not a parseable array or has no usable item (`badFields`).
    static func fillFields(_ value: Any?) -> [BrowserFillField]? {
        var items: Any? = value
        if let text = value as? String {
            items = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
        }
        guard let array = items as? [Any] else { return nil }
        let fields = array.compactMap { item -> BrowserFillField? in
            guard let object = item as? [String: Any], let field = scalarText(object["field"])?
                .trimmingCharacters(in: .whitespacesAndNewlines), !field.isEmpty else { return nil }
            return BrowserFillField(field: field, value: scalarText(object["value"]) ?? "")
        }
        return fields.isEmpty ? nil : fields
    }

    private static func scalarText(_ value: Any?) -> String? {
        switch value {
        case let s as String: return s
        case let n as NSNumber: return CFGetTypeID(n) == CFBooleanGetTypeID() ? (n.boolValue ? "true" : "false") : n.stringValue
        default: return nil
        }
    }

    /// The fill_form result (results `_fillFormRule`): the fill_form line, then the problems line when a field wasn't
    /// filled.
    static func fillFormText(_ results: [BrowserFillResult]) -> String {
        let filled = results.filter { $0.result == BrowserFillResult.filled }
        var lines = [fill(Outcome.fillForm, ["count": String(filled.count), "list": filled.map(\.field).joined(separator: ", ")])]
        let problems = results.compactMap { r -> String? in
            switch r.result {
            case BrowserFillResult.filled: return nil
            case BrowserFillResult.passwordField: return fill(Refusal.passwordField, ["field": r.field])
            case BrowserFillResult.paymentField: return fill(Refusal.paymentField, ["field": r.field])
            default: return fill(Refusal.fieldNotFound, ["field": r.field])
            }
        }
        if !problems.isEmpty { lines.append(fill(Outcome.fillFormProblems, ["problems": problems.joined(separator: " ")])) }
        return lines.joined(separator: "\n")
    }

    /// `{key}` → `values[key]` in one pass (a filled-in value is never scanned again).
    static func fill(_ template: String, _ values: [String: String]) -> String { SlidesAsk.fill(template, values) }
}

/// One fill_form field: a label, placeholder, name or CSS selector, and the value to put in it.
struct BrowserFillField: Equatable {
    let field: String
    let value: String
}

/// What the fill script did with one field (src/shared/browser/fixtures/fill-form-cases.json): `result` is `filled`
/// (with the field's value after the fill), `notFound`, `passwordField` or `paymentField`. Android twin:
/// browser/BrowserFormFill.kt.
struct BrowserFillResult: Decodable, Equatable {
    static let filled = "filled", notFound = "notFound", passwordField = "passwordField", paymentField = "paymentField"

    let field: String
    let result: String
    let value: String?

    /// The script's `{"results":[…]}`, or nil when it isn't that.
    static func decode(_ json: String?) -> [BrowserFillResult]? {
        struct Reply: Decodable { let results: [BrowserFillResult] }
        guard let json else { return nil }
        return try? JSONDecoder().decode(Reply.self, from: Data(json.utf8)).results
    }
}
