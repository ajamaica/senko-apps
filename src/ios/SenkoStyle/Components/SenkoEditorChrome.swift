import SwiftUI

// The chrome around a document editor's content (Docs, Sheets; later Slides): the title row, a panel's header and the
// find bar. The page and the grid stay the editor's own. iOS keyboard bars are the system's (`UIToolbar` as the
// keyboard's input accessory) and panel tabs the system segmented picker, so neither has a drawn component here.

#if DEBUG
/// The bounds of a part of the bar and line forms, for tests: they are one button, so its parts have no elements.
protocol SenkoEditorTitlePartKey: PreferenceKey where Value == Anchor<CGRect>? {}
extension SenkoEditorTitlePartKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}
struct SenkoEditorTitleNameKey: SenkoEditorTitlePartKey {}
struct SenkoEditorTitleDetailKey: SenkoEditorTitlePartKey {}
/// The save state: it must stay whole while the name truncates.
struct SenkoEditorTitleStateKey: SenkoEditorTitlePartKey {}
#endif

/// An editor's title: the document's name in `headline` ink and its save state in `caption` (`secondary`, or `error`
/// when saving failed), the whole of it one button. `.row` adds the app beside the state and a tap renames; the caller
/// adds its hint. `.bar` and `.line` are the app shells': a chevron beside the name, `detail` before the state, and the
/// hint "Document menu" or "Project menu" as `app` says (it isn't shown). The caller adds the identifier.
struct SenkoEditorTitle: View {
    enum Form {
        /// The name over the app and state, centred.
        case row
        /// An app shell's bar: the name over the detail and the state, leading, 48 tall.
        case bar
        /// Duo folded: name, chevron, detail and state on one line, leading, 44 tall; the state is never cut.
        case line
    }

    enum App {
        case docs, sheets, slides, photos, videos, code
        var symbol: String {
            switch self {
            case .docs: "doc.text"
            case .sheets: "tablecells"
            case .slides: "rectangle.on.rectangle"
            case .photos: "photo"
            case .videos: "film"
            case .code: "chevron.left.forwardslash.chevron.right"
            }
        }
        var name: LocalizedStringKey {
            switch self {
            case .docs: "Docs"
            case .sheets: "Sheets"
            case .slides: "Slides"
            case .photos: "Photos"
            case .videos: "Videos"
            case .code: "Code (app name)"
            }
        }
        /// What the app's shell calls the open file: its menu, and the menu's last section, have this name.
        var menuNoun: LocalizedStringKey { isStudio ? "Project" : "Document" }
        fileprivate var menuHint: LocalizedStringKey { isStudio ? "Project menu" : "Document menu" }
        private var isStudio: Bool {
            switch self {
            case .docs, .sheets, .slides: false
            case .photos, .videos, .code: true
            }
        }
    }
    var app: App? = nil
    let title: String
    /// The bar and line forms: a few words between the name and the state.
    var detail: String? = nil
    let state: String
    var stateIsError = false
    var form: Form = .row
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        switch form {
        case .row: row
        case .bar:
            menuButton(height: ShellMetrics.bar, largest: .xLarge) {
                VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                    nameAndChevron
                    HStack(spacing: SenkoSpace.s6) {
                        detailText
                        stateText.layoutPriority(1)
                    }
                }
            }
        case .line:
            menuButton(height: ShellMetrics.titleLine, largest: .xxLarge) {
                HStack(spacing: SenkoSpace.s8) {
                    nameAndChevron
                    detailText
                    stateText.layoutPriority(1)
                }
            }
        }
    }

    /// The bar and line forms: a fixed room, so text stops growing at `largest`, the biggest size that still fits it
    /// (the large content viewer shows the name and state beyond that).
    private func menuButton<Content: View>(height: CGFloat, largest: DynamicTypeSize,
                                           @ViewBuilder _ content: () -> Content) -> some View {
        Button(action: action) {
            content()
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...largest)
        .accessibilityShowsLargeContentViewer {
            Text(verbatim: title)
            if let detail { Text(verbatim: detail) }
            Text(verbatim: state)
        }
        .accessibilityHint(Text((app ?? .docs).menuHint))
    }

    private var nameAndChevron: some View {
        HStack(spacing: SenkoSpace.s4) {
            Text(verbatim: title)
                .senkoType(.headline)
                .foregroundStyle(SenkoColor.ink)
                .truncationMode(.middle)
                #if DEBUG
                .anchorPreference(key: SenkoEditorTitleNameKey.self, value: .bounds) { $0 }
                #endif
            Image(systemName: "chevron.down").senkoIcon(SenkoIconSize.small)
                .foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
        }
    }

    @ViewBuilder private var detailText: some View {
        if let detail {
            Text(verbatim: detail)
                .senkoType(.caption)
                .foregroundStyle(SenkoColor.secondary)
                .truncationMode(.middle)
                #if DEBUG
                .anchorPreference(key: SenkoEditorTitleDetailKey.self, value: .bounds) { $0 }
                #endif
        }
    }

    private var stateText: some View {
        Text(verbatim: state)
            .senkoType(.caption)
            .foregroundStyle(stateIsError ? SenkoColor.error : SenkoColor.secondary)
            #if DEBUG
            .anchorPreference(key: SenkoEditorTitleStateKey.self, value: .bounds) { $0 }
            #endif
    }

    private var row: some View {
        Button(action: action) {
            VStack(spacing: SenkoSpace.s2) {
                Text(verbatim: title)
                    .senkoType(typeSize.isAccessibilitySize ? .title : .headline)
                    .foregroundStyle(SenkoColor.ink)
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    .truncationMode(.middle)
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: SenkoSpace.s2))
                    : AnyLayout(HStackLayout(spacing: SenkoSpace.s6))
                layout {
                    if let app {
                        HStack(spacing: SenkoSpace.s4) {
                            Image(systemName: app.symbol).senkoIcon(SenkoIconSize.small)
                                .foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                            Text(app.name)
                        }
                        .foregroundStyle(SenkoColor.secondary)
                    }
                    Text(verbatim: state)
                        .foregroundStyle(stateIsError ? SenkoColor.error : SenkoColor.secondary)
                        .layoutPriority(1)
                }
                .senkoType(typeSize.isAccessibilitySize ? .footnote : .caption)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: SenkoControl.hitArea)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Ask Senko on an editor's tab row (Docs, Slides, Sheets): the ember Senko mark and "Ask Senko" in ember `body`
