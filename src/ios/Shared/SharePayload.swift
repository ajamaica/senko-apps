import Foundation

struct PendingShare: Codable {
    struct Item: Codable, Hashable {
        enum Kind: String, Codable { case inlineText, attachment }
        var kind: Kind
        var value: String
    }
    /// Which share sheet row sent it. Nil is the Senko icon: the items go to a chat's composer.
    enum Action: String, Codable {
        /// "Open in Senko": the item opens in the Senko app that edits it.
        case open
        /// "Ask Senko": a new chat, sent at once; the first item is the question.
        case ask
    }
    var items: [Item]
    var timestamp: Date
    var action: Action? = nil
}
