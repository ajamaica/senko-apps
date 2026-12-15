import SwiftUI
import UIKit

// The editors' shared controls (Photos, Videos), lifted from the Photos kit.

/// The sizing rules of a row of equal chips drawn by `SenkoChipButtonStyle(fillsWidth: true)` (the Mask view's Image /
/// Mask / Overlay): each chip's share of the row, and whether a label stays on one line in it.
enum EditorChipRow {
    /// The chip's padding each side.
    static let padding: CGFloat = SenkoChipButtonStyle.sidePadding
    /// How far a label shrinks (stacked under its icon) before it would need another line (the Style fit rule's 70 %).
    static let fit = SenkoFitScale.strong
    /// The least a label shrinks to: `fit`'s factor.
    static let minScale: CGFloat = fit.factor

    /// One chip's width in a row `row` wide of `count` chips `spacing` apart.
    static func chipWidth(row: CGFloat, count: Int, spacing: CGFloat = SenkoSpace.s8) -> CGFloat {
        (row - spacing * CGFloat(max(0, count - 1))) / CGFloat(max(1, count))
    }

    /// The label's one-line width in the chip's font (footnote emphasis).
    @MainActor static func labelWidth(_ text: String) -> CGFloat {
        let font = SenkoType.footnote.uiFont(emphasis: true)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// Whether `text` stays on one line in a chip `chipWidth` wide: beside its icon, or under it shrunk to `minScale`.
    @MainActor static func fitsOneLine(_ text: String, chipWidth: CGFloat) -> Bool {
        labelWidth(text) * minScale <= chipWidth - 2 * padding
    }
}

/// A chip's label: icon and title on one line where they fit, else the icon above a one-line title that shrinks to
/// EditorChipRow.minScale. A title never breaks inside a word (German "Überlagern", "Image" as "Im-age").
// style: exception (Style composition: senkoIcon glyphs and the title, laid out for SenkoChipButtonStyle, which draws the chip; no fill, border or type of its own)
struct EditorChipLabel: View {
    let title: LocalizedStringKey
    let symbol: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: SenkoSpace.s8) {
                Image(systemName: symbol).senkoIcon(SenkoIconSize.control)
                Text(title).lineLimit(1)
            }
            .fixedSize()
            VStack(spacing: SenkoSpace.s2) {
                Image(systemName: symbol).senkoIcon(SenkoIconSize.inline)
                Text(title).lineLimit(1).senkoFit(EditorChipRow.fit)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A labelled slider: the name leading and its formatted value trailing, then the track at a full
/// touch height. One control for every ranged value in the editors' panels (Slides' slider rows are the model).
// style: exception (Style composition: its body is one SenkoSliderRow with body text; draws no control look of its own)
struct EditorSliderRow: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double?
    let format: (Double) -> String
    /// Called when a drag starts (true) and ends (false), for commit-on-release sliders.
    var onEditingChanged: ((Bool) -> Void)?
    var spokenLabel: LocalizedStringKey?

    init(title: LocalizedStringKey, value: Binding<Double>, range: ClosedRange<Double>, step: Double? = nil,
         format: @escaping (Double) -> String, onEditingChanged: ((Bool) -> Void)? = nil,
         accessibilityLabel: LocalizedStringKey? = nil) {
        spokenLabel = accessibilityLabel
        self.title = title; _value = value; self.range = range; self.step = step
        self.format = format; self.onEditingChanged = onEditingChanged
    }

    /// Drawn by `SenkoSliderRow`, which replaces it; body text, as the panels' rows were 15.
    var body: some View {
        var row = spokenLabel.map {
            SenkoSliderRow(title, spokenAs: $0, value: $value, in: range, step: step, format: format,
                           onEditingChanged: { onEditingChanged?($0) })
        } ?? SenkoSliderRow(title, value: $value, in: range, step: step, format: format,
                            onEditingChanged: { onEditingChanged?($0) })
        row.textRole = .body
        return row
    }

    static func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }
}

/// A row of colour swatches then a trailing "Custom…" well that opens the system colour picker, and (given `sampling`)
/// the eyedropper: it arms the canvas so the next tap picks the colour there; tapping it again (or Esc) cancels.
struct EditorSwatchRow: View {
    @Binding var color: Color
    let swatches: [Color]
    let allowsOpacity: Bool
    var sampling: Binding<Bool>?
    /// The eyedropper's test id (Photos: "images.eyedropper"). Required, so no editor ships a shared `editor.*` id.
    let eyedropperID: String
    @Environment(\.displayScale) private var displayScale

    /// The Brush and Text defaults: white, black, ember and slate.
    static let standard: [Color] = [.white, .black,
                                    // style: exception (Document and canvas content: the ember paint swatch, a fixed colour put on the canvas)
                                    Color(red: 0xAF / 255, green: 0x45 / 255, blue: 0x1F / 255),
                                    // style: exception (Document and canvas content: the slate paint swatch, a fixed colour put on the canvas)
                                    Color(red: 0x3E / 255, green: 0x55 / 255, blue: 0x66 / 255)]