/// emphasis on an ember capsule at `opacity.toneFill`, at least 44 tall. `working` turns the mark's ring while Senko
/// works with the panel minimized. `on`, for a pill that also puts the panel away: ember fill and `onEmber` label while the
/// panel is open. The caller adds the identifier, `.disabled` and the selected trait.
struct SenkoAskPill: View {
    var working = false
    var on = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: SenkoSpace.s6) {
                SenkoMark.scaledImage(base: .control, relativeTo: .body, upTo: .display)
                    .askSenkoWorkingRing(working, inset: -5)
                    .accessibilityHidden(true)
                Text("Ask Senko").lineLimit(1)
            }
            .senkoType(.body, emphasis: true)
            .padding(.horizontal, SenkoSpace.s12)
            .frame(minHeight: SenkoControl.Action.height - SenkoSpace.s4)
            .foregroundStyle(on ? SenkoColor.onEmber : SenkoColor.ember)
            .background(SenkoColor.ember.opacity(on ? 1 : SenkoOpacity.toneFill), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .fixedSize()
        .askSenkoWorkingValue(working)
    }
}

/// An editor panel's header (a format sheet or side panel): its tabs (the system segmented picker) beside its actions
/// (`SenkoIconButton`s, `SenkoCloseButton`) when the tabs' labels fit there whole, else the actions on a row of their own
/// above full-width tabs, so a label is never cut ("Formatvorlagen" beside four buttons at phone width).
struct SenkoPanelHeader<Tabs: View, Actions: View>: View {
    @ViewBuilder let tabs: () -> Tabs
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: SenkoSpace.s0) {
                tabs().fixedSize()
                // One gap between the two, not one on each side of the spacer.
                Spacer(minLength: SenkoSpace.s12)
                HStack(spacing: SenkoSpace.s12) { actions() }
            }
            VStack(spacing: SenkoSpace.s10) {
                HStack(spacing: SenkoSpace.s12) {
                    Spacer(minLength: 0)
                    actions()
                }
                tabs()
            }
        }
    }
}

