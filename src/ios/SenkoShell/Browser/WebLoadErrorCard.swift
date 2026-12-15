import SwiftUI

/// A page that did not load: the error as an empty section on paper, with Try Again.
struct WebLoadErrorOverlay: View {
    let error: WebLoadError
    let onRetry: () -> Void

    var body: some View {
        SenkoSectionEmpty(title: Text(verbatim: error.title), systemImage: error.systemImage,
                          message: Text(verbatim: error.message)) {
            Button(action: onRetry) {
                Label("Try Again", systemImage: "arrow.clockwise")
            }.buttonStyle(.senko(.primary))
        }
        .frame(maxWidth: 360)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SenkoColor.paper)
    }
}
