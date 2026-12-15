import SwiftUI

/// Crop's context bar: the Straighten slider (−45…45°) and the frame's ✕ (Esc) and ✓ (Return). ✓ is disabled while the
/// frame is the whole canvas at 0° or empty. The aspect presets live in the canvas toolbar (`ImagesCanvasTools`).
/// Compact layouts show it as one block above the tool strip; wide layouts put it in the panel. Android twin: ImagesCropBar.kt.
struct ImagesCropBar: View {
    @Bindable var model: ImagesEditorModel
    let compact: Bool
    @Environment(\.displayScale) private var displayScale

    private var angle: Binding<Double> {
        Binding(get: { model.crop?.angle ?? 0 }, set: { model.setCropAngle(($0 * 10).rounded() / 10) })
    }

    var body: some View {
        Group {
            if compact {
                row
                    .padding(.leading, SenkoSpace.s16).padding(.trailing, SenkoSpace.s8)
                    .frame(minHeight: 56)
                    .background(SenkoColor.surface)
                    .overlay(alignment: .top) { SenkoColor.line.frame(height: 1 / displayScale) }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    row
                    Text("Drag the handles to frame the crop, then apply or cancel.")
                        .senkoType(.footnote).foregroundStyle(SenkoColor.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("images.crop.bar")
        .disabled(model.busy)
    }

    private var row: some View {
        HStack(spacing: 8) {
            Image(systemName: "angle").senkoIcon(SenkoIconSize.control).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
            // −45…45° in 0.1° steps shown, VoiceOver by 1°.
            SenkoSliderRow("Straighten", value: angle, in: -45...45, origin: 0, adjustStep: 1,
                           format: { String(format: "%.1f°", $0) }).withTextRole(.body)
                .accessibilityIdentifier("images.crop.straighten")
            cancel
            apply
        }
    }

    private var apply: some View {
        Button { Task { await model.applyCrop() } } label: {
            Image(systemName: "checkmark").senkoIcon(SenkoIconSize.control, weight: .semibold).foregroundStyle(SenkoColor.onEmber)
                .frame(width: 44, height: 44)
                .background(SenkoColor.ember.opacity(model.cropCanApply ? 1 : 0.35), in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
        .disabled(!model.cropCanApply)
        .accessibilityLabel("Apply Crop")
        .accessibilityIdentifier("images.crop.apply")
    }

    private var cancel: some View {
        Button { model.cancelCrop() } label: {
            Image(systemName: "xmark").senkoIcon(SenkoIconSize.control, weight: .semibold).foregroundStyle(SenkoColor.ink)
                .frame(width: 44, height: 44).background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .accessibilityLabel("Cancel Crop")
        .accessibilityIdentifier("images.crop.cancel")
    }
}
