import SwiftUI
import UIKit

/// The app's haptics, named by what happened rather than by generator style. Generators are kept and
/// reused, so this works from view models as well as views.
@MainActor
enum SenkoHaptics {
    enum Event: CaseIterable {
        /// A choice moved: a mode, a chip, a recognised item.
        case selection
        /// A small direct action landed: sent, copied a path, dropped a point, snapped.
        case lightTap
        /// A swipe or pull crossed the point where letting go will act.
        case thresholdCrossed
        /// A deliberate action took effect: the shutter, entering selection, pinning.
        case actionConfirmed
        /// Something the person asked for succeeded: copied.
        case success
        /// Long-running work ended on its own (a reply finished): softer than `success`, as it happens often.
        case workFinished
        case warning
        case error
    }

    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static let lightImpact = UIImpactFeedbackGenerator(style: .light)
    private static let mediumImpact = UIImpactFeedbackGenerator(style: .medium)
    private static let softImpact = UIImpactFeedbackGenerator(style: .soft)
    private static let notification = UINotificationFeedbackGenerator()
    private static var silencedDepth = 0

    /// Tests observe the events here; nothing else should set it.
    static var observer: ((Event) -> Void)?

    static func play(_ event: Event) {
        guard silencedDepth == 0 else { return }
        observer?(event)
        switch event {
        case .selection: selectionGenerator.selectionChanged()
        case .lightTap: lightImpact.impactOccurred()
        case .thresholdCrossed, .actionConfirmed: mediumImpact.impactOccurred()
        case .workFinished: softImpact.impactOccurred()
        case .success: notification.notificationOccurred(.success)
        case .warning: notification.notificationOccurred(.warning)
        case .error: notification.notificationOccurred(.error)
        }
    }

    /// Wakes the engine ahead of an event that is about to be possible (a drag began).
    static func prepare(_ event: Event) {
        switch event {
        case .selection: selectionGenerator.prepare()
        case .lightTap: lightImpact.prepare()
        case .thresholdCrossed, .actionConfirmed: mediumImpact.prepare()
        case .workFinished: softImpact.prepare()
        case .success, .warning, .error: notification.prepare()
        }
    }

    /// Runs an action whose gesture already gave its haptic, without the action's own: a swipe-to-send
    /// ticks once when it arms, not again when the message goes.
    static func silenced(_ body: () -> Void) {
        silencedDepth += 1
        defer { silencedDepth -= 1 }
        body()
    }
}

extension View {
    /// Plays `event` whenever `trigger` changes and `condition` allows it.
    func senkoHaptic<Trigger: Equatable>(_ event: SenkoHaptics.Event, trigger: Trigger,
                                         condition: @escaping (_ old: Trigger, _ new: Trigger) -> Bool = { _, _ in true }) -> some View {
        onChange(of: trigger) { old, new in
            if condition(old, new) { SenkoHaptics.play(event) }
        }
    }
}