    var body: some View {
        // One row where it fits; in a narrow column (iPad's inspector, Duo) Custom… takes its own row
        // rather than pushing the panel wider than its column.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) { swatchButtons; Spacer(minLength: 4); eyedropper; custom }
            VStack(alignment: .leading, spacing: 0) { HStack(spacing: 0) { swatchButtons; eyedropper }; customRow }
        }
    }

    @ViewBuilder private var swatchButtons: some View {
            ForEach(Array(swatches.enumerated()), id: \.offset) { _, swatch in
                let selected = Self.same(swatch, color)
                Button { color = swatch } label: {
                    Circle().fill(swatch)
                        .overlay { Circle().strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.hairline) }
                        .padding(selected ? 3 : 0)
                        .overlay { if selected { Circle().strokeBorder(SenkoColor.ember, lineWidth: SenkoBorder.strong) } }
                        .frame(width: 28, height: 28).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(Self.name(swatch))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
    }

    @ViewBuilder private var eyedropper: some View {
        if let sampling {
            let on = sampling.wrappedValue
            Button { sampling.wrappedValue.toggle() } label: {
                Image(systemName: "eyedropper").senkoIcon(SenkoIconSize.control, weight: .medium)
                    .foregroundStyle(on ? SenkoColor.ember : SenkoColor.ink)
                    .frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea)
                    .background(on ? SenkoColor.ember.opacity(SenkoOpacity.toneFill) : .clear,
                                in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Eyedropper")
            .accessibilityHint("Tap the image to pick its color")
            .accessibilityAddTraits(on ? .isSelected : [])
            .accessibilityIdentifier(eyedropperID)
        }
    }

    private var custom: some View {
        ColorPicker(selection: $color, supportsOpacity: allowsOpacity) {
            Label("Custom…", systemImage: "paintpalette").senkoType(.body, emphasis: true)
        }
        .fixedSize().frame(minHeight: 44)
    }

    /// The narrow layout's own Custom… line: the label leading, the picker's well trailing (a labelled ColorPicker in a
    /// list row put its glyph in the row's icon gutter and wrapped the well onto another line).
    private var customRow: some View {
        HStack(spacing: 8) {
            Label("Custom…", systemImage: "paintpalette").senkoType(.body, emphasis: true).accessibilityHidden(true)
            Spacer(minLength: 8)
            ColorPicker("Custom…", selection: $color, supportsOpacity: allowsOpacity).labelsHidden()
        }
        .frame(minHeight: 44)
    }

    private static func name(_ color: Color) -> LocalizedStringKey {
        if same(color, .white) { return "White" }
        if same(color, .black) { return "Black" }
        if same(color, Self.standard[2]) { return "Ember" }
        if same(color, Self.standard[3]) { return "Slate" }
        return "Custom color"
    }

    private static func same(_ a: Color, _ b: Color) -> Bool {
        func parts(_ c: Color) -> [CGFloat] {
            var r: CGFloat = 0, g: CGFloat = 0, bl: CGFloat = 0, al: CGFloat = 0
            UIColor(c).getRed(&r, green: &g, blue: &bl, alpha: &al)
            return [r, g, bl, al]
        }
        return zip(parts(a), parts(b)).allSatisfy { abs($0 - $1) < 0.01 }
    }
}

/// The open tool's header: its glyph, then its name, and on a phone a way to put the tool away.
struct EditorPanelHeader: View {
    /// The tool's SF Symbol, drawn in ember before the title.
    let symbol: String?
    let title: LocalizedStringKey
    let closable: Bool
    /// The close button's test id (Photos: "images.inspector.close").
    let closeID: String
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if let symbol {
                Image(systemName: symbol).senkoIcon(SenkoIconSize.control, weight: .semibold).foregroundStyle(SenkoColor.ember)
                    .accessibilityHidden(true)
            }
            Text(title).senkoType(.headline).accessibilityAddTraits(.isHeader)
            Spacer()
            if closable {
                Button(action: onClose) {
                    Image(systemName: "chevron.down").senkoIcon(SenkoIconSize.inline, weight: .semibold)
                        .foregroundStyle(SenkoColor.secondary)
                        .frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Close tool").accessibilityIdentifier(closeID)
            }
        }
        .padding(.leading, closable ? 16 : 20).padding(.trailing, closable ? 4 : 20)
        .frame(minHeight: 44).padding(.top, closable ? 4 : 12)
    }
}

/// One colour of the pair, over a sheet: the standard swatches and the system picker (Custom…). Opaque only — the
/// brush paints solid colour.
struct EditorColorPickerSheet: View {
    @Binding var color: Color
    let title: LocalizedStringKey
    /// The sheet's test id; its Done button is `<id>.done` (Photos: "images.colors.picker"). Required, as above.
    let id: String
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                // The colour as it is now, as large as the chip it came from.
                RoundedRectangle(cornerRadius: SenkoRadius.sm).fill(color)
                    .overlay { RoundedRectangle(cornerRadius: SenkoRadius.sm).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular) }
                    .frame(width: 44, height: 44).accessibilityHidden(true)
                EditorSwatchRow(color: $color, swatches: EditorSwatchRow.standard, allowsOpacity: false, eyedropperID: id + ".eyedropper")
                Spacer(minLength: 0)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(SenkoColor.paper)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: onDone) { Label("Done", systemImage: "checkmark") }
                        .frame(minWidth: 44, minHeight: 44).accessibilityIdentifier(id + ".done")
                }
            }
        }
        .accessibilityIdentifier(id)
        .presentationDetents([.height(240), .medium])
        .tint(SenkoColor.ember)
    }
}

/// The system share sheet for an exported file, presented straight from the Share menu.
struct EditorActivityView: UIViewControllerRepresentable {
    let url: URL
    /// Called when the person finishes or cancels, so the presenter can close the sheet.
    var onComplete: () -> Void = {}
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in onComplete() }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
