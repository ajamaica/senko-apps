import Foundation

/// The `spreadsheet` card: the fence `senko-sheets` prints after create, edit and export, and its
/// parsing (src/shared/blocks/spreadsheet/README.md). The model pastes it, so it is untrusted text.
/// Android mirror: office/sheets/agent/SheetsCard.kt.
enum SheetsCard {
    static let language = "spreadsheet"
    static let maxBytes = 4096
    static let maxTitle = 120
    static let maxRows = 5
    static let maxCols = 4
    /// Each preview cell's text, in code points.
    static let maxCell = 40
    static let maxSheets = 10_000
    /// A sheet name's longest (Excel's rule), in code points.
    static let maxSheet = 31
    static let folder = DocsCard.folder

    struct Card: Equatable {
        var path: String
        var title: String
        var sheets: Int?
        /// The sheet the card shows (Open shows it).
        var sheet: String?
        /// The previewed range, A1.
        var range: String?
        /// Up to 5 rows of up to 4 display texts.
        var preview: [[String]]

        var fileName: String { String(path.dropFirst(SheetsCard.folder.count)) }
        /// What Open passes to `openURL`.
        var link: String { DocsCard.linkPrefix + DocsCard.percentEncoded(fileName) }
    }

    // MARK: The fence

    /// The fence for `card`, keys in a fixed order (v, path, title, sheets, sheet, range, preview).
    /// A body over 4 KiB drops its preview to fit.
    static func fence(_ card: Card) -> String {
        let full = body(card)
        var trimmed = card
        trimmed.preview = []
        return "```\(language)\n\(full.utf8.count <= maxBytes ? full : body(trimmed))\n```"
    }

    private static func body(_ card: Card) -> String {
        var json = "{\"v\":1,\"path\":\"\(DocsCard.quoted(card.path))\",\"title\":\"\(DocsCard.quoted(card.title))\""
        if let sheets = card.sheets { json += ",\"sheets\":\(sheets)" }
        if let sheet = card.sheet { json += ",\"sheet\":\"\(DocsCard.quoted(cut(sheet, maxSheet)))\"" }
        if let range = card.range { json += ",\"range\":\"\(DocsCard.quoted(range))\"" }
        if !card.preview.isEmpty {
            json += ",\"preview\":[" + card.preview.map { row in
                "[" + row.map { "\"\(DocsCard.quoted($0))\"" }.joined(separator: ",") + "]"
            }.joined(separator: ",") + "]"
        }
        json += "}"
        return json
    }

    /// The card of `url` as `engine` holds it now: its sheet count, and `sheet`, `range` and `preview`
    /// from the summary's `preview` (the first changed range's top-left 5 by 4 cells, agent.md
    /// "summarize"). Without one, they are left out (agent.md "The card").
    @MainActor
    static func fence(for url: URL, engine: SheetsEngine, summary: [String: Any]?) async -> String {
        await fence(card(for: url, engine: engine, summary: summary))
    }

    @MainActor
    static func card(for url: URL, engine: SheetsEngine, summary: [String: Any]?) async -> Card {
        let name = DocsCard.precomposed(url.lastPathComponent)
        var card = Card(path: folder + name, title: title((name as NSString).deletingPathExtension), sheets: nil, sheet: nil,
                        range: nil, preview: [])
        card.sheets = (try? await engine.sheets())?.sheets.count
        if let preview = summary?["preview"] as? [String: Any], let cells = preview["cells"] as? [[Any]] {
            card.sheet = preview["name"] as? String
            card.range = preview["range"] as? String
            card.preview = rows(cells)
        }
        return card
    }

    /// An export's card: `sheets`, and a `read` reply in grid form (agent.md "export").
    static func card(_ url: URL, sheets: Int?, read: [String: Any]?) -> Card {
        let name = DocsCard.precomposed(url.lastPathComponent)
        var card = Card(path: folder + name, title: title((name as NSString).deletingPathExtension), sheets: sheets, sheet: nil,
                        range: nil, preview: [])
        guard let read else { return card }
        card.sheet = read["name"] as? String
        if read["empty"] as? Bool != true, let cells = read["cells"] as? [[Any]] {
            card.range = read["range"] as? String
            card.preview = rows(cells)
        }
        return card
    }

    /// Preview rows: at most 5 of at most 4 cells, each through `cellText`.
    private static func rows(_ cells: [[Any]]) -> [[String]] {
        cells.prefix(maxRows).map { row in row.prefix(maxCols).map { cellText(($0 as? String) ?? "") } }
    }

    /// A preview cell as Android writes it: line breaks and tabs as spaces, and over 40 code points
    /// cut to 39 and "…".
    static func cellText(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            scalars.append(["\n", "\r", "\t", "\u{2028}"].contains(scalar) ? " " : scalar)
        }
        let line = String(scalars)
        return line.unicodeScalars.count <= maxCell ? line : cut(line, maxCell - 1) + "…"
    }

    private static func title(_ text: String) -> String { cut(DocsCard.trimmed(text), maxTitle) }

    private static func cut(_ text: String, _ limit: Int) -> String { DocsCard.cut(text, limit) }

    // MARK: Parsing

    /// The card, or nil when the body breaks a rule (it then renders as a code block).
    static func parse(_ body: String) -> Card? {
        guard body.utf8.count <= maxBytes,
              let object = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any] else { return nil }
        if let v = object["v"] {
            guard !isBoolean(v), let number = v as? NSNumber, number.doubleValue == 1 else { return nil }
        }
        guard let path = object["path"] as? String, let name = fileName(path) else { return nil }
        var title = (object["title"] as? String).map { cut(DocsCard.trimmed($0), maxTitle) } ?? ""
        if title.isEmpty { title = (name as NSString).deletingPathExtension }
        // `sheets`: a whole number from 1 to 10,000; `sheet`: 1 to 31 code points (else absent); a
        // preview row that isn't an array is skipped (as Android).
        var sheets: Int?
        if let value = object["sheets"], !isBoolean(value), let number = value as? NSNumber,
           !CFNumberIsFloatType(number), (1...Int64(maxSheets)).contains(number.int64Value) {
            sheets = Int(number.int64Value)
        }
        let sheet = (object["sheet"] as? String).flatMap { $0.isEmpty || $0.unicodeScalars.count > maxSheet ? nil : $0 }
        let range = (object["range"] as? String).flatMap { SheetRange(a1: $0) != nil && $0.utf8.count <= 32 ? $0 : nil }
        let preview: [[String]] = ((object["preview"] as? [Any]) ?? []).prefix(maxRows).compactMap { row in
            (row as? [Any]).map { cells in cells.prefix(maxCols).map { ($0 as? String).map(cellText) ?? "" } }
        }
        return Card(path: path, title: title, sheets: sheets, sheet: sheet, range: range, preview: preview)
    }

    /// The file name of a card path, or nil when it isn't a spreadsheet directly in the Documents folder.
    static func fileName(_ path: String) -> String? {
        guard path.hasPrefix(folder), let name = SheetsCommand.fileNamePart(path),
              SheetsCommand.spreadsheetExtension(name) != nil else { return nil }
        return name
    }

    private static func isBoolean(_ value: Any) -> Bool { CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID() }
}
