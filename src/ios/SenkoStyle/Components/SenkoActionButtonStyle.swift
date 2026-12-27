import SwiftUI

#if DEBUG
/// The drawn capsule's frame, for tests that check it is 40 (compact) inside the 48 hit frame.
struct SenkoActionDrawnKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}
#endif

/// Senko Style 1.0 action button: a capsule, 48 tall (compact draws 40 inside a 48 hit area), the label in `body`
/// emphasis (compact: `caption`; in-card: the card's own role). Give the label an icon: `Label("Save", systemImage: "checkmark")`. Loading: put
/// `.senkoLoading(isSaving)` on the button. It swaps the icon for a 16 spinner in the label colour and disables the
/// button (no taps, no VoiceOver activation, read as dimmed) without the disabled dimming, as Android's `loading`.
/// Confirmed: `.senkoConfirms(_:count:)` shows a check and a word in place of the label for a moment, in the same
/// label style (one that hides icons shows the word only); loading wins over it.
struct SenkoActionButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, destructive }
    enum Size {
        /// `inCard`: an action inside a chat rich card whose registered height is fixed (Open in Code, Open Slides, Open
        /// Image, a spreadsheet's Open): the capsule hugs its label (12 / 6 padding, no minimum height or hit frame), and
        /// the label keeps the type role the card gives it.
        case regular, compact, inCard

        /// The capsule's minimum height (in-card: none, the label's own).
        var drawnHeight: CGFloat {
            switch self {
            case .regular: SenkoControl.Action.height
            case .compact: SenkoControl.Action.compactHeight
            case .inCard: 0
            }
        }
        /// The tappable frame's minimum height (in-card: none, the card's fixed height has no room for it).
        var hitHeight: CGFloat { self == .inCard ? 0 : SenkoControl.hitArea }
        /// Side and top/bottom padding inside the capsule.
        var padding: (horizontal: CGFloat, vertical: CGFloat) {
            self == .inCard ? (SenkoSpace.s12, SenkoSpace.s6)
                : (SenkoControl.Action.paddingHorizontal, SenkoControl.Action.paddingVertical)
        }
    }

    /// How the label is laid out: `standard` puts the icon first and centres the label; `forward` puts the title at
    /// the start and the icon at the end (a step forward or a disclosure); it fills the width unless `fullWidth` is
    /// false, which keeps the button at its own width. Both mirror in RTL.
    enum Arrangement { case standard, forward }

    let kind: Kind
    let size: Size
    let arrangement: Arrangement
    let fullWidth: Bool
    /// Compact only: 12 side padding and a 6 gap between icon and title, for equal-width buttons three to a row (a
    /// contact card's Call, Directions and Website). Not a general size.
    let dense: Bool
    /// Secondary only: the label, icon and loading spinner in ember, for a secondary action whose ember text was its
    /// meaning (a Slides table editor's Merge and Split). Android's `emberLabel`.
    let emberLabel: Bool
    /// Compact only: the label in `body` emphasis (the regular size's) rather than `caption`, for a compact button whose
    /// label kept its size in a bar (Videos' "+ Media", Photos' Add pill). Android's `bodyLabel`.
    let bodyLabel: Bool
    /// Secondary only: an ember `toneFill` capsule with no border, for an action that toggles a panel and shows it open
    /// (Photos' Looks while its row shows); it dims to `opacity.pressed` while pressed, as the filled kinds do. The
    /// caller adds the selected trait.
    let toneFilled: Bool
    init(_ kind: Kind = .primary, size: Size = .regular, arrangement: Arrangement = .standard, fullWidth: Bool = true,
         dense: Bool = false, emberLabel: Bool = false, bodyLabel: Bool = false, toneFilled: Bool = false) {
        self.kind = kind; self.size = size; self.arrangement = arrangement; self.fullWidth = fullWidth
        self.dense = dense && size == .compact
        self.emberLabel = emberLabel && kind == .secondary
        self.bodyLabel = bodyLabel && size == .compact
        self.toneFilled = toneFilled && kind == .secondary
    }

    /// The label's role: `body` at the regular size and with `bodyLabel`, otherwise `caption`. In-card leaves the
    /// label in the role the card sets (`appliesLabelRole` is false).
    var labelRole: SenkoType { size == .regular || bodyLabel ? .body : .caption }
    var appliesLabelRole: Bool { size != .inCard }

    fileprivate var foreground: Color {
        switch kind {
        case .primary: SenkoColor.onEmber
        case .secondary: emberLabel ? SenkoColor.ember : SenkoColor.ink
        case .destructive: SenkoColor.onError
        }
    }

    fileprivate func fill(pressed: Bool) -> Color {
        switch kind {
        case .primary: SenkoColor.ember
        case .secondary: toneFilled ? SenkoColor.ember.opacity(SenkoOpacity.toneFill)
            : pressed ? SenkoColor.raised : SenkoColor.surface
        case .destructive: SenkoColor.error
        }
    }

    /// Whether the button draws as pressed: a disabled or loading one stays still under a finger.
    static func pressed(_ configurationPressed: Bool, enabled: Bool, loading: Bool) -> Bool {
        configurationPressed && enabled && !loading
    }

    /// The drawn button is a view of its own, so the enabled and loading states are read from the button's
    /// environment even when another style forwards here by calling `makeBody`.
    func makeBody(configuration: Configuration) -> some View {
        SenkoActionButtonBody(style: self, configuration: configuration)
    }

    /// The caller's label, or while loading its title after a small spinner in the label colour.
    @ViewBuilder fileprivate func loadingLabel(_ label: some View, loading: Bool) -> some View {
        if loading {
            label.labelStyle(SenkoLoadingLabelStyle(tint: foreground, forward: arrangement == .forward, fullWidth: fullWidth))
        } else if arrangement == .forward {
            label.labelStyle(SenkoForwardLabelStyle(fullWidth: fullWidth))
        } else if dense {
            label.labelStyle(SenkoDenseLabelStyle())
        } else {
            label
        }
    }
}

