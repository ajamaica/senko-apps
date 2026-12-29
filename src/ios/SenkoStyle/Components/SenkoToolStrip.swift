import SwiftUI

/// A studio editor's tools or modes (docs/design/senko-style.md, "Studio chrome (iOS)"): icon over label on `surface`, as
/// a strip along the bottom, a column beside the workspace or a rail in landscape. Selected: the tile on `raised`, icon
/// and label in `ink`, the icon semibold and the label in the medium form. The one action comes last, in `ember`. It
/// stops growing at the largest standard text size, as the system's tab bars do; a long press shows an item in the
/// large-content viewer.
struct SenkoToolStrip: View {
    struct Item: Identifiable {
        /// Also the accessibility identifier.
        let id: String
        let title: LocalizedStringKey
        let symbol: String
        /// The Senko mark in place of the symbol.
        var senkoMark = false
        var selected = false
        var enabled = true
        var hint: LocalizedStringKey? = nil
        let action: () -> Void
    }

    enum Axis { case strip, column, rail }

    let items: [Item]
    let axis: Axis
    let action: ShellAction?
    let label: LocalizedStringKey
    let id: String

    init(items: [Item], axis: Axis = .strip, action: ShellAction? = nil, label: LocalizedStringKey, id: String) {
        self.items = items
        self.axis = axis
        self.action = action
        self.label = label
        self.id = id
    }

    /// A strip tile's width: `natural` while every item fits, else the width split into the most whole tiles that fit.
    static func slot(available: CGFloat, natural: CGFloat, count: Int) -> CGFloat {
        guard available > 0, natural > 0, count > 0 else { return natural }
        let whole = max(1, min(count, Int((available / natural).rounded(.down))))
        return whole == count ? natural : available / CGFloat(whole)
    }

    var body: some View {
        Group {
            switch axis {
            case .strip:
                SenkoToolStripRow(items: items, action: action)
                    .overlay(alignment: .top) { hairline.frame(height: SenkoBorder.regular) }
            case .column:
                SenkoToolStripColumn(items: items, action: action, axis: axis, width: StudioShellMetrics.column)
                    .overlay(alignment: .trailing) { hairline.frame(width: SenkoBorder.regular) }
            case .rail:
                SenkoToolStripColumn(items: items, action: action, axis: axis, width: StudioShellMetrics.landscapeRail)
                    // Its surface runs on under the home indicator, so its rule does.
                    .overlay(alignment: .leading) { hairline.frame(width: SenkoBorder.regular).ignoresSafeArea(.container, edges: .bottom) }
            }
        }
        .background(SenkoColor.surface)
        // Outside the parts that scale with the text, so their metrics stop here too.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .contain)
        // The strip's own bounds: without this the scrolling strip's frame is wider than the strip by its margins.
        .contentShape(.accessibility, Rectangle())
        .accessibilityLabel(Text(label))
        .accessibilityIdentifier(id)
    }

    private var hairline: some View { Rectangle().fill(SenkoColor.line).accessibilityHidden(true) }
}

/// The strip: the tiles share the width while they fit, else it scrolls sideways by whole tiles.
private struct SenkoToolStripRow: View {
    let items: [SenkoToolStrip.Item]
    let action: ShellAction?

    @ScaledMetric(relativeTo: .caption) private var natural = StudioShellMetrics.stripTile
    @ScaledMetric(relativeTo: .caption) private var least = StudioShellMetrics.stripTileMin
    @State private var width: CGFloat = 0

    private var count: Int { items.count + (action == nil ? 0 : 1) }
    private var available: CGFloat { width - SenkoSpace.s8 * 2 }
    /// A tile's room: an equal share of the strip while every share is wide enough, else a slot of the scrolling strip.
    private var cell: CGFloat {
        let share = available / CGFloat(max(1, count))
        return share >= least ? share : SenkoToolStrip.slot(available: available, natural: natural, count: count)
    }

