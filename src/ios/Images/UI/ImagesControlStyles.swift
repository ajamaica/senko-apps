import SwiftUI
import UIKit


extension ImagesRegisteredCommand {
    /// Whether the editor can ever run this here: the engine's internal refusals (commands that
    /// need a desktop file system) aren't something a person can fix, so they aren't listed.
    var listable: Bool {
        guard let reason = disabledReason?.lowercased() else { return true }
        return !reason.contains("invalid or unsupported input") && !reason.contains("automation command")
    }

    /// The engine's short reason, as a sentence ("no selection" reads "No selection").
    var displayReason: String? {
        guard let reason = disabledReason?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty else { return nil }
        return reason.prefix(1).uppercased() + reason.dropFirst()
    }

    /// The label without the desktop convention's trailing ellipsis, for titles.
    var title: String {
        var text = label
        for suffix in ["...", "…"] where text.hasSuffix(suffix) { text = String(text.dropLast(suffix.count)) }
        return text
    }
}

/// The editor swatch row with Photos' eyedropper id; the eyedropper arms the canvas (ImagesEditorModel.samplingBinding).
struct ImagesSwatchRow: View {
    @Binding var color: Color
    let swatches: [Color]
    let allowsOpacity: Bool
    var sampling: Binding<Bool>?

    /// The Brush and Text defaults: white, black, ember and slate.
    static let standard = EditorSwatchRow.standard

    var body: some View {
        EditorSwatchRow(color: $color, swatches: swatches, allowsOpacity: allowsOpacity, sampling: sampling,
                        eyedropperID: "images.eyedropper")
    }
}

/// The header of the wide inspector's panes: the tool's glyph in ember, then its name. `trailing` (Adjust's Reset and Apply)
/// goes to a second line under the title when the line can't hold it (large text), keeping its labels.
struct ImagesPanelHeader<Trailing: View>: View {
    let tool: ImagesTool?
    let title: LocalizedStringKey
    @ViewBuilder let trailing: Trailing
    private var titleLabel: some View { ImagesPanelTitle(tool: tool, title: title) }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: SenkoSpace.s8) {
                titleLabel
                Spacer(minLength: SenkoSpace.s8)
                trailing
            }
            VStack(alignment: .leading, spacing: SenkoSpace.s0) {
                titleLabel
                HStack { Spacer(minLength: SenkoSpace.s0); trailing }
            }
        }
        .imagesPanelHeaderPlace()
    }
}

extension View {
    /// Where a pane's header sits in the wide inspector (`ImagesPanelHeader`, or the studio panel's for a command).
    func imagesPanelHeaderPlace() -> some View {
        padding(.leading, SenkoSpace.s20).padding(.trailing, SenkoSpace.s12)
            .frame(minHeight: SenkoControl.hitArea).padding(.top, SenkoSpace.s12)
            // Two lines keep their height: the scrolling controls below give way, never the header's buttons.
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The title of a wide inspector's pane, after the tool's glyph if it has one.
struct ImagesPanelTitle: View {
    let tool: ImagesTool?
    let title: LocalizedStringKey

    var body: some View {
        HStack(spacing: SenkoSpace.s8) {
            if let symbol = tool?.symbol {
                Image(systemName: symbol).senkoIcon(SenkoIconSize.control, weight: .semibold).foregroundStyle(SenkoColor.ember)
                    .accessibilityHidden(true)
            }
            Text(title).senkoType(.headline).lineLimit(1).senkoFit(.strong).accessibilityAddTraits(.isHeader)
                // Beside its buttons the title stops growing at accessibility 1 (the large content viewer has it).
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
        .frame(minHeight: SenkoControl.hitArea)
    }
}
