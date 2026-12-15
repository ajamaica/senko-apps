import UIKit

/// A UIKit background-task assertion, ended once (by `end()` or by iOS's expiry): an editor going to the background
/// holds one while Ask Senko's message squashes and the document saves, so iOS gives them time to finish.
@MainActor
final class EditorBackgroundAssertion {
    private var id = UIBackgroundTaskIdentifier.invalid

    init() {
        id = UIApplication.shared.beginBackgroundTask(withName: "Editor Ask Senko") { [weak self] in // l10n-ok: a background task's name, never shown
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