/// An editor's find bar: a search well (18 magnifier in `secondary`, the query in `body`, the match count in
/// `footnote` `secondary` with monospaced digits at its end) taking the room left, previous and next as
/// `SenkoIconButton`s, then `trailing` (the replace toggle, Done); `below` is a second row (replace). The caller owns
/// the field's focus (`focus`) and what Return does (`onSubmit`); identifiers are the caller's.
struct SenkoFindBar<Trailing: View, Below: View>: View {
    @Binding var query: String
    let placeholder: LocalizedStringKey
    let count: String
    var focus: FocusState<Bool>.Binding
    let ids: IDs
    let onSubmit: () -> Void
    let onPrevious: () -> Void
    let onNext: () -> Void
    @ViewBuilder let trailing: () -> Trailing
    @ViewBuilder let below: () -> Below

    /// The accessibility identifiers of the field, the count and the two step buttons.
    struct IDs {
        var field: String
        var count: String
        var previous: String
        var next: String
    }

    /// The least width of the search well (magnifier, query, count) before `trailing` moves to a row of its own: the
    /// query keeps at least the width it had before Style 1.0 (93 at the default size on the Duo's outer display).
    static var wellMinWidth: CGFloat { 160 }

    var body: some View {
        VStack(spacing: SenkoSpace.s8) {
            SenkoFieldAnswersRow(minFieldWidth: Self.wellMinWidth + 2 * SenkoControl.hitArea + 2 * SenkoSpace.s4) {
              HStack(spacing: SenkoSpace.s4) {
                HStack(spacing: SenkoSpace.s8) {
                    Image(systemName: "magnifyingglass").senkoIcon(SenkoIconSize.control)
                        .foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
                    TextField(placeholder, text: $query)
                        .senkoType(.body).foregroundStyle(SenkoColor.ink)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .focused(focus)
                        .onSubmit(onSubmit)
                        .accessibilityIdentifier(ids.field)
                    Text(verbatim: count)
                        .senkoType(.footnote).monospacedDigit()
                        .foregroundStyle(SenkoColor.secondary)
                        .accessibilityIdentifier(ids.count)
                }
                .senkoFindWell(focused: focus.wrappedValue)
                SenkoIconButton("chevron.up", label: "Previous Match", action: onPrevious)
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                    .accessibilityIdentifier(ids.previous)
                SenkoIconButton("chevron.down", label: "Next Match", action: onNext)
                    .keyboardShortcut("g", modifiers: .command)
                    .accessibilityIdentifier(ids.next)
              }
            } answers: {
                trailing()
            }
            below()
        }
    }
}

/// A field and its answers: the answers beside the field while the field keeps `minFieldWidth`, else on a row of their
/// own under it, trailing (a find bar's toggle and Done, a replace row's Replace and All at phone width or a large text
/// size), so the field never narrows to nothing. On their own row the answers stay side by side while they fit, else
/// stack, trailing (Replace over All at the largest sizes). The field stays where it is in the view tree, so it keeps
/// its focus.
struct SenkoFieldAnswersRow<Field: View, Answers: View>: View {
    let minFieldWidth: CGFloat
    @ViewBuilder let field: () -> Field
    @ViewBuilder let answers: () -> Answers
    @State private var width: CGFloat = 0
    @State private var answersWidth: CGFloat = 0

    /// Beside until measured, then while the field keeps its least width.
    private var beside: Bool { width == 0 || width - answersWidth - SenkoSpace.s4 >= minFieldWidth }

