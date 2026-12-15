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

/// The open tool's header with Photos' tool glyph and close id. `trailing` (Adjust's Reset and Done/Apply) sits between
/// the title and the close button; when the line can't hold them (large text, a narrow phone), they move to a second
/// line under the title, keeping their labels.
struct ImagesPanelHeader<Trailing: View>: View {
    let tool: ImagesTool?
    let title: LocalizedStringKey
    let closable: Bool
    let onClose: () -> Void
    private let trailing: Trailing?

    init(tool: ImagesTool?, title: LocalizedStringKey, closable: Bool, onClose: @escaping () -> Void) where Trailing == EmptyView {
        self.tool = tool; self.title = title; self.closable = closable; self.onClose = onClose; trailing = nil
    }

    init(tool: ImagesTool?, title: LocalizedStringKey, closable: Bool, onClose: @escaping () -> Void,
         @ViewBuilder trailing: () -> Trailing) {
        self.tool = tool; self.title = title; self.closable = closable; self.onClose = onClose; self.trailing = trailing()
    }

    var body: some View {
        if let trailing {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: SenkoSpace.s8) {
                    titleLabel(glyph: true)
                    Spacer(minLength: SenkoSpace.s8)
                    trailing
                    close
                }
                // A narrow phone: the title without its glyph keeps the header on one line (the canvas keeps its room).
                HStack(spacing: 8) {
                    titleLabel(glyph: false)
                    Spacer(minLength: 4)
                    trailing
                    close
                }
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) { titleLabel(glyph: true); Spacer(minLength: 8); close }
                    HStack { Spacer(minLength: 0); trailing }
                }
            }
            .padding(.leading, closable ? SenkoSpace.s16 : SenkoSpace.s20).padding(.trailing, closable ? SenkoSpace.s4 : SenkoSpace.s12)
            .frame(minHeight: 44).padding(.top, closable ? 4 : 12)
            // Two lines keep their height: the scrolling controls below give way, never the header's buttons.
            .fixedSize(horizontal: false, vertical: true)
        } else {
            EditorPanelHeader(symbol: tool?.symbol, title: title, closable: closable, closeID: "images.inspector.close",
                              onClose: onClose)
        }
    }

    /// EditorPanelHeader's title: the tool's glyph in ember, then its name.
    private func titleLabel(glyph: Bool) -> some View {
        HStack(spacing: 8) {
            if glyph, let symbol = tool?.symbol {
                Image(systemName: symbol).senkoIcon(SenkoIconSize.control, weight: .semibold).foregroundStyle(SenkoColor.ember)
                    .accessibilityHidden(true)
            }
            Text(title).senkoType(.headline).lineLimit(1).senkoFit(.strong).accessibilityAddTraits(.isHeader)
                // Beside its buttons the title stops growing at accessibility 1 (the large content viewer has it).
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
        .frame(minHeight: 44)
    }

    /// EditorPanelHeader's close button (same glyph, label and id).
    @ViewBuilder private var close: some View {
        if closable {
            Button(action: onClose) {
                Image(systemName: "chevron.down").senkoIcon(SenkoIconSize.inline, weight: .semibold).foregroundStyle(SenkoColor.secondary)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Close tool").accessibilityIdentifier("images.inspector.close")
        }
    }
}
