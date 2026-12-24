import SwiftUI

/// The page view's ribbon (SPEC "Wide layout, ribbon, shortcuts and pointer" 5; plan rulings 6 and 7):
/// the format sheet's tabs, plus Table while a cell is focused, over one row of that tab's controls
/// (OfficeFormatControls, in the sheet's order and groups). What doesn't fit goes into More (⋯), whole
/// groups from the end first, then the first group's items (OfficeRibbonFit).
struct OfficeRibbon: View {
    enum Tab: Hashable, CaseIterable {
        case home, insert, styles, layout, review, view, table
        /// The tools of what the caret is in or has selected: a chart, a diagram, a form field, a header or footer, WordArt.
        case context

        /// `context`: the contextual tab's own title (OfficeEditorModel.contextTitle).
        func title(context: String?) -> String {
            switch self {
            case .home: AppLocalized("Home (Format tab)")
            case .insert: AppLocalized("Insert")
            case .styles: AppLocalized("Styles")
            case .layout: AppLocalized("Layout")
            case .review: AppLocalized("Review")
            case .view: AppLocalized("View")
            case .table: AppLocalized("Table")
            case .context: context ?? ""
            }
        }

        var id: String {
            switch self {
            case .home: "home"
            case .insert: "insert"
            case .styles: "styles"
            case .layout: "layout"
            case .review: "review"
            case .view: "view"
            case .table: "table"
            case .context: "context"
            }
        }

        /// The ribbon's tab for the format sheet's (a crossing into the page view keeps it).
        init(_ tab: OfficeFormatSheet.Tab) {
            switch tab {
            case .home: self = .home
            case .insert: self = .insert
            case .styles: self = .styles
            case .more: self = .review
            }
        }
    }

    @Bindable var model: OfficeEditorModel
    @Binding var tab: Tab
    /// The ribbon's width.
    @State private var width: CGFloat = 0

    /// The items' padding on each side (16) comes off the width the row has.
    static let sideInset: CGFloat = 16

    private var controls: OfficeFormatControls { OfficeFormatControls(model: model) }

    /// Home, Insert and Styles, and Table while a cell is focused (plan ruling 6).
    private var tabs: [Tab] {
        [.home, .insert, .styles, .layout, .review, .view] + (model.tableTabAvailable ? [.table] : [])
            + (model.contextTitle != nil ? [.context] : [])
    }

    /// The tab shown: Table and the contextual tab only while they exist.
    private var shownTab: Tab {
        if tab == .table, !model.tableTabAvailable { return .home }
        if tab == .context, model.contextTitle == nil { return .home }
        return tab
    }

