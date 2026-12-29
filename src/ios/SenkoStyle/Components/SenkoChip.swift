import SwiftUI

#if DEBUG
/// The chip's drawn outline, for tests that check it is 40 inside the 48 touch area (24 inside 30 in the status form).
struct SenkoChipDrawnKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// The icon's frame, for tests that check which side it sits on.
struct SenkoChipIconKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}
#endif

/// An option or filter chip: an 18 pt icon (leading), an 8 pt gap and the title in `footnote` emphasis, in a capsule
/// at least 48 tall. Selected is a `raised` fill with ink label and icon, no border (`emberSelected()`: an ember
/// `toneFill` fill, the icon forms' label and glyph ember); unselected is `surface` with a `line` border. The title wraps and the capsule grows at large text sizes.
struct SenkoChip: View {
    private let title: Text
    private let icon: AnyView?
    let isSelected: Bool
    /// Selected fills ember at `toneFill` instead of `raised` (`emberSelected()`); the icon forms also draw their label
    /// and glyph in ember.
    private var emberSelected = false
    /// The status form (see `init(status:systemImage:showsLabel:action:)`).
    private var status = false
    private var compact = false
    private var showsLabel = true
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    #if targetEnvironment(macCatalyst)
    @State private var hovered = false
    #endif

    init(_ title: LocalizedStringKey, systemImage: String, isSelected: Bool, action: @escaping () -> Void) {
        self.init(title: Text(title), icon: Self.symbol(systemImage), isSelected: isSelected, action: action)
    }

    /// A chip whose glyph is an asset template image (Code's Whole word and Regex), drawn in the 18 pt icon box.
    init(_ title: LocalizedStringKey, image: String, isSelected: Bool, action: @escaping () -> Void) {
        let drawn = Image(image).renderingMode(.template).resizable().scaledToFit()
            .frame(width: SenkoIconSize.control, height: SenkoIconSize.control)
        self.init(title: Text(title), icon: AnyView(drawn), isSelected: isSelected, action: action)
    }

    /// A chip whose title is the user's own text (a folder name, a task's name), shown as written.
    init(verbatim title: String, systemImage: String, isSelected: Bool, action: @escaping () -> Void) {
        self.init(title: Text(verbatim: title), icon: Self.symbol(systemImage), isSelected: isSelected, action: action)
    }

    /// A chip with its own drawn icon (an app line icon), laid out in the 18 pt icon box.
    init<Icon: View>(verbatim title: String, isSelected: Bool, action: @escaping () -> Void, @ViewBuilder icon: () -> Icon) {
        let drawn = icon().frame(width: SenkoIconSize.control, height: SenkoIconSize.control)
        self.init(title: Text(verbatim: title), icon: AnyView(drawn), isSelected: isSelected, action: action)
    }

    /// The value form: a short value with no icon (a receipt's tip percentages, five to a row), 8 side padding, the
    /// capsule drawn 40 in the 48 touch area; the same selected and unselected look. `.emberSelected()` fills
    /// the selected chip with ember at `toneFill` instead of `raised`, for a choice whose selected state was ember
    /// (Slides' Accent 1–6 colours).
    init(value: String, isSelected: Bool, action: @escaping () -> Void) {
        self.init(title: Text(verbatim: value), icon: nil, isSelected: isSelected, action: action)
    }

    /// The status form: a compact read-out that opens its details, inside a status line that must not grow (Code's
    /// language-server chip). A capsule drawn 24: the 16 `inline` glyph with 4 above and below, 8 side padding, a 4 gap and the
    /// title in `micro` on one line, `surface` with a `line` border. It is 30 to touch, the line's whole height, so the
    /// capsule keeps 3 off the line's edges. An action
    /// only, never selected. `showsLabel: false` is the icon alone on a narrow line (the caller keeps the spoken label).
    init(status title: Text, systemImage: String, showsLabel: Bool = true, action: @escaping () -> Void) {
        self.init(title: title, icon: AnyView(Image(systemName: systemImage).senkoIcon(SenkoIconSize.inline)),
                  isSelected: false, action: action)
        self.status = true
        self.showsLabel = showsLabel
    }

