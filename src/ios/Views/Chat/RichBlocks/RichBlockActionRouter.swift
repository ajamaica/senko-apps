import Foundation

protocol RichBlockActionHandling: AnyObject {
    /// The chat this handler serves; its cards reach it by this id.
    @MainActor var richBlockSessionId: String? { get }
    @MainActor func performRichBlockAction(_ request: RichBlockActionRequest) async -> RichBlockActionResult
    /// True when the message was loaded from history (its cards need "Enable actions" to run commands).
    @MainActor func isHistoryMessage(_ id: UUID) -> Bool
}

extension RichBlockActionHandling {
    @MainActor var richBlockSessionId: String? { nil }
}

/// Routes card actions to the chat the card is in. Cards are hosted outside the SwiftUI
/// environment (inside text attachments), so they cannot reach the view model directly;
/// this mirrors `MarkdownImageTapRouter` but returns a result. Every visible chat is registered
/// (one per window); a card names its chat by session id, and a card with no session
/// reaches the chat registered last. Registrations are counted: a chat whose screen was rebuilt
/// is registered by the new screen before the old one unregisters, and stays registered.
/// The Browser's Ask panel registers its chat with `browserOnly`: until a chat screen registers it too, only
/// `openInBrowser` reaches it, and its cards are otherwise as in a chat that is not registered.
@MainActor
enum RichBlockActionRouter {
    private struct Entry {
        weak var handler: RichBlockActionHandling?
        /// Chat screens and Ask panels showing it.
        var screens = 0, panels = 0
    }
    private static var entries: [Entry] = []

    static func register(_ h: RichBlockActionHandling, browserOnly: Bool = false) {
        var entry = entries.first { $0.handler === h } ?? Entry(handler: h)
        if browserOnly { entry.panels += 1 } else { entry.screens += 1 }
        entries.removeAll { $0.handler == nil || $0.handler === h }
        entries.append(entry)
    }

    static func unregister(_ h: RichBlockActionHandling, browserOnly: Bool = false) {
        entries.removeAll { $0.handler == nil }
        guard let index = entries.firstIndex(where: { $0.handler === h }) else { return }
        if browserOnly { entries[index].panels -= 1 } else { entries[index].screens -= 1 }
        if entries[index].screens <= 0, entries[index].panels <= 0 { entries.remove(at: index) }
    }

    private static func handler(for sessionId: String?, inBrowser: Bool = false) -> RichBlockActionHandling? {
        let screens = entries.filter { $0.screens > 0 }.compactMap(\.handler)
        guard let sessionId else { return screens.last }
        let live = inBrowser ? entries.compactMap(\.handler) : screens
        return live.last { $0.richBlockSessionId == sessionId }
    }

    static func perform(_ request: RichBlockActionRequest, sessionId: String? = nil) async -> RichBlockActionResult {
        let inBrowser = if case .openInBrowser = request.action { true } else { false }
        guard let handler = handler(for: sessionId, inBrowser: inBrowser) else { return .rejected(AppLocalized("Open the chat to use this card.")) }
        return await handler.performRichBlockAction(request)
    }

    /// False when the card's chat is not registered or the card has no message.
    static func isHistoryMessage(_ id: UUID?, sessionId: String? = nil) -> Bool {
        guard let id, let handler = handler(for: sessionId) else { return false }
        return handler.isHistoryMessage(id)
    }
}