    var body: some View {
        let groups = OfficeFormatControls.groups(shownTab, model: model)
        // The width the fit uses is the width the ribbon is offered, never its content's: a row wider than the
        // window for a frame (a rotation, a smaller window, the caret in a wider font) can't hold the ribbon
        // wider than the window (Task 6 fix round 1, F1).
        OfficeOfferedWidth {
        VStack(alignment: .leading, spacing: 4) {
            tabStrip
            OfficeRibbonRow(groups: groups, available: width - 2 * Self.sideInset, resetKey: shownTab) { item in
                controls.view(item, style: .ribbon)
            } overflow: { items in
                OfficeRibbonOverflow(model: model, items: items)
            }
        }
        .padding(.horizontal, Self.sideInset)
        .padding(.top, 2)
        .padding(.bottom, 8)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: {
            if width != $0 { width = $0 }
            #if DEBUG
            OfficeRibbonLabelProbe.width = $0
            #endif
        }
        // No background of its own: it sits in the editor's top chrome, whose translucent bar material the page scrolls under.
        .foregroundStyle(Color(OfficeChrome.chromeInk))
        .tint(SenkoColor.ember)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("office.ribbon")
        // SPEC "Wide layout…" 5: leaving the cell with Table selected selects Home.
        .onChange(of: model.tableTabAvailable) { _, inside in if !inside, tab == .table { tab = .home } }
        // The contextual tab comes forward when its subject is picked (a chart tapped, a header opened), and Home
        // takes over when it goes.
        .onChange(of: model.contextTitle) { _, title in
            if title != nil { tab = .context } else if tab == .context { tab = .home }
        }
    }

    /// Word's ribbon tabs: plain text, the selected one in the accent color over a 2.5 pt underline,
    /// the others secondary. A tab bar to VoiceOver ("Insert, tab, 2 of 3"), each tab selected or not.
    private var tabStrip: some View {
        OfficeRibbonTabRow {
            // The tabs scroll when the window is too narrow for them all (a long language, the contextual tab); the
            // strip brings the chosen one into view.
            ScrollView(.horizontal, showsIndicators: false) {
                OfficeRibbonTabStrip(tabs: tabs.map { .init(id: "office.ribbon.tab.\($0.id)", title: $0.title(context: model.contextTitle)) },
                                     selected: "office.ribbon.tab.\(shownTab.id)", sizesToTitles: true) { id in
                    if let picked = tabs.first(where: { "office.ribbon.tab.\($0.id)" == id }) { tab = picked }
                }
                .frame(height: OfficeRibbonTabRow<EmptyView, EmptyView>.height)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .frame(height: OfficeRibbonTabRow<EmptyView, EmptyView>.height)
        } trailing: {
            // The id the top bar's Ask Senko had (the UI tests key on it): the page view's bar has none of its own now.
            SenkoAskPill(working: model.askMinimized && model.askWorking) { model.requestAsk(withSelection: false) }
                .accessibilityAddTraits(model.askOpen ? .isSelected : [])
                .accessibilityIdentifier("office.editor.topDraft")
        }
    }
}

/// One ribbon row (Docs' and Sheets'): groups of items, each at its own measured width, a divider between
/// groups; what doesn't fit goes into More (⋯), whole groups from the end first, then the first group's items
/// (OfficeRibbonFit). `available` is the room the row has (the ribbon less its side insets).
struct OfficeRibbonRow<Item: Hashable, ItemView: View, Overflow: View>: View {
    let groups: [[Item]]
    let available: CGFloat
    var height: CGFloat = 44
    var moreID = "office.ribbon.more"
    /// A new value (another tab) closes More.
    var resetKey: AnyHashable = 0
    @ViewBuilder let item: (Item) -> ItemView
    /// More's popover content, for the items that didn't fit.
    @ViewBuilder let overflow: ([Item]) -> Overflow
    /// Each item's own width, measured in a hidden copy.
    @State private var widths: [Item: CGFloat] = [:]
    @State private var showingMore = false

    var body: some View {
        let fit = OfficeRibbonFit.fit(groups.map { $0.map { Double(widths[$0] ?? 0) } }, available: Double(available))
        let shown = fit.groups > 0 || !fit.more ? Array(groups.prefix(fit.more ? fit.groups : groups.count))
            : [Array(groups.first?.prefix(fit.items) ?? [])].filter { !$0.isEmpty }
        let rest = Array(groups.joined().dropFirst(shown.joined().count))
        HStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.offset) { index, group in
                if index > 0 { divider }
                HStack(spacing: OfficeRibbonFit.itemSpacing) {
                    // Each item at its own width, as OfficeRibbonFit measured it: the row never squeezes a
                    // label (the Spacer below would otherwise take a share of the width from the style tiles).
                    ForEach(group, id: \.self) { item($0).fixedSize(horizontal: true, vertical: false) }
                }
            }
            if fit.more {
                if !shown.isEmpty { divider }
                more(rest)
            }
            Spacer(minLength: 0)
        }
        .frame(height: height)
        .background { measurement }
        .onChange(of: resetKey) { _, _ in showingMore = false }
        #if DEBUG
        .onChange(of: fit, initial: true) { _, fit in OfficeRibbonFitProbe.last = (fit, widths.count) }
        .onChange(of: widths.count) { _, count in OfficeRibbonFitProbe.last = (fit, count) }
        #endif
    }

    /// A group's divider: 1 point with 8 on each side (OfficeRibbonFit.groupGap).
    private var divider: some View {
        Divider()
            .frame(height: 28)
            .padding(.horizontal, (OfficeRibbonFit.groupGap - 1) / 2)
    }

    private func more(_ items: [Item]) -> some View {
        Button { showingMore = true } label: {
            Image(systemName: "ellipsis.circle")
                .senkoIcon(SenkoIconSize.control)
                .frame(width: OfficeRibbonFit.moreWidth, height: 44)
                .contentShape(Rectangle())
        }
        .hoverEffect(.highlight)
        .accessibilityLabel(AppLocalized("More"))
        .accessibilityValue(showingMore ? AppLocalized("Expanded") : AppLocalized("Collapsed"))
        .accessibilityIdentifier(moreID)
        .popover(isPresented: $showingMore) {
            overflow(items)
                .presentationCompactAdaptation(.popover)
        }
    }

