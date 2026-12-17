import SwiftUI

/// Even an inline system title can sit at the leading edge on the Duo outer display.
/// Keep the native title for navigation history, Back and accessibility, and draw one principal label.
extension View {
    func senkoNavigationTitle(_ title: Text) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    SenkoNavigationTitle(title: title)
                }
                .sharedBackgroundVisibility(.hidden)
            }
    }
}

struct SenkoNavigationTitle: View {
    let title: Text

    var body: some View {
        title
            .senkoType(.headline)
            .foregroundStyle(SenkoColor.ink)
            .lineLimit(1)
            .multilineTextAlignment(.center)
            .accessibilityAddTraits(.isHeader)
    }
}
