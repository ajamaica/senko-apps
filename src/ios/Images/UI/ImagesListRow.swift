import SwiftUI

/// One row of the panel's long lists (Effects, All adjustments, More, the no-tool pane's Image rows): a leading 18-pt
/// glyph in a 24-pt column, the title (`titleRole`: headline's plain form, the 17 the lists had; the no-tool pane's rows
/// pass `body`, the 15 they had), an optional value or reason, and an optional trailing chevron, at least 44 pt high.
/// A row is a button only where it opens something (a plain button: the system's press dimming and hover highlight;
/// disabled, the row draws at `opacity.disabled`); a value row (`chevron: false`, no action) is plain text and never
/// dims. Android twin: ImagesListRow.kt (48 there).
struct ImagesListRow<Detail: View>: View {
    static var minHeight: CGFloat { 44 }
    static var iconWidth: CGFloat { SenkoGlyphColumn.large.points }

    let symbol: String?
    let title: Text
    /// The reason under the title (a disabled command's), secondary.
    var reason: String? = nil
    /// Trailing, before the chevron (a value row's value).
    var chevron: Bool = true
    var iconTint: Color = SenkoColor.secondary
    var titleRole: SenkoType = .headline
    @ViewBuilder var detail: () -> Detail
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        HStack(spacing: SenkoSpace.s10) {
            if let symbol {
                SenkoRowGlyph(symbol, size: SenkoIconSize.control, width: .large).foregroundStyle(iconTint)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                title.senkoType(titleRole, plain: true).foregroundStyle(SenkoColor.ink)
                if let reason { Text(reason).senkoType(.caption).foregroundStyle(SenkoColor.secondary) }
            }
            Spacer(minLength: SenkoSpace.s8)
            detail()
            if chevron {
                Image(systemName: "chevron.forward").senkoIcon(SenkoIconSize.small, weight: .semibold).foregroundStyle(SenkoColor.secondary)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: Self.minHeight, alignment: .leading)
        .contentShape(Rectangle())
        .opacity(enabled || !chevron ? 1 : SenkoOpacity.disabled)
    }
}

extension ImagesListRow where Detail == EmptyView {
    init(symbol: String?, title: Text, reason: String? = nil, chevron: Bool = true, iconTint: Color = SenkoColor.secondary,
         titleRole: SenkoType = .headline) {
        self.init(symbol: symbol, title: title, reason: reason, chevron: chevron, iconTint: iconTint, titleRole: titleRole) { EmptyView() }
    }
}

/// The leading icon of a command row, by the group the catalog lists it under (src/shared/images/ui/command-icons.json,
/// which Android reads too). The table's keys are each group's full menu path joined with " › " (More shows that as
/// the heading; Effects and Adjust drop what their panel already says). An unknown group takes its family's glyph.
enum ImagesCommandIcons {
    struct Fallback { let filter: String; let adjustment: String; let other: String }

    static let fallback = Fallback(filter: "camera.filters", adjustment: "slider.horizontal.3", other: "wand.and.rays")

    // BEGIN generated from command-icons.json (ios)
    static let categories: [String: String] = [
        "Edit": "pencil",
        "Edit › Paste Special": "doc.on.clipboard",
        "Edit › Preferences": "gearshape",
        "Edit › Presets": "square.grid.2x2",
        "Edit › Purge": "trash.slash",
        "Edit › Transform": "skew",
        "File": "doc",
        "File › Automate": "gearshape.2",
        "File › Export": "square.and.arrow.up",
        "File › Generate": "doc.badge.plus",
        "File › Import": "square.and.arrow.down",
        "File › Scripts": "chevron.left.forwardslash.chevron.right",
        "Filter": "camera.filters",
        "Filter › Blur": "drop",
        "Filter › Blur Gallery": "camera.aperture",
        "Filter › Distort": "water.waves",
        "Filter › Noise": "circle.dotted",
        "Filter › Other": "ellipsis.circle",
        "Filter › Pixelate": "square.grid.3x3",
        "Filter › Plug-ins": "puzzlepiece.extension",
        "Filter › Render": "sun.max",
        "Filter › Sharpen": "triangle",
        "Filter › Stylize": "paintpalette",
        "Filter › Video": "film",
        "Image": "photo",
        "Image › Adjustments": "slider.horizontal.3",
        "Image › Analysis": "chart.bar",
        "Image › Image Rotation": "rotate.right", // direction: absolute (clockwise rotation of the picture)
        "Image › Mode": "circle.lefthalf.filled",
        "Image › Variables": "curlybraces",
        "Layer": "square.3.layers.3d",
        "Layer › Align": "align.horizontal.left", // direction: absolute (alignment on the canvas is physical)
        "Layer › Arrange": "square.3.layers.3d.top.filled",
        "Layer › Delete": "trash",
        "Layer › Distribute": "distribute.horizontal",
        "Layer › Layer Mask": "theatermasks",
        "Layer › Layer Style": "shadow",
        "Layer › Matting": "scissors",
        "Layer › New": "plus.square",
        "Layer › New Adjustment Layer": "slider.vertical.3",
        "Layer › New Fill Layer": "drop.fill",
        "Layer › Rasterize": "checkerboard.rectangle",
        "Layer › Smart Filter": "camera.filters",
        "Layer › Smart Objects": "shippingbox",
        "Layer › Smart Objects › Stack Mode": "square.stack.3d.down.right", // direction: absolute (stack glyph, no reading direction)
        "Layer › Vector Mask": "scribble.variable",
        "Layer › Video Layers": "film.stack",
        "Select": "rectangle.dashed",
        "Select › Modify": "selection.pin.in.out",
        "Type": "textformat",
        "Type › Anti-Alias": "textformat.alt",
        "Type › OpenType": "textformat.abc",
        "Type › Orientation": "arrow.up.and.down.text.horizontal",
        "View": "eye",
        "View › Proof Setup": "printer",
    ]
    // END generated

    static func key(menu: [String]) -> String { menu.joined(separator: " › ") }

    static func symbol(menu: [String], id: String) -> String {
        if let symbol = categories[key(menu: menu)] { return symbol }
        if id.hasPrefix("filter.") { return fallback.filter }
        if id.hasPrefix("image.adjustments") { return fallback.adjustment }
        return fallback.other
    }
}

/// The panel's command lists: the engine's commands under a prefix, grouped by the part of their menu path the panel
/// doesn't already say ("Blur" under Effects; "Layer › Arrange" under More), in the registry's order.
enum ImagesCommandCatalog {
    struct Group: Identifiable {
        /// The heading; empty when the panel already says it all (Adjust's commands).
        let heading: String
        var items: [ImagesRegisteredCommand]
        var id: String { heading }
    }

    static func groups(_ items: [ImagesRegisteredCommand], prefix: String) -> [Group] {
        let implied = prefix.split(separator: ".").count
        return items.reduce(into: [Group]()) { groups, item in
            let heading = item.menu.dropFirst(implied).joined(separator: " › ")
            if let index = groups.firstIndex(where: { $0.heading == heading }) { groups[index].items.append(item) }
            else { groups.append(Group(heading: heading, items: [item])) }
        }
    }
}
