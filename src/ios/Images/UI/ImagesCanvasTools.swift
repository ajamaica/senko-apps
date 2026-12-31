import SwiftUI

/// The canvas's floating toolbar at its bottom edge: the open tool's options only (zoom lives in the bar under the canvas,
/// `ImagesCanvasBar`), and nothing at all when the open tool has none. Move toggles Auto-Select and Snap; Select offers
/// Rectangle/Ellipse and New/Add/Subtract; Brush reads out its size and opacity; while the eyedropper is armed the options
/// give way to its Cancel (Esc). `surface` fill, `line` stroke, radius 12, 44-pt targets, no glass — Slides'
/// SlidesCanvasTools. The zoom steps and the real-scale percentage ("200%", one image pixel per point at 100%) are here
/// for the bar and the keyboard. Android twin: ImagesCanvasTools.kt.
struct ImagesCanvasTools: View {
    @Bindable var model: ImagesEditorModel

    nonisolated static let minZoom: CGFloat = 0.25
    nonisolated static let maxZoom: CGFloat = 16
    /// The toolbar's height (44) and its 12-pt margins: while the toolbar shows, the image fits above this band; with
    /// no toolbar it fits the whole canvas (`band(optionsShown:)`). Android twin: ImagesCanvasZoom.BAND_DP.
    nonisolated static let band: CGFloat = 68

    /// The band the canvas reserves: the toolbar's while it shows, none otherwise.
    nonisolated static func band(optionsShown: Bool) -> CGFloat { optionsShown ? band : 0 }
    /// What stays in view above a sheet, however tall it is: a small picture still shows its light and color.
    nonisolated static let leastShown: CGFloat = 64
    /// The band with a sheet over the canvas's bottom `covered` points: the taller of the two, less `leastShown`. A sheet
    /// has no margin of its own as the toolbar's band does, so it gets 16 pt: `fit` and `lift` then leave 16 above and below.
    nonisolated static func band(_ band: CGFloat, covered: CGFloat, height: CGFloat) -> CGFloat {
        covered > 0 ? max(band, min(covered + 16, height - leastShown)) : band
    }
    /// How far the image's centre sits above the canvas's: half the band, less the 8-pt margin it shares; 0 with none.
    nonisolated static func lift(band: CGFloat) -> CGFloat { band > 0 ? 8 - band / 2 : 0 }
    /// Points per image pixel at Fit: the image inside the canvas (16-pt margins across, 8 above and below) over `band`.
    nonisolated static func fit(canvas: CGSize, image: CGSize, band: CGFloat) -> CGFloat {
        min(max(1, canvas.width - 32) / max(1, image.width), max(1, canvas.height - band - 16) / max(1, image.height))
    }
    /// The model zoom after the Fit changes from `from` to `to` because the band came or went: fitted stays Fit (it
    /// refits); any other zoom keeps the real scale it shows.
    nonisolated static func keepScale(zoom: CGFloat, pan: CGSize, from: CGFloat, to: CGFloat) -> CGFloat {
        guard !fitted(zoom: zoom, pan: pan), to > 0 else { return zoom }
        return clamp(zoom * from / to)
    }
    /// Whether the open tool (or the armed eyedropper) has options for the toolbar.
    nonisolated static func hasOptions(tool: ImagesTool.Inspector?, sampling: Bool) -> Bool {
        sampling || [ImagesTool.Inspector.selection, .move, .crop, .paint, .erase].contains(tool)
    }

    enum Step: String, CaseIterable, Identifiable {
        case fit, percent50, percent100, percent200, zoomOut, zoomIn
        var id: String {
            switch self {
            case .fit: "images.zoom.fit"
            case .percent50: "images.zoom.50"
            case .percent100: "images.zoom.100"
            case .percent200: "images.zoom.200"
            case .zoomOut: "images.zoom.out"
            case .zoomIn: "images.zoom.in"
            }
        }
        /// The real scale a preset sets (1 = one image pixel per point).
        var preset: CGFloat? {
            switch self {
            case .percent50: 0.5
            case .percent100: 1
            case .percent200: 2
            default: nil
            }
        }
        static let presets: [Step] = [.fit, .percent50, .percent100, .percent200]
    }

    /// The model zoom after `step`: in and out step ×1.5, Fit is 1, a preset is `preset / fitScale`; always 0.25…16.
    nonisolated static func zoom(after step: Step, from zoom: CGFloat, fitScale: CGFloat = 1) -> CGFloat {
        let next: CGFloat = switch step {
        case .fit: 1
        case .zoomIn: zoom * 1.5
        case .zoomOut: zoom / 1.5
        case .percent50, .percent100, .percent200: (step.preset ?? 1) / max(fitScale, .leastNonzeroMagnitude)
        }
        return clamp(next)
    }
    nonisolated static func clamp(_ zoom: CGFloat) -> CGFloat { min(maxZoom, max(minZoom, zoom)) }
    /// The real scale as the toolbar shows it, in the locale's percent format ("200%", "200 %").
    nonisolated static func percent(zoom: CGFloat, fitScale: CGFloat, locale: Locale = .autoupdatingCurrent) -> String {
        percent(Double(fitScale * clamp(zoom)), locale: locale)
    }
    nonisolated static func percent(_ fraction: Double, locale: Locale = .autoupdatingCurrent) -> String {
        fraction.formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }

