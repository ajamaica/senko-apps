import SwiftUI

extension View {
    /// The row pattern, for a row that can be added or removed: it fades in, and fades out faster. Make the
    /// change with `withSenkoRowChange` so the other rows move with it. Reduce Motion drops the fade.
    func senkoRowTransition() -> some View {
        modifier(SenkoRowTransitionModifier())
    }
}

/// Changes the data behind a list so that the rows that stay move to their new places. Under Reduce Motion
/// the change lands at once.
@discardableResult
func withSenkoRowChange<Result>(reduceMotion: Bool = UIAccessibility.isReduceMotionEnabled,
                                _ body: () throws -> Result) rethrows -> Result {
    try withSenkoAnimation(.emphasized, reduceMotion: reduceMotion, body)
}

#if DEBUG
/// Set by any row that has the row transition, for tests (a resting row looks the same without it).
struct SenkoRowTransitionKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}
#endif

private struct SenkoRowTransitionModifier: ViewModifier {
    @Environment(\.senkoReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            #if DEBUG
            .transformPreference(SenkoRowTransitionKey.self) { $0 = true }
            #endif
            .transition(reduceMotion ? .identity : .asymmetric(
                insertion: .opacity.animation(.senko(.emphasized)),
                removal: .opacity.animation(.senko(.standard))))
    }
}
