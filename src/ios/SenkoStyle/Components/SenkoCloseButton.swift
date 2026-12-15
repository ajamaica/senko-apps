import SwiftUI

/// The ✕ circle that closes a sheet or panel.
struct SenkoCloseButton: View {
    let label: LocalizedStringKey
    let action: () -> Void

    init(label: LocalizedStringKey = "Close", action: @escaping () -> Void) {
        self.label = label; self.action = action
    }

    var body: some View { SenkoCircleButton("xmark", label: label, action: action) }
}