    /// Whether the open tool (or the armed eyedropper) has options to show.
    private var hasOptions: Bool { Self.hasOptions(tool: model.selectedTool, sampling: model.sampling != nil) }

    var body: some View {
        if hasOptions {
            ViewThatFits(in: .horizontal) {
                bar(compact: false)
                bar(compact: true)
            }
        }
    }

    private func bar(compact: Bool) -> some View {
        HStack(spacing: 0) {
            if model.sampling != nil {
                sampling
            } else if model.selectedTool == .selection {
                if compact { compactSelection } else { selection }
            } else if model.selectedTool == .move {
                move(compact: compact)
            } else if model.selectedTool == .crop {
                cropAspect(compact: compact)
            } else if model.selectedTool == .paint || model.selectedTool == .erase {
                brush
            }
        }
        .senkoType(.footnote, emphasis: true)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Canvas Tools")
        .accessibilityIdentifier("images.canvas.tools")
    }

    // MARK: Zoom (for the bar under the canvas)

    /// Fitted: zoom 1 with no pan.
    nonisolated static func fitted(zoom: CGFloat, pan: CGSize) -> Bool { zoom == 1 && pan == .zero }
    /// Whether `step` is where the canvas is now (its menu row's checkmark).
    nonisolated static func current(_ step: Step, zoom: CGFloat, pan: CGSize, fitScale: CGFloat) -> Bool {
        if step == .fit { return fitted(zoom: zoom, pan: pan) }
        guard let preset = step.preset else { return false }
        return !fitted(zoom: zoom, pan: pan) && abs(fitScale * zoom - preset) < 0.005
    }
    static func title(_ step: Step) -> String {
        if let preset = step.preset { return percent(Double(preset)) }
        switch step {
        case .zoomIn: return String(localized: "Zoom in")
        case .zoomOut: return String(localized: "Zoom out")
        default: return String(localized: "Fit to screen")
        }
    }
    nonisolated static func symbol(_ step: Step) -> String {
        switch step {
        case .fit: "arrow.down.right.and.arrow.up.left"
        case .percent50, .zoomOut: "minus.magnifyingglass"
        case .percent100: "1.magnifyingglass"
        default: "plus.magnifyingglass"
        }
    }

    // MARK: Select

    private struct Option: Identifiable {
        let id: String
        let label: LocalizedStringKey
        let symbol: String
    }
    private static let shapes = [Option(id: "rect", label: "Rectangle Selection", symbol: "rectangle.dashed"),
                                 Option(id: "ellipse", label: "Ellipse Selection", symbol: "circle.dashed")]
    private static let modes = [Option(id: "replace", label: "New Selection", symbol: "square"),
                                Option(id: "add", label: "Add to Selection", symbol: "plus.square"),
                                Option(id: "subtract", label: "Subtract from Selection", symbol: "minus.square")]

    private func shapeOn(_ option: Option) -> Bool { (option.id == "ellipse") == model.selectEllipse }

