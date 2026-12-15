import SwiftUI

/// What runs once Format is out of the way (OfficeEditorView's top-bar actions and alerts).
/// SwiftUI presents one thing at a time: while the format sheet is up, or still animating
/// out after a rotation made Format the side panel, an action waits for the sheet's
/// onDismiss; otherwise it runs at once. Each action runs exactly once.
///
/// SwiftUI isn't bound to call onDismiss for a sheet that never appeared (Format opened and
/// closed in one update), and a missed onDismiss would leave `sheetOnScreen` set. So once the
/// sheet is no longer wanted and has had `grace` to leave, whatever still waits runs then.
@MainActor final class OfficeFormatQueue {
    /// The sheet is on screen, from its appearance until its onDismiss (or the fallback).
    private(set) var sheetOnScreen = false
    private var pending: [(action: () -> Void, focus: Focus)] = []
    /// A `.backAfterSheet` action ran after the sheet: the focus goes back when the sheet it opened closes.
    private(set) var focusBackAfterSheet = false

    /// Where the focus goes after an action that waited for the format sheet (which took it).
    enum Focus {
        /// The action takes it (Find, Draft, a picker, an alert).
        case own
        /// It takes none (Redo): the focus goes back as if nothing had waited.
        case back
        /// It opens a sheet that takes none (Share, Rename, Document Info): the focus goes back once
        /// that sheet closes (`otherSheetDismissed`).
        case backAfterSheet
    }
    /// Longer than a sheet's dismissal animation.
    private let grace: TimeInterval
    /// Whether the format sheet is still presented (its dismissal still animating, or something
    /// presented over it). The fallback waits while it is, so nothing presents over a sheet.
    var sheetStillShown: () -> Bool = { false }

    init(grace: TimeInterval = 1) {
        self.grace = grace
    }

    /// Closes Format (through `leave`) when it is open, then runs `action` now or after the sheet is gone.
    /// `sheetWanted`: whether the screen presents the sheet at that moment (for the fallback).
    /// `focus`: what happens to the focus when the action waited (final review, parked 4).
    func run(formatOpen: Bool, asPanel: Bool, leave: () -> Void, sheetWanted: @escaping () -> Bool,
             focus: Focus = .own, _ action: @escaping () -> Void) {
        let sheetInTheWay = sheetOnScreen || (formatOpen && !asPanel)
        if formatOpen { leave() }
        guard sheetInTheWay else { return action() }
        pending.append((action, focus))
        sheetUnwanted(sheetWanted)
    }

    /// Called when the sheet is gone and no action that takes the focus waited for it (ruling 16: focus goes
    /// back to the page), or when the sheet a `.backAfterSheet` action opened closes.
    var closedWithNothingQueued: () -> Void = {}

    /// A sheet a top-bar action opened (Share, Rename, Document Info) closed.
    func otherSheetDismissed() {
        guard focusBackAfterSheet else { return }
        focusBackAfterSheet = false
        closedWithNothingQueued()
    }

    func sheetAppeared() { sheetOnScreen = true }

    /// Runs when the sheet has gone — its onDismiss or the fallback — before what waited for it. A no-op unless a screen
    /// sets it (Slides: the text and table editors wait for it; Docs and Sheets don't use it).
    var onGone: () -> Void = {}

    /// The sheet's onDismiss: everything that waited runs, in order.
    func sheetDismissed() {
        sheetOnScreen = false
        onGone()
        let actions = pending
        pending = []
        actions.forEach { $0.action() }
        let focus = Set(actions.map(\.focus))
        if focus.contains(.own) { return }
        if focus.contains(.backAfterSheet) {
            focusBackAfterSheet = true
        } else {
            closedWithNothingQueued()
        }
    }

    /// The sheet's binding went false (or an action is waiting for it to go): after the grace,
    /// if it is still not wanted, what waits runs as if onDismiss had come. A sheet that is up
    /// again by then keeps the queue for its own onDismiss.
    /// While the sheet is still presented after the grace (a slow dismissal), it waits another grace,
    /// up to `retries` times, so nothing presents over it; after that it runs, so nothing waits forever.
    func sheetUnwanted(_ sheetWanted: @escaping () -> Bool, retries: Int = 10) {
        DispatchQueue.main.asyncAfter(deadline: .now() + grace) { [weak self] in
            guard let self, !sheetWanted(), sheetOnScreen || !pending.isEmpty else { return }
            if retries > 0, sheetStillShown() { return sheetUnwanted(sheetWanted, retries: retries - 1) }
            sheetDismissed()
        }
    }
}

extension View {
    /// The format sheet's presentation, wired to `queue`: its appearance and onDismiss, and the
    /// fallback for an onDismiss SwiftUI doesn't send.
    func formatSheet<Content: View>(isPresented: Binding<Bool>, queue: OfficeFormatQueue,
                                    @ViewBuilder content: @escaping () -> Content) -> some View {
        sheet(isPresented: isPresented, onDismiss: { queue.sheetDismissed() }) {
            content().onAppear { queue.sheetAppeared() }
        }
        .onChange(of: isPresented.wrappedValue) { _, presented in
            if !presented { queue.sheetUnwanted { isPresented.wrappedValue } }
        }
    }
}
