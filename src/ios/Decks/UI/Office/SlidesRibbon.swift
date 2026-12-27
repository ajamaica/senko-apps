import SwiftUI

/// The Slides ribbon (spec §4.1–4.2): the shared tab strip (scrolling, plan ruling 8) over one OfficeRibbonRow of the
/// open tab's tools; what doesn't fit goes into More (OfficeRibbonFit), More Tools last. The context tab appears with
/// its selection; a saved context tab with no selection shows Home. Android twin: SlidesRibbon.kt.
struct SlidesRibbon: View {
    @Bindable var model: DeckModel
    @Binding var tab: SlideRibbon.Tab
    @State private var width: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.slidesRouter) private var router
    /// Bumped to close More (OfficeRibbonRow's resetKey) before one of its tools hands on.
    @State private var moreResets = 0
    /// What More's tools hand on waits for its popover to have gone (final review I3; the + grid's OfficeFormatQueue).
    @State private var moreQueue = OfficeFormatQueue()

    /// The router More's tools see: each request closes More first and presents once its popover has gone. A sheet asked
    /// for while the popover is still up (or leaving) is dropped or held by UIKit.
    private var overflowRouter: SlidesRouter {
        let base = router
        let queue = moreQueue
        let close = $moreResets
        let after: (@escaping () -> Void) -> Void = { action in
            queue.run(formatOpen: true, asPanel: false, leave: { close.wrappedValue += 1 }, sheetWanted: { false }, action)
        }
        var wrapped = base
        wrapped.form = { control in after { base.form(control) } }
        wrapped.moreTools = { group in after { base.moreTools(group) } }
        wrapped.importer = { id, media in after { base.importer(id, media) } }
        wrapped.review = { kind in after { base.review(kind) } }
        wrapped.tool = { tool in after { base.tool(tool) } }
        wrapped.present = { action in after { base.present(action) } }
        return wrapped
    }

    private var tabs: [SlideRibbon.Tab] { SlideRibbon.tabs(context: model.selectionFormat.context) }
    /// The tab shown: a context tab only while its selection is there.
    private var shown: SlideRibbon.Tab { tabs.contains(tab) ? tab : .home }

    /// Each tab's natural width: its title (the strip's `body` emphasis font at the default size, as UIKit draws it,
    /// 2 points of inset each side, at least 44 wide). Measured here because the shared strip has no intrinsic size.
    /// These constants are copied from the shared strip (Office/Editor/OfficeRibbon.swift, OfficeRibbonTabStrip.TabStripView:
    /// font, contentInsets, the 44 minimum width, stack.spacing); keep them in step with it.
    private var tabWidths: [CGFloat] {
        // The strip's tab font: `body` emphasis fixed at the default size (OfficeRibbonTabStrip).
        let role = SenkoType.body.uiFont(emphasis: true, sizeCategory: .large)
        let font = UIFont(descriptor: UIFontDescriptor(name: role.fontName, size: role.pointSize), size: 0)
        return tabs.map { max(44, ceil((SlidesWords.tab($0) as NSString).size(withAttributes: [.font: font]).width) + 4) }
    }

    /// The strip's natural width: the tabs with 20 between them.
    private var stripWidth: CGFloat {
        let widths = tabWidths
        return widths.reduce(0, +) + CGFloat(max(0, widths.count - 1)) * Self.tabSpacing
    }

    private static let tabSpacing: CGFloat = 20

    /// The tab's tools as the shared table has them, but for Play from Current Slide: the document bar's Play is that
    /// command, and it shows above every tab.
    static func groups(_ tab: SlideRibbon.Tab) -> [[SlideRibbon.Tool]] {
        SlideRibbon.groups(tab).map { $0.filter { $0 != .playCurrent } }
    }

    var body: some View {
        OfficeOfferedWidth {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            // The strip is one UIKit view, so the scroll targets are explicit edges around it.
                            HStack(spacing: 0) {
                                Color.clear.frame(width: 1, height: 1)
                                OfficeRibbonTabStrip(tabs: tabs.map { .init(id: $0.id, title: SlidesWords.tab($0)) },
                                                     selected: shown.id, stripID: "slides.ribbon.tabs", sizesToTitles: true) { id in
                                    if let picked = tabs.first(where: { $0.id == id }) { tab = picked }
                                }
                                // The shared strip has no intrinsic width (it fills what it is offered), so it is given its tabs'.
                                .frame(width: stripWidth)
                                // One invisible scroll target per tab, laid out as the strip lays out its buttons.
                                .background(alignment: .leading) {
                                    HStack(spacing: Self.tabSpacing) {
                                        ForEach(Array(zip(tabs, tabWidths)), id: \.0) { tab, width in
                                            Color.clear.frame(width: width, height: 1).id("tab." + tab.id)
                                        }
                                    }
                                    .accessibilityHidden(true)
                                }
                                Color.clear.frame(width: 1, height: 1).id("end")
                            }
                            // 44 like Docs' strip (OfficeRibbon.tabStrip), so each tab is a 44-point target (S4 critique #10).
                            .frame(height: 44)
                            // A saved context tab comes into view once the strip has its width (and when it changes).
                            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _ in
                                if shown.isContext { proxy.scrollTo("end", anchor: .trailing) }
                            }
                        }
                        // A context tab (always last) scrolls to the strip's end. A main tab scrolls only as far as it must
                        // to be wholly in view (no anchor): a visible tab doesn't move, a clipped one comes fully in, and
                        // the tapped tab is never scrolled off-screen (Android twin: SlidesTabStrip.reveal).
                        .onChange(of: shown) { _, now in
                            withSenkoAnimation {
                                if now.isContext { proxy.scrollTo("end", anchor: .trailing) } else { proxy.scrollTo("tab." + now.id) }
                            }
                        }
                    }
                    // Ask Senko at the tab row's end on every tab, as in Docs and Sheets (the editors' shared shell): the
                    // bar and Duo's rail have none while the ribbon shows.
                    SenkoAskPill(working: model.askMinimized && model.askWorking) { model.openAsk(withSelection: false) }
                        .disabled(model.snapshot == nil)
                        .accessibilityAddTraits(model.askOpen ? .isSelected : [])
                        .accessibilityIdentifier("office.ask")
                }
                OfficeRibbonRow(groups: Self.groups(shown), available: width - CGFloat(SlideRibbon.rowPadding),
                                height: SlideRibbon.rowHeight(largeText: typeSize > .large), moreID: "slides.ribbon.more", resetKey: "\(shown.rawValue).\(moreResets)") { tool in
                    SlidesToolView(model: model, tool: tool, moreGroup: SlideRibbon.moreToolsGroup(shown, kind: model.selectionFormat.kind))
                        // The row is a fixed 64 at the large sizes: its tools' faces stop growing at the largest
                        // non-accessibility size so no glyph spills out of its 44-point box or the row (S4 Task 8 fix
                        // rounds 1-2). Only the faces: what a tool presents keeps the full size, and so do the font and
                        // size fields (they widen, measured by the fit) and the More popover, which isn't fixed. The
                        // tiles' Large Content Viewer shows any name large.
                        .environment(\.slidesRowCapsGlyphs, !tool.isField)
                } overflow: { tools in
                    OfficeFlowLayout(spacing: 8) {
                        ForEach(tools, id: \.self) { SlidesToolView(model: model, tool: $0, moreGroup: SlideRibbon.moreToolsGroup(shown, kind: model.selectionFormat.kind)) }
                    }
                    .padding(12)
                    .frame(maxWidth: 420)
                    .background(SenkoColor.surface)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("slides.ribbon.more.menu")
                    .environment(\.slidesRouter, overflowRouter)
                    .onAppear { moreQueue.sheetAppeared() }
                    .onDisappear { moreQueue.sheetDismissed() }
                }
            }
            .padding(.horizontal, CGFloat(SlideRibbon.rowPadding / 2))
            .padding(.top, 2)
            .padding(.bottom, 6)
        }
        .onChange(of: model.selectionFormat.context) { old, new in
            tab = SlideRibbon.nextTab(current: tab, old: old, new: new)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if width != $0 { width = $0 } }
        // `paper`, as the editors' header around it (its own bounds only: the header fills up to the top and beside Duo's rail).
        .background { SenkoColor.paper }
        .foregroundStyle(SenkoColor.ink)
        .tint(SenkoColor.ember)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("slides.ribbon")
    }
}
