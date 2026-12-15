import Foundation

/// Slides in the chat list (phase 3 plan, "Chat-list routing"): a chat that belongs to a presentation lists Slides' tools
/// while the deck is closed, and a tap on it opens the deck with the Ask Senko panel. Registered at app start.
@MainActor
enum SlidesEditorDocuments {
    static let kind = "slides"

    static func register() {
        EditorDocumentCatalog.register(kind: kind, stubTools: [SlidesAsk.tool, SlidesAsk.imageTool]) { open($0) }
    }

    /// Asks the Slides presenter to show the deck `ref` names, with the panel open. The deck is found by its project id,
    /// so a rename or move keeps working. False when no presentation has that id any more (the row then opens as a plain
    /// chat).
    static func open(_ ref: DocumentRef, post: (Notification) -> Void = { NotificationCenter.default.post($0) }) -> Bool {
        guard ref.kind == kind, let id = UUID(uuidString: ref.id), DeckWorker.hasProject(id) else { return false }
        post(.senkoDecksOpen(id, from: nil, ask: true))
        return true
    }
}
