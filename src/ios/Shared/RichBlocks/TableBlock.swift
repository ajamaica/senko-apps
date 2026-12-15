import Foundation

/// Parsed ```table block (model-authored, untrusted). Contract and limits: src/shared/blocks/table/README.md.
struct TableBlock: Equatable {
    static let language = "table"
    static let maxBytes = 16_384, maxColumns = 8, maxRows = 50, maxTitle = 80, maxHeader = 40, maxCell = 80

    var title: String?
    var columns: [String]
    /// One cell per column in every row.
    var rows: [[String]]
    var highlight: Int?

    static func parse(_ text: String) -> TableBlock? {
        guard let obj = BlockJSON.object(text, maxBytes: maxBytes), let rawColumns = obj["columns"] as? [Any] else { return nil }
        let columns = rawColumns.prefix(maxColumns).map { ($0 as? String)?.trimmedTruncated(maxHeader) ?? "" }
        guard columns.contains(where: { !$0.isEmpty }), let rawRows = obj["rows"] as? [Any] else { return nil }
        // Order matters: drop non-arrays, build cells, drop all-empty rows, then cap.
        let rows = rawRows.compactMap { entry -> [String]? in
            guard let r = entry as? [Any] else { return nil }
            let cells = columns.indices.map { $0 < r.count ? cell(r[$0]) : "" }
            return cells.contains { !$0.isEmpty } ? cells : nil
        }.prefix(maxRows)
        guard !rows.isEmpty else { return nil }
        let highlight = WeatherBlock.number(obj["highlight"]).flatMap { h -> Int? in
            h == h.rounded(.down) && h >= 0 && h < Double(rows.count) ? Int(h) : nil
        }
        return TableBlock(title: (obj["title"] as? String)?.trimmedTruncated(maxTitle), columns: Array(columns),
                          rows: Array(rows), highlight: highlight)
    }

    private static func cell(_ v: Any) -> String {
        if let s = v as? String { return s.trimmedTruncated(maxCell) ?? "" }
        return WeatherBlock.number(v).map(numberText) ?? ""
    }

    /// Contract "Numbers": integer digits, or the shortest decimal rounded half-even to at most 4 fraction digits.
    /// Works on the digits of Swift's shortest round-trip description (Android rounds a BigDecimal of the same digits).
    static func numberText(_ n: Double) -> String {
        guard n.isFinite, abs(n) < 1e15 else { return "" }
        if n == n.rounded(.down) { return String(Int64(n)) }
        var text = "\(abs(n))"  // e.g. "0.1", "12345678.9", "1.5e-07"
        var exponent = 0
        if let e = text.firstIndex(where: { $0 == "e" || $0 == "E" }) {
            exponent = Int(text[text.index(after: e)...]) ?? 0
            text = String(text[..<e])
        }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        let whole = String(parts[0]), fraction = parts.count > 1 ? String(parts[1]) : ""
        var digits = (whole + fraction).compactMap { $0.wholeNumberValue }
        var point = whole.count + exponent  // digits before the decimal point
        if point < 0 {
            digits = Array(repeating: 0, count: -point) + digits
            point = 0
        }
        while digits.count < point { digits.append(0) }
        let keep = point + 4
        if digits.count > keep {
            let rest = digits[keep...]
            var kept = Array(digits[..<keep])
            let first = rest.first!, tail = rest.dropFirst().contains { $0 != 0 }
            if first > 5 || (first == 5 && (tail || kept.last! % 2 == 1)) {
                var i = kept.count - 1
                while i >= 0 && kept[i] == 9 { kept[i] = 0; i -= 1 }
                if i >= 0 { kept[i] += 1 } else { kept.insert(1, at: 0); point += 1 }
            }
            digits = kept
        }
        var intDigits = Array(digits[..<point]), fracDigits = Array(digits[point...])
        while fracDigits.last == 0 { fracDigits.removeLast() }
        while intDigits.count > 1 && intDigits.first == 0 { intDigits.removeFirst() }
        if intDigits.isEmpty { intDigits = [0] }
        if intDigits == [0] && fracDigits.isEmpty { return "0" }
        let body = intDigits.map(String.init).joined() + (fracDigits.isEmpty ? "" : "." + fracDigits.map(String.init).joined())
        return (n < 0 ? "-" : "") + body
    }
}