    /// The status form's height, all of it to touch: the inline glyph and `s14` split above and below it (30).
    static let statusHeight = SenkoIconSize.inline + SenkoSpace.s14
    /// The status form's capsule: the inline glyph and `s4` above and below it (24).
    static let statusDrawnHeight = SenkoIconSize.inline + SenkoSpace.s8

    private init(title: Text, icon: AnyView?, isSelected: Bool, action: @escaping () -> Void) {
        self.title = title; self.icon = icon; self.isSelected = isSelected; self.action = action
    }

    private static func symbol(_ name: String) -> AnyView {
        AnyView(Image(systemName: name).font(.system(size: SenkoIconSize.control, weight: .regular)))
    }

    var body: some View {
        if status { statusBody } else if icon == nil { valueBody } else { iconBody }
    }

    private var statusBody: some View {
        Button(action: action) {
            HStack(spacing: SenkoSpace.s4) {
                icon.accessibilityHidden(true)
                if showsLabel { title.senkoType(.micro).lineLimit(1).truncationMode(.middle) }
            }
            .foregroundStyle(SenkoColor.ink)
            .padding(.horizontal, SenkoSpace.s8)
            .frame(minHeight: Self.statusDrawnHeight)
            #if targetEnvironment(macCatalyst)
            .background(hovered ? SenkoColor.raised : SenkoColor.surface, in: Capsule())
            .onHover { hovered = $0 }
            #else
            .background(SenkoColor.surface, in: Capsule())
            #endif
            .overlay(Capsule().strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
            .chipDrawnAnchor()
            .padding(.vertical, (Self.statusHeight - Self.statusDrawnHeight) / 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(SenkoPressButtonStyle())
        .opacity(enabled ? 1 : SenkoOpacity.disabled)
    }

    private var valueBody: some View {
        Button(action: action) {
            title.senkoType(.footnote, emphasis: true).fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(SenkoColor.ink)
                .padding(SenkoSpace.s8)
                .frame(minHeight: SenkoControl.Action.compactHeight)
                #if targetEnvironment(macCatalyst)
                .background(isSelected ? selectedFill : hovered ? SenkoColor.raised : SenkoColor.surface, in: chipOutline)
                .onHover { hovered = $0 }
                #else
                .background(isSelected ? selectedFill : SenkoColor.surface, in: chipOutline)
                #endif
                .overlay { if !isSelected { chipOutline.strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular) } }
                .chipDrawnAnchor()
                .frame(minHeight: SenkoControl.hitArea)
                .contentShape(Rectangle())
        }
        .buttonStyle(SenkoPressButtonStyle())
        .opacity(enabled ? 1 : SenkoOpacity.disabled)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// A toggle whose "on" was ember (Code's find and search options, Slides' Accent colours): selected fills ember at
    /// `toneFill` with no border instead of `raised`; the icon and asset forms also draw label and glyph in ember. The
    /// value form's label stays `ink`. Unselected is unchanged.
    func emberSelected(_ on: Bool = true) -> SenkoChip {
        var chip = self
        chip.emberSelected = on
        return chip
    }

    private var selectedFill: Color {
        emberSelected ? SenkoColor.ember.opacity(SenkoOpacity.toneFill) : SenkoColor.raised
    }

    /// Match the 40-point face of a neighbouring circle while keeping the full 48-point hit area.
    func compactIcon() -> SenkoChip {
        var chip = self
        chip.compact = true
        return chip
    }

    private var iconBody: some View {
        Button(action: action) {
            HStack(spacing: compact ? SenkoSpace.s6 : SenkoSpace.s8) {
                icon
                    .accessibilityHidden(true)
                    .chipIconAnchor()
                title.senkoType(.footnote, emphasis: true).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(isSelected && emberSelected ? SenkoColor.ember : SenkoColor.ink)
            .padding(.horizontal, compact ? SenkoSpace.s10 : SenkoSpace.s14)
            .padding(.vertical, SenkoSpace.s8)
            .frame(minHeight: compact ? SenkoControl.Action.compactHeight : SenkoControl.hitArea)
            #if targetEnvironment(macCatalyst)
            .background(isSelected ? selectedFill : hovered ? SenkoColor.raised : SenkoColor.surface, in: chipOutline)
            .onHover { hovered = $0 }
            #else
            .background(isSelected ? selectedFill : SenkoColor.surface, in: chipOutline)
            #endif
            .overlay { if !isSelected { chipOutline.strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular) } }
            .chipDrawnAnchor()
            .frame(minWidth: SenkoControl.hitArea, minHeight: SenkoControl.hitArea)
            .contentShape(Rectangle())
        }
        .buttonStyle(SenkoPressButtonStyle())
        .opacity(enabled ? 1 : SenkoOpacity.disabled)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The chip's look for a button whose label the caller lays out itself (an equal-width row of action chips whose
/// label stacks its icon over a one-line title when narrow: Photos' Mask view). The unselected chip: `surface` fill,
/// `line` border 1, `footnote` emphasis `ink`, 14 side padding, at least 48 tall; `raised` while pressed. No selected
/// state: a chip that is a toggle is a `SenkoChip`. `fillsWidth` stretches the capsule to the width it is offered, so
/// the row's chips share it evenly.
struct SenkoChipButtonStyle: ButtonStyle {
    var fillsWidth = false

    /// The side padding, for callers that measure whether a label fits.
    static let sidePadding = SenkoSpace.s14

    /// A view of its own, so the disabled state is read where the button sits even when another style forwards here
    /// by calling `makeBody`.
    func makeBody(configuration: Configuration) -> some View {
        SenkoChipButtonBody(fillsWidth: fillsWidth, configuration: configuration)
    }
}

private struct SenkoChipButtonBody: View {
    let fillsWidth: Bool
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var enabled
    #if targetEnvironment(macCatalyst)
    @State private var hovered = false
    #endif

    var body: some View {
        configuration.label
            .senkoType(.footnote, emphasis: true)
            .foregroundStyle(SenkoColor.ink)
            .padding(.horizontal, SenkoChipButtonStyle.sidePadding).padding(.vertical, SenkoSpace.s8)
            .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: SenkoControl.hitArea)
            #if targetEnvironment(macCatalyst)
            .background(configuration.isPressed || hovered ? SenkoColor.raised : SenkoColor.surface, in: chipOutline)
            .onHover { hovered = $0 }
            #else
            .background(configuration.isPressed ? SenkoColor.raised : SenkoColor.surface, in: chipOutline)
            #endif
            .overlay { chipOutline.strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular) }
            .contentShape(chipOutline)
            .opacity(enabled ? 1 : SenkoOpacity.disabled)
            // The fill already turns raised while pressed, so the press only shrinks.
            .senkoPress(configuration.isPressed, dims: false)
    }
}

// At 40 or 48 points this draws a capsule. A taller chip keeps its wrapped text inside the outline.
private let chipOutline = RoundedRectangle(cornerRadius: SenkoRadius.xl, style: .circular)

private extension View {
    /// Reports the chip's drawn capsule to tests; nothing in a release build.
    @ViewBuilder func chipDrawnAnchor() -> some View {
        #if DEBUG
        anchorPreference(key: SenkoChipDrawnKey.self, value: .bounds) { $0 }
        #else
        self
        #endif
    }

    /// Reports the icon's frame to tests; nothing in a release build.
    @ViewBuilder func chipIconAnchor() -> some View {
        #if DEBUG
        anchorPreference(key: SenkoChipIconKey.self, value: .bounds) { $0 }
        #else
        self
        #endif
    }
}
