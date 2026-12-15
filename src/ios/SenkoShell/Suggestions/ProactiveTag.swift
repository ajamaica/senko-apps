import SwiftUI

/// Marks a chat Senko started on its own (a nudge, an automation or a scheduled run).
struct ProactiveTag: View {
    var body: some View {
        HStack(spacing: 3) {
            SenkoMark.image(size: .small)
            Text("Proactive").senkoType(.micro)
        }
        .foregroundStyle(SenkoColor.ember)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Capsule().fill(SenkoColor.ember.opacity(0.12)))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppLocalized("Started by Senko"))
    }
}