    @ViewBuilder private var selection: some View {
        ForEach(Self.shapes) { option in
            Button { model.selectEllipse = option.id == "ellipse" } label: {
                segment(on: shapeOn(option)) { Image(systemName: option.symbol) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(option.label)
            .accessibilityAddTraits(shapeOn(option) ? .isSelected : [])
            .accessibilityIdentifier("images.canvas.tool.\(option.id)")
        }
        separator
        ForEach(Self.modes) { option in
            Button { model.selectMode = option.id } label: {
                segment(on: model.selectMode == option.id) { Image(systemName: option.symbol) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(option.label)
            .accessibilityAddTraits(model.selectMode == option.id ? .isSelected : [])
            .accessibilityIdentifier("images.canvas.tool.\(option.id)")
        }
    }

    /// A narrow canvas: the shape and the mode as two menus, each showing its choice.
    @ViewBuilder private var compactSelection: some View {
        let shape = Self.shapes.first(where: shapeOn) ?? Self.shapes[0]
        let mode = Self.modes.first { $0.id == model.selectMode } ?? Self.modes[0]
        Menu {
            ForEach(Self.shapes) { option in
                Button { model.selectEllipse = option.id == "ellipse" } label: {
                    Label(option.label, systemImage: shapeOn(option) ? "checkmark" : option.symbol)
                }.accessibilityIdentifier("images.canvas.tool.\(option.id)")
            }
        } label: { segment(on: false) { Image(systemName: shape.symbol); chevron } }
            .accessibilityLabel("Selection Shape").accessibilityValue(Text(shape.label))
            .accessibilityIdentifier("images.canvas.tool.shape")
        Menu {
            ForEach(Self.modes) { option in
                Button { model.selectMode = option.id } label: {
                    Label(option.label, systemImage: model.selectMode == option.id ? "checkmark" : option.symbol)
                }.accessibilityIdentifier("images.canvas.tool.\(option.id)")
            }
        } label: { segment(on: false) { Image(systemName: mode.symbol); chevron } }
            .accessibilityLabel("Selection Mode").accessibilityValue(Text(mode.label))
            .accessibilityIdentifier("images.canvas.tool.mode")
    }

    // MARK: Move

    /// Auto-Select (a tap picks the layer under it) and Snap (drags snap to the canvas and other layers), as toggles.
    @ViewBuilder private func move(compact: Bool) -> some View {
        toggle("Auto-Select", symbol: "cursorarrow.rays", id: "autoSelect", on: model.autoSelect, compact: compact) { model.autoSelect.toggle() }
        toggle("Snap", symbol: "align.horizontal.center", id: "snap", on: model.snapEnabled, compact: compact) { model.snapEnabled.toggle() }
    }

    private func toggle(_ label: LocalizedStringKey, symbol: String, id: String, on: Bool, compact: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            segment(on: on) {
                Image(systemName: symbol)
                if !compact { Text(label).lineLimit(1) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(on ? Text("On") : Text("Off"))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("images.canvas.tool.\(id)")
    }

    // MARK: Crop

    /// Free / Original / 1:1 / 4:3 / 3:2 / 16:9 / 3:4 / 2:3 / 9:16, then the frame's size in pixels.
    @ViewBuilder private func cropAspect(compact: Bool) -> some View {
        let key = model.cropAspectKey
        let current = ImagesEditorModel.cropAspects.first { $0.key == key }
        Menu {
            ForEach(ImagesEditorModel.cropAspects, id: \.key) { option in
                Button { model.setCropAspect(key: option.key) } label: {
                    Label(Self.aspectTitle(option.key), systemImage: key == option.key ? "checkmark" : option.symbol)
                }.accessibilityIdentifier("images.crop.aspect.\(option.key)")
            }
        } label: {
            segment(on: false) {
                Image(systemName: current?.symbol ?? "crop")
                if !compact { Text(Self.aspectTitle(key)).lineLimit(1) }
                chevron
            }
        }
        // The toolbar sits at the canvas's bottom edge, where iOS would list the menu bottom-up: keep Free first (Android order).
        .menuOrder(.fixed)
        .accessibilityLabel("Aspect Ratio").accessibilityValue(Self.aspectTitle(key))
        .accessibilityIdentifier("images.crop.aspect")
        // The size ✓ will produce (a straightened frame is rounded and kept inside the canvas), not the unrounded frame.
        if let size = model.cropSize {
            Text("\(size.width) × \(size.height) px").monospacedDigit().lineLimit(1)
                .foregroundStyle(SenkoColor.secondary).padding(.horizontal, 10).frame(minHeight: 44)
                .accessibilityIdentifier("images.crop.size")
        }
    }

    static func aspectTitle(_ key: String) -> LocalizedStringKey {
        switch key {
        case "free": "Free"
        case "original": "Original"
        default: LocalizedStringKey(key.replacingOccurrences(of: "x", with: ":"))
        }
    }

    // MARK: Brush and eyedropper

    private var brush: some View {
        HStack(spacing: 4) {
            Image(systemName: model.erasing ? "eraser" : "paintbrush.pointed").accessibilityHidden(true)
            Text("\(Int(model.brushSize.rounded())) px · \(EditorSliderRow.percent(model.brushOpacity))").monospacedDigit()
        }
        .foregroundStyle(SenkoColor.secondary)
        .padding(.horizontal, 10)
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("images.canvas.tool.brush")
    }

    private var sampling: some View {
        Button { model.sampling = nil } label: {
            segment(on: true) {
                Image(systemName: "eyedropper")
                Text("Tap a color").lineLimit(1)
                Image(systemName: "xmark").senkoIcon(SenkoIconSize.small, weight: .semibold)
            }
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .accessibilityLabel("Cancel Eyedropper")
        .accessibilityIdentifier("images.eyedropper.cancel")
    }

    // MARK: Pieces

    private var chevron: some View { Image(systemName: "chevron.down").senkoIcon(SenkoIconSize.small, weight: .semibold) }

    private func segment<Face: View>(on: Bool, @ViewBuilder _ face: () -> Face) -> some View {
        HStack(spacing: 4) { face() }
            .foregroundStyle(on ? SenkoColor.ember : SenkoColor.ink)
            .padding(.horizontal, SenkoSpace.s8)
            .frame(minWidth: 44, minHeight: 44)
            .background(on ? SenkoColor.ember.opacity(SenkoOpacity.toneFill) : .clear, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            .contentShape(Rectangle())
            .hoverEffect(.highlight)
    }

    private var separator: some View {
        Rectangle().fill(SenkoColor.line).frame(width: SenkoBorder.regular, height: 24).accessibilityHidden(true)
    }
}