    /// Every item of the row at its own size, hidden, for the widths OfficeRibbonFit needs.
    private var measurement: some View {
        HStack(spacing: 0) {
            ForEach(Array(groups.joined()), id: \.self) { entry in
                item(entry)
                    .fixedSize()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if widths[entry] != $0 { widths[entry] = $0 } }
            }
        }
        .fixedSize()
        .hidden()
        #if DEBUG
        .environment(\.officeRibbonMeasuring, true)
        #endif
        // One hidden element, so none of the copies' texts reaches VoiceOver (or the audit).
        .accessibilityElement(children: .ignore)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

#if DEBUG
/// Test seam, debug builds only: the last fit a ribbon row decided, and how many widths it had measured.
@MainActor enum OfficeRibbonFitProbe {
    static var last: (fit: OfficeRibbonFit.Fit, measured: Int)?
}
#endif

/// Exactly as wide as it is offered, whatever its content needs; the content is laid out at that width from
/// the leading edge. The ribbon measures the room it has through this (Task 6 fix round 1, F1): a flexible
/// frame takes its content's width when the content is wider, so a row wider than the window could keep
/// the ribbon (and its fit) wider than the window.
struct OfficeOfferedWidth: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let content = subviews.first?.sizeThatFits(proposal) ?? .zero
        return CGSize(width: proposal.width ?? content.width, height: content.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                              proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

#if DEBUG
/// Test seam, debug builds only (as Android's OfficeRibbonProbe): each ribbon label's drawn frame
/// against its own one-line size, by item id, so the hosted fit tests (Phase 6 Task 6, Review Focus 4)
/// measure the drawn layout and not the accessibility labels, which are never cut. Release builds
/// record nothing.
@MainActor enum OfficeRibbonLabelProbe {
    struct Label: Equatable {
        var text = ""
        /// The label's own size on one line, at its full font.
        var natural: CGSize = .zero
        /// Where it is drawn, in its window.
        var drawn: CGRect = .zero
    }

    static var labels: [String: Label] = [:]
    /// The width the ribbon last measured for itself, which its fit uses (fix round 1, F1).
    static var width: CGFloat = 0
}

private struct OfficeRibbonMeasuringKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True inside the ribbon's hidden measuring copy, whose labels the probe skips.
    var officeRibbonMeasuring: Bool {
        get { self[OfficeRibbonMeasuringKey.self] }
        set { self[OfficeRibbonMeasuringKey.self] = newValue }
    }
}

/// A label of a ribbon item: drawn as given, and recorded in OfficeRibbonLabelProbe (debug builds only).
struct OfficeRibbonLabel<Content: View>: View {
    let id: String
    let text: String
    @ViewBuilder let content: Content
    @Environment(\.officeRibbonMeasuring) private var measuring

    var body: some View {
        if measuring {
            content
        } else {
            content
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                    OfficeRibbonLabelProbe.labels[id, default: .init()].text = text
                    OfficeRibbonLabelProbe.labels[id, default: .init()].drawn = frame
                }
                .background {
                    content.fixedSize().hidden()
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                            OfficeRibbonLabelProbe.labels[id, default: .init()].natural = size
                        }
                }
        }
    }
}
#endif

/// More's popover: the items that didn't fit, in order, wrapping.
private struct OfficeRibbonOverflow: View {
    @Bindable var model: OfficeEditorModel
    let items: [OfficeFormatControls.Item]

    var body: some View {
        OfficeFlowLayout(spacing: 8) {
            ForEach(items, id: \.self) { OfficeFormatControls(model: model).view($0, style: .ribbon) }
        }
        .padding(12)
        .frame(maxWidth: 380)
        .background(Color(OfficeChrome.chromeBar))
        .foregroundStyle(Color(OfficeChrome.chromeInk))
        .tint(SenkoColor.ember)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("office.ribbon.moreMenu")
    }
}

/// Items in rows, wrapping at the proposed width (or 380).
struct OfficeFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? 380, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var items: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = row.items.isEmpty ? size.width : row.width + spacing + size.width
            if !row.items.isEmpty, needed > width {
                rows.append(row)
                row = Row()
            }
            row.width = row.items.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.items.append(index)
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}