/// `SenkoActionButtonStyle`'s drawing, reading `isEnabled` and `senkoActionLoading` from where the button sits.
private struct SenkoActionButtonBody: View {
    let style: SenkoActionButtonStyle
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var enabled
    /// Set by `.senkoLoading(_:)`, which also disables the button.
    @Environment(\.senkoActionLoading) private var loading
    @Environment(\.senkoConfirmation) private var confirmation
    @Environment(\.senkoConfirmationWord) private var confirmationWord
    #if targetEnvironment(macCatalyst)
    @State private var hovered = false
    #endif

    var body: some View {
        // Keep the ends round at the resting height. A wrapped label needs room in all four corners.
        let face = RoundedRectangle(cornerRadius: SenkoRadius.xl, style: .circular)
        let pressed = SenkoActionButtonStyle.pressed(configuration.isPressed, enabled: enabled, loading: loading)
        label
            .senkoActionRole(style.appliesLabelRole ? style.labelRole : nil)
            .foregroundStyle(style.foreground)
            .padding(.horizontal, style.dense ? SenkoSpace.s12 : style.size.padding.horizontal)
            // A label that wraps (the largest text sizes) keeps clear of the capsule's top and bottom; one line stays
            // inside the minimum height.
            .padding(.vertical, style.size.padding.vertical)
            .frame(minHeight: style.size.drawnHeight)
            #if targetEnvironment(macCatalyst)
            .background(style.fill(pressed: pressed || (hovered && style.kind == .secondary && !style.toneFilled)), in: face)
            .brightness(hovered && !pressed && (style.kind != .secondary || style.toneFilled) ? -0.04 : 0)
            #else
            .background(style.fill(pressed: pressed), in: face)
            #endif
            .actionDrawnAnchor()
            .overlay {
                if style.kind == .secondary && !style.toneFilled {
                    face.strokeBorder(SenkoColor.line, lineWidth: SenkoControl.Action.border)
                }
            }
            .frame(minHeight: style.size.hitHeight)
            // In-card: the whole label frame takes the tap, as the rich cards' buttons did before 1.0 (a capsule would
            // lose its corners, and the in-card size has no 48 hit frame to make up for them).
            .contentShape(style.size == .inCard ? AnyShape(Rectangle()) : AnyShape(face))
            #if targetEnvironment(macCatalyst)
            .onHover { hovered = $0 }
            #endif
            .opacity(!enabled && !loading ? SenkoOpacity.disabled : 1)
            // Pressed: every capsule shrinks; a filled one (primary, destructive, the ember tone fill) also dims, and a
            // plain secondary turns raised.
            .senkoPress(pressed, dims: style.kind != .secondary || style.toneFilled)
            // Loading: no hit target. `.senkoLoading` also disables the button, which stops VoiceOver's activate.
            .allowsHitTesting(!loading)
    }

