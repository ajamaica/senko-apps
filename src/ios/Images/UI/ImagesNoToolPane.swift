import SwiftUI

/// Properties with no tool open (the wide panel, and a fold's flat half): **Add** — Photos, Files, Layer, Text as four
/// tiles that do what the shared Add menu's items do (`ImagesAddMenu.perform`) — and **Image** — its size, its layer
/// count and an Image Size… row that opens the image size form. The phone shows nothing here (no pane with no tool).
/// Android twin: ImagesNoToolPane.kt.
struct ImagesNoToolPane: View {
    let model: ImagesEditorModel
    let addPhoto: () -> Void
    let addFile: () -> Void
    let imageSize: () -> Void

    struct Tile: Identifiable {
        let id: String
        /// A Localizable.xcstrings key.
        let title: String
        let symbol: String
        let action: ImagesAddMenu.Action
    }

    /// The Add tiles in order, each with the Add menu item's icon for the same action. Their ids are their own
    /// (`images.properties.add.*`), apart from the Add menu items'.
    static let tiles = [
        Tile(id: "images.properties.add.photos", title: "Photos", symbol: "photo.on.rectangle", action: .photo),
        Tile(id: "images.properties.add.files", title: "Files", symbol: "folder", action: .file),
        Tile(id: "images.properties.add.layer", title: "Layer", symbol: "square.dashed", action: .layer),
        Tile(id: "images.properties.add.text", title: "Text", symbol: "textformat", action: .text),
    ]

    /// Every layer, those inside groups included.
    static func layerCount(_ document: ImagesDocument?) -> Int { document?.flattenedLayers.count ?? 0 }

    /// The image's size ("4,032 × 3,024 px"): one formatter for the pane and the Project menu, digits grouped by the locale.
    static func sizeText(width: Int, height: Int, locale: Locale = .current) -> String {
        String(localized: "\(width) × \(height) px", locale: locale)
    }

    /// The pane stands in for an open tool's controls only on the wide layout's Properties and a fold's flat half.
    static func shows(layout: ImagesLayoutMode, tool: ImagesTool.Inspector?) -> Bool {
        tool == nil && layout != .compact
    }

    @ScaledMetric(relativeTo: .subheadline) private var tileHeight: CGFloat = 64
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            section("Add")
            // A plain grid, not a lazy one: every tile stays in the tree (and the accessibility tree) while scrolled away.
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(0..<Self.tiles.count / 2, id: \.self) { row in
                    GridRow {
                        ForEach(Self.tiles[(row * 2)..<(row * 2 + 2)]) { tile in self.tile(tile) }
                    }
                }
            }
            section("Image").padding(.top, 8)
            VStack(spacing: 0) {
                value("Size", Self.sizeText(width: model.snapshot.width, height: model.snapshot.height),
                      symbol: "ruler", id: "images.image.size")
                    .overlay(alignment: .bottom) { divider }
                value("Layers", Self.layerCount(model.snapshot.document).formatted(), symbol: "square.3.layers.3d", id: "images.image.layers")
                    .overlay(alignment: .bottom) { divider }
                Button(action: imageSize) {
                    ImagesListRow(symbol: "arrow.up.left.and.arrow.down.right", title: Text("Image Size…"), iconTint: SenkoColor.ember,
                                  titleRole: .body)
                        .padding(.horizontal, SenkoSpace.s12).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityIdentifier("images.image.resize")
            }
            .senkoType(.body)
            .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(model.busy)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("images.inspector.none")
    }

    /// An Add tile: a raised rounded tile, the ember icon over its label; it runs the Add menu's item for the same action.
    /// The 24 glyph sits in a 24 box (Android's icon size) and the tile keeps 6 above and below, so the icon and the
    /// Manrope label fit the 64 tile at the default text size (unboxed, the glyph's 28.7 line and the label's 20.7 made
    /// it 70.7).
    private func tile(_ tile: Tile) -> some View {
        Button {
            ImagesAddMenu.perform(tile.action, model: model, addPhoto: addPhoto, addFile: addFile)
        } label: {
            VStack(spacing: 6) {
                Image(systemName: tile.symbol).senkoIcon(SenkoIconSize.large).foregroundStyle(SenkoColor.ember)
                    .frame(height: SenkoIconSize.large)
                    .accessibilityHidden(true)
                Text(LocalizedStringKey(tile.title)).senkoType(.body, emphasis: true)
                    .foregroundStyle(SenkoColor.ink).lineLimit(1).senkoFit(.moderate)
            }
            .padding(.horizontal, SenkoSpace.s6).padding(.vertical, SenkoSpace.s6)
            .frame(maxWidth: .infinity, minHeight: max(44, tileHeight))
            .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: SenkoRadius.md, style: .continuous))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityIdentifier(tile.id)
    }

    /// A group's name: small, secondary, as the panel's other section labels.
    private func section(_ title: LocalizedStringKey) -> some View {
        Text(title).senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    /// A read-only row: the name leading, its value trailing. Not a button, so no chevron.
    private func value(_ title: LocalizedStringKey, _ value: String, symbol: String, id: String) -> some View {
        ImagesListRow(symbol: symbol, title: Text(title), chevron: false, titleRole: .body) {
            Text(value).foregroundStyle(SenkoColor.secondary).monospacedDigit().lineLimit(1)
        }
        .padding(.horizontal, 12)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }

    /// A hairline along a row's bottom edge, drawn over the row so it takes no height: the rows keep whole-point
    /// origins (two 1/3-pt dividers in the stack put the Image Size row on a third of a point once the Manrope section
    /// labels became 18, and XCUI then measured the 44-pt row as 43.99999999999994).
    private var divider: some View {
        SenkoColor.line.frame(height: 1 / displayScale).padding(.leading, 12 + ImagesListRow<EmptyView>.iconWidth + 10)
    }
}
