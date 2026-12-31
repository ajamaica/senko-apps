import SwiftUI
import UIKit

/// Per-card helper for rich block actions: "Enable actions" for cards in history messages,
/// progress, and the last failure as readable text. Contract: src/shared/blocks/README.md ("Card helpers").
/// Cards get it in `makeContent` from `HostedCardAttachment.cardActions()`, which keeps one instance per message.
@MainActor
final class RichCardActions: ObservableObject {
    typealias Perform = @MainActor (RichBlockActionRequest) async -> RichBlockActionResult

    /// Longest inline error, in characters (including the trailing "…").
    static let maxErrorLength = 300

    /// True when the card's message was loaded from history and the user hasn't enabled actions.
    @Published private(set) var needsEnable: Bool
    /// True while at least one action from this card is in flight.
    @Published private(set) var busy = false
    /// Text of the last failed action; nil after a success.
    @Published private(set) var lastError: String?

    private let language: String
    let messageId: UUID?
    /// Chat the card is in; where a card that opens something outside the chat's own routing sends its request.
    let sessionId: String?
    private let performAction: Perform
    private var userEnabled = false
    private var inFlight = 0

    convenience init(language: String, messageId: UUID?, sessionId: String? = nil) {
        self.init(language: language, messageId: messageId, sessionId: sessionId,
                  isHistory: RichBlockActionRouter.isHistoryMessage(messageId, sessionId: sessionId),
                  perform: { await RichBlockActionRouter.perform($0, sessionId: sessionId) })
    }

    init(language: String, messageId: UUID?, sessionId: String? = nil, isHistory: Bool, perform: @escaping Perform) {
        self.language = language
        self.messageId = messageId
        self.sessionId = sessionId
        self.needsEnable = isHistory
        self.performAction = perform
    }

    /// The user tapped "Enable actions": later requests carry `userEnabledActions = true`.
    func enable() {
        userEnabled = true
        needsEnable = false
    }

    func send(_ text: String) async -> Bool {
        await perform(.sendPrompt(text)) == .sent
    }

    /// Output and exit code on exit 0; nil on rejection or non-zero exit (with `lastError` set).
    func run(_ command: String, _ args: [String]) async -> (output: String, exitCode: Int)? {
        guard case .commandOutput(let output, let exitCode)? = await perform(.runCommand(command: command, args: args)) else {
            return nil
        }
        guard exitCode == 0 else {
            lastError = Self.errorText(output, exitCode: exitCode)
            return nil
        }
        return (output, exitCode)
    }

    func open(_ url: URL) async -> Bool {
        await perform(.openURL(url)) == .opened
    }

    func openInBrowser(_ url: URL) async -> Bool {
        await perform(.openInBrowser(url)) == .opened
    }

    /// nil when the action was rejected or could not be sent (then `lastError` is set).
    private func perform(_ action: RichBlockAction) async -> RichBlockActionResult? {
        guard let messageId else {
            lastError = AppLocalized("Open the chat to use this card.")
            return nil
        }
        inFlight += 1
        busy = true
        let result = await performAction(RichBlockActionRequest(messageId: messageId, language: language,
                                                                action: action, userEnabledActions: userEnabled))
        inFlight -= 1
        busy = inFlight > 0
        if case .rejected(let reason) = result {
            // A card built before the chat registered can't know it is in history; the performer can.
            if !userEnabled, reason == RichBlockActionPerformer.enableActionsRejection { needsEnable = true }
            lastError = Self.errorText(reason, exitCode: 1)
            return nil
        }
        lastError = nil
        return result
    }

    /// Readable failure text from a rejection or command output: `error.message` (envelope),
    /// `message` (`-q` error object), `error` (string), else the first non-blank line.
    static func errorText(_ output: String, exitCode: Int) -> String {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        var text: String?
        if let data = trimmed.data(using: .utf8),
           let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            let candidates = [(object["error"] as? [String: Any])?["message"] as? String,
                              object["message"] as? String,
                              object["error"] as? String]
            text = candidates.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        }
        if text == nil {
            text = trimmed.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty }
        }
        let result = text ?? "\(AppLocalized("Command failed")) (exit \(exitCode))"
        return result.count <= maxErrorLength ? result : String(result.prefix(maxErrorLength - 1)) + "…"
    }
}

