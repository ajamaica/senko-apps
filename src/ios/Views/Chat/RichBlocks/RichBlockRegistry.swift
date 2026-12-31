import Foundation

/// Where a rendered block lives. Contract: src/shared/blocks/README.md.
struct RichBlockContext: Equatable {
    /// Owning assistant message, nil for standalone markdown (file previews).
    var messageId: UUID?
    /// Chat the message belongs to, so a card that opens something opens it in that chat's window.
    /// nil outside a chat.
    var sessionId: String?
}

/// Renders one fence language as a native card.
protocol RichBlockRenderer {
    /// Lower-cased fence language.
    static var language: String { get }
    /// Largest accepted body in UTF-8 bytes; bigger bodies render as a code block.
    static var maxBytes: Int { get }
    /// nil when the body is not (yet) a valid block, so the caller renders a code block.
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment?
}

enum RichBlockRegistry {
    /// Registered renderers. `var` so tests can register probes; restore it in tearDown.
    nonisolated(unsafe) static var renderers: [RichBlockRenderer.Type] = defaultRenderers(code: CodeFeature.isEnabled)

    /// Every renderer, with Code's `code-project` card (`code`, after the Slides card) or without it, exactly today's
    /// list (pure, for tests).
    static func defaultRenderers(code: Bool) -> [RichBlockRenderer.Type] {
        var all = today
        if code, let slides = all.firstIndex(where: { $0.language == DeckProjectRenderer.language }) { all.insert(CodeProjectRenderer.self, at: slides + 1) }
        return all
    }

    private static let today: [RichBlockRenderer.Type] = [MapBlockRenderer.self, ChoicesBlockRenderer.self, ChartBlockRenderer.self, WeatherBlockRenderer.self, AgendaBlockRenderer.self, ChecklistBlockRenderer.self, HealthBlockRenderer.self, TrackBlockRenderer.self, HomeBlockRenderer.self, DocumentBlockRenderer.self, SpreadsheetBlockRenderer.self, ImagesProjectRenderer.self, DeckProjectRenderer.self,
                                                                         CountdownBlockRenderer.self, ContactBlockRenderer.self, TableBlockRenderer.self, RecipeBlockRenderer.self, ClockBlockRenderer.self, ArtifactBlockRenderer.self, ReceiptBlockRenderer.self, CheckoutBlockRenderer.self, ScoreBlockRenderer.self, StockBlockRenderer.self, TripBlockRenderer.self, SenseBlockRenderer.self]

    static func renderer(for language: String?) -> RichBlockRenderer.Type? {
        guard let lang = language?.lowercased(), !lang.isEmpty else { return nil }
        return renderers.first { $0.language == lang }
    }

    /// Size-checks the body and builds the card; nil means "render as code".
    static func attachment(language: String?, body: String, context: RichBlockContext) -> HostedCardAttachment? {
        guard let renderer = renderer(for: language), body.utf8.count <= renderer.maxBytes else { return nil }
        guard let card = renderer.makeAttachment(body: body, context: context) else { return nil }
        card.fenceBody = body
        RichCardPins.noteDrawn(language: card.language, body: body, sessionId: context.sessionId)
        return card
    }
}
