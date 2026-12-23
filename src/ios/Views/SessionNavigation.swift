import SwiftUI
import UIKit

/// A new chat has no stored row until its first message, so it is opened
/// under a draft id: `__new__<UUID>`, optionally ending in `__grp__<group>`
/// for a chat started in a model group. A unique id per draft makes
/// SwiftUI's `.id()` build a fresh chat view each time.
enum DraftSessionID {
    static let prefix = "__new__"
    static let groupSeparator = "__grp__"

    static func isDraft(_ id: String?) -> Bool { id?.hasPrefix(prefix) == true }

    static func make() -> String { prefix + UUID().uuidString }

    /// The model group a draft was started in.
    static func groupId(in id: String) -> String? {
        guard let separator = id.range(of: groupSeparator) else { return nil }
        let group = String(id[separator.upperBound...])
        return group.isEmpty ? nil : group
    }
}

/// What follows when the chat on screen changes.
enum SessionSwitch {
    /// The split layout's selection moved from `previous` to `new`.
    struct Selection: Equatable {
        /// The chat being left, to hold still while its views are torn down.
        var suspend: String?
        /// The real row of the draft on screen was picked: go back to the
        /// draft id so its chat view is kept. Nothing else happens then.
        var redirectTo: String?
        /// Leaving the draft: forget its draft and real ids.
        var clearDraftTracking = false
        /// Leaving a stored chat: its list preview may be stale.
        var refreshOutgoingPreview = false
    }

    static func selected(_ new: String?, previous: String?, draftRealId: String?, draftId: String?) -> Selection {
        let leaving = previous.flatMap { $0 == new ? nil : $0 }
        var result = Selection(suspend: leaving)
        if let draftRealId, new == draftRealId, let draftId {
            result.redirectTo = draftId
            return result
        }
        result.clearDraftTracking = !DraftSessionID.isDraft(new)
        result.refreshOutgoingPreview = leaving.map { !DraftSessionID.isDraft($0) } ?? false
        return result
    }

    /// The chat being left on the compact layout's stack: the one shown
    /// before, when it differs from the one shown now (nil on a pop to the list).
    static func leftOnStack(previous: String?, now: String?) -> String? {
        previous.flatMap { $0 == now ? nil : $0 }
    }

    /// The chat `id` stands for: the real one once the draft on screen has its stored row. The
    /// view keeps the draft id, so it can be reported again after that.
    static func stored(_ id: String?, draftRealId: String?, draftId: String?) -> String? {
        if let id, id == draftId, let draftRealId { return draftRealId }
        return id
    }

    /// How long a chat being left stays suspended.
    static let suspension: TimeInterval = 0.4

    /// Holds the chat being left still while its views are torn down: an
    /// update arriving mid-teardown crashed SwiftUI (EXC_BAD_ACCESS in
    /// AG::Subgraph::~NodeCache, split layout 2026-06-01, stack layout
    /// 2026-08-10). It resumes after `suspension`, so it catches up when
    /// shown again.
    @MainActor
    static func suspendOutgoing(_ id: String) {
        guard let viewModel = ViewModelCache.shared.get(for: id) else { return }
        viewModel.setSuspendedForTransition(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + suspension) { [weak viewModel] in
            viewModel?.setSuspendedForTransition(false)
        }
    }
}

/// Pushing a chat while the app is in the background lays out the whole
/// chat with no frame budget, which the watchdog kills, so such pushes wait
/// for the app to be active. Only the background waits: an inactive app is
/// on its way to the foreground (and is where a share URL arrives).
enum BackgroundNavigation {
    /// A held push older than this is dropped. Tapping a notification or a
    /// link and landing in the chat takes seconds, even on a slow cold launch;
    /// a push held for longer is from an app left suspended, and opening it
    /// would pull the user away from where they chose to be.
    static let ttl: TimeInterval = 90

    enum Commit: Equatable {
        case holdUntilActive
        case now(animated: Bool)
    }

    /// Animated only when asked, active, and Reduce Motion is off.
    static func commit(animated: Bool, state: UIApplication.State, reduceMotion: Bool) -> Commit {
        if state == .background { return .holdUntilActive }
        return .now(animated: animated && state == .active && !reduceMotion)
    }

    enum Flush: Equatable {
        /// Still in the background: keep it for a later flush.
        case keep
        case drop(age: TimeInterval)
        case apply(age: TimeInterval)
    }

    static func flush(heldAt: Date, state: UIApplication.State, now: Date = Date()) -> Flush {
        if state == .background { return .keep }
        let age = now.timeIntervalSince(heldAt)
        return age > ttl ? .drop(age: age) : .apply(age: age)
    }
}

/// Whether a change of the window's layout class (stack ↔ split) is applied
/// now. Only in the active scene: in the background, iOS lays the window out
/// at the iPhone Duo's other display size for its switcher snapshots, and the
/// split flip that follows would rebuild the chat on screen twice (a draft
/// mid-turn lost its view model that way). The return to active applies the
/// layout the window has then. [T-ios-draft-rebuild]
///
/// Nor while a screen, sheet or alert is open over the window: Home and the
/// chat are rebuilt, which closed whatever they had opened (a terminal and its
/// shell, a photo just taken, a recording) when the Duo was unfolded. The
/// layout under it waits until it closes.
enum LayoutChangeGate {
    static func applies(in phase: ScenePhase, covered: Bool) -> Bool { phase == .active && !covered }

    /// Whether anything is presented over the window's own content.
    @MainActor
    static func isCovered(_ window: UIWindow?) -> Bool {
        func presents(_ controller: UIViewController) -> Bool {
            controller.presentedViewController != nil || controller.children.contains(where: presents)
        }
        return window?.rootViewController.map(presents) ?? false
    }

    /// Returns once nothing covers the window. Closing one screen can open the next (the attachment menu, then the
    /// camera) or hand its result over, so it must stay uncovered for two checks. False when cancelled.
    @MainActor
    static func uncovered(every interval: Duration = .milliseconds(250), isCovered: () -> Bool) async -> Bool {
        var clear = 0
        while clear < 2 {
            do { try await Task.sleep(for: interval) } catch { return false }
            clear = isCovered() ? 0 : clear + 1
        }
        return true
    }

    /// A deferred foreground callback holds an older copy of the view's
    /// environment. Read its owning window when the callback runs, after any
    /// fold/unfold geometry changes, rather than restoring that stale layout.
    @MainActor
    static func splitOnReturn(window: UIWindow?, chatOnly: Bool) -> Bool {
        chatOnly || WindowMetrics.usesSplitNavigation(
            windowSize: WindowMetrics.bounds(of: window).size,
            idiom: window?.traitCollection.userInterfaceIdiom ?? UIDevice.current.userInterfaceIdiom)
    }
}

/// The split view's column visibility across a trip out of the app. On the
/// iPhone Duo the window is laid out at other sizes while backgrounded (its
/// switcher snapshots), and `NavigationSplitView` collapses the sidebar into
/// its binding then; `LayoutChangeGate` keeps the layout itself, but nothing
/// put the sidebar back. What showed when the app left is restored on the
/// return, unless the layout changed meanwhile (that change sets the columns).
enum SplitColumnsHold {
    /// The visibility to restore, or nil to leave the current one.
    static func restore(held: NavigationSplitViewVisibility?, heldWide: Bool,
                        current: NavigationSplitViewVisibility, wide: Bool) -> NavigationSplitViewVisibility? {
        guard let held, heldWide, wide, held != current else { return nil }
        return held
    }
}
