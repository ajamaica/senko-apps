import SwiftUI

/// The project's chat over the phone's stage (`CodeWorkspaceModel.senkoOpen`) and in the Senko pane (iPad, the unfolded Duo): the shared Ask Senko panel
/// filling what Code gives it (`EditorChatPanelPlacement.fill`), with Code's empty state. The header, transcript,
/// "Updated by Senko" with Undo, the chip and the composer are all the shared panel's; Code adds no chat view of its
/// own. The workspace owns the chat (`CodeWorkspaceModel.senko`) and keeps it attached while other tabs show, so
/// nothing here closes it. It is a plain view in the workspace's own SwiftUI tree, never in a hosting controller of its
/// own, so a touch beside it reaches the editor. Android twin: code/senko/CodeSenkoView.kt.
struct CodeSenkoView: View {
    let host: CodeEditorHost
    /// Phones: back to the mode under the panel. Nil in a pane, which nothing minimizes.
    let minimize: (() -> Void)?
    /// Whether the panel's buttons go on Duo's side rail; nil follows the window.
    let sideRail: Bool?

    init(host: CodeEditorHost, minimize: (() -> Void)? = nil, sideRail: Bool? = nil) {
        self.host = host
        self.minimize = minimize
        self.sideRail = sideRail
    }

    /// The panel's ids: `code.senko.panel`, `code.senko.field`, `code.senko.chip`, … (chat-panel-ids.json).
    static let idPrefix = "code.senko"

    var body: some View {
        // An approval shows as the card on its tool row (`CodeApprovalCardView`); the workspace's banner points there
        // from the other tabs, and here too while the card's row is off screen (the person scrolled up).
        VStack(spacing: 0) {
            if let request = host.agentTools.broker.current, armed == request,
               !host.approvalScreen.shown.contains(request.cardID ?? request.toolUseID) {
                CodeApprovalBanner(request: request) { host.revealApproval() }
                    .padding(.bottom, 6)
            }
            EditorChatPanel(session: host.chat, state: host.state, idPrefix: Self.idPrefix, sideRail: sideRail,
                            railTopInset: ShellRail.askPanelTopInset(layout: .folded), placement: .fill,
                            emptyState: AnyView(CodeSenkoEmptyState(host: host)), onMinimize: minimize) {}
        }
        // A new request's card is brought into view first (its row may still be measured): the banner waits a moment,
        // so it never takes the room the card is coming into.
        .task(id: host.agentTools.broker.current) {
            armed = nil
            guard let request = host.agentTools.broker.current else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { armed = request }
        }
    }

    /// The waiting request the banner may show for (set a moment after it starts waiting).
    @State private var armed: CodeApprovalRequest?
}

/// The Senko pane before its chat exists: a quiet spinner while the project opens (a failed open shows the workspace's
/// alert, and leaves this blank).
struct CodeSenkoLoading: View {
    let loading: Bool

    var body: some View {
        ZStack {
            SenkoColor.paper
            if loading { SenkoSpinner().accessibilityIdentifier("code.senko.loading") }
        }
    }
}
