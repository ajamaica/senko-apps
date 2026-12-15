import SwiftUI

/// The chat transcript: a collection view with one row per user message and
/// per assistant header / block / footer.
///
/// - Heights: UIKit self-sizing, seeded from a measured → precalculated →
///   estimated ledger (`MessageListLayout`).
/// - Scrolling: two modes, following the bottom or holding still for a reader
///   (`MessageListScrollPolicy`).
/// - Rows: planned from the messages by `MessageListPlan`.
///
/// This type only creates the controller and forwards SwiftUI's inputs; the
/// state and behaviour live on `Coordinator` (MessageListCoordinator*.swift).
struct CollectionViewMessageListV3: UIViewControllerRepresentable {
    typealias ScrollMode = MessageListScrollMode
    enum Section { case main }

    @ObservedObject var vm: AIChatViewModel
    @Environment(\.openSenkoComputer) private var openComputer
    let inputFocused: Bool
    /// What the rows' buttons and menus call back into. Nil (the harness and
    /// test hosts) leaves every chat action off the rows.
    var actions: ChatTranscriptActions? = nil
    let maxContentWidth: CGFloat
    let floatingBarHeight: CGFloat
    let inputBarHeight: CGFloat

    /// False for an embedded list (the editor panel's): it keeps its own scroll flags on its coordinator instead of
    /// writing `vm.isNearBottom` / `vm.isAtFirstTurn`, which belong to the chat screen's list when both show one chat.
    var writesScrollFlagsToViewModel = true

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> MessageListViewController {
        let controller = MessageListViewController()
        // File drops are handled by the chat root's `.onDrop`; a drop
        // interaction here broke SwiftUI's drop highlight (T-filedrop GH#12).
        // Known before attach, so an embedded list never writes the view model's flags.
        context.coordinator.writesScrollFlagsToViewModel = writesScrollFlagsToViewModel
        context.coordinator.attach(to: controller, vm: vm)
        return controller
    }

    func updateUIViewController(_ controller: MessageListViewController, context: Context) {
        let coordinator = context.coordinator
        // SwiftUI reuses the controller (and coordinator) when AIChatView is
        // recreated, possibly with a different view model for the same session.
        // Actions first, so bridges a rebind rebuilds already offer this chat's.
        coordinator.actions = actions
        coordinator.writesScrollFlagsToViewModel = writesScrollFlagsToViewModel
        coordinator.rebindViewModelIfNeeded(vm)
        coordinator.openComputer = openComputer
        coordinator.maxContentWidth = maxContentWidth

        // Bottom inset: composer + floating tool bar + 8pt.
        coordinator.composerHeightChanged(to: inputBarHeight + floatingBarHeight + 8, inputBarHeight: inputBarHeight)
        coordinator.applyTopInset()
        coordinator.applySubViewportCompensation(caller: "updateUIVC")

        // Backstop for a snapshot deferred during a load whose completion edge
        // was missed: every SwiftUI re-render flushes it once loading is done
        // (not inside a streaming suspend, which has its own resume flush).
        let deferredByVM = vm.isLoadingSession || vm.streamingUIUpdatesSuspended
        if !deferredByVM {
            coordinator.flushPendingSnapshotIfNeeded(caller: "updateUIVC-backstop")
        }
        coordinator.inputFocusChanged(to: inputFocused)
    }
}
