import Foundation

enum StockKind: String, Equatable { case stock, crypto, index, fund, fx }

enum StockMarket: String, Equatable { case open, closed, pre, post }

enum StockDirection: String, Equatable { case up, down, flat }

struct StockPoint: Equatable {
    var time: Date
    var value: Double
}

struct StockStat: Equatable {
    var label: String
    var value: String
}

/// Parsed ```stock block (model-authored, untrusted). Contract and limits: src/shared/blocks/stock/README.md.
struct StockBlock: Equatable {
    static let language = "stock"
    static let maxBytes = 16_384, maxPoints = 200, maxStats = 8

    var kind: StockKind
    var symbol: String
    var name: String?
    var exchange: String?
    var currency: String?
    var price: Double
    var change: Double?
    var changePercent: Double?
    var market: StockMarket?
    var range: String?
    /// Oldest first.
    var points: [StockPoint]
    var stats: [StockStat]
    var sourceURL: URL?
    var checkedAt: Date

    /// Contract "Direction": from `change`, else `change_percent`, else flat.
    var direction: StockDirection {
        guard let d = change ?? changePercent else { return .flat }
        return d > 0 ? .up : d < 0 ? .down : .flat
    }

    /// Fraction digits of `price` and `change`.
    var decimals: Int { price >= 1 ? 2 : 6 }

    /// What "Refresh" sends (same text on Android).
    var refreshPrompt: String { "Check the latest price of \(symbol) and show it as a stock card." }

    static func parse(_ text: String) -> StockBlock? {
        guard let obj = BlockJSON.object(text, maxBytes: maxBytes),
              let symbol = (obj["symbol"] as? String)?.trimmedTruncated(12),
              let price = WeatherBlock.number(obj["price"]), price >= 0, price < 1e12,
              let checkedAt = TrackBlock.parseInstant(obj["checked_at"] as? String) else { return nil }
        // Order matters: drop invalid entries, sort oldest first (stable), then keep the last 200.
        let points = ((obj["points"] as? [Any]) ?? []).compactMap { entry -> StockPoint? in
            guard let pair = entry as? [Any], pair.count == 2,
                  let time = TrackBlock.parseInstant(pair[0] as? String),
                  let value = WeatherBlock.number(pair[1]), value >= 0, value < 1e12 else { return nil }
            return StockPoint(time: time, value: value)
        }
        .enumerated()
        .sorted { $0.element.time != $1.element.time ? $0.element.time < $1.element.time : $0.offset < $1.offset }
        .map(\.element)
        .suffix(maxPoints)
        let stats = ((obj["stats"] as? [Any]) ?? []).compactMap { entry -> StockStat? in
            guard let s = entry as? [String: Any], let label = (s["label"] as? String)?.trimmedTruncated(24),
                  let value = (s["value"] as? String)?.trimmedTruncated(24) else { return nil }
            return StockStat(label: label, value: value)
        }.prefix(maxStats)
        let currency = (obj["currency"] as? String).flatMap { c in
            c.unicodeScalars.count == 3 && c.unicodeScalars.allSatisfy({ ("A"..."Z").contains($0) }) ? c : nil
        }
        return StockBlock(
            kind: (obj["kind"] as? String).flatMap(StockKind.init(rawValue:)) ?? .stock,
            symbol: symbol,
            name: (obj["name"] as? String)?.trimmedTruncated(60),
            exchange: (obj["exchange"] as? String)?.trimmedTruncated(20),
            currency: currency, price: price,
            change: WeatherBlock.number(obj["change"]).flatMap { abs($0) < 1e12 ? $0 : nil },
            changePercent: WeatherBlock.number(obj["change_percent"]).flatMap { abs($0) <= 10_000 ? $0 : nil },
            market: (obj["market"] as? String).flatMap(StockMarket.init(rawValue:)),
            range: (obj["range"] as? String)?.trimmedTruncated(8),
            points: Array(points), stats: Array(stats),
            sourceURL: TrackBlock.safeURL(obj["source_url"] as? String), checkedAt: checkedAt)
    }
}