/// The editors' one header over the content, the same in Docs, Slides and Sheets (the approved editor shell): the title
/// row on top (name and save state, a tap renames), then the ribbon (its tab row with Ask Senko, then the tab's tools).
/// The app's own bar (Sheets' formula bar, Slides' canvas tools) and the content follow it.
struct OfficeEditorHeader<Title: View, Ribbon: View>: View {
    /// On `paper` (Slides, Sheets). Docs passes false: its header draws the translucent bar material over the page.
    var fillsSurface = true
    @ViewBuilder let title: () -> Title
    @ViewBuilder let ribbon: () -> Ribbon

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            title()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, SenkoSpace.s16)
                .padding(.top, SenkoSpace.s6)
            ribbon()
        }
        // `paper`, the screen's own colour, up behind the navigation bar and the status bar (the screens hide the bar's
        // own fill while the header shows) and beside Duo's rail: the header, the bar and the rail are one colour, so no
        // seam or corner shows; the raised tools and the divider under the header set it apart from the content.
        .background {
            if fillsSurface { SenkoColor.paper.ignoresSafeArea(.container, edges: [.top, .horizontal]) }
        }
    }
}

/// A ribbon's tab row, the same in the three editors: the tabs from the leading edge at their titles' width, then Ask
/// Senko at the end, on every tab (the editors' bars and Duo's rail have no Ask of their own while the ribbon shows).
struct OfficeRibbonTabRow<Tabs: View, Trailing: View>: View {
    @ViewBuilder let tabs: () -> Tabs
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: SenkoSpace.s8) {
            tabs()
            Spacer(minLength: 0)
            trailing()
        }
        .frame(minHeight: OfficeRibbonTabRow<EmptyView, EmptyView>.height)
    }

    /// Each tab is a 44-point target.
    static var height: CGFloat { 44 }
}

/// The ribbon's tabs as Word draws them: plain text, the chosen one in the accent color over a 2.5 pt
/// underline, the others secondary. UIKit, so the row is a real tab bar to VoiceOver ("Insert, tab,
/// 2 of 3") and to XCUITest: a view with the tab-bar trait holding buttons, the chosen one selected.
struct OfficeRibbonTabStrip: UIViewRepresentable {
    /// A tab: its accessibility identifier and its title.
    struct Entry: Equatable {
        var id: String
        var title: String
    }

    let tabs: [Entry]
    /// The chosen tab's id.
    let selected: String
    var stripID = "office.ribbon.tabs"
    /// Opt-in (Slides, whose strip scrolls): each tab one line at its title's own width. Off (Docs, Sheets)
    /// keeps the original wrapping titles.
    var sizesToTitles = false
    let select: (String) -> Void

    init(tabs: [Entry], selected: String, stripID: String = "office.ribbon.tabs", sizesToTitles: Bool = false,
         select: @escaping (String) -> Void) {
        (self.tabs, self.selected, self.stripID, self.sizesToTitles, self.select) = (tabs, selected, stripID, sizesToTitles, select)
    }

    func makeUIView(context: Context) -> TabStripView {
        let view = TabStripView()
        view.sizesToTitles = sizesToTitles
        return view
    }

    func updateUIView(_ view: TabStripView, context: Context) {
        view.accessibilityIdentifier = stripID
        view.sizesToTitles = sizesToTitles
        view.update(tabs: tabs, selected: selected, select: select)
    }

