import Foundation

/// One kept item; amounts in minor units, quantity in thousandths.
struct ReceiptItem: Equatable {
    var name: String
    var qtyMilli: Int64
    var priceMinor: Int64
    var line: Int64 { ReceiptMath.div(qtyMilli * priceMinor, 1000) }
}

/// Parsed ```receipt block (model-authored, untrusted). Contract and limits: src/shared/blocks/receipt/README.md.
struct ReceiptBlock: Equatable {
    static let language = "receipt"
    static let maxBytes = 8192, maxItems = 30, maxTitle = 80, maxName = 60, maxSplit = 20
    private static let zeroDecimal: Set<String> = ["JPY", "KRW", "CLP", "VND", "ISK", "UGX", "PYG", "XOF", "XAF"]

    var title: String?
    var currency: String?
    var items: [ReceiptItem]
    /// Tax percent in hundredths; nil = no tax row.
    var taxHundredths: Int64?
    var taxIncluded: Bool
    /// Initial tip percent in hundredths.
    var tipHundredths: Int64
    /// Initial number of people.
    var split: Int

    /// Fraction digits of the currency (contract "Arithmetic").
    var decimals: Int { Self.decimals(currency) }

    static func decimals(_ currency: String?) -> Int { currency.map(zeroDecimal.contains) == true ? 0 : 2 }

    /// Exactly three ASCII uppercase letters, else nil.
    static func currency(_ v: Any?) -> String? {
        (v as? String).flatMap { c in
            c.unicodeScalars.count == 3 && c.unicodeScalars.allSatisfy({ ("A"..."Z").contains($0) }) ? c : nil
        }
    }

    /// The valid items of `raw`, at most `max`. Order matters: drop non-objects, validate, then cap.
    static func items(_ raw: [Any], decimals: Int, max: Int) -> [ReceiptItem] {
        Array(raw.compactMap { ($0 as? [String: Any]).flatMap { item($0, decimals: decimals) } }.prefix(max))
    }

    static func parse(_ text: String) -> ReceiptBlock? {
        guard let obj = BlockJSON.object(text, maxBytes: maxBytes), let raw = obj["items"] as? [Any] else { return nil }
        let currency = currency(obj["currency"])
        let items = items(raw, decimals: decimals(currency), max: maxItems)
        guard !items.isEmpty else { return nil }
        let split = WeatherBlock.number(obj["split"]).flatMap { s -> Int? in
            s == s.rounded(.down) && (1...Double(maxSplit)).contains(s) ? Int(s) : nil
        } ?? 1
        return ReceiptBlock(title: (obj["title"] as? String)?.trimmedTruncated(maxTitle), currency: currency,
                            items: items, taxHundredths: percent(obj["tax_percent"]),
                            taxIncluded: BlockJSON.bool(obj["tax_included"]) == true,
                            tipHundredths: percent(obj["tip_percent"]) ?? 0, split: split)
    }

    private static func item(_ o: [String: Any], decimals: Int) -> ReceiptItem? {
        guard let name = (o["name"] as? String)?.trimmedTruncated(maxName),
              let price = WeatherBlock.number(o["price"]), abs(price) < 1e7 else { return nil }
        var qty = 1.0
        if o["qty"] != nil {  // present, including JSON null
            guard let q = WeatherBlock.number(o["qty"]), q > 0, q <= 1000 else { return nil }
            qty = q
        }
        return ReceiptItem(name: name, qtyMilli: ReceiptMath.scaled(qty, places: 3),
                           priceMinor: ReceiptMath.scaled(price, places: decimals))
    }

    private static func percent(_ v: Any?) -> Int64? {
        WeatherBlock.number(v).flatMap { (0...100).contains($0) ? ReceiptMath.scaled($0, places: 2) : nil }
    }
}

/// Totals for one tip and people choice (contract "Arithmetic").
struct ReceiptTotals: Equatable {
    var subtotal: Int64, tax: Int64, tip: Int64, total: Int64, each: Int64
}

/// Integer arithmetic of the receipt contract, identical on Android (ReceiptMath).
enum ReceiptMath {
    /// Shortest decimal form of `x` rounded half-even to `places` fraction digits, as a count of `10^-places`.
    /// Works on the digits of Swift's shortest round-trip description (Android rounds a BigDecimal of the same digits).
    static func scaled(_ x: Double, places: Int) -> Int64 {
        var text = "\(abs(x))"  // e.g. "2.675", "2850.0", "1e-07"
        var exponent = 0
        if let e = text.firstIndex(where: { $0 == "e" || $0 == "E" }) {
            exponent = Int(text[text.index(after: e)...]) ?? 0
            text = String(text[..<e])
        }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        let whole = String(parts[0]), fraction = parts.count > 1 ? String(parts[1]) : ""
        var digits = (whole + fraction).compactMap { $0.wholeNumberValue }
        var point = whole.count + exponent + places  // digits before the point once scaled
        if point < 0 {
            digits = Array(repeating: 0, count: -point) + digits
            point = 0
        }
        while digits.count < point { digits.append(0) }
        var value = digits[..<point].reduce(Int64(0)) { $0 * 10 + Int64($1) }
        let rest = digits[point...]
        if let first = rest.first {
            let tail = rest.dropFirst().contains { $0 != 0 }
            if first > 5 || (first == 5 && (tail || value % 2 == 1)) { value += 1 }
        }
        return x < 0 ? -value : value
    }

    /// `a / b` rounded half-even; `b > 0`.
    static func div(_ a: Int64, _ b: Int64) -> Int64 {
        var q = a / b, r = a % b
        if r < 0 { q -= 1; r += b }  // floor division
        if 2 * r > b || (2 * r == b && q % 2 != 0) { q += 1 }
        return q
    }

    static func totals(_ block: ReceiptBlock, tipHundredths: Int64? = nil, split: Int? = nil) -> ReceiptTotals {
        let tipH = tipHundredths ?? block.tipHundredths, people = Int64(split ?? block.split)
        let subtotal = block.items.reduce(Int64(0)) { $0 + $1.line }
        let base = max(subtotal, 0)
        let tax = block.taxHundredths.map { t in block.taxIncluded ? div(base * t, 10_000 + t) : div(base * t, 10_000) } ?? 0
        let tip = div(base * tipH, 10_000)
        let total = subtotal + (block.taxIncluded ? 0 : tax) + tip
        return ReceiptTotals(subtotal: subtotal, tax: tax, tip: tip, total: total, each: div(total, people))
    }
}
