import SwiftUI

/// An empty section, ported from Android's small empty state (creator Q19): an optional 24 pt ember icon, the title in
/// `body` emphasis, an optional help line in `caption` `secondary`, and an optional trailing action, centred with
/// 24 × 28 padding.
struct SenkoSectionEmpty<Action: View>: View {
    let title: Text
    let systemImage: String?
    let message: Text?
    let action: Action

    init(_ title: LocalizedStringKey, systemImage: String? = nil, message: LocalizedStringKey? = nil,
         @ViewBuilder action: () -> Action) {
        self.init(title: Text(title), systemImage: systemImage, message: message.map { Text($0) }, action: action)
    }

    /// For text that is already localized or not Senko's own words (a page's load error, an error's description):
    /// pass `Text(verbatim:)`, or `Text("key")` for the parts that are Senko's.
    init(title: Text, systemImage: String? = nil, message: Text? = nil, @ViewBuilder action: () -> Action) {
        self.title = title; self.systemImage = systemImage; self.message = message; self.action = action()
    }

    var body: some View {
        VStack(spacing: SenkoSpace.s8) {
            VStack(spacing: SenkoSpace.s8) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: SenkoIconSize.large, weight: .regular))
                        .foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                        .padding(.bottom, SenkoSpace.s4)
                }
                title.senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                    .multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                if let message {
                    message.senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .accessibilityElement(children: .combine)
            action.padding(.top, SenkoSpace.s4)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, SenkoSpace.s24).padding(.vertical, SenkoSpace.s24 + SenkoSpace.s4)
    }
}

extension SenkoSectionEmpty where Action == EmptyView {
    init(_ title: LocalizedStringKey, systemImage: String? = nil, message: LocalizedStringKey? = nil) {
        self.init(title, systemImage: systemImage, message: message) { EmptyView() }
    }

    init(title: Text, systemImage: String? = nil, message: Text? = nil) {
        self.init(title: title, systemImage: systemImage, message: message) { EmptyView() }
    }
}
