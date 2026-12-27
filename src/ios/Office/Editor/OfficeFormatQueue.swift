import SwiftUI

/// What runs once a sheet of tools is out of the way: the Office app shell's tool panel, Sheets' PivotTable fields, a
/// Slides control's own popover or sheet. SwiftUI presents one thing at a time: while the sheet is up, or still animating
/// out, an action waits for its onDismiss; otherwise it runs at once. Each action runs exactly once.
///
/// SwiftUI isn't bound to call onDismiss for a sheet that never appeared (opened and closed in one update), and a missed
/// onDismiss would leave `sheetOnScreen` set. So once the sheet is no longer wanted and has had `grace` to leave, whatever
/// still waits runs then.
@MainActor final class OfficeFormatQueue {
    /// The sheet is on screen, from its appearance until its onDismiss (or the fallback).
    private(set) var sheetOnScreen = false
    private var pending: [() -> Void] = []
    /// Longer than a sheet's dismissal animation.
    private let grace: TimeInterval
    /// Whether the sheet is still presented (its dismissal still animating, or something
    /// presented over it). The fallback waits while it is, so nothing presents over a sheet.
    var sheetStillShown: () -> Bool = { false }

    init(grace: TimeInterval = 1) {
        self.grace = grace
    }

    /// Closes the sheet (through `leave`) when it is open, then runs `action` now or after the sheet is gone.
    /// `sheetWanted`: whether the screen presents the sheet at that moment (for the fallback).
    func run(sheetOpen: Bool, leave: () -> Void, sheetWanted: @escaping () -> Bool, _ action: @escaping () -> Void) {
        let sheetInTheWay = sheetOnScreen || sheetOpen
        if sheetOpen { leave() }
        guard sheetInTheWay else { return action() }
        pending.append(action)
        sheetUnwanted(sheetWanted)
    }

    func sheetAppeared() { sheetOnScreen = true }

    /// The sheet's onDismiss: everything that waited runs, in order.
    func sheetDismissed() {
        sheetOnScreen = false
        let actions = pending
        pending = []
        actions.forEach { $0() }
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
    /// The tool sheet's presentation, wired to `queue`: its appearance and onDismiss, and the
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