/// Small inline error under a card's controls; markdown links (e.g. Open Permissions) are tappable
/// when their scheme is senko/http/https (same allowlist as Android `CardErrorText`). Errors can echo
/// model-authored block text, so any other scheme (shortcuts:, javascript:, …) stays plain text.
struct CardErrorLine: View {
    static let allowedLinkSchemes: Set<String> = ["senko", "http", "https"]

    let text: String?

    var body: some View {
        if let text, !text.isEmpty {
            Text(Self.attributed(text))
                .senkoType(.caption)
                .foregroundStyle(SenkoColor.error)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    static func attributed(_ text: String) -> AttributedString {
        guard var parsed = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else {
            return AttributedString(text)
        }
        for run in parsed.runs {
            guard let url = run.link else { continue }
            if !allowedLinkSchemes.contains(url.scheme?.lowercased() ?? "") {
                parsed[run.range].link = nil
            }
        }
        return parsed
    }
}

// MARK: - Full-screen card bar

/// What a full-screen card shows, as its chat card was built: the bar's Pin, Share and Copy work from it.
struct RichCardSource: Equatable {
    var language: String
    var body: String
    var sessionId: String?
}

extension EnvironmentValues {
    /// Set by `CardContainerView.presentFullScreen`; nil for a screen opened without its card.
    @Entry var richCardSource: RichCardSource?
}

extension View {
    /// The bar of a card's full-screen view, the same on every card: Done at the leading edge; Pin as widget, `primary`
    /// (the card's Refresh) and More (Share, Copy) at the trailing edge. On iPhone Duo's outer display they all move
    /// into the side rail as circles (see `sideRailActions`), and content is kept clear of the rail instead of
    /// scrolling under it. Apply inside the card's `NavigationStack`.
    func richCardDetailBar<Primary: View>(@ViewBuilder primary: () -> Primary) -> some View {
        modifier(RichCardDetailBar(primary: primary()))
    }

    func richCardDetailBar() -> some View {
        richCardDetailBar { EmptyView() }
    }
}

private struct RichCardDetailBar<Primary: View>: ViewModifier {
    let primary: Primary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.richCardSource) private var source
    @State private var sideRail = WindowMetrics.hasSideRail()
    @State private var pinned = false

    /// The card as text; nil for a card with nothing to pin or share (a map).
    private var summary: RichCardSummary? {
        source.flatMap { RichCardSummary.make(language: $0.language, body: $0.body) }
    }

    func body(content: Content) -> some View {
        let summary = summary
        content
            // The one layout of every card's full screen: paper behind surface cards. Lists keep the system's margins
            // (an explicit content margin replaces the rail's inset and runs the rows under it); scrolling screens
            // match them with `richCardDetailMargins`.
            .scrollContentBackground(.hidden)
            .background(SenkoColor.paper.ignoresSafeArea())
            // A wide table or chart would otherwise scroll under the rail's clock and actions: paper covers the rail
            // behind them. (A mask over the content did this before and took the list's leading margin with it.)
            .overlay(alignment: .trailing) {
                if sideRail, let rail = WindowMetrics.keyWindow?.safeAreaInsets.right, rail > 0 {
                    SenkoColor.paper.frame(width: rail).offset(x: rail).ignoresSafeArea(.container, edges: .vertical)
                        .allowsHitTesting(false)
                }
            }
            .toolbar {
                if !sideRail {
                    ToolbarItem(placement: .cancellationAction) { Button(AppLocalized("Done")) { dismiss() } }
                    ToolbarItemGroup(placement: .primaryAction) {
                        if let summary { pinButton(summary) }
                        primary
                        if let summary { moreMenu(summary) { Label(AppLocalized("More"), systemImage: "ellipsis") } }
                    }
                }
            }
            .sideRailActions(sideRail) {
                Button { dismiss() } label: { SenkoCircleLabel(symbol: "xmark") }
                    .buttonStyle(.senkoCircle)
                    .accessibilityLabel(AppLocalized("Done"))
                if let summary { pinButton(summary).buttonStyle(.plain).labelStyle(SideRailCircleLabelStyle()) }
                primary.labelStyle(SideRailCircleLabelStyle())
                if let summary {
                    moreMenu(summary) { SenkoCircleLabel(symbol: "ellipsis") }.accessibilityLabel(AppLocalized("More"))
                }
            }
            .tracksSideRail($sideRail)
            .onAppear {
                if let source, let summary { pinned = RichCardPins.isPinned(language: source.language, summary: summary) }
            }
    }

    private func pinButton(_ summary: RichCardSummary) -> some View {
        Button {
            guard let source else { return }
            pinned = RichCardPins.toggle(language: source.language, summary: summary, sessionId: source.sessionId)
            SenkoHaptics.play(.actionConfirmed)
            SenkoPassingNote.show(pinned ? AppLocalized("Pinned. Add the Pinned Card widget to your Home Screen.") : AppLocalized("Widget unpinned"),
                                  systemImage: pinned ? "pin.fill" : "pin.slash", duration: pinned ? .seconds(3) : SenkoPassingNote.defaultDuration)
        } label: {
            Label(pinned ? AppLocalized("Unpin widget") : AppLocalized("Pin as widget"), systemImage: pinned ? "pin.fill" : "pin")
        }
    }

    private func moreMenu<MenuLabel: View>(_ summary: RichCardSummary, @ViewBuilder label: () -> MenuLabel) -> some View {
        Menu {
            ShareLink(item: summary.text) { Label(AppLocalized("Share"), systemImage: "square.and.arrow.up") }
            Button {
                UIPasteboard.general.string = summary.text
                SenkoPassingNote.show(AppLocalized("Copied"), systemImage: "doc.on.doc")
            } label: {
                Label(AppLocalized("Copy"), systemImage: "doc.on.doc")
            }
        } label: {
            label()
        }
    }
}

/// The list of a card's full screen: surface rows on paper with `line` separators, as every other card's.
struct RichCardDetailList<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        List {
            Group { content }
                .listRowBackground(SenkoColor.surface)
                .listRowSeparatorTint(SenkoColor.line)
        }
    }
}