    var body: some View {
        SenkoToolScroll(.horizontal, items: items, layout: cell) {
            HStack(spacing: SenkoSpace.s0) {
                SenkoToolTiles(items: items, action: action, axis: .strip, tile: cell - SenkoSpace.s2, cell: cell)
            }
            .scrollTargetLayout()
            .frame(minHeight: StudioShellMetrics.strip)
        }
        // Whole tiles only: the width holds a whole number of them and scrolling snaps to them, so no label is cut.
        .contentMargins(.horizontal, SenkoSpace.s8, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned(limitBehavior: .never))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

/// The column and the rail: the tiles one under the other from the top, scrolling when they are taller than the room.
private struct SenkoToolStripColumn: View {
    let items: [SenkoToolStrip.Item]
    let action: ShellAction?
    let axis: SenkoToolStrip.Axis
    let width: CGFloat
    @State private var height: CGFloat = 0

    private var tile: CGFloat { axis == .column ? StudioShellMetrics.columnTile : width - SenkoSpace.s4 * 2 }

    var body: some View {
        SenkoToolScroll(.vertical, items: items, layout: height) {
            VStack(spacing: SenkoSpace.s4) {
                SenkoToolTiles(items: items, action: action, axis: axis, tile: tile, cell: tile)
            }
            .padding(.vertical, SenkoSpace.s8)
            .frame(width: width)
        }
        .frame(width: width)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
    }
}

/// Scrolls the selected item into view: at once when the tiles are laid out or their room changes, and when the selection
/// changes.
private struct SenkoToolScroll<Content: View>: View {
    let axis: SwiftUI.Axis.Set
    let items: [SenkoToolStrip.Item]
    /// What decides which tiles are in view: a tile's width in the strip, the height of a column.
    let layout: CGFloat
    let content: Content
    @State private var scrolling = false
    /// The selection changed during a scroll, which drops the scroll asked for then: repeated once the strip is at rest.
    @State private var scrollsAgain = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ axis: SwiftUI.Axis.Set, items: [SenkoToolStrip.Item], layout: CGFloat, @ViewBuilder content: () -> Content) {
        self.axis = axis
        self.items = items
        self.layout = layout
        self.content = content()
    }

    private var selected: String? { items.first(where: \.selected)?.id }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(axis) { content }
                .scrollBounceBehavior(.basedOnSize, axes: axis)
                .scrollIndicatorsFlash(onAppear: true)
                .onChange(of: layout, initial: true) { if let selected { proxy.scrollTo(selected) } }
                .onChange(of: selected) {
                    scrollsAgain = scrolling
                    scroll(proxy)
                }
                .onScrollPhaseChange { _, phase in
                    scrolling = phase.isScrolling
                    guard !scrolling, scrollsAgain else { return }
                    scrollsAgain = false
                    scroll(proxy)
                }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        guard let selected else { return }
        withSenkoAnimation(.standard, reduceMotion: reduceMotion) { proxy.scrollTo(selected) }
    }
}

/// The items' buttons in their order, then the action's.
private struct SenkoToolTiles: View {
    let items: [SenkoToolStrip.Item]
    let action: ShellAction?
    let axis: SenkoToolStrip.Axis
    let tile: CGFloat
    let cell: CGFloat
    /// The whole strip's.
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        ForEach(items) { item in
            button(item, isAction: false)
                .accessibilityAddTraits(item.selected ? .isSelected : [])
                .accessibilityHint(item.hint.map { Text($0) } ?? Text(verbatim: ""))
        }
        if let action {
            button(.init(id: action.id, title: action.title, symbol: action.symbol, enabled: action.enabled, action: action.action),
                   isAction: true, menu: action.menu)
        }
    }

    private func button(_ item: SenkoToolStrip.Item, isAction: Bool, menu: [ShellMenuRow] = []) -> some View {
        Button(action: item.action) {
            SenkoToolTile(item: item, axis: axis, isAction: isAction, width: tile)
                .frame(width: cell)
                .contentShape(Rectangle())
                .contentShape([.hoverEffect, .contextMenuPreview], RoundedRectangle(cornerRadius: SenkoRadius.md))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        // No rows while unavailable: `disabled` alone leaves VoiceOver its actions.
        .senkoHoldMenu(enabled && item.enabled ? menu : [])
        .disabled(!item.enabled)
        .accessibilityLabel(Text(item.title))
        .accessibilityShowsLargeContentViewer {
            Label { Text(item.title) } icon: { SenkoToolGlyph(item: item) }
        }
        .accessibilityIdentifier(item.id)
    }
}

/// An item's face: its icon over its label.
private struct SenkoToolTile: View {
    let item: SenkoToolStrip.Item
    let axis: SenkoToolStrip.Axis
    let isAction: Bool
    let width: CGFloat
    /// The strip's too: an editor may disable all of it.
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        VStack(spacing: axis == .column ? SenkoSpace.s2 : SenkoSpace.s4) {
            // One box for every glyph, so the labels share a baseline.
            SenkoToolGlyph(item: item).frame(height: 22)
            title
        }
        .foregroundStyle(!enabled ? SenkoColor.secondary : isAction ? SenkoColor.ember : SenkoColor.ink)
        .frame(width: max(0, width))
        .frame(minHeight: StudioShellMetrics.columnTile)
        .background(item.selected ? SenkoColor.raised : .clear, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
    }

    @ViewBuilder private var title: some View {
        switch axis {
        case .strip:
            Text(item.title).senkoType(.caption, emphasis: item.selected).lineLimit(1).senkoFit(.strong)
        case .column:
            Text(item.title).senkoType(.micro).lineLimit(2).multilineTextAlignment(.center).senkoFit(.strong)
        case .rail:
            Text(item.title).senkoType(.caption, emphasis: item.selected).lineLimit(2).multilineTextAlignment(.center)
                .senkoFit(.moderate).padding(.horizontal, SenkoSpace.s4)
        }
    }
}

/// An item's symbol, or the Senko mark.
private struct SenkoToolGlyph: View {
    let item: SenkoToolStrip.Item

    var body: some View {
        if item.senkoMark {
            SenkoMark.image(size: .control)
        } else {
            Image(systemName: item.symbol).senkoIcon(SenkoIconSize.control, weight: item.selected ? .semibold : .regular)
        }
    }
}
