import SwiftUI

/// Which colour of the wide layout's pair a picker edits: the foreground (the brush colour) or the background.
enum ImagesColorSlot: String, Identifiable, Sendable {
    case foreground, background
    var id: String { rawValue }
}

/// The colour pair at the foot of the wide tool column, as Photoshop's: the foreground chip up and to the left of the
/// background chip, each opening a colour picker, and a swap button under them. The three hit regions are whole 44pt
/// squares that never overlap (the chips sit on a diagonal), so each is as easy to hit as any other button.
struct ImagesColorPair: View {
    @Bindable var model: ImagesEditorModel
    let pick: (ImagesColorSlot) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            chip(model.brushColor, slot: .foreground)
            chip(model.secondaryColor, slot: .background).padding(.leading, 16)
            Button { model.swapColors() } label: {
                Image(systemName: "arrow.left.arrow.right").senkoIcon(SenkoIconSize.control, weight: .semibold)
                    .foregroundStyle(SenkoColor.secondary)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).hoverEffect(.highlight)
            .padding(.leading, 8)
            .accessibilityLabel("Swap colors").accessibilityIdentifier("images.colors.swap")
        }
        // The wide tool column's 60 pt: the 44 pt chips sit 16 pt apart on the diagonal.
        .frame(width: 60, alignment: .leading)
        .padding(.vertical, 8)
    }

    private func chip(_ color: Color, slot: ImagesColorSlot) -> some View {
        Button { pick(slot) } label: {
            // The colour itself is content; its chip's corner and edge are chrome.
            RoundedRectangle(cornerRadius: SenkoRadius.sm).fill(color)
                .overlay { RoundedRectangle(cornerRadius: SenkoRadius.sm).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular) }
                .frame(width: 34, height: 34)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).hoverEffect(.highlight)
        .accessibilityLabel(slot == .foreground ? "Foreground color" : "Background color")
        .accessibilityHint("Choose a color")
        .accessibilityIdentifier("images.colors.\(slot == .foreground ? "fg" : "bg")")
    }
}

/// One colour of the pair, over a sheet (EditorColorPickerSheet) with Photos' ids.
struct ImagesColorPickerSheet: View {
    @Binding var color: Color
    let title: LocalizedStringKey
    let onDone: () -> Void

    var body: some View {
        EditorColorPickerSheet(color: $color, title: title, id: "images.colors.picker", onDone: onDone)
    }
}

/// The wide panel's upper half: the open tool's properties, or the image's history.
enum ImagesPanelTab: String, CaseIterable, Identifiable, Sendable, EditorPanelTab {
    case properties, history
    var id: String { rawValue }
    var title: String { self == .properties ? String(localized: "Properties") : String(localized: "History") }
    var symbol: String { self == .properties ? "slider.horizontal.3" : "clock.arrow.circlepath" }
    var testID: String { "images.panel.tab.\(rawValue)" }
}

/// Properties | History: the shared EditorPanelTabs over Photos' tabs (ids `images.panel.tab.*`).
struct ImagesPanelTabs: View {
    @Binding var selection: ImagesPanelTab

    var body: some View { EditorPanelTabs(tabs: ImagesPanelTab.allCases, selection: $selection) }
}
