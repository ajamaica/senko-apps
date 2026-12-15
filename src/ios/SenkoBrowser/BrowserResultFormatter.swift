import Foundation

/// Turns a page script's JSON result into model-facing text (browser-
/// automation spec §4.4–§4.14). Page output is untrusted: every field is read
/// with a type check, and nothing here traps on a malformed shape.
enum BrowserResultFormatter {

    /// Longest text shown for `get_text` / `get_readable`.
    static let maxTextChars = 10_000
    /// Longest click text shown.
    static let maxClickTextChars = 200
    /// Nesting at which the backbone renderer stops.
    static let maxBackboneNesting = 64

    /// Parses a script's completion value (a JSON string, or an already
    /// bridged dictionary) and formats it. `{"error": …}` becomes an error
    /// result; anything unparseable is returned as plain text.
    static func result(fromScript value: Any?) -> BrowserActionResult {
        guard let dict = dictionary(from: value) else {
            if let s = value as? String { return BrowserActionResult(text: s) }
            return .error("The page script returned no result")
        }
        if let message = dict["error"] as? String { return .error(message) }
        return BrowserActionResult(text: text(for: dict))
    }

    static func dictionary(from value: Any?) -> [String: Any]? {
        if let dict = value as? [String: Any] { return dict }
        guard let s = value as? String, let data = s.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Text for a successful script result, chosen by its keys.
    static func text(for d: [String: Any]) -> String {
        if d["backbone"] is [Any] { return backbone(d) }
        if d["itemsCollected"] != nil, d["items"] is [Any] { return collected(d) }
        if bool(d["clicked"]) == true { return clicked(d) }
        if bool(d["typed"]) == true { return typed(d) }
        if bool(d["scrolled"]) == true { return scrolled(d) }
        if bool(d["hovered"]) == true { return hovered(d) }
        if d["elements"] is [Any] { return found(d) }
        if d["text"] is String, d["length"] != nil { return pageText(d) }
        return generic(d)
    }

    // MARK: - Per-shape text

    static func clicked(_ d: [String: Any]) -> String {
        var lines = ["Clicked <\(string(d["tag"]) ?? "?")>"]
        if let x = number(d["x"]), let y = number(d["y"]) { lines.append("  Position: (\(x), \(y))") }
        if let t = string(d["text"]), !t.isEmpty { lines.append("  Text: \(String(t.prefix(maxClickTextChars)))") }
        return lines.joined(separator: "\n")
    }

    static func hovered(_ d: [String: Any]) -> String {
        var lines = ["Hovered <\(string(d["tag"]) ?? "?")>"]
        if let t = string(d["text"]), !t.isEmpty { lines.append("  Text: \(String(t.prefix(maxClickTextChars)))") }
        return lines.joined(separator: "\n")
    }

    static func typed(_ d: [String: Any]) -> String {
        "Typed \(number(d["length"]) ?? "0") chars into \(string(d["selector"]) ?? "")"
    }

    static func scrolled(_ d: [String: Any]) -> String {
        var lines = ["Scrolled \(string(d["direction"]) ?? "down") \(number(d["amount"]) ?? "0")px"]
        if let v = number(d["scrollY"]) { lines.append("  Scroll Y: \(v)") }
        if let v = number(d["scrollHeight"]) { lines.append("  Page height: \(v)") }
        if let v = number(d["viewportHeight"]) { lines.append("  Viewport height: \(v)") }
        return lines.joined(separator: "\n")
    }

    static func pageText(_ d: [String: Any]) -> String {
        let text = string(d["text"]) ?? ""
        var lines: [String] = []
        if let title = string(d["title"]), !title.isEmpty { lines.append("Title: \(title)") }
        lines.append("Text (\(number(d["length"]) ?? String(text.count)) chars):")
        lines.append(String(text.prefix(maxTextChars)))
        return lines.joined(separator: "\n")
    }

    static func found(_ d: [String: Any]) -> String {
        let elements = (d["elements"] as? [Any]) ?? []
        var lines = ["Found \(number(d["count"]) ?? String(elements.count)) element(s) (showing \(number(d["shown"]) ?? String(elements.count))):"]
        for case let e as [String: Any] in elements {
            var line = "  [\(number(e["index"]) ?? "?")] <\(string(e["tag"]) ?? "?")>"
            if let id = string(e["id"]), !id.isEmpty { line += " #\(id)" }
            if let t = string(e["text"]), !t.isEmpty { line += " \"\(String(t.prefix(80)))\"" }
            if let href = string(e["href"]), !href.isEmpty { line += " → \(href)" }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    static func collected(_ d: [String: Any]) -> String {
        let items = ((d["items"] as? [Any]) ?? []).compactMap { $0 as? String }
        var lines = [
            "Collected \(number(d["itemsCollected"]) ?? String(items.count)) unique items "
                + "(\(number(d["totalItemsSeen"]) ?? "0") total seen) over \(number(d["scrollSteps"]) ?? "0") scroll steps",
            "  Item selector: \(string(d["itemSelector"]) ?? "")",
            "  Final scroll position: \(number(d["scrollPosition"]) ?? "0")",
        ]
        if !items.isEmpty {
            lines.append("")
            for (i, item) in items.enumerated() { lines.append("[\(i + 1)] \(collapseBlankLines(item))") }
        }
        return lines.joined(separator: "\n")
    }

    /// Generic result: one indented `key: value` line per key, sorted.
    static func generic(_ d: [String: Any]) -> String {
        d.keys.sorted().map { "  \($0): \(render(d[$0]))" }.joined(separator: "\n")
    }

    // MARK: - Backbone

    static func backbone(_ d: [String: Any]) -> String {
        var lines = ["Page backbone: \(number(d["nodeCount"]) ?? "0") nodes, depth \(number(d["depth"]) ?? "0"), "
                     + "\(number(d["merged"]) ?? "0") merged"]
        for case let node as [String: Any] in (d["backbone"] as? [Any]) ?? [] {
            renderNode(node, level: 0, into: &lines)
        }
        return lines.joined(separator: "\n")
    }

    private static func renderNode(_ n: [String: Any], level: Int, into lines: inout [String]) {
        let pad = String(repeating: "  ", count: level)
        guard level < maxBackboneNesting else {
            lines.append(pad + "… (nesting deeper than \(maxBackboneNesting) levels not shown)")
            return
        }
        var head = pad + "<\(string(n["tag"]) ?? "?")>"
        if let id = string(n["id"]), !id.isEmpty { head += " #\(id)" }
        if let cls = string(n["cls"]), !cls.isEmpty { head += " ." + cls.replacingOccurrences(of: " ", with: ".") }
        if let role = string(n["role"]), !role.isEmpty { head += " [\(role)]" }
        head += " | \(string(n["sel"]) ?? "") | \(string(n["rect"]) ?? "")"
        lines.append(head)
        let detail = pad + "  "
        if let t = string(n["text"]), !t.isEmpty { lines.append(detail + "\"\(t)\"") }
        if let h = string(n["href"]), !h.isEmpty { lines.append(detail + "→ \(h)") }
        if let img = string(n["img"]), !img.isEmpty { lines.append(detail + "img: \(img)") }
        if let input = string(n["input"]), !input.isEmpty { lines.append(detail + "input: \(input)") }
        for case let child as [String: Any] in (n["children"] as? [Any]) ?? [] {
            renderNode(child, level: level + 1, into: &lines)
        }
    }

    // MARK: - DOM change summary (post-action settle, §4.1)

    /// One line describing what a visual action changed. `summary` is the
    /// settle script's read-out; nil (script failed) → empty string.
    static func domChangeLine(_ summary: [String: Any]?) -> String {
        guard let s = summary else { return "" }
        let total = int(s["mutations"]) ?? 0
        guard total > 0 else { return "DOM: no changes detected" }
        var parts = ["DOM: \(total) mutations"]
        if let from = string(s["startURL"]), let to = string(s["url"]), !to.isEmpty, from != to {
            parts.append("navigated to \(to)")
        }
        if let added = s["added"] as? [String: Any], !added.isEmpty {
            var tags: [(tag: String, count: Int)] = []
            for (tag, value) in added { if let n = int(value) { tags.append((tag, n)) } }
            tags.sort { a, b in a.count != b.count ? a.count > b.count : a.tag < b.tag }
            let top: [String] = tags.prefix(5).map { "\($0.count) \($0.tag)" }
            if !top.isEmpty { parts.append("added " + top.joined(separator: ", ")) }
        }
        if let removed = int(s["removed"]), removed > 0 { parts.append("removed \(removed) nodes") }
        let attrs = int(s["attributes"]) ?? 0, texts = int(s["texts"]) ?? 0
        if attrs > 0 || texts > 0 { parts.append("\(attrs) attribute and \(texts) text updates") }
        let newTexts = ((s["newTexts"] as? [Any]) ?? []).compactMap { $0 as? String }.prefix(3)
        if !newTexts.isEmpty { parts.append("new text: " + newTexts.joined(separator: " | ")) }
        if let title = string(s["title"]), !title.isEmpty { parts.append("title: \(title)") }
        return parts.joined(separator: "; ")
    }

    // MARK: - Value helpers

    static func string(_ v: Any?) -> String? { v as? String }

    static func bool(_ v: Any?) -> Bool? {
        guard let n = v as? NSNumber, BrowserInputField.isBoolean(n) else { return nil }
        return n.boolValue
    }

    /// Integral numbers as integers; never traps on NaN, infinity or huge
    /// values.
    static func int(_ v: Any?) -> Int? {
        guard let n = v as? NSNumber, !BrowserInputField.isBoolean(n) else { return nil }
        return BrowserInputField.integer(from: n) ?? {
            let d = n.doubleValue
            guard d.isFinite else { return nil }
            return Int(exactly: d.rounded()) // fractional: nearest
        }()
    }

    /// A number as display text: integral values without a fraction.
    static func number(_ v: Any?) -> String? {
        guard let n = v as? NSNumber, !BrowserInputField.isBoolean(n) else { return nil }
        if let i = BrowserInputField.integer(from: n) { return String(i) }
        let d = n.doubleValue
        return d.isFinite ? String(d) : nil
    }

    static func render(_ v: Any?) -> String {
        switch v {
        case nil, is NSNull: return "null"
        case let s as String: return s
        case let n as NSNumber:
            if BrowserInputField.isBoolean(n) { return n.boolValue ? "true" : "false" }
            return number(n) ?? String(describing: n)
        default:
            return BrowserJSReturn.stringify(v)
        }
    }

    /// Runs of 3+ newlines become 2.
    static func collapseBlankLines(_ s: String) -> String {
        s.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
    }
}
