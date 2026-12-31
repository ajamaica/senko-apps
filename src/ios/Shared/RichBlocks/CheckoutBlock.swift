import Foundation

/// Parsed ```checkout block (model-authored, untrusted): a shop's filled cart, paid on the shop's own page. Contract and
/// limits: src/shared/blocks/checkout/README.md.
struct CheckoutBlock: Equatable {
    static let language = "checkout"
    static let maxBytes = 4096, maxItems = 10, maxTitle = 80, maxNote = 120
    private static let ownDomains = ["senko.computer", "usesenko.com"]

    /// The shop's payment page, https only, trimmed and otherwise as written.
    let url: URL
    /// The page's host, lowercased and without a port: the only text shown as the seller.
    let host: String
    let title: String?
    let currency: String?
    let items: [ReceiptItem]
    /// The total the body states, never one computed from the items; nil = not known.
    let totalMinor: Int64?
    let note: String?

    /// Fraction digits of the currency (receipt contract "Arithmetic").
    var decimals: Int { ReceiptBlock.decimals(currency) }

    static func parse(_ text: String) -> CheckoutBlock? {
        guard let obj = BlockJSON.object(text, maxBytes: maxBytes),
              let url = TrackBlock.safeURL(obj["url"] as? String), isShop(url),
              let host = url.host()?.lowercased() else { return nil }
        let currency = ReceiptBlock.currency(obj["currency"]), decimals = ReceiptBlock.decimals(currency)
        let total = WeatherBlock.number(obj["total"]).flatMap { (0..<1e9).contains($0) ? ReceiptMath.scaled($0, places: decimals) : nil }
        return CheckoutBlock(url: url, host: host, title: (obj["title"] as? String)?.trimmedTruncated(maxTitle), currency: currency,
                             items: ReceiptBlock.items(obj["items"] as? [Any] ?? [], decimals: decimals, max: maxItems),
                             totalMinor: total, note: (obj["note"] as? String)?.trimmedTruncated(maxNote))
    }

    /// An address the person can pay at: https, written plainly (`TrackBlock.safeURL`), and not Senko's own. The card
    /// action checks it again.
    static func isShop(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", TrackBlock.safeURL(url.absoluteString) != nil,
              let host = url.host()?.lowercased() else { return false }
        return !isOwnHost(host)
    }

    /// Senko's own sites are never a shop. `host` is lowercased.
    static func isOwnHost(_ host: String) -> Bool {
        ownDomains.contains { host == $0 || host.hasSuffix("." + $0) }
    }
}
