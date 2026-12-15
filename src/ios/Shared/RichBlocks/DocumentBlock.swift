import Foundation

/// Parsed ```document block: a Word document in the Documents folder. Emitted by `senko-docs`
/// (its `card` field) and pasted by the model, so it is untrusted text. Contract and parsing rules:
/// src/shared/blocks/document/README.md (shared parser `DocsCard.parse`).
struct DocumentBlock: Equatable {
    static let language = DocsCard.language
    static let maxBytes = 4096

    var path: String
    var title: String
    var preview: String?
    var words: Int?

    /// `senko://shared/Documents/` + the percent-encoded file name: what Open hands to the chat.
    var link: URL? {
        URL(string: DocsCard.Card(path: path, title: title, preview: preview, words: words).link)
    }

    static func parse(_ body: String) -> DocumentBlock? {
        guard body.utf8.count <= maxBytes, let card = DocsCard.parse(body) else { return nil }
        return DocumentBlock(path: card.path, title: card.title, preview: card.preview, words: card.words)
    }
}
