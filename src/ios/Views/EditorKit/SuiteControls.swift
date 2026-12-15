import SwiftUI

/// A consistent frame for actual project previews, with neutral fallback artwork.
struct SuiteThumbnail<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        content().frame(width: 64, height: 60)
            .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
            .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.sm))
            .overlay(RoundedRectangle(cornerRadius: SenkoRadius.sm).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
            .accessibilityHidden(true)
    }
}
