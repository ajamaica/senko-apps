import SwiftUI
import UIKit

// The representable owns SwiftUI inputs and the delegate relationship. The text
// view supplies its native selection gestures and text-container configuration.
struct SelectableMarkdownView: UIViewRepresentable {
    @ObservedObject var fontSettings = FontSettings.shared
    let markdown: String
    var cachedContent: MarkdownContent?
    var cachedAttributedString: NSAttributedString?
    var messageId: UUID?
    var blockId: UUID?
    var onTapBlank: ((CGPoint) -> Void)?
    var onCopyScreenshot: (() -> Void)?
    var onReadAloud: (() -> Void)?
    var onSpeakText: ((String) -> Void)?
    @Environment(\.openURL) var openURL
    @Environment(\.chatSessionId) var chatSessionId
    @Environment(\.chatLinksGated) var chatLinksGated

    // Strong storage on purpose: a cache the system may empty (memory pressure, backgrounding) would hand
    // a remounted coordinator a new renderer mid-stream and break table attachment identity.
    @MainActor static var messageRenderers = MessageRendererStore()

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator()
        if let messageId {
            coordinator.renderer = Self.messageRenderers.renderer(for: messageId, else: coordinator.renderer)
        }
        coordinator.lastFontSize = coordinator.renderer.theme.baseFontSize
        return coordinator
    }

    func makeUIView(context: Context) -> SelectableMarkdownTextView {
        let textView = SelectableMarkdownTextView()
        textView.delegate = context.coordinator
        // A new text view is empty, so the next update must render in full.
        let coordinator = context.coordinator
        coordinator.markdownOfLastRender = ""
        handOverCallbacks(to: textView, coordinator: coordinator)
        textView.setContentHuggingPriority(.required, for: .vertical)
        textView.setContentCompressionResistancePriority(.required, for: .vertical)
        return textView
    }
}


/// The renderers of the messages shown most recently, held strongly. Only use takes one out: when more
/// than `limit` messages have been shown, the one shown longest ago goes, with its cached attachments and
/// decoded images. A message on screen or streaming is the most recent, so it keeps its renderer.
@MainActor
struct MessageRendererStore {
    var limit = 200
    private var renderers: [UUID: MarkdownNSRenderer] = [:]
    /// Oldest first.
    private var order: [UUID] = []

    var count: Int { renderers.count }

    /// The renderer kept for `message`, or `fresh` after keeping it.
    mutating func renderer(for message: UUID, else fresh: @autoclosure () -> MarkdownNSRenderer) -> MarkdownNSRenderer {
        let renderer = renderers[message] ?? fresh()
        renderers[message] = renderer
        order.removeAll { $0 == message }
        order.append(message)
        while order.count > max(limit, 1) { renderers[order.removeFirst()] = nil }
        return renderer
    }
}