    /// The caller's label (or its loading form), stacked with the confirmed one when the button can confirm.
    @ViewBuilder private var label: some View {
        if let confirmationWord {
            SenkoConfirmationSwap(
                isConfirmed: confirmation != nil && !loading,
                label: style.loadingLabel(configuration.label, loading: loading),
                confirmed: style.loadingLabel(Label {
                    confirmationWord
                } icon: {
                    Image(systemName: SenkoConfirmation.symbol)
                }, loading: false))
        } else {
            style.loadingLabel(configuration.label, loading: loading)
        }
    }
}

/// A Style action button's label as it draws outside a list: the icon, an 8 gap, then the title (its full height when
/// it wraps). For a button inside a `List`, where a bare `Label` takes the list row's look (the icon in a wide column);
/// set it outside the button (`.buttonStyle(.senko(…)).labelStyle(SenkoActionLabelStyle())`) so `.senkoLoading` still
/// shows its spinner.
struct SenkoActionLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: SenkoSpace.s8) {
            configuration.icon
            configuration.title.fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The action button's loading label: a 16 spinner where the icon was, then the title (forward: title, then the
/// spinner at the end).
private struct SenkoLoadingLabelStyle: LabelStyle {
    let tint: Color
    var forward = false
    var fullWidth = true

    func makeBody(configuration: Configuration) -> some View {
        // The title keeps its full height when it wraps, as `SenkoActionLabelStyle`'s (never squeezed to an ellipsis).
        if forward {
            HStack(spacing: SenkoSpace.s8) {
                configuration.title.fixedSize(horizontal: false, vertical: true)
                if fullWidth { Spacer(minLength: SenkoSpace.s8) }
                SenkoSpinner(.small, color: tint)
            }
        } else {
            HStack(spacing: SenkoSpace.s8) {
                SenkoSpinner(.small, color: tint)
                configuration.title.fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The forward arrangement: the title at the start, the icon at the end, across the full width or at the label's own
/// width.
private struct SenkoForwardLabelStyle: LabelStyle {
    let fullWidth: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: SenkoSpace.s8) {
            // Its full height when it wraps, as `SenkoActionLabelStyle`'s (never squeezed to an ellipsis).
            configuration.title.fixedSize(horizontal: false, vertical: true)
            if fullWidth { Spacer(minLength: SenkoSpace.s8) }
            configuration.icon
        }
        .frame(maxWidth: fullWidth ? .infinity : nil)
    }
}

/// The dense compact label: icon, a 6 gap, then the title.
private struct SenkoDenseLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: SenkoSpace.s6) {
            configuration.icon
            configuration.title
        }
    }
}

private extension View {
    /// The label's role in its emphasis form, or the role already set around it (`nil`, in-card).
    @ViewBuilder func senkoActionRole(_ role: SenkoType?) -> some View {
        if let role { senkoType(role, emphasis: true) } else { self }
    }

    /// Reports the drawn capsule's frame to tests; nothing in a release build.
    @ViewBuilder func actionDrawnAnchor() -> some View {
        #if DEBUG
        anchorPreference(key: SenkoActionDrawnKey.self, value: .bounds) { $0 }
        #else
        self
        #endif
    }
}

extension ButtonStyle where Self == SenkoActionButtonStyle {
    static func senko(_ kind: SenkoActionButtonStyle.Kind = .primary,
                      size: SenkoActionButtonStyle.Size = .regular,
                      arrangement: SenkoActionButtonStyle.Arrangement = .standard,
                      fullWidth: Bool = true, dense: Bool = false, emberLabel: Bool = false,
                      bodyLabel: Bool = false, toneFilled: Bool = false) -> SenkoActionButtonStyle {
        SenkoActionButtonStyle(kind, size: size, arrangement: arrangement, fullWidth: fullWidth, dense: dense,
                               emberLabel: emberLabel, bodyLabel: bodyLabel, toneFilled: toneFilled)
    }
}

private struct SenkoActionLoadingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether the Senko action button below is loading; set with `.senkoLoading(_:)`.
    var senkoActionLoading: Bool {
        get { self[SenkoActionLoadingKey.self] }
        set { self[SenkoActionLoadingKey.self] = newValue }
    }
}

extension View {
    /// The Senko action button's loading state: a 16 spinner in place of the icon, and the button disabled (taps and
    /// VoiceOver activation do nothing; VoiceOver reads it dimmed) while it keeps its full colour. Put it on the
    /// button: `Button { … } label: { Label(…) }.buttonStyle(.senko()).senkoLoading(isSaving)`.
    func senkoLoading(_ loading: Bool) -> some View {
        disabled(loading).environment(\.senkoActionLoading, loading)
    }
}
