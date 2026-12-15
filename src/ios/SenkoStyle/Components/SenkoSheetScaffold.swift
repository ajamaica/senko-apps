import SwiftUI

/// A task sheet's frame: a leading title, the ✕ (in iPhone Duo's side rail while it shows), the body on paper and the
/// actions pinned at the bottom (one full-width action, or two stacked). A sheet that must be answered passes no
/// `close`: it has no ✕ and no drag indicator. The body scrolls in the space above the footer, so nothing in it can sit
/// under the pinned actions at any sheet height. A verbatim title (the request's own question, often long) is the body's
/// first element instead, where it wraps; that sheet keeps its drag indicator and a divider over the footer.
struct SenkoSheetScaffold<Content: View, Footer: View>: View {
    let title: Text
    let titleID: String?
    let closeID: String?
    let close: (() -> Void)?
    /// The title is the first element of the body (the verbatim form), not the bar's.
    let titleInBody: Bool
    /// A view id in the body to scroll to the top when it changes (Code's server sheet brings a new start card up).
    let reveal: String?
    @ViewBuilder let content: () -> Content
    @ViewBuilder let footer: () -> Footer

    init(title: LocalizedStringKey, closeID: String? = nil, close: (() -> Void)?, reveal: String? = nil,
         @ViewBuilder content: @escaping () -> Content, @ViewBuilder footer: @escaping () -> Footer) {
        self.title = Text(title); self.titleID = nil; self.titleInBody = false; self.reveal = reveal
        self.closeID = closeID; self.close = close; self.content = content; self.footer = footer
    }

    /// A title that is the request's own text (an action confirmation's question), shown as written; `titleID` is the
    /// title's test id.
    init(verbatimTitle: String, titleID: String? = nil, closeID: String? = nil, close: (() -> Void)?,
         @ViewBuilder content: @escaping () -> Content, @ViewBuilder footer: @escaping () -> Footer) {
        self.title = Text(verbatim: verbatimTitle); self.titleID = titleID; self.titleInBody = true; self.reveal = nil
        self.closeID = closeID; self.close = close; self.content = content; self.footer = footer
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: SenkoSpace.s0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: SenkoSpace.s16) {
                            if titleInBody {
                                title.senkoType(.title).foregroundStyle(SenkoColor.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .accessibilityAddTraits(.isHeader)
                                    .modifier(SenkoScaffoldTitleID(id: titleID))
                            }
                            content()
                        }
                            .frame(maxWidth: OfficeLayout.listMaxWidth, alignment: .leading)
                            // A title in the body sits 16 under the drag indicator; under a bar, 8.
                            .padding(.horizontal, SenkoSpace.s20).padding(.top, titleInBody ? SenkoSpace.s16 : SenkoSpace.s8)
                            .padding(.bottom, SenkoSpace.s24)
                            .frame(maxWidth: .infinity)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: reveal) { _, id in
                        guard let id else { return }
                        withAnimation { proxy.scrollTo(id, anchor: .top) }
                    }
                }
                if titleInBody { Divider().overlay(SenkoColor.line) }
                footer()
                    .frame(maxWidth: OfficeLayout.listMaxWidth)
                    .padding(.horizontal, SenkoSpace.s20).padding(.vertical, SenkoSpace.s12)
                    .frame(maxWidth: .infinity)
            }
            .background(SenkoColor.paper)
            .toolbar {
                if !titleInBody {
                    ToolbarItem(placement: .topBarLeading) {
                        title.senkoType(.title).foregroundStyle(SenkoColor.ink)
                            .accessibilityAddTraits(.isHeader).fixedSize()
                            .modifier(SenkoScaffoldTitleID(id: titleID))
                    }.sharedBackgroundVisibility(.hidden)
                }
            }
            // A body title with no ✕ leaves the bar empty: no bar.
            .toolbar(titleInBody && close == nil ? .hidden : .automatic, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .modifier(SenkoScaffoldClose(closeID: closeID, close: close))
        }
        .tint(SenkoColor.ember).foregroundStyle(SenkoColor.ink)
        .presentationBackground(SenkoColor.paper)
        .presentationDragIndicator(close == nil && !titleInBody ? .hidden : .visible)
    }
}

/// The title's test id, when it has one.
private struct SenkoScaffoldTitleID: ViewModifier {
    let id: String?

    func body(content: Content) -> some View {
        if let id { content.accessibilityIdentifier(id) } else { content }
    }
}

/// The scaffold's ✕, when it has one.
private struct SenkoScaffoldClose: ViewModifier {
    let closeID: String?
    let close: (() -> Void)?

    func body(content: Content) -> some View {
        if let close {
            content.senkoSheetClose(accessibilityID: closeID, action: close)
        } else {
            content
        }
    }
}
