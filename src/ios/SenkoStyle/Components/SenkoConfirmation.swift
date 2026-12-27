import SwiftUI
import UIKit

/// Confirm in place: a button that stays on screen shows a check and a short word where its icon and label were, for
/// `SenkoMotion.toastShort`, then returns. `.senkoConfirms(_:count:)` keeps the time; `SenkoActionButtonStyle` and
/// `SenkoIconButton` draw the state.
enum SenkoConfirmation {
    static let symbol = "checkmark"

    /// The word in the app's language. The button draws this string and VoiceOver is told the same one.
    static func resolve(_ word: LocalizedStringResource) -> String { AppLocalized(word) }

    /// Whether a word's key is a plain phrase. The app's lookup does not fill in values, so a key with a format
    /// specifier would show the specifier itself.
    static func isPlainPhrase(_ key: String) -> Bool { !key.contains("%") }
}

/// When a confirmation may start.
enum SenkoConfirmationClock {
    /// Whether a rise of `count` at `now` starts a confirmation: false while one is showing.
    static func starts(showingUntil: Date?, now: Date) -> Bool {
        guard let showingUntil else { return true }
        return now >= showingUntil
    }
}

extension EnvironmentValues {
    /// The word a button below is confirming with right now; nil while it shows its own label.
    @Entry var senkoConfirmation: Text?
    /// The word a button below can confirm with, showing or not, so it keeps room for it.
    @Entry var senkoConfirmationWord: Text?
}

#if DEBUG
/// How long a confirmation shows; tests shorten or lengthen it.
struct SenkoConfirmationDurationKey: EnvironmentKey {
    static let defaultValue: TimeInterval = SenkoMotion.toastShort
}

extension EnvironmentValues {
    var senkoConfirmationDuration: TimeInterval {
        get { self[SenkoConfirmationDurationKey.self] }
        set { self[SenkoConfirmationDurationKey.self] = newValue }
    }
}
#endif

extension View {
    /// Shows `word` with a check in place of the button's icon and label each time `count` goes up, for
    /// `SenkoMotion.toastShort`, then returns. The word is a plain phrase with no values in it.
    ///
    /// Put it on a button with `.buttonStyle(.senko(…))` or on a `SenkoIconButton`. The button keeps the wider label's
    /// width, stays enabled, and ignores a rise while the word shows. The word is announced to VoiceOver. An icon
    /// button swaps its symbol for the check and keeps its spoken name; the `SenkoIconButton` form that draws its own
    /// glyph does not confirm.
    ///
    /// The word draws in the font around the button. A button in a card that sets its type role inside its label must
    /// set the role outside the button instead, or the word does not match the label.
    ///
    /// Attach it to one button: every Style button inside the view it is on shows the word. A rise is announced even
    /// where nothing can draw the confirmation (an icon button that draws its own glyph, or a view that is not a Style
    /// button).
    func senkoConfirms(_ word: LocalizedStringResource, count: Int) -> some View {
        assert(SenkoConfirmation.isPlainPhrase(word.key),
               "The confirmation word must be a plain phrase with no values in it: \(word.key)")
        return modifier(SenkoConfirmsModifier(word: word, count: count))
    }
}

private struct SenkoConfirmsModifier: ViewModifier {
    let word: LocalizedStringResource
    let count: Int
    #if DEBUG
    @Environment(\.senkoConfirmationDuration) private var duration
    #else
    private let duration = SenkoMotion.toastShort
    #endif
    @State private var showingUntil: Date?

    func body(content: Content) -> some View {
        // Looked up each time the body runs, so a change of the app's language is picked up.
        let resolved = SenkoConfirmation.resolve(word)
        return content
            .environment(\.senkoConfirmation, showingUntil == nil ? nil : Text(verbatim: resolved))
            .environment(\.senkoConfirmationWord, Text(verbatim: resolved))
            .onChange(of: count) { old, new in
                let now = Date()
                guard new > old, SenkoConfirmationClock.starts(showingUntil: showingUntil, now: now) else { return }
                showingUntil = now.addingTimeInterval(duration)
                UIAccessibility.post(notification: .announcement, argument: resolved)
            }
            .task(id: showingUntil) {
                guard let end = showingUntil else { return }
                try? await Task.sleep(for: .seconds(max(end.timeIntervalSinceNow, 0)))
                guard !Task.isCancelled else { return }
                // Only its own end: a rise accepted just after it may already have started another.
                if showingUntil == end { showingUntil = nil }
            }
    }
}

/// The action button's label and its confirmed form, stacked: the button takes the larger of the two, so its width
/// does not change when one gives way to the other. The hidden one is hidden from accessibility too. Each moves half
/// of `SenkoMotion.rise` as it fades; under Reduce Motion it only fades.
struct SenkoConfirmationSwap<Resting: View, Confirmed: View>: View {
    @Environment(\.senkoReduceMotion) private var reduceMotion
    let isConfirmed: Bool
    let label: Resting
    let confirmed: Confirmed

    var body: some View {
        let travel = reduceMotion ? 0 : SenkoMotion.rise / 2
        ZStack {
            layer(label, shown: !isConfirmed, hiddenOffset: -travel)
            layer(confirmed, shown: isConfirmed, hiddenOffset: travel)
        }
    }

    private func layer(_ content: some View, shown: Bool, hiddenOffset: CGFloat) -> some View {
        content
            // A plain fade, so it stays under Reduce Motion.
            .animation(.senko(.standard)) { $0.opacity(shown ? 1 : 0) }
            .animation(SenkoMotion.animation(.standard, reduceMotion: reduceMotion)) {
                $0.offset(y: shown ? 0 : hiddenOffset)
            }
            .accessibilityHidden(!shown)
    }
}