    /// With `sizesToTitles` the strip is as wide as its tabs (never wider than offered), so the tab row's Ask Senko sits at
    /// the end instead of the tabs spreading over the row. Off, it fills what it is offered, as before.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: TabStripView, context: Context) -> CGSize? {
        guard sizesToTitles else { return nil }
        let fitting = uiView.fittingWidth
        let width = proposal.width.map { min($0, fitting) } ?? fitting
        return CGSize(width: width, height: proposal.height ?? OfficeRibbonTabRow<EmptyView, EmptyView>.height)
    }

    /// A tab: VoiceOver's activation chooses it as a tap does.
    final class TabButton: UIButton {
        override func accessibilityActivate() -> Bool {
            sendActions(for: .primaryActionTriggered)
            return true
        }
    }

    final class TabStripView: UIView {
        private let stack = UIStackView()
        private var shown: [Entry] = []
        private var buttons: [UIButton] = []
        private var underlines: [UIView] = []
        private var select: (String) -> Void = { _ in }
        private var chosen = ""

        private func revealChosen() {
            guard let index = shown.firstIndex(where: { $0.id == chosen }), buttons.indices.contains(index) else { return }
            var ancestor = superview
            while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
            guard let scroll = ancestor as? UIScrollView else { return }
            layoutIfNeeded()
            let button = buttons[index]
            scroll.scrollRectToVisible(button.convert(button.bounds, to: scroll).insetBy(dx: -12, dy: 0), animated: window != nil)
        }

        /// See OfficeRibbonTabStrip.sizesToTitles; a change rebuilds the buttons on the next update.
        var sizesToTitles = false {
            didSet { if sizesToTitles != oldValue { shown = [] } }
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            stack.axis = .horizontal
            stack.spacing = 20
            stack.alignment = .fill
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: leadingAnchor),
                stack.topAnchor.constraint(equalTo: topAnchor),
                stack.bottomAnchor.constraint(equalTo: bottomAnchor),
                stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            ])
            isAccessibilityElement = false
            accessibilityTraits = .tabBar
            accessibilityIdentifier = "office.ribbon.tabs"
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        /// The tabs' own width at their titles' widths (OfficeRibbonTabStrip.sizeThatFits).
        var fittingWidth: CGFloat {
            stack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
        }

        /// The selected tab's underline.
        static let underlineHeight: CGFloat = 2.5

        func update(tabs: [Entry], selected: String, select: @escaping (String) -> Void) {
            self.select = select
            if tabs != shown {
                shown = tabs
                buttons.forEach { $0.removeFromSuperview() }
                underlines = []
                buttons = tabs.map { tab in
                    var configuration = UIButton.Configuration.plain()
                    var title = AttributedString(tab.title)
                    // Fixed at the default size, as the system 15 it replaces (the tab strip's fit is measured at that
                    // size): rebuilt from its name and size, so the button does not scale it with Dynamic Type.
                    let role = SenkoType.body.uiFont(emphasis: true, sizeCategory: .large)
                    title.font = UIFont(descriptor: UIFontDescriptor(name: role.fontName, size: role.pointSize), size: 0)
                    configuration.attributedTitle = title
                    configuration.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 2, bottom: 10, trailing: 2)
                    // sizesToTitles: one line, at the title's own width. A wrapping title has no fixed intrinsic
                    // width, so in a scrolling strip the stack gave every tab the same (too narrow) width and long
                    // titles (de "Bildschirmpräsentation") wrapped.
                    if sizesToTitles { configuration.titleLineBreakMode = .byTruncatingTail }
                    configuration.background.backgroundColor = .clear
                    let button = TabButton(configuration: configuration)
                    if sizesToTitles { button.setContentHuggingPriority(.required, for: .horizontal) }
                    button.isPointerInteractionEnabled = true
                    button.accessibilityIdentifier = tab.id
                    button.addAction(UIAction { [weak self] _ in self?.select(tab.id) }, for: .primaryActionTriggered)
                    button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
                    let line = UIView()
                    line.backgroundColor = UIColor(SenkoColor.ember)
                    // A capsule: half the underline's height.
                    line.layer.cornerRadius = Self.underlineHeight / 2
                    line.isUserInteractionEnabled = false
                    line.translatesAutoresizingMaskIntoConstraints = false
                    button.addSubview(line)
                    NSLayoutConstraint.activate([
                        line.heightAnchor.constraint(equalToConstant: Self.underlineHeight),
                        line.bottomAnchor.constraint(equalTo: button.bottomAnchor),
                        line.leadingAnchor.constraint(equalTo: button.leadingAnchor),
                        line.trailingAnchor.constraint(equalTo: button.trailingAnchor),
                    ])
                    underlines.append(line)
                    stack.addArrangedSubview(button)
                    return button
                }
                accessibilityElements = buttons
            }
            for (index, tab) in shown.enumerated() {
                let on = tab.id == selected
                buttons[index].configuration?.baseForegroundColor = on ? UIColor(SenkoColor.ember) : UIColor(SenkoColor.secondary)
                buttons[index].accessibilityTraits = on ? [.button, .selected] : .button
                underlines[index].isHidden = !on
            }
            // In a scrolling row (Docs), the chosen tab comes into view.
            if selected != chosen {
                chosen = selected
                DispatchQueue.main.async { [weak self] in self?.revealChosen() }
            }
        }
    }
}
