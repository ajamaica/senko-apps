import SwiftUI

/// A bare toolbar icon: an 18 pt glyph in a 48 pt target. Selected swaps to the `.fill` symbol variant on a `raised`
/// circle. The label is spoken and shown in the large content viewer. `fillSlot` makes the target the whole space the
/// parent gives it, at least 48 (a weighted tool bar slot: the browser's back, forward and menu). The glyph form draws
/// a glyph no symbol can be (the browser's open-tabs count) in the 18 pt box, in `ink`. `tone` keeps a glyph's colour
/// role (Android's `SenkoIconTone`): `ink` by default, `ember` (an editor panel header's Undo and Redo), `muted`
/// (`secondary`) or `error` (a destructive action); disabled draws the tone at 40%.
/// `.senkoConfirms(_:count:)` swaps a symbol for a check for a moment; the spoken name stays.
struct SenkoIconButton: View {
    let symbol: String?
    let label: LocalizedStringKey?
    let spoken: Text
    let isSelected: Bool
    let fillSlot: Bool
    let glyph: AnyView?
    var tone: SenkoIconTone = .ink
    /// The button's role (a destructive action keeps `ButtonRole.destructive`, with the `error` tone).
    var role: ButtonRole?
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.senkoConfirmation) private var confirmation
    @Environment(\.senkoConfirmationWord) private var confirmationWord
    #if targetEnvironment(macCatalyst)
    @State private var hovered = false
    #endif

    init(_ symbol: String, label: LocalizedStringKey, isSelected: Bool = false, fillSlot: Bool = false,
         tone: SenkoIconTone = .ink, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.symbol = symbol; self.label = label; self.spoken = Text(label); self.isSelected = isSelected
        self.fillSlot = fillSlot; self.glyph = nil; self.tone = tone; self.role = role; self.action = action
    }

    /// A symbol spoken as `spoken`, for a name that is already localized (a `LocalizedStringResource` model label).
    init(_ symbol: String, spoken: Text, isSelected: Bool = false, fillSlot: Bool = false,
         tone: SenkoIconTone = .ink, action: @escaping () -> Void) {
        self.symbol = symbol; self.label = nil; self.spoken = spoken; self.isSelected = isSelected
        self.fillSlot = fillSlot; self.glyph = nil; self.tone = tone; self.action = action
    }

    /// A drawn glyph in the 18 pt box; `label` is the whole spoken name (it may carry a count).
    init<Glyph: View>(label: Text, fillSlot: Bool = false, action: @escaping () -> Void, @ViewBuilder glyph: () -> Glyph) {
        self.symbol = nil; self.label = nil; self.spoken = label; self.isSelected = false; self.fillSlot = fillSlot
        self.glyph = AnyView(glyph().frame(width: SenkoIconSize.control, height: SenkoIconSize.control))
        self.action = action
    }

    var body: some View {
        Button(role: role, action: action) {
            Group {
                if let glyph {
                    glyph
                } else if let symbol {
                    if confirmationWord == nil {
                        selectionGlyph(symbol)
                    } else {
                        SenkoGlyphSwap(isOn: confirmation != nil, style: .toggle) {
                            selectionGlyph(symbol)
                        } on: {
                            symbolGlyph(SenkoConfirmation.symbol, .none)
                        }
                    }
                }
            }
            .foregroundStyle(tone.color)
            #if targetEnvironment(macCatalyst)
            .frame(width: 32, height: 32)
            .background(isSelected || hovered ? SenkoColor.raised : .clear, in: Circle())
            .frame(minWidth: 36, maxWidth: fillSlot ? .infinity : 36,
                   minHeight: 36, maxHeight: fillSlot ? nil : 36)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            #else
            .frame(width: SenkoControl.Circle.diameter, height: SenkoControl.Circle.diameter)
            .background {
                Circle().fill(isSelected ? SenkoColor.raised : .clear)
                    .senkoAnimation(.quick, value: isSelected)
            }
            .frame(minWidth: SenkoControl.hitArea, maxWidth: fillSlot ? .infinity : SenkoControl.hitArea,
                   minHeight: SenkoControl.hitArea, maxHeight: fillSlot ? nil : SenkoControl.hitArea)
            .contentShape(Rectangle())
            #endif
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : SenkoOpacity.disabled)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer {
            if let label, let symbol { Label(label, systemImage: symbol) } else { spoken }
        }
    }

    /// The outline glyph, or the filled one while selected.
    private func selectionGlyph(_ symbol: String) -> some View {
        SenkoGlyphSwap(isOn: isSelected) {
            symbolGlyph(symbol, .none)
        } on: {
            symbolGlyph(symbol, .fill)
        }
    }

    private func symbolGlyph(_ symbol: String, _ variant: SymbolVariants) -> some View {
        #if targetEnvironment(macCatalyst)
        let size: CGFloat = 16
        #else
        let size = SenkoControl.Circle.glyph
        #endif
        return Image(systemName: symbol).symbolVariant(variant)
            .font(.system(size: size, weight: .regular))
    }
}

/// A `SenkoIconButton` glyph's colour role. Colour meaning is behaviour: a migration keeps it.
enum SenkoIconTone {
    case ink, ember, muted, error

    var color: Color {
        switch self {
        case .ink: SenkoColor.ink
        case .ember: SenkoColor.ember
        case .muted: SenkoColor.secondary
        case .error: SenkoColor.error
        }
    }
}
