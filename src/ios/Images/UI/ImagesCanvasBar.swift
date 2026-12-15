import SwiftUI

/// The bar's pure rules (Android twin: ImagesCanvasBarRules in ImagesCanvasBar.kt).
enum ImagesCanvasBarRules {
    enum Arrangement: Equatable {
        /// One row: + Add, the chip with the layer's name, the percentage, Fit.
        case row
        /// One row on a narrow phone: the chip is its thumbnail and chevron.
        case rowNoName
        /// Accessibility text sizes: + Add and the chip (no name) on one row, the percentage and Fit on a second.
        case stacked

        var showsName: Bool { self == .row }
    }

    /// The bar's single-row height; a stacked bar is two rows of it.
    static let height: CGFloat = 48
    /// Below this width the chip drops the layer's name.
    static let nameMinWidth: CGFloat = 340

    /// The wide bar, by its width: the slider from 420 pt, Zoom out and Zoom in as buttons from 280 pt; below that (the
    /// narrowest wide windows) the percentage's menu holds them and the layer's name gives way.
    enum WideArrangement: Equatable { case full, noSlider, minimal }
    static func wideArrangement(width: CGFloat) -> WideArrangement {
        width >= 420 ? .full : width >= 280 ? .noSlider : .minimal
    }

    static func arrangement(width: CGFloat, accessibility: Bool) -> Arrangement {
        if accessibility { return .stacked }
        return width < nameMinWidth ? .rowNoName : .row
    }

    /// The chip's title: the selected layer's name, nil with none (the chip then reads "Layers").
    static func chipTitle(layerName: String?) -> String? {
        guard let layerName, !layerName.isEmpty else { return nil }
        return layerName
    }

    /// Whether the bar shows: always, except on a phone while Layers is open (the chip that opens Layers is redundant then,
    /// the panel has its own +, and the canvas gets its room back). Wide and tabletop always show it.
    static func shows(layout: ImagesLayoutMode, tool: ImagesTool.Inspector?) -> Bool {
        !(layout == .compact && tool == .layers)
    }

    /// + Add is filled ember while the image is blank (the slot's rule), tinted afterwards.
    static func addFilled(blank: Bool) -> Bool { blank }

    /// A tap on the percentage: fitted (zoom 1, no pan) goes to 100% (one image pixel per point); anywhere else back to
    /// Fit (zoom 1; the caller also zeroes the pan).
    static func percentTap(zoom: CGFloat, pan: CGSize, fitScale: CGFloat) -> CGFloat {
        guard ImagesCanvasTools.fitted(zoom: zoom, pan: pan) else { return 1 }
        return ImagesCanvasTools.zoom(after: .percent100, from: zoom, fitScale: fitScale)
    }
}

/// The bar under the canvas (the canvas and it are one rounded panel; the editor draws the hairline between them).
/// Phone and tabletop: + Add (the one Add menu), the layer chip (the selected layer's thumbnail, name and a chevron;
/// opens Layers), then the zoom as a percentage of actual pixels (tap: Fit ↔ 100%; touch and hold: Fit, 50%, 100%,
/// 200%, Zoom in, Zoom out) and Fit. Wide: the selected layer's thumbnail and name as plain text (Layers is always open
/// there), then Zoom out, a zoom slider, Zoom in, the percentage and Fit; no + Add (Properties and Layers hold it).
/// `surface`, 48 high, 44-pt targets. Android twin: ImagesCanvasBar.kt.
struct ImagesCanvasBar: View {
    let model: ImagesEditorModel
    let wide: Bool
    let addPhoto: () -> Void
    let addFile: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var width: CGFloat = 393

    private var layer: ImagesDocument.Layer? { model.snapshot.document?.active }
    private var title: String? { ImagesCanvasBarRules.chipTitle(layerName: layer?.name) }
    private var fitted: Bool { ImagesCanvasTools.fitted(zoom: model.zoom, pan: model.pan) }
    private var percent: String { ImagesCanvasTools.percent(zoom: model.zoom, fitScale: model.fitScale) }

