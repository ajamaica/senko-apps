import SwiftUI

/// A labelled field: the label above (footnote, secondary), then the content in a `surface` well at least 48 tall
/// with a `line` border, ember and thicker while `focused`. `field` is expected to be a single control: the label
/// is applied to the whole content. The field cannot see focus inside arbitrary content, so pass `focused:` from the
/// caller's `@FocusState` (the text field inside carries `.focused(...)`). `error` turns the border `error` and shows
/// the text below in `caption`, `error`; `help` shows below in `caption`, `secondary` when there is no error (Android's
/// `isError` and `supportingText`). The caller passes already-localized keys; the field adds no strings.
struct SenkoField<Field: View>: View {
    /// The well's least height.
    static var wellMinHeight: CGFloat { SenkoControl.Field.height }

    let label: LocalizedStringKey
    let focused: Bool
    let error: LocalizedStringKey?
    let help: LocalizedStringKey?
    /// False: the inline form, the well alone where a row's own text was (renaming a layer in Photos' list); the label
    /// is still the field's spoken name. Android's `showsLabel`.
    let showsLabel: Bool
    /// True: the field inside keeps its own spoken name (its title or placeholder, as before it moved here); `label` is
    /// only shown. False (the default): `label` is the field's spoken name.
    let fieldSpeaks: Bool
    let field: Field
    @Environment(\.isEnabled) private var enabled

    init(_ label: LocalizedStringKey, focused: Bool = false, error: LocalizedStringKey? = nil,
         help: LocalizedStringKey? = nil, showsLabel: Bool = true, fieldSpeaks: Bool = false,
         @ViewBuilder field: () -> Field) {
        self.label = label; self.focused = focused; self.error = error; self.help = help; self.showsLabel = showsLabel
        self.fieldSpeaks = fieldSpeaks; self.field = field()
    }

    /// The well's border: `error` with an error, ember while focused, otherwise `line`.
    static func edge(focused: Bool, hasError: Bool) -> Color {
        hasError ? SenkoColor.error : focused ? SenkoColor.ember : SenkoColor.line
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SenkoControl.Field.labelGap) {
            if showsLabel {
                Text(label).senkoType(.footnote, emphasis: true)
                    .foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
            }
            field
                .textFieldStyle(.plain)
                .modifier(SenkoFieldSpokenName(label: label, fieldSpeaks: fieldSpeaks))
                .senkoType(.body)
                .foregroundStyle(SenkoColor.ink)
                .padding(.horizontal, SenkoControl.Field.paddingHorizontal)
                .frame(minHeight: SenkoControl.Field.height)
                .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoControl.Field.radius))
                .overlay(RoundedRectangle(cornerRadius: SenkoControl.Field.radius)
                    .strokeBorder(Self.edge(focused: focused, hasError: error != nil),
                                  lineWidth: focused ? SenkoControl.Field.borderWidthFocused : SenkoControl.Field.borderWidth))
            if let line = error ?? help {
                Text(line).senkoType(.caption)
                    .foregroundStyle(error != nil ? SenkoColor.error : SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .opacity(enabled ? 1 : SenkoOpacity.disabled)
    }
}

/// `SenkoField`'s spoken name: its label, unless the field inside keeps its own.
private struct SenkoFieldSpokenName: ViewModifier {
    let label: LocalizedStringKey
    let fieldSpeaks: Bool

    func body(content: Content) -> some View {
        if fieldSpeaks { content } else { content.accessibilityLabel(label) }
    }
}

/// A search field: the magnifier leading, the text, in the same 48 pt well; ember border while it has the keys.
///
/// The field form (`init(focused:systemImage:field:)`) draws the same well around a caller's own input (Code's find and
/// search fields, a UIKit field that keeps its hardware-key commands): `focused` comes from the caller, as with
/// `SenkoField`; `systemImage` replaces the magnifier, and nil leaves the glyph out (a find field whose count sits at
/// its end). Android's `icon` and the `TextFieldValue` form.
struct SenkoSearchField<Field: View>: View {
    @Binding private var text: String
    private let prompt: LocalizedStringKey
    private let systemImage: String?
    /// The field form's input; nil is the built-in text field.
    private let field: Field?
    private let fieldFocused: Bool
    @FocusState private var focused: Bool
    @Environment(\.isEnabled) private var enabled

    init(text: Binding<String>, prompt: LocalizedStringKey) where Field == EmptyView {
        _text = text; self.prompt = prompt; systemImage = "magnifyingglass"; field = nil; fieldFocused = false
    }

    /// The well around the caller's own input; `focused` is the caller's focus state.
    init(focused: Bool, systemImage: String? = nil, @ViewBuilder field: () -> Field) {
        _text = .constant(""); prompt = ""; self.systemImage = systemImage; self.field = field(); fieldFocused = focused
    }

    private var hasKeys: Bool { field == nil ? focused : fieldFocused }

    var body: some View {
        HStack(spacing: SenkoSpace.s8) {
            if let systemImage {
                Image(systemName: systemImage).senkoIcon(SenkoIconSize.control)
                    .foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
            }
            if let field {
                field
            } else {
                TextField(prompt, text: $text).focused($focused)
                    .textFieldStyle(.plain)
                    .senkoType(.body).foregroundStyle(SenkoColor.ink)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
        }
        .padding(.horizontal, SenkoControl.Field.paddingHorizontal)
        .frame(minHeight: SenkoControl.Field.height)
        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoControl.Field.radius))
        .overlay(RoundedRectangle(cornerRadius: SenkoControl.Field.radius)
            .strokeBorder(hasKeys ? SenkoColor.ember : SenkoColor.line,
                          lineWidth: hasKeys ? SenkoControl.Field.borderWidthFocused : SenkoControl.Field.borderWidth))
        .opacity(enabled ? 1 : SenkoOpacity.disabled)
    }
}
