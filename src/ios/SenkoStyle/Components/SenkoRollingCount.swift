import SwiftUI

/// Which way a count moves when it changes.
enum SenkoRollDirection { case up, down, none }

extension SenkoMotion {
    /// A larger number arrives upward, a smaller one downward.
    static func roll(from old: Int, to new: Int) -> SenkoRollDirection {
        new > old ? .up : new < old ? .down : .none
    }
}

#if DEBUG
/// Set by any view that draws a rolling count, for tests (a resting render looks the same without it).
struct SenkoRollingCountKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}
#endif

/// A whole number in the locale's digits that rolls to its new value, in the caller's font and colour. The digits
/// are monospaced, so the ones that stay do not shift. Under Reduce Motion the number is replaced at once.
struct SenkoRollingCount: View {
    private let value: Int

    init(_ value: Int) {
        self.value = value
    }

    var body: some View {
        // The system's numeric transition takes its direction from the value it is given.
        Text(value, format: .number)
            .monospacedDigit()
            .contentTransition(.numericText(value: Double(value)))
            .senkoAnimation(.standard, value: value)
            #if DEBUG
            .transformPreference(SenkoRollingCountKey.self) { $0 = true }
            #endif
    }
}