    var body: some View {
        Group {
            if wide {
                let arrangement = ImagesCanvasBarRules.wideArrangement(width: width)
                HStack(spacing: 4) {
                    if arrangement == .minimal {
                        Spacer(minLength: 0)
                        percentMenu(stepsInMenu: true)
                    } else {
                        layerLabel.frame(maxWidth: .infinity, alignment: .leading)
                        zoomStep(.zoomOut)
                        if arrangement == .full { slider }
                        zoomStep(.zoomIn)
                        percentMenu(stepsInMenu: false)
                    }
                    fitButton
                }
                .frame(height: ImagesCanvasBarRules.height)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            } else {
                let arrangement = ImagesCanvasBarRules.arrangement(width: width, accessibility: typeSize.isAccessibilitySize)
                switch arrangement {
                case .stacked:
                    VStack(spacing: 0) {
                        HStack(spacing: 8) { addPill; chip(showsName: false); Spacer(minLength: 0) }
                            .frame(minHeight: ImagesCanvasBarRules.height)
                        HStack(spacing: 4) { Spacer(minLength: 0); percentMenu(stepsInMenu: true); fitButton }
                            .frame(minHeight: ImagesCanvasBarRules.height)
                    }
                    .padding(.vertical, 2)
                case .row, .rowNoName:
                    HStack(spacing: 8) {
                        addPill
                        chip(showsName: arrangement.showsName)
                        Spacer(minLength: 0)
                        HStack(spacing: 0) { percentMenu(stepsInMenu: true); fitButton }
                    }
                    .frame(height: ImagesCanvasBarRules.height)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                }
            }
        }
        .padding(.horizontal, 8)
        // Never wider than the canvas: the narrowest column (a forced wide window) clips the bar rather than pushing the
        // panel beside it off screen.
        .frame(minWidth: 0, maxWidth: .infinity)
        .background(SenkoColor.surface)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // The chip's thumbnail: the Layers panel asks for its rows' only while it is open.
        .onChange(of: ThumbnailKey(layer: layer?.kind == "Adjustment" ? nil : layer?.id, revision: model.snapshot.version.revision),
                  initial: true) { _, key in
            if let id = key.layer { model.thumbnails.include(id, revision: key.revision) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("images.bar")
    }

    private struct ThumbnailKey: Equatable { let layer: UInt64?; let revision: UInt64 }

    // MARK: Add and the layer

    /// + Add: the compact Style action with its label at the base size (`bodyLabel`): primary (filled ember) while the
    /// image is blank, outlined with an ember label afterwards; 40 drawn in a 48 target.
    private var addPill: some View {
        let filled = ImagesCanvasBarRules.addFilled(blank: model.isBlank)
        return Menu {
            ImagesAddMenuItems(model: model, addPhoto: addPhoto, addFile: addFile)
        } label: {
            Label("Add", systemImage: "plus").lineLimit(1).fixedSize()
        }
        .menuStyle(.button)
        .buttonStyle(.senko(filled ? .primary : .secondary, size: .compact, fullWidth: false, emberLabel: true, bodyLabel: true))
        .menuOrder(.fixed)
        .disabled(model.busy)
        .accessibilityLabel("Add")
        .accessibilityIdentifier("images.bar.add")
    }

    /// The selected layer's chip: opens (or closes) Layers. Without the name it is the thumbnail and chevron; its spoken
    /// label still names the layer.
    private func chip(showsName: Bool) -> some View {
        let open = model.selectedTool == .layers
        return Button {
            withSenkoAnimation(.standard, reduceMotion: reduceMotion) { model.openTool(open ? nil : .layers) }
        } label: {
            HStack(spacing: 6) {
                thumbnail
                if showsName {
                    nameText.senkoType(.body, emphasis: true)
                        .lineLimit(1).truncationMode(.tail)
                }
                Image(systemName: "chevron.down").senkoIcon(SenkoIconSize.small, weight: .bold).foregroundStyle(SenkoColor.secondary)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(SenkoColor.ink)
            .padding(.leading, SenkoSpace.s4).padding(.trailing, SenkoSpace.s8)
            .frame(minHeight: 32)
            .background(open ? SenkoColor.ember.opacity(SenkoOpacity.toneFill) : SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel(nameText)
        .accessibilityHint("Opens Layers")
        .accessibilityAddTraits(open ? .isSelected : [])
        .accessibilityIdentifier("images.bar.layer")
    }

    /// Wide: the selected layer's thumbnail and name, not a button.
    private var layerLabel: some View {
        HStack(spacing: 8) {
            thumbnail
            nameText.senkoType(.body, emphasis: true)
                .lineLimit(1).truncationMode(.middle)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("images.bar.layer")
    }

    /// The layer's name as typed (never looked up as a key), or "Layers" with no layer selected.
    private var nameText: Text { title.map { Text(verbatim: $0) } ?? Text("Layers") }

    private var thumbnail: some View {
        ImagesLayerThumbnail(image: layer.flatMap { model.thumbnails.thumbnail(for: $0.id) }, adjustment: layer?.kind == "Adjustment",
                             side: 24)
    }

    // MARK: Zoom

    /// The percentage in a small monospaced raised box. Tap: Fit ↔ 100%; touch and hold: the presets and, when the bar
    /// has no Zoom in and Zoom out buttons (`stepsInMenu`), those too.
    private func percentMenu(stepsInMenu: Bool) -> some View {
        Menu {
            Button { set(.fit) } label: {
                Label(ImagesCanvasTools.title(.fit), systemImage: fitted ? "checkmark" : ImagesCanvasTools.symbol(.fit))
            }
            // The bar's own Fit button is images.zoom.fit; this row gets its own id so the two never clash.
            .accessibilityIdentifier("images.zoom.menu.fit")
            ForEach([ImagesCanvasTools.Step.percent50, .percent100, .percent200]) { step in
                Button { set(step) } label: {
                    Label(ImagesCanvasTools.title(step), systemImage: current(step) ? "checkmark" : ImagesCanvasTools.symbol(step))
                }.accessibilityIdentifier(step.id)
            }
            if stepsInMenu {
                Divider()
                ForEach([ImagesCanvasTools.Step.zoomIn, .zoomOut]) { step in
                    Button { set(step) } label: { Label(ImagesCanvasTools.title(step), systemImage: ImagesCanvasTools.symbol(step)) }
                        .accessibilityIdentifier(step.id)
                        .disabled(step == .zoomIn ? model.zoom >= ImagesCanvasTools.maxZoom : model.zoom <= ImagesCanvasTools.minZoom)
                }
            }
        } label: {
            Text(verbatim: percent).senkoType(.footnote, emphasis: true).monospacedDigit().lineLimit(1)
                .foregroundStyle(SenkoColor.ink)
                .padding(.horizontal, SenkoSpace.s8)
                .frame(minHeight: 28)
                .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
                .fixedSize()
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        } primaryAction: {
            let zoom = ImagesCanvasBarRules.percentTap(zoom: model.zoom, pan: model.pan, fitScale: model.fitScale)
            withSenkoAnimation(.standard, reduceMotion: reduceMotion) { model.zoom = zoom; model.pan = .zero }
        }
        .menuOrder(.fixed)
        .accessibilityLabel("Zoom")
        .accessibilityValue(Text(verbatim: percent))
        .accessibilityHint("Switches between Fit and actual pixels. Touch and hold for more zoom levels.")
        .accessibilityIdentifier("images.canvas.tool.zoom")
    }

    private var fitButton: some View {
        Button { set(.fit) } label: {
            Image(systemName: ImagesCanvasTools.symbol(.fit)).senkoIcon(SenkoIconSize.control, weight: .semibold)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(SenkoColor.ink)
        .hoverEffect(.highlight)
        .accessibilityLabel("Fit to screen")
        .accessibilityIdentifier(ImagesCanvasTools.Step.fit.id)
    }

    /// Wide: Zoom out and Zoom in beside the slider.
    private func zoomStep(_ step: ImagesCanvasTools.Step) -> some View {
        Button { set(step) } label: {
            Image(systemName: step == .zoomIn ? "plus.magnifyingglass" : "minus.magnifyingglass").senkoIcon(SenkoIconSize.control)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(SenkoColor.ink)
        .hoverEffect(.highlight)
        .disabled(step == .zoomIn ? model.zoom >= ImagesCanvasTools.maxZoom : model.zoom <= ImagesCanvasTools.minZoom)
        .accessibilityLabel(step == .zoomIn ? "Zoom in" : "Zoom out")
        .accessibilityIdentifier(step.id)
    }

    /// Wide: the zoom over 0.25…16 on a log scale (each step of the track doubles it), spoken as the percentage.
    private var slider: some View {
        SenkoSliderRow("Zoom", value: Binding(get: { log2(Double(ImagesCanvasTools.clamp(model.zoom))) },
                                              set: { model.zoom = ImagesCanvasTools.clamp(CGFloat(pow(2, $0))) }),
                       in: log2(Double(ImagesCanvasTools.minZoom))...log2(Double(ImagesCanvasTools.maxZoom)),
                       format: { _ in percent }).hidingLabel()
            .frame(width: 112)
            .accessibilityIdentifier("images.zoom.slider")
    }

    private func current(_ step: ImagesCanvasTools.Step) -> Bool {
        ImagesCanvasTools.current(step, zoom: model.zoom, pan: model.pan, fitScale: model.fitScale)
    }

    private func set(_ step: ImagesCanvasTools.Step) {
        let zoom = ImagesCanvasTools.zoom(after: step, from: model.zoom, fitScale: model.fitScale)
        withSenkoAnimation(.standard, reduceMotion: reduceMotion) {
            model.zoom = zoom
            if step == .fit { model.pan = .zero }
        }
    }
}