    var body: some View {
        VStack(alignment: .trailing, spacing: SenkoSpace.s4) {
            HStack(spacing: SenkoSpace.s4) {
                field().frame(maxWidth: .infinity)
                if beside { measuredAnswers }
            }
            if !beside {
                ViewThatFits(in: .horizontal) {
                    measuredAnswers
                    VStack(alignment: .trailing, spacing: SenkoSpace.s4) { answers() }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private var measuredAnswers: some View {
        HStack(spacing: SenkoSpace.s4) { answers() }
            .fixedSize()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { answersWidth = $0 }
    }
}

extension View {
    /// The find bar's well, for its second row's field too: `surface`, radius 12, 14 side padding, at least 48 tall,
    /// a `line` border 1 (ember 2 while focused).
    func senkoFindWell(focused: Bool = false) -> some View {
        padding(.horizontal, SenkoControl.Field.paddingHorizontal)
            .frame(minHeight: SenkoControl.Field.height)
            .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoControl.Field.radius))
            .overlay(RoundedRectangle(cornerRadius: SenkoControl.Field.radius)
                .strokeBorder(focused ? SenkoColor.ember : SenkoColor.line,
                              lineWidth: focused ? SenkoControl.Field.borderWidthFocused : SenkoControl.Field.borderWidth))
    }
}

/// The tool row as a button style, for a panel's text actions (Photos' layer and adjustment actions, the path
/// controls, Videos' curve points; Android's `ImagesPanelAction` tile): the caller's `Label` leading in `body` emphasis,
/// ink, on `raised`, radius 12, at least 48 tall, wrapping to two lines. A destructive role (Remove point, Delete
/// anchor) draws the label in `error` on the same tile. Pressed dims the tile; disabled dims the row.
struct SenkoToolRowStyle: ButtonStyle {
    /// A label too long for two lines shrinks to 85% before it truncates (a German action name in the narrow panel).
    static let labelMinScale: CGFloat = SenkoFitScale.slight.factor

    func makeBody(configuration: Configuration) -> some View {
        SenkoToolRowStyleBody(configuration: configuration)
    }
}

/// `SenkoToolRowStyle`'s drawing, reading `isEnabled` from where the button sits.
private struct SenkoToolRowStyleBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        configuration.label
            .senkoType(.body, emphasis: true)
            .lineLimit(2).multilineTextAlignment(.leading).minimumScaleFactor(SenkoToolRowStyle.labelMinScale)
            .foregroundStyle(configuration.role == .destructive ? SenkoColor.error : SenkoColor.ink)
            .padding(.horizontal, SenkoSpace.s12).padding(.vertical, SenkoSpace.s6)
            .frame(maxWidth: .infinity, minHeight: SenkoControl.hitArea, alignment: .leading)
            .background(SenkoColor.raised.opacity(configuration.isPressed ? SenkoOpacity.pressed : 1),
                        in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            .contentShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
            .opacity(enabled ? 1 : SenkoOpacity.disabled)
    }
}

extension ButtonStyle where Self == SenkoToolRowStyle {
    /// A panel's text action on the tool row's raised tile (`SenkoToolRowStyle`).
    static var senkoTool: SenkoToolRowStyle { SenkoToolRowStyle() }
}

/// A format sheet's full-width tool row (Android's `SenkoToolRow`): an ember glyph and an ink label leading on `raised`,
/// radius 12, at least 48 tall, the label wrapping to two lines; disabled, glyph and label go `secondary`. The caller
/// adds the identifier and `.disabled`.
struct SenkoToolRow: View {
    let symbol: String
    let title: String
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    init(_ title: String, symbol: String, action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: SenkoSpace.s8) {
                Image(systemName: symbol).senkoIcon(SenkoIconSize.control)
                    .foregroundStyle(enabled ? SenkoColor.ember : SenkoColor.secondary)
                Text(verbatim: title).senkoType(.headline, plain: true)
                    .foregroundStyle(enabled ? SenkoColor.ink : SenkoColor.secondary)
                    .lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, SenkoSpace.s12)
            .frame(maxWidth: .infinity, minHeight: SenkoControl.hitArea)
            .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Keep the verified host above any page-provided name. Only a local file gets the Local app label.
struct SenkoPreviewTitle: View {
    let title: String
    let detail: Text
    let local: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    init(local name: String) {
        title = name
        detail = Text("Local app")
        local = true
    }

    init(host: String, detail: String? = nil) {
        title = host
        self.detail = detail.map { Text(verbatim: $0) } ?? Text("Web preview")
        local = false
    }

    var body: some View {
        VStack(spacing: SenkoSpace.s2) {
            if local {
                SenkoNavigationTitle(title: Text(verbatim: title)).truncationMode(.middle)
            } else {
                SenkoNavigationTitle(title: Text(verbatim: title)).truncationMode(.head).environment(\.layoutDirection, .leftToRight)
            }
            if !typeSize.isAccessibilitySize {
                HStack(spacing: SenkoSpace.s4) {
                    Image(systemName: local ? "square.stack" : "globe")
                        .senkoIcon(SenkoIconSize.small).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                    detail.senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                }
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(detail)
        .accessibilityAddTraits(.isHeader)
    }
}
