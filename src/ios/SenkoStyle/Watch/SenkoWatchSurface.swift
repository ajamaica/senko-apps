#if os(watchOS)
import SwiftUI

/// A Watch screen: its content in one scrolling column on paper.
struct SenkoWatchScreen<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SenkoSpace.s10) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, SenkoSpace.s4)
                .padding(.bottom, SenkoSpace.s12)
        }
        .containerBackground(SenkoColor.paper, for: .navigation)
    }
}

extension View {
    /// A full-width surface for a group of content inside a reply: a card, a code block. `raised` is for a surface
    /// that sits on another one.
    func senkoWatchCard(radius: CGFloat = SenkoRadius.lg, padding: CGFloat = SenkoSpace.s10, raised: Bool = false) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background(raised ? SenkoColor.raised : SenkoColor.surface, in: RoundedRectangle(cornerRadius: radius))
    }
}

#Preview {
    NavigationStack {
        SenkoWatchScreen {
            Text("Weather").senkoType(.caption, emphasis: true).foregroundStyle(SenkoColor.ember).senkoWatchCard()
        }
    }
}
#endif
