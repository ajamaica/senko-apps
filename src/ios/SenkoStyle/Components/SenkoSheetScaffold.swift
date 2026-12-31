import SwiftUI

/// A task sheet's frame: a centred title, the ✕ (in iPhone Duo's side rail while it shows), the body on paper and the
/// actions pinned at the bottom (one full-width action, or two stacked). A sheet that must be answered passes no
/// `close`: it has no ✕ and no drag indicator. The body scrolls in the space above the footer, so nothing in it can sit
/// under the pinned actions at any sheet height. A verbatim title (the request's own question, often long) is the body's
/// first element instead, where it wraps; that sheet keeps its drag indicator and a divider over the footer.
/// `fitsContent` makes the sheet as tall as its body and footer need, up to the full height (a short form); beside
/// iPhone Duo's side rail it keeps the full height, and the system raises it to the full height while the keyboard is up.
/// `footerFollowsKeyboard: false` lets the keyboard cover the footer instead of lifting it, for a sheet whose only
/// field sits at the top of the body.
struct SenkoSheetScaffold<Content: View, Footer: View>: View {
    let title: Text
    let titleID: String?
    let closeID: String?
    let close: (() -> Void)?
    /// The title is the first element of the body (the verbatim form), not the bar's.
    let titleInBody: Bool
    /// A view id in the body to scroll to the top when it changes (Code's server sheet brings a new start card up).
    let reveal: String?
    /// The sheet is only as tall as its body and footer need.
    let fitsContent: Bool
    /// False: the keyboard covers the footer; nothing in the sheet moves when it opens.
    let footerFollowsKeyboard: Bool
    @State private var fit = SenkoSheetFit()
    @ViewBuilder let content: () -> Content
    @ViewBuilder let footer: () -> Footer

    init(title: LocalizedStringKey, closeID: String? = nil, close: (() -> Void)?, reveal: String? = nil,
         fitsContent: Bool = false, footerFollowsKeyboard: Bool = true,
         @ViewBuilder content: @escaping () -> Content, @ViewBuilder footer: @escaping () -> Footer) {
        self.title = Text(title); self.titleID = nil; self.titleInBody = false; self.reveal = reveal
        self.fitsContent = fitsContent; self.footerFollowsKeyboard = footerFollowsKeyboard
        self.closeID = closeID; self.close = close; self.content = content; self.footer = footer
    }

    /// A title that is the request's own text (an action confirmation's question), shown as written; `titleID` is the
    /// title's test id.
    init(verbatimTitle: String, titleID: String? = nil, closeID: String? = nil, close: (() -> Void)?,
         @ViewBuilder content: @escaping () -> Content, @ViewBuilder footer: @escaping () -> Footer) {
        self.title = Text(verbatim: verbatimTitle); self.titleID = titleID; self.titleInBody = true; self.reveal = nil
        self.fitsContent = false; self.footerFollowsKeyboard = true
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
                            .modifier(SenkoSheetMeasure(active: fitsContent) { fit.body = $0 })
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
                    .modifier(SenkoSheetMeasure(active: fitsContent) { fit.footer = $0 })
            }
            // The part of the sheet the body and footer share with no keyboard up, and the same with the sheet's bar
            // over it: neither moves when the keyboard opens, so the fitted height does not either.
            .background { Color.clear.modifier(SenkoSheetMeasure(active: fitsContent) { fit.region = $0 }).ignoresSafeArea(.keyboard) }
            .background {
                Color.clear.modifier(SenkoSheetMeasure(active: fitsContent) { fit.reach = $0 })
                    .ignoresSafeArea(.container, edges: .top).ignoresSafeArea(.keyboard)
            }
            .ignoresSafeArea(footerFollowsKeyboard ? [] : .keyboard, edges: .bottom)
            .background(SenkoColor.paper)
            .toolbar {
                if !titleInBody {
                    ToolbarItem(placement: .principal) {
                        SenkoNavigationTitle(title: title)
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
        .modifier(SenkoSheetFitted(fits: fitsContent, height: fit.height))
        .senkoMacSheet(width: 540, height: 460, minWidth: 440, minHeight: 320)
    }
}

/// What a fitted sheet measures: the part of the sheet the body and footer share (the sheet less its bar and the
/// bottom inset), that part with the bar over it, and the heights the body and the footer ask for.
struct SenkoSheetFit: Equatable {
    var region: CGFloat = 0
    var reach: CGFloat = 0
    var body: CGFloat = 0
    var footer: CGFloat = 0

    /// The height that shows the whole body over the footer, under the sheet's bar; nil until the sheet has been
    /// measured. The system adds the bottom inset to a sheet's height itself, so it is not counted here.
    var height: CGFloat? {
        guard reach > 0, region > 0, body > 0 else { return nil }
        return (reach - region + body + footer).rounded(.up)
    }

    /// The one height a fitted sheet stops at: the measured one, or the full height before it is measured and beside
    /// iPhone Duo's side rail.
    static func detent(height: CGFloat?, sideRail: Bool) -> PresentationDetent {
        guard let height, !sideRail else { return .large }
        return .height(height)
    }
}

/// Reports a view's height, when the sheet is a fitted one.
private struct SenkoSheetMeasure: ViewModifier {
    let active: Bool
    let report: (CGFloat) -> Void

    func body(content: Content) -> some View {
        if active {
            content.onGeometryChange(for: CGFloat.self, of: \.size.height) { report($0) }
        } else {
            content
        }
    }
}

/// A fitted sheet's one height, the full height until it has been measured; other sheets keep the system's. Beside
/// iPhone Duo's side rail a fitted sheet keeps the full height too: the rail and its ✕ stand over the top of a shorter
/// one. Kept in its own modifier so the rail tracking state stays out of the sheet.
private struct SenkoSheetFitted: ViewModifier {
    let fits: Bool
    let height: CGFloat?
    @State private var sideRail = WindowMetrics.hasSideRail()

    func body(content: Content) -> some View {
        if fits {
            content.presentationDetents([SenkoSheetFit.detent(height: height, sideRail: sideRail)])
                .tracksSideRail($sideRail)
        } else {
            content
        }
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