extension View {
    /// The margins of a scrolling card screen's content, matching the lists': 20 at the sides, 16 above and below.
    func richCardDetailMargins() -> some View {
        padding(.horizontal, SenkoSpace.s20).padding(.vertical, SenkoSpace.s16)
    }

    /// One block of a scrolling card screen (a chart, a table, a summary) on the same surface card the lists draw:
    /// 16 inside, full width, leading.
    func richCardDetailPanel() -> some View {
        padding(SenkoSpace.s16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .senkoCard()
    }
}

/// A data card's Refresh: sends `prompt` to the chat through `actions`. With no `onSent` it is the card footer's
/// compact secondary Style button, its spinner while the request runs; with `onSent` it is the detail sheet's bar item
/// (a spinner in its place while busy), and `onSent` runs once the prompt went out (the sheet closes).
struct RichCardRefresh: View {
    let prompt: String
    @ObservedObject var actions: RichCardActions
    var onSent: (() -> Void)?

    var body: some View {
        if let onSent {
            Button {
                Task { if await actions.send(prompt) { onSent() } }
            } label: {
                if actions.busy { SenkoSpinner(.small) } else { Label(AppLocalized("Refresh"), systemImage: "arrow.clockwise") }
            }
            .disabled(actions.busy)
        } else {
            Button {
                Task { _ = await actions.send(prompt) }
            } label: {
                Label(AppLocalized("Refresh"), systemImage: "arrow.clockwise")
            }
            .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
            .senkoLoading(actions.busy)
        }
    }
}
