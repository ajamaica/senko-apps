import SwiftUI
import UIKit

// The app text-size preference applied to a view tree, and the two-way
// mapping between SwiftUI's and UIKit's text-size categories.

/// The system's own size, recorded by the outermost `appFontScale()` so an
/// inner one (a sheet, a nested root) starts from it rather than from an
/// already adjusted size.
private struct AppSystemTypeSizeKey: EnvironmentKey {
    static let defaultValue: DynamicTypeSize? = nil
}

extension EnvironmentValues {
    fileprivate var appSystemTypeSize: DynamicTypeSize? {
        get { self[AppSystemTypeSizeKey.self] }
        set { self[AppSystemTypeSizeKey.self] = newValue }
    }
}

private struct AppFontScaleModifier: ViewModifier {
    @ObservedObject private var settings = FontSettings.shared
    @Environment(\.dynamicTypeSize) private var inheritedSize
    @Environment(\.appSystemTypeSize) private var systemSize

    func body(content: Content) -> some View {
        let originalSize = systemSize ?? inheritedSize
        return content
            .environment(\.appSystemTypeSize, originalSize)
            .dynamicTypeSize(settings.appBaseScale.adjusted(originalSize))
    }
}

extension View {
    /// Applies the app text-size preference once, however deeply nested.
    func appFontScale() -> some View { modifier(AppFontScaleModifier()) }
}

extension DynamicTypeSize {
    init(senkoCategory category: UIContentSizeCategory) {
        self = Self.nativeCategories.first(where: { $0.1 == category })?.0 ?? .large
    }

    static let nativeCategories: [(DynamicTypeSize, UIContentSizeCategory)] = [
        (.xSmall, .extraSmall), (.small, .small), (.medium, .medium), (.large, .large),
        (.xLarge, .extraLarge), (.xxLarge, .extraExtraLarge), (.xxxLarge, .extraExtraExtraLarge),
        (.accessibility1, .accessibilityMedium), (.accessibility2, .accessibilityLarge),
        (.accessibility3, .accessibilityExtraLarge), (.accessibility4, .accessibilityExtraExtraLarge),
        (.accessibility5, .accessibilityExtraExtraExtraLarge)
    ]
}

extension UIContentSizeCategory {
    init(senkoSize size: DynamicTypeSize) {
        self = DynamicTypeSize.nativeCategories.first(where: { $0.0 == size })?.1 ?? .large
    }
}
