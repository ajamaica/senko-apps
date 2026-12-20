import AppIntents
import CryptoKit
import Foundation
import WidgetKit

/// A chat card pinned as a widget, as the widget draws it: lines of text projected in the app when the card is pinned
/// or refreshed. The card's own data and the chat stay in the app.
struct SenkoPinnedCard: Codable, Identifiable, Equatable {
    struct Row: Codable, Equatable {
        var label: String
        var value: String
    }

    var id: String
    /// The card's fence language (`weather`, `stock`).
    var language: String
    var title: String
    /// SF Symbol drawn beside the title.
    var symbol: String
    /// The one large line: a temperature, a price, a score.
    var headline: String
    var caption: String?
    var rows: [Row]
    /// When the card's data was checked, for cards that say so.
    var asOf: Date?
    /// The chat the card came from, opened by a tap on the widget.
    var sessionId: String?
    var pinnedAt: Date

    /// The same card (a city's weather, a ticker, a game) keeps one id across refreshes, so a refreshed card replaces
    /// its pin instead of adding one.
    static func identifier(language: String, subject: String) -> String {
        let digest = SHA256.hash(data: Data("\(language)\n\(subject.lowercased())".utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    var link: URL {
        guard let sessionId, let path = sessionId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "senko://session/\(path)") else { return URL(string: "senko://cards")! }
        return url
    }
}

enum SenkoPinnedCardStore {
    static let kind = "SenkoPinnedCard"
    static let maxCards = 12
    private static let key = "pinnedCardsV1"
    private static var defaults: UserDefaults? { UserDefaults(suiteName: "group.com.usesenko.app") }

    /// Newest pin first.
    static func cards(in defaults: UserDefaults? = defaults) -> [SenkoPinnedCard] {
        defaults?.data(forKey: key).flatMap { try? JSONDecoder().decode([SenkoPinnedCard].self, from: $0) } ?? []
    }

    /// Pins `card` first; a card already pinned under the same id is replaced. The oldest pin past `maxCards` drops.
    static func pin(_ card: SenkoPinnedCard, in defaults: UserDefaults? = defaults) {
        store([card] + cards(in: defaults).filter { $0.id != card.id }, in: defaults)
    }

    static func unpin(_ id: String, in defaults: UserDefaults? = defaults) {
        store(cards(in: defaults).filter { $0.id != id }, in: defaults)
    }

    /// Puts newer data into a pin, keeping its place and its pin date. Returns false when `card` is not pinned or does
    /// not carry newer data than the pin (an older message's card drawn again).
    @discardableResult
    static func refresh(_ card: SenkoPinnedCard, in defaults: UserDefaults? = defaults) -> Bool {
        var all = cards(in: defaults)
        guard let index = all.firstIndex(where: { $0.id == card.id }), let checked = card.asOf,
              checked > all[index].asOf ?? .distantPast else { return false }
        var fresh = card
        fresh.pinnedAt = all[index].pinnedAt
        all[index] = fresh
        store(all, in: defaults)
        return true
    }

    private static func store(_ cards: [SenkoPinnedCard], in defaults: UserDefaults?) {
        guard let data = try? JSONEncoder().encode(Array(cards.prefix(maxCards))) else { return }
        defaults?.set(data, forKey: key)
        WidgetCenter.shared.reloadTimelines(ofKind: kind)
    }
}

// MARK: - Widget configuration

struct SenkoPinnedCardEntity: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Card")
    static var defaultQuery = SenkoPinnedCardQuery()
    let id: String
    let title: String
    let symbol: String
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", image: .init(systemName: symbol))
    }
    init(_ card: SenkoPinnedCard) {
        id = card.id
        title = card.title
        symbol = card.symbol
    }
}

struct SenkoPinnedCardQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [SenkoPinnedCardEntity] {
        let cards = SenkoPinnedCardStore.cards()
        return identifiers.compactMap { id in cards.first { $0.id == id }.map(SenkoPinnedCardEntity.init) }
    }
    func suggestedEntities() async throws -> [SenkoPinnedCardEntity] {
        SenkoPinnedCardStore.cards().map(SenkoPinnedCardEntity.init)
    }
}

struct SenkoPinnedCardConfigurationIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Pinned Card"
    static var description = IntentDescription("Choose which pinned card to show.")

    @Parameter(title: "Card", description: "Leave empty to show the card you pinned last.")
    var card: SenkoPinnedCardEntity?
}
