#if DEBUG
import SwiftUI

/// Debug-only: every Style 1.0 token and component, live, in the gallery's own appearance and text size.
/// Reached from Settings › Style; never compiled into a store build. Strings are verbatim and not localized.
/// The layout uses tokens only, so the file doubles as a usage example.
struct StyleGalleryView: View {
    // MARK: Lists the test compares with the token file and the component table

    static let colourNames = [
        "paper", "surface", "raised", "ink", "secondary", "ember", "onEmber", "line", "error", "onError", "success",
        "warning", "sage", "lilac", "peach", "sand", "promo", "scrim", "overlay", "onOverlay", "thumb", "shadow",
    ]
    static let typeRoles = ["display", "title", "headline", "body", "footnote", "caption", "micro"]
    /// The component sections in gallery order. The names and the rendered sections both come from this type.
    enum Component: String, CaseIterable {
        case SenkoActionButton
        case SenkoCircleButton
        case SenkoCloseButton
        case SenkoJoinedControl
        case SenkoIconButton
        case SenkoChip
        case SenkoModeControl
        case SenkoSegmented
        case SenkoMenu
        case SenkoSliderRow
        case SenkoField
        case SenkoSearchField
        case SenkoSheetScaffold
        case SenkoAdjustRuler
        case senkoQuickEditBar
        case SenkoDialog
        case SenkoEmptyState
        case SenkoSectionEmpty
        case SenkoSectionHeader
        case SenkoSpinner
        case SenkoProgressBar
        case SenkoBanner
        case SenkoPassingNote
        case SenkoBadge
        case senkoCard
        case SenkoChoiceRow
        case SenkoRowGlyph
        case SenkoMark
        case SenkoEditorTitle
        case SenkoActionTile
        case SenkoToolDock
        case SenkoToolStrip
        case SenkoStageBar
        case SenkoAskPill
        case SenkoPanelHeader
        case SenkoFindBar
        case SenkoToolRow
        case SenkoSettingsRow
        case SideRail
    }
    static let componentNames = Component.allCases.map(\.rawValue)

    /// The Office app shell's states, each drawn by `shellState`.
    enum ShellState: String, CaseIterable, Identifiable {
        case titleBar = "editor-title-bar"
        case titleLine = "editor-title-line"
        case actionTile = "action-tile"
        case toolDock = "tool-dock"
        case shellPhone = "office-shell-phone"
        case shellFolded = "office-shell-folded"
        case shellWide = "office-shell-wide"
        var id: String { rawValue }
    }
    static let shellStateNames = ShellState.allCases.map(\.rawValue)

    /// The Studio app shell's component states, each drawn by `StyleGalleryStudioState` under its identifier, and the shell's
    /// own, each behind a button with its identifier (`StyleGalleryStudioShell`): with tools and an open panel, and with
    /// modes and the stage bar on top.
    enum StudioState: String, CaseIterable, Identifiable {
        case stripFits = "style-strip-fits"
        case stripScrolls = "style-strip-scrolls"
        case stripAction = "style-strip-action"
        case stripColumn = "style-strip-column"
        case stripRail = "style-strip-rail"
        case stageBar = "style-stagebar-bar"
        case statusLine = "style-stagebar-status"
        case panelCommand = "style-panel-command"
        case panelList = "style-panel-list"
        case compactTools = "style-studio-compact-tools"
        case compactModes = "style-studio-compact-modes"
        case foldedTools = "style-studio-folded-tools"
        case foldedModes = "style-studio-folded-modes"
        case wideTools = "style-studio-wide-tools"
        case wideModes = "style-studio-wide-modes"
        var id: String { rawValue }

        /// The form of a shell state; nil for a component's.
        var shellForm: StudioForm? {
            switch self {
            case .compactTools, .compactModes, .foldedTools, .foldedModes: .compact
            case .wideTools, .wideModes: .wide
            default: nil
            }
        }
        var isFolded: Bool { self == .foldedTools || self == .foldedModes }
        var hasModes: Bool { self == .compactModes || self == .foldedModes || self == .wideModes }
    }
    static let studioStateNames = StudioState.allCases.map(\.rawValue)

    /// The token sections in gallery order, after the gallery controls. The names and the rendered sections both come
    /// from this type.
    enum TokenSection: String, CaseIterable {
        case colours, type, space, radius, icons, control, motion
    }
    static let tokenSectionNames = TokenSection.allCases.map(\.rawValue)

    /// The micro-animation patterns that have a helper, in gallery order. The names and the rendered rows both come
    /// from this type.
    enum MicroAnimation: String, CaseIterable {
        case press = "Press"
        case iconToggle = "Icon toggle"
        case checkDraws = "Check mark draws"
        case confirmInPlace = "Confirm in place"
        case glyphReplace = "Glyph replace"
        case countRolls = "Count rolls"
        case disclosureOpens = "Disclosure opens"
        case rowLeaves = "Row leaves"
        case staggeredEntrance = "Staggered entrance"
        case settle = "Settle"
    }
    static let microAnimationNames = MicroAnimation.allCases.map(\.rawValue)

    /// The control metrics, keyed by their path under `control` in the token file (the iOS side of a platform value).
    static let controlMetrics: [(name: String, value: CGFloat)] = [
        ("action.height", SenkoControl.Action.height), ("action.compactHeight", SenkoControl.Action.compactHeight),
        ("action.paddingHorizontal", SenkoControl.Action.paddingHorizontal), ("action.border", SenkoControl.Action.border),
        ("circle.diameter", SenkoControl.Circle.diameter), ("circle.glyph", SenkoControl.Circle.glyph),
        ("hitArea", SenkoControl.hitArea),
        ("field.height", SenkoControl.Field.height), ("field.radius", SenkoControl.Field.radius),
        ("field.paddingHorizontal", SenkoControl.Field.paddingHorizontal),
        ("field.borderWidth", SenkoControl.Field.borderWidth),
        ("field.borderWidthFocused", SenkoControl.Field.borderWidthFocused),
        ("field.labelGap", SenkoControl.Field.labelGap),
        ("modeControl.height", SenkoControl.ModeControl.height), ("modeControl.radius", SenkoControl.ModeControl.radius),
        ("modeControl.pillRadius", SenkoControl.ModeControl.pillRadius),
        ("slider.touchHeight", SenkoControl.Slider.touchHeight), ("slider.drawnTrack", SenkoControl.Slider.drawnTrack),
        ("spinner.regular", SenkoControl.Spinner.regular), ("spinner.small", SenkoControl.Spinner.small),
        ("spinner.stroke", SenkoControl.Spinner.stroke), ("progressBar.height", SenkoControl.progressBarHeight),
        ("settingsRow.height", SenkoControl.settingsRowHeight),
    ]
    static let controlNames = controlMetrics.map(\.name)

    /// The motion tokens as the gallery writes them, keyed by their name in the token file.
    static let motionRows: [(name: String, value: String)] = [
        ("quick", "\(Int(SenkoMotion.quick * 1000)) ms · taps, toggles"),
        ("standard", "\(Int(SenkoMotion.standard * 1000)) ms · selection, show and hide"),
        ("emphasized", "\(Int(SenkoMotion.emphasized * 1000)) ms · layout changes"),
        ("entrance", "\(Int(SenkoMotion.entrance * 1000)) ms · entrances"),
        ("ease", "cubic-bezier(\(SenkoMotion.easeCurve.x1.formatted()), \(SenkoMotion.easeCurve.y1.formatted()), "
            + "\(SenkoMotion.easeCurve.x2.formatted()), \(SenkoMotion.easeCurve.y2.formatted()))"),
        ("settle", "spring · response \(SenkoMotion.settleResponse.formatted()), damping \(SenkoMotion.settleDamping.formatted())"),
        ("toast", "short \(Int(SenkoMotion.toastShort * 1000)) ms · long \(Int(SenkoMotion.toastLong * 1000)) ms"),
        ("press.scale", "\(SenkoMotion.pressScale.formatted()) · a pressed control"),
        ("swap.scale", "\(SenkoMotion.swapScale.formatted()) · the size an arriving glyph starts from"),
        ("rise", "\(SenkoMotion.rise.formatted()) · how far an arriving element travels"),
        ("stagger", "\(Int((SenkoMotion.staggerStep * 1000).rounded())) ms apart · items after the \(SenkoMotion.staggerMax)th arrive with it"),
        ("drag.resistance", "\(SenkoMotion.dragResistance.formatted()) · finger travel applied past an end stop"),
        ("loop", "cycle \(Int(SenkoMotion.loopCycle * 1000)) ms · pulse \(Int(SenkoMotion.loopPulse * 1000)) ms each way · "
            + "pass \(Int(SenkoMotion.loopPass * 1000)) ms"),
    ]
    static let motionNames = motionRows.map(\.name)

    static let swatches: [String: Color] = [
        "paper": SenkoColor.paper, "surface": SenkoColor.surface, "raised": SenkoColor.raised, "ink": SenkoColor.ink,
        "secondary": SenkoColor.secondary, "ember": SenkoColor.ember, "onEmber": SenkoColor.onEmber,
        "line": SenkoColor.line, "error": SenkoColor.error, "onError": SenkoColor.onError,
        "success": SenkoColor.success, "warning": SenkoColor.warning, "sage": SenkoColor.sage,
        "lilac": SenkoColor.lilac, "peach": SenkoColor.peach, "sand": SenkoColor.sand, "promo": SenkoColor.promo,
        "scrim": SenkoColor.scrim, "overlay": SenkoColor.overlay, "onOverlay": SenkoColor.onOverlay,
        "thumb": SenkoColor.thumb, "shadow": SenkoColor.shadow,
    ]
    static let roles: [String: SenkoType] = [
        "display": .display, "title": .title, "headline": .headline, "body": .body, "footnote": .footnote,
        "caption": .caption, "micro": .micro,
    ]
    static let spaceSteps: [(name: String, value: CGFloat)] = [("0", SenkoSpace.s0), ("2", SenkoSpace.s2),
        ("4", SenkoSpace.s4), ("6", SenkoSpace.s6), ("8", SenkoSpace.s8), ("10", SenkoSpace.s10),
        ("12", SenkoSpace.s12), ("14", SenkoSpace.s14), ("16", SenkoSpace.s16), ("18", SenkoSpace.s18),
        ("20", SenkoSpace.s20), ("24", SenkoSpace.s24), ("32", SenkoSpace.s32)]
    /// Numeric radii; `capsule` and `circle` are shapes and are drawn after them.
    static let radii: [(name: String, value: CGFloat)] = [("none", SenkoRadius.none), ("xs", SenkoRadius.xs),
        ("sm", SenkoRadius.sm), ("md", SenkoRadius.md), ("lg", SenkoRadius.lg), ("xl", SenkoRadius.xl),
        ("sheet", SenkoRadius.sheet)]
    static let borders: [(name: String, value: CGFloat)] = [("hairline", SenkoBorder.hairline),
        ("regular", SenkoBorder.regular), ("strong", SenkoBorder.strong)]
    static let iconSizes: [(name: String, value: CGFloat)] = [("small", SenkoIconSize.small),
        ("inline", SenkoIconSize.inline), ("control", SenkoIconSize.control), ("rail", SenkoIconSize.rail),
        ("large", SenkoIconSize.large), ("display", SenkoIconSize.display), ("hero", SenkoIconSize.hero)]
    static let spaceNames = spaceSteps.map(\.name)
    static let radiusNames = radii.map(\.name) + ["capsule", "circle"]
    static let borderNames = borders.map(\.name)
    static let iconNames = iconSizes.map(\.name)

    private enum Appearance: String, CaseIterable, Identifiable {
        case system = "System", light = "Light", dark = "Dark"
        var id: String { rawValue }
        var scheme: ColorScheme? { self == .system ? nil : (self == .light ? .light : .dark) }
    }

    private static let sizes = Array(DynamicTypeSize.allCases)

    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.dynamicTypeSize) private var systemSize
    @State private var appearance = Appearance.system
    @State private var sizeIndex: Double?
    @State private var sideRail = WindowMetrics.hasSideRail()

    // Component demo state
    @State private var mode = 0
    @State private var chipOn = true
    @State private var iconOn = true
    @State private var segment = 0
    @State private var slider = 0.4
    @State private var sliderText = "0.40"
    @FocusState private var sliderTextFocused: Bool
    @State private var ruler = -24.0
    @State private var text = "Hello"
    @State private var search = ""
    @State private var choice = 1
    @State private var showScaffold = false
    @State private var showFittedScaffold = false
    @State private var fittedName = ""
    @State private var shownShell: ShellState?
    @State private var shownStudio: StudioState?
    @State private var scaffoldReveal: String?
    @State private var showQuickEdit = false
    @State private var showDialog = false
    @State private var motionAtEnd = false
    @State private var loadingTaps = 0
    @State private var panelTab = 0
    @State private var findQuery = "warm"
    @FocusState private var findFocused: Bool
    @State private var inPlaceNote: String?
    @State private var inPlaceNotes = 0
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var reduceMotionPreview: Bool?

    private var reduceMotion: Bool { reduceMotionPreview ?? systemReduceMotion }
    private var scheme: ColorScheme { appearance.scheme ?? systemScheme }
    private var size: DynamicTypeSize { Self.sizes[Int(sizeIndex ?? Double(Self.sizes.firstIndex(of: systemSize) ?? 3))] }

    private static func sizeName(_ size: DynamicTypeSize) -> String {
        switch size {
        case .xSmall: "XS"
        case .small: "S"
        case .medium: "M"
        case .large: "L"
        case .xLarge: "XL"
        case .xxLarge: "XXL"
        case .xxxLarge: "XXXL"
        case .accessibility1: "AX1"
        case .accessibility2: "AX2"
        case .accessibility3: "AX3"
        case .accessibility4: "AX4"
        default: "AX5"
        }
    }

    /// A row that stacks when the text size leaves no room for it side by side.
    private func wrapping<Body: View>(spacing: CGFloat = SenkoSpace.s12, @ViewBuilder _ body: () -> Body) -> some View {
        let content = body()
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: spacing) { content }
            VStack(alignment: .leading, spacing: spacing) { content }
        }
    }

    /// How much the gallery's own text size enlarges text (the environment's scaled metrics would read the system size,
    /// not the gallery's override).
    private var textScale: CGFloat {
        switch size {
        case .xSmall: 0.82
        case .small: 0.88
        case .medium: 0.94
        case .large: 1
        case .xLarge: 1.12
        case .xxLarge: 1.23
        case .xxxLarge: 1.35
        case .accessibility1: 1.64
        case .accessibility2: 1.95
        case .accessibility3: 2.35
        case .accessibility4: 2.76
        default: 3.12
        }
    }
    private var labelWidth: CGFloat { (SenkoControl.hitArea + SenkoSpace.s32) * textScale }
    private var cellWidth: CGFloat { (SenkoControl.hitArea + SenkoSpace.s32) * textScale }

    /// A caption beside its sample, or above it when the text size leaves no room beside.
    private func labelled<Sample: View>(_ text: String, @ViewBuilder _ sample: () -> Sample) -> some View {
        let sample = sample()
        let caption = Text(verbatim: text).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: SenkoSpace.s12) {
                caption.frame(minWidth: labelWidth, alignment: .leading).fixedSize(horizontal: true, vertical: false)
                sample
            }
            VStack(alignment: .leading, spacing: SenkoSpace.s4) { caption; sample }
        }
    }

    private func key(_ text: String) -> LocalizedStringKey { LocalizedStringKey(text) }

    var body: some View {
        // The paper goes inside the overrides, so it follows the gallery's appearance too.
        content
            .background(SenkoColor.paper.ignoresSafeArea())
            .environment(\.colorScheme, scheme)
            .environment(\.dynamicTypeSize, size)
            .environment(\.senkoReduceMotionPreview, reduceMotionPreview)
            .senkoNavigationTitle(Text(verbatim: "Style"))
            .toolbar { if !sideRail { ToolbarItem(placement: .topBarTrailing) { appearanceMenu } } }
            // One rail item down: the ✕ of the Settings sheet keeps the first slot.
            .sideRailActions(sideRail, topInset: SenkoControl.hitArea + SenkoSpace.s12) { appearanceMenu.sideRailCircle() }
            .tracksSideRail($sideRail)
            .accessibilityIdentifier("style-gallery")
    }

    private var appearanceMenu: some View {
        Menu {
            Picker(selection: $appearance) {
                ForEach(Appearance.allCases) { Text(verbatim: $0.rawValue).tag($0) }
            } label: { Text(verbatim: "Appearance") }
        } label: {
            Image(systemName: "circle.lefthalf.filled").accessibilityLabel(Text(verbatim: "Appearance"))
        }
        .accessibilityIdentifier("style-appearance")
    }

    // MARK: Layout helpers

    private func section<Body: View>(_ name: String, _ title: String, caption: String? = nil,
                                     @ViewBuilder _ body: () -> Body) -> some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s12) {
            Text(verbatim: title).senkoType(.title).foregroundStyle(SenkoColor.ink).accessibilityAddTraits(.isHeader)
            if let caption {
                Text(verbatim: caption).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
            }
            body()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("style-section-\(name)")
    }

    private func state<Body: View>(_ name: String, @ViewBuilder _ body: () -> Body) -> some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s6) {
            Text(verbatim: name).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
            body()
        }
    }

    private func shellState(_ shell: ShellState) -> some View {
        state(shell.rawValue) {
            switch shell {
            case .titleBar:
                SenkoEditorTitle(title: "Trip budget", state: "Saved", form: .bar) {}
                SenkoEditorTitle(title: "A trip budget with a very long name for every city", state: "Not saved",
                                 stateIsError: true, form: .bar) {}
                SenkoEditorTitle(title: "Notes", detail: "main", state: "Saved", form: .bar) {}
            case .titleLine:
                SenkoEditorTitle(title: "Trip budget", state: "Saved", form: .line) {}
                SenkoEditorTitle(title: "A trip budget with a very long name for every city", state: "Not saved",
                                 stateIsError: true, form: .line) {}
                SenkoEditorTitle(title: "Notes", detail: "main", state: "Saved", form: .line) {}
            case .actionTile:
                HStack(spacing: SenkoSpace.s8) {
                    SenkoActionTile("Share", symbol: "square.and.arrow.up") {}
                    SenkoActionTile("Export", symbol: "arrow.down.doc") {}
                    SenkoActionTile("Print", symbol: "printer") {}
                    SenkoActionTile("Copy", symbol: "plus.square.on.square") {}
                }
            case .toolDock:
                SenkoToolDock(items: [
                    .init(title: "Format", symbol: "textformat", id: "style-dock-format", selected: true) {},
                    .init(title: "Cells", symbol: "tablecells", id: "style-dock-cells") {},
                    .init(title: "Data", symbol: "line.3.horizontal.decrease", id: "style-dock-data", enabled: false) {},
                    .init(title: "Insert", symbol: "plus", id: "style-dock-insert") {},
                    .init(title: "Function", symbol: "function", id: "style-dock-function", isAction: true,
                          menu: [ShellMenuRow(id: "style-dock-sum", title: "Sum", symbol: "sum") {}]) {},
                ])
            case .shellPhone, .shellFolded, .shellWide:
                Button { shownShell = shell } label: { label("Open", "rectangle.expand.vertical") }
                    .buttonStyle(.senko(.secondary))
                    .accessibilityIdentifier("style-" + shell.rawValue)
            }
        }
    }

    private func studioState(_ studio: StudioState) -> some View {
        state(studio.rawValue) {
            if studio.shellForm == nil {
                StyleGalleryStudioState(state: studio)
            } else {
                Button { shownStudio = studio } label: { label("Open", "rectangle.expand.vertical") }
                    .buttonStyle(.senko(.secondary))
                    .accessibilityIdentifier(studio.rawValue)
            }
        }
    }

    private func label(_ title: String, _ symbol: String) -> some View {
        Label { Text(verbatim: title) } icon: { Image(systemName: symbol) }
    }

    /// Three full-size actions for the wide-actions empty state.
    @ViewBuilder private var emptyStateActions: some View {
        Button {} label: { label("New project", "plus") }.buttonStyle(.senko(.primary))
        Button {} label: { label("Clone from URL", "arrow.down.circle") }.buttonStyle(.senko(.secondary))
        Button {} label: { label("Open folder", "folder") }.buttonStyle(.senko(.secondary))
    }

    private func hexText(_ name: String) -> String {
        guard let pair = SenkoColor.hex[name] else { return "" }
        let value = scheme == .dark ? pair.dark : pair.light
        var text = "#" + String(format: "%06X", value)
        if let alpha = SenkoColor.alpha[name] {
            text += " · " + String(format: "%.0f%%", Double(scheme == .dark ? alpha.dark : alpha.light) * 100)
        }
        return text
    }

    // MARK: Content

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SenkoSpace.s32) {
                controls
                ForEach(TokenSection.allCases, id: \.rawValue) { tokenSection($0) }
                ForEach(Component.allCases, id: \.rawValue) { componentSection($0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(SenkoSpace.s20)
        }
        .fullScreenCover(item: $shownShell) { shell in
            StyleGalleryShell(state: shell) { shownShell = nil }
                .environment(\.colorScheme, scheme)
                .environment(\.dynamicTypeSize, size)
        }
        .fullScreenCover(item: $shownStudio) { studio in
            StyleGalleryStudioShell(state: studio) { shownStudio = nil }
                .environment(\.colorScheme, scheme)
                .environment(\.dynamicTypeSize, size)
        }
        .sheet(isPresented: $showScaffold) {
            SenkoSheetScaffold(title: key("Sheet"), close: { showScaffold = false }, reveal: scaffoldReveal) {
                Text(verbatim: "The body sits on paper; one full-width action is pinned below.")
                    .senkoType(.body).foregroundStyle(SenkoColor.ink)
                // reveal: the body scrolls the last line to the top.
                Button { scaffoldReveal = "gallery.scaffold.end" } label: { label("Reveal the last line", "arrow.down.to.line") }
                    .buttonStyle(.senko(.secondary, size: .compact))
                ForEach(1..<16, id: \.self) { line in
                    Text(verbatim: "Line \(line)").senkoType(.body).foregroundStyle(SenkoColor.secondary)
                }
                Text(verbatim: "The last line").senkoType(.body).foregroundStyle(SenkoColor.ink).id("gallery.scaffold.end")
            } footer: {
                Button { showScaffold = false } label: { label("Done", "checkmark") }.buttonStyle(.senko(.primary))
            }
        }
        .sheet(isPresented: $showFittedScaffold) {
            SenkoSheetScaffold(title: key("Short sheet"), close: { showFittedScaffold = false },
                               fitsContent: true, footerFollowsKeyboard: false) {
                SenkoField(key("Name")) { TextField("", text: $fittedName).senkoType(.body).submitLabel(.done) }
                Text(verbatim: "The sheet is as tall as this body and its action. The keyboard covers the action and lifts nothing.")
                    .senkoType(.body).foregroundStyle(SenkoColor.secondary)
            } footer: {
                Button { showFittedScaffold = false } label: { label("Done", "checkmark") }.buttonStyle(.senko(.primary))
            }
        }
        .sheet(isPresented: $showQuickEdit) {
            NavigationStack {
                SenkoField(key("Name")) { TextField(text: $text) { Text(verbatim: "Name") } }
                    .padding(SenkoSpace.s20).frame(maxHeight: .infinity, alignment: .top)
                    .background(SenkoColor.paper)
                    .navigationBarTitleDisplayMode(.inline)
                    .senkoQuickEditBar(onCancel: { showQuickEdit = false }, onConfirm: { showQuickEdit = false })
            }
            .tint(SenkoColor.ember).presentationDetents([.medium])
        }
        .alert(Text(verbatim: "Delete this?"), isPresented: $showDialog) {
            Button(role: .cancel) {} label: { Text(verbatim: "Cancel") }
            Button(role: .destructive) {} label: { Text(verbatim: "Delete") }
        } message: { Text(verbatim: "This cannot be undone.") }
    }

    private var controls: some View {
        section("controls", "Gallery", caption: "Appearance, text size and Reduce Motion change only this screen.") {
            SenkoSliderRow(key("Text size"), value: Binding(get: { Double(Self.sizes.firstIndex(of: size) ?? 3) },
                                                            set: { sizeIndex = $0 }),
                           in: 0...Double(Self.sizes.count - 1), step: 1,
                           format: { Self.sizeName(Self.sizes[Int($0)]) })
            Toggle(isOn: Binding(get: { reduceMotion }, set: { reduceMotionPreview = $0 })) {
                VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                    Text(verbatim: "Reduce Motion").senkoType(.body).foregroundStyle(SenkoColor.ink)
                    Text(verbatim: "Previews the Motion section with it on or off.").senkoType(.caption)
                        .foregroundStyle(SenkoColor.secondary)
                }
            }
            .tint(SenkoColor.ember)
            .accessibilityIdentifier("style-reduce-motion")
        }
    }

    private var colours: some View {
        section("colours", "Colours", caption: "Hex shown for the \(scheme == .dark ? "dark" : "light") appearance.") {
            VStack(spacing: SenkoSpace.s8) {
                ForEach(Self.colourNames, id: \.self) { name in
                    HStack(spacing: SenkoSpace.s12) {
                        ZStack {
                            Rectangle().fill(SenkoColor.paper)
                            Rectangle().fill(Self.swatches[name]!)
                        }
                        .frame(width: SenkoControl.hitArea, height: SenkoControl.Circle.diameter)
                        .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.sm))
                        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.sm)
                            .strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
                        VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                            Text(verbatim: name).senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                            Text(verbatim: hexText(name)).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                        }
                        Spacer(minLength: SenkoSpace.s0)
                    }
                }
            }
        }
    }

    private var typeScale: some View {
        section("type", "Type", caption: "Manrope; each role scales with the text size above.") {
            VStack(alignment: .leading, spacing: SenkoSpace.s12) {
                ForEach(Self.typeRoles, id: \.self) { name in
                    let r = Self.roles[name]!
                    VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                        Text(verbatim: "\(name) · \(Int(r.size)) · \(r.weight)").senkoType(.caption)
                            .foregroundStyle(SenkoColor.secondary)
                        Text(verbatim: "Senko keeps your work warm").senkoType(r).foregroundStyle(SenkoColor.ink)
                        if r.hasEmphasis {
                            Text(verbatim: "Senko keeps your work warm (emphasis)").senkoType(r, emphasis: true)
                                .foregroundStyle(SenkoColor.ink)
                        }
                        if r.hasPlain {
                            Text(verbatim: "Senko keeps your work warm (plain)").senkoType(r, plain: true)
                                .foregroundStyle(SenkoColor.ink)
                            let plain = r.uiFont(plain: true)
                            Text(verbatim: "UIKit uiFont(plain: true): \(plain.fontName) \(Int(plain.pointSize.rounded()))")
                                .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                        }
                        Text(verbatim: "src/main.swift · 4f2a9c1 (senkoMono)").senkoMono(r).foregroundStyle(SenkoColor.ink)
                    }
                }
            }
        }
    }

    private var spaceSection: some View {
        return section("space", "Space") {
            VStack(alignment: .leading, spacing: SenkoSpace.s6) {
                ForEach(Self.spaceSteps, id: \.name) { step in
                    labelled("space.\(step.name)") {
                        Rectangle().fill(SenkoColor.ember).frame(width: max(step.value, SenkoBorder.hairline), height: SenkoSpace.s12)
                    }
                }
            }
        }
    }

    private var radiusSection: some View {
        let swatchSide = SenkoControl.hitArea + SenkoSpace.s16
        return section("radius", "Radius and border") {
            VStack(alignment: .leading, spacing: SenkoSpace.s16) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: max(swatchSide + SenkoSpace.s16, cellWidth)), spacing: SenkoSpace.s12)],
                          alignment: .leading, spacing: SenkoSpace.s12) {
                    ForEach(Self.radii, id: \.name) { item in
                        VStack(spacing: SenkoSpace.s4) {
                            RoundedRectangle(cornerRadius: item.value).fill(SenkoColor.surface)
                                .overlay(RoundedRectangle(cornerRadius: item.value)
                                    .strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
                                .frame(width: swatchSide, height: swatchSide)
                            Text(verbatim: "\(item.name) \(Int(item.value))").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                        }
                    }
                    VStack(spacing: SenkoSpace.s4) {
                        Capsule().fill(SenkoColor.surface).overlay(Capsule().strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
                            .frame(width: swatchSide, height: SenkoControl.hitArea)
                        Text(verbatim: "capsule").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                    }
                    VStack(spacing: SenkoSpace.s4) {
                        Circle().fill(SenkoColor.surface).overlay(Circle().strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
                            .frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea)
                        Text(verbatim: "circle").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: SenkoSpace.s8) {
                    ForEach(Self.borders, id: \.name) { item in
                        labelled("\(item.name) \(item.value.formatted())") {
                            Rectangle().fill(SenkoColor.ink).frame(height: item.value)
                        }
                    }
                }
            }
        }
    }

    private var iconSizes: some View {
        return section("icons", "Icon sizes") {
            VStack(alignment: .leading, spacing: SenkoSpace.s8) {
                ForEach(Self.iconSizes, id: \.name) { item in
                    labelled("\(item.name) \(Int(item.value))") {
                        Image(systemName: "star").senkoIcon(item.value).foregroundStyle(SenkoColor.ink)
                    }
                }
            }
        }
    }

    @ViewBuilder private func tokenSection(_ section: TokenSection) -> some View {
        switch section {
        case .colours: colours
        case .type: typeScale
        case .space: spaceSection
        case .radius: radiusSection
        case .icons: iconSizes
        case .control: controlSection
        case .motion: motionSection
        }
    }

    private var controlSection: some View {
        section("control", "Control", caption: "Control metrics (SenkoControl); each bar is drawn at its value.") {
            VStack(alignment: .leading, spacing: SenkoSpace.s6) {
                ForEach(Self.controlMetrics, id: \.name) { item in
                    labelled("\(item.name) \(item.value.formatted())") {
                        Rectangle().fill(SenkoColor.ember).frame(width: item.value, height: SenkoSpace.s12)
                    }
                }
            }
        }
    }

    private var motionSection: some View {
        let track = SenkoControl.hitArea * 4
        return section("motion", "Motion", caption: "Durations and curves (SenkoMotion). Reduce Motion lands the dots at once.") {
            VStack(alignment: .leading, spacing: SenkoSpace.s12) {
                ForEach(Self.motionRows, id: \.name) { row in
                    VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                        Text(verbatim: row.name).senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                        Text(verbatim: row.value).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                    }
                }
                ForEach(["emphasized", "settle"], id: \.self) { name in
                    labelled(name) {
                        ZStack(alignment: motionAtEnd ? .trailing : .leading) {
                            Capsule().fill(SenkoColor.raised).frame(width: track, height: SenkoControl.Slider.drawnTrack)
                            Circle().fill(SenkoColor.ember).frame(width: SenkoIconSize.control, height: SenkoIconSize.control)
                        }
                        .frame(width: track, alignment: .leading)
                        .animation(reduceMotion ? nil : (name == "settle" ? SenkoMotion.settle : .senko(.emphasized)),
                                   value: motionAtEnd)
                    }
                }
                Button { motionAtEnd.toggle() } label: { label("Play", "play") }
                    .buttonStyle(.senko(.secondary, size: .compact))
                    .accessibilityIdentifier("style-motion-play")
                Text(verbatim: "Micro animations").senkoType(.headline).foregroundStyle(SenkoColor.ink)
                    .accessibilityAddTraits(.isHeader).padding(.top, SenkoSpace.s12)
                ForEach(MicroAnimation.allCases, id: \.rawValue) { pattern in
                    VStack(alignment: .leading, spacing: SenkoSpace.s6) {
                        Text(verbatim: pattern.rawValue).senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                        microAnimation(pattern)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, SenkoSpace.s8)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("style-micro-\(pattern)")
                }
            }
        }
    }

    @ViewBuilder private func microAnimation(_ pattern: MicroAnimation) -> some View {
        switch pattern {
        case .press: PressSample()
        case .iconToggle: GlyphSwapSample(style: .toggle, off: ("Star", "star"), on: ("Starred", "star.fill"))
        case .checkDraws: DrawnCheckSample()
        case .confirmInPlace: ConfirmSample()
        case .glyphReplace: GlyphSwapSample(style: .replace, off: ("Send", "arrow.up"), on: ("Stop", "stop.fill"))
        case .countRolls: RollingCountSample()
        case .disclosureOpens: RevealSample()
        case .rowLeaves: RowMotionSample()
        case .staggeredEntrance: EntranceSample()
        case .settle: SettleSample()
        }
    }

    // MARK: Components

    @ViewBuilder private func componentSection(_ component: Component) -> some View {
        switch component {
        case .SenkoActionButton:
            section("SenkoActionButton", "SenkoActionButton") {
                VStack(alignment: .leading, spacing: SenkoSpace.s12) {
                    state("primary, regular") { Button {} label: { label("Continue", "arrow.forward") }.buttonStyle(.senko(.primary)) }
                    state("secondary, regular") { Button {} label: { label("Share", "square.and.arrow.up") }.buttonStyle(.senko(.secondary)) }
                    state("destructive, regular") { Button {} label: { label("Delete", "trash") }.buttonStyle(.senko(.destructive)) }
                    state("primary, compact") { Button {} label: { label("Save", "checkmark") }.buttonStyle(.senko(.primary, size: .compact)) }
                    state("secondary, compact") { Button {} label: { label("Edit", "pencil") }.buttonStyle(.senko(.secondary, size: .compact)) }
                    state("secondary, compact, ember label, tone filled (open)") {
                        Button {} label: { label("Looks", "camera.filters") }
                            .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false, emberLabel: true, toneFilled: true))
                    }
                    state("secondary, compact, ember body label") {
                        Button {} label: { label("Media", "plus") }
                            .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false, emberLabel: true, bodyLabel: true))
                    }
                    state("secondary, in card (a fixed-height rich card's action, the card's own role)") {
                        Button {} label: { label("Open in Code", "arrow.up.forward.square") }
                            .buttonStyle(.senko(.secondary, size: .inCard)).senkoType(.body, emphasis: true)
                    }
                    state("primary, forward") {
                        Button {} label: { label("Keep going", "arrow.forward") }.buttonStyle(.senko(.primary, arrangement: .forward))
                    }
                    state("secondary, compact, forward") {
                        Button {} label: { label("Next", "chevron.forward") }
                            .buttonStyle(.senko(.secondary, size: .compact, arrangement: .forward))
                    }
                    state("secondary, compact, forward, own width") {
                        Button {} label: { label("View all", "chevron.forward") }
                            .buttonStyle(.senko(.secondary, size: .compact, arrangement: .forward, fullWidth: false))
                    }
                    state("wrapped label: padded above and below") {
                        Button {} label: { label("Find the plan that suits the way you work", "arrow.forward") }
                            .buttonStyle(.senko(.primary, arrangement: .forward))
                            .frame(maxWidth: SenkoControl.hitArea * 4)
                    }
                    state("disabled") {
                        VStack(alignment: .leading, spacing: SenkoSpace.s8) {
                            Button {} label: { label("Continue", "arrow.forward") }.buttonStyle(.senko(.primary)).disabled(true)
                            Button {} label: { label("Share", "square.and.arrow.up") }.buttonStyle(.senko(.secondary)).disabled(true)
                            Button {} label: { label("Delete", "trash") }.buttonStyle(.senko(.destructive)).disabled(true)
                        }
                    }
                    state("confirms in place (tap)") { ConfirmSample(showsIconButton: false) }
                    state("loading") {
                        VStack(alignment: .leading, spacing: SenkoSpace.s8) {
                            Button { loadingTaps += 1 } label: { label("Saving", "checkmark") }
                                .buttonStyle(.senko(.primary)).senkoLoading(true)
                            Button { loadingTaps += 1 } label: { label("Sharing", "square.and.arrow.up") }
                                .buttonStyle(.senko(.secondary)).senkoLoading(true)
                            Button { loadingTaps += 1 } label: { label("Deleting", "trash") }
                                .buttonStyle(.senko(.destructive)).senkoLoading(true)
                            // A tap on a loading button must not reach its action; this count stays 0.
                            Text(verbatim: "Taps that reached a loading button: \(loadingTaps)").senkoType(.caption)
                                .foregroundStyle(SenkoColor.secondary).accessibilityIdentifier("style-loading-taps")
                        }
                    }
                }
            }
        case .SenkoCircleButton:
            section("SenkoCircleButton", "SenkoCircleButton") {
                wrapping {
                    SenkoCircleButton("plus", label: key("Add")) {}
                    SenkoCircleButton("square.and.arrow.up", label: key("Share")) {}
                    SenkoCircleButton("trash", label: key("Delete")) {}.disabled(true)
                }
                state("navigation picker") {
                    Button {} label: {
                        VStack(spacing: SenkoSpace.s2) {
                            HStack(spacing: SenkoSpace.s4) {
                                Text(verbatim: "Studio launch").senkoType(.headline)
                                Image(systemName: "chevron.down").senkoIcon(SenkoIconSize.small)
                            }
                            Text(verbatim: "Senko").senkoType(.caption)
                        }.modifier(SenkoNavigationPicker())
                    }.buttonStyle(.plain)
                }
                state("saved app controls") {
                    HStack {
                        SenkoOverlayCircle(symbol: "xmark", label: "Close", action: {})
                        SenkoOverlayCircle(symbol: "ellipsis", label: "More", menu: UIMenu(children: []))
                    }
                }
                state("filled, filled disabled, progress") {
                    wrapping {
                        SenkoCircleButton("play.fill", spoken: Text(verbatim: "Play"), filled: true) {}
                        SenkoCircleButton("play.fill", spoken: Text(verbatim: "Play"), filled: true) {}.disabled(true)
                        SenkoCircleButton("stop.fill", spoken: Text(verbatim: "Stop"), filled: true, progress: 0.4) {}
                    }
                }
            }
        case .SenkoCloseButton:
            section("SenkoCloseButton", "SenkoCloseButton") { SenkoCloseButton {} }
        case .SenkoJoinedControl:
            section("SenkoJoinedControl", "SenkoJoinedControl",
                    caption: "Close joined with a second action, one circle tall.") {
                wrapping {
                    state("own surface") {
                        SenkoJoinedControl("macwindow.on.rectangle", label: key("Open in new window"), action: {}) {
                            Button {} label: { SenkoCircleLabel(symbol: "xmark") }.accessibilityLabel(key("Close"))
                        }
                    }
                    state("a Done that joins as Close") {
                        SenkoJoinedControl("macwindow.on.rectangle", label: key("Open in new window"), action: {}) {
                            Button {} label: { SenkoJoinedClose { Image(systemName: "checkmark") } }
                                .accessibilityLabel(key("Done"))
                        }
                    }
                }
            }
        case .SenkoIconButton:
            section("SenkoIconButton", "SenkoIconButton") {
                wrapping {
                    state("normal") { SenkoIconButton("bold", label: key("Bold")) {} }
                    state("selected") { SenkoIconButton("italic", label: key("Italic"), isSelected: true) {} }
                    state("disabled") { SenkoIconButton("underline", label: key("Underline")) {}.disabled(true) }
                    state("ember tone") { SenkoIconButton("arrow.uturn.backward", label: key("Undo"), tone: .ember) {} }
                    state("ember, disabled") { SenkoIconButton("arrow.uturn.forward", label: key("Redo"), tone: .ember) {}.disabled(true) }
                    state("muted tone") { SenkoIconButton("xmark", label: key("Dismiss"), tone: .muted) {} }
                    state("error tone") { SenkoIconButton("trash", label: key("Delete"), tone: .error) {} }
                    state("glyph") {
                        SenkoIconButton(label: Text(key("3 open tabs"))) {} glyph: {
                            Text(verbatim: "3").senkoType(.micro).monospacedDigit()
                                .frame(width: SenkoIconSize.control, height: SenkoIconSize.control)
                                .overlay(RoundedRectangle(cornerRadius: SenkoRadius.xs).stroke(lineWidth: SenkoBorder.strong))
                        }
                    }
                }
                state("confirms in place (tap)") { ConfirmSample(showsActionButton: false) }
                state("fill slot") {
                    HStack(spacing: 0) {
                        SenkoIconButton("chevron.backward", label: key("Back"), fillSlot: true) {}
                        SenkoIconButton("chevron.forward", label: key("Forward"), fillSlot: true) {}
                    }
                }
            }
        case .SenkoChip:
            section("SenkoChip", "SenkoChip") {
                wrapping(spacing: SenkoSpace.s8) {
                    SenkoChip(key("Selected"), systemImage: "checkmark", isSelected: true) {}
                    SenkoChip(key("Normal"), systemImage: "tag", isSelected: false) {}
                    SenkoChip(key("Disabled"), systemImage: "tag", isSelected: false) {}.disabled(true)
                }
                state("compact shortcuts beside a circular action") {
                    HStack(spacing: SenkoSpace.s6) {
                        SenkoChip(key("Add an event"), systemImage: "calendar", isSelected: false) {}.compactIcon()
                        SenkoCircleButton("plus", label: key("Explore tasks"), ember: true) {}
                    }
                }
                state("wrapped compact shortcut") {
                    SenkoChip(key("Organize the files from last week"), systemImage: "folder", isSelected: false) {}
                        .compactIcon().frame(maxWidth: SenkoControl.hitArea * 4)
                }
                state("status form (and icon alone)") {
                    HStack(spacing: SenkoSpace.s8) {
                        SenkoChip(status: Text(verbatim: "Python · Build Mac"), systemImage: "server.rack") {}
                        SenkoChip(status: Text(verbatim: "Python · Build Mac"), systemImage: "server.rack", showsLabel: false) {}
                    }
                }
                state("asset image (an option toggle)") {
                    HStack(spacing: SenkoSpace.s8) {
                        SenkoChip(key("Regex"), image: "code.regex", isSelected: true) {}
                        SenkoChip(key("Whole word"), image: "code.wholeWord", isSelected: false) {}
                    }
                }
                state("ember selected (an option whose on state is ember)") {
                    HStack(spacing: SenkoSpace.s8) {
                        SenkoChip(key("Regex"), image: "code.regex", isSelected: true) {}.emberSelected()
                        SenkoChip(key("Selected"), systemImage: "textformat", isSelected: true) {}.emberSelected()
                        SenkoChip(key("Normal"), systemImage: "textformat", isSelected: false) {}.emberSelected()
                    }
                }
                state("chip button style (fills its share)") {
                    HStack(spacing: SenkoSpace.s8) {
                        Button {} label: { Text(verbatim: "Left") }.buttonStyle(SenkoChipButtonStyle(fillsWidth: true))
                        Button {} label: { Text(verbatim: "Right") }.buttonStyle(SenkoChipButtonStyle(fillsWidth: true))
                        Button {} label: { Text(verbatim: "Off") }.buttonStyle(SenkoChipButtonStyle()).disabled(true)
                    }
                }
            }
        case .SenkoModeControl:
            section("SenkoModeControl", "SenkoModeControl") {
                SenkoModeControl(modes: [SenkoMode(id: 0, title: "Docs", symbol: "doc.text"),
                                         SenkoMode(id: 1, title: "Sheets", symbol: "tablecells"),
                                         SenkoMode(id: 2, title: "Slides", symbol: "rectangle.on.rectangle")],
                                 selection: $mode)
            }
        case .SenkoSegmented:
            section("SenkoSegmented", "SenkoSegmented", caption: "System segmented Picker, tinted like Settings.") {
                Picker(selection: $segment) {
                    Text(verbatim: "One").tag(0); Text(verbatim: "Two").tag(1); Text(verbatim: "Three").tag(2)
                } label: { Text(verbatim: "Segments") }
                .pickerStyle(.segmented).tint(SenkoColor.ember)
            }
        case .SenkoMenu:
            section("SenkoMenu", "SenkoMenu", caption: "System Menu, tinted like Settings.") {
                Menu {
                    Button {} label: { label("Rename", "pencil") }
                    Button {} label: { label("Duplicate", "plus.square.on.square") }
                    Button(role: .destructive) {} label: { label("Delete", "trash") }
                } label: { label("Options", "ellipsis.circle") }
                .tint(SenkoColor.ember)
                state("popover menu (SenkoPopoverMenu: opened from code at a point)") {
                    SenkoPopoverMenu {
                        SenkoPopoverMenuRow(Text(verbatim: "Copy"), symbol: "doc.on.doc") {}
                        SenkoPopoverMenuRow(Text(verbatim: "Paste"), symbol: "doc.on.clipboard") {}.disabled(true)
                        SenkoPopoverMenuRow(Text(verbatim: "Ask Senko"), symbol: nil, tone: .ember) {}
                        Divider()
                        SenkoPopoverMenuRow(Text(verbatim: "Delete"), symbol: "trash", tone: .error) {}
                    }
                }
            }
        case .SenkoSliderRow:
            section("SenkoSliderRow", "SenkoSliderRow") {
                SenkoSliderRow(key("Opacity"), value: $slider, in: 0...1, format: { String(format: "%.0f%%", $0 * 100) })
                state("fill from the centre, value field") {
                    SenkoSliderRow(key("Pan"), value: $slider, in: 0...1, format: { String(format: "%.0f%%", $0 * 100) })
                        .withTextRole(.body).fillingFrom(0.5)
                        .withValueField(text: $sliderText, focused: $sliderTextFocused)
                }
            }
        case .SenkoField:
            section("SenkoField", "SenkoField") {
                VStack(alignment: .leading, spacing: SenkoSpace.s12) {
                    state("normal") { SenkoField(key("Name")) { TextField(text: $text) { Text(verbatim: "Name") } } }
                    state("focused") { SenkoField(key("Name"), focused: true) { TextField(text: $text) { Text(verbatim: "Name") } } }
                    state("disabled") { SenkoField(key("Name")) { TextField(text: $text) { Text(verbatim: "Name") } }.disabled(true) }
                    state("error") {
                        SenkoField(key("Name"), error: key("A name is required")) {
                            TextField(text: .constant("")) { Text(verbatim: "Name your project") }
                        }
                    }
                    state("help") {
                        SenkoField(key("Name"), help: key("Shown on the project's cover")) {
                            TextField(text: $text) { Text(verbatim: "Name") }
                        }
                    }
                }
            }
        case .SenkoSearchField:
            section("SenkoSearchField", "SenkoSearchField") {
                SenkoSearchField(text: $search, prompt: key("Search"))
                state("field form (the caller's own input, no glyph, a count at its end)") {
                    SenkoSearchField(focused: false) {
                        TextField(key("Find"), text: $search)
                        Text(verbatim: "2 of 5").senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                    }
                }
            }
        case .SenkoChoiceRow:
            section("SenkoChoiceRow", "SenkoChoiceRow") {
                VStack(spacing: SenkoSpace.s0) {
                    ForEach(0..<3, id: \.self) { index in
                        SenkoChoiceRow(key("Option \(index + 1)"), detail: key("A short description"), isSelected: choice == index) {
                            choice = index
                        }
                    }
                }
            }
        case .SenkoRowGlyph:
            section("SenkoRowGlyph", "SenkoRowGlyph", caption: "An 18 glyph in a fixed 28 column.") {
                VStack(alignment: .leading, spacing: SenkoSpace.s8) {
                    ForEach(["paintpalette", "bell", "lock"], id: \.self) { symbol in
                        HStack(spacing: SenkoSpace.s14) {
                            SenkoRowGlyph(symbol).foregroundStyle(SenkoColor.ink).accessibilityHidden(true)
                            Text(verbatim: "Row title").senkoType(.body).foregroundStyle(SenkoColor.ink)
                        }
                    }
                }
            }
        case .SenkoAdjustRuler:
            section("SenkoAdjustRuler", "SenkoAdjustRuler", caption: "Photos' Adjust dial: ruler and slim forms, the dial readout.") {
                VStack(alignment: .leading, spacing: SenkoSpace.s12) {
                    state("ruler") {
                        SenkoAdjustRuler(value: ruler, range: -100...100, origin: 0, form: .ruler, label: Text(verbatim: "Exposure"),
                                         valueText: "\(Int(ruler))", nudge: 1, onSet: { ruler = $0 }, onDrag: { ruler = $0 },
                                         onEnd: {}, onStep: { ruler += $0 == .increment ? 1 : -1 })
                    }
                    state("slim") {
                        SenkoAdjustRuler(value: ruler, range: -100...100, origin: 0, form: .slim, label: Text(verbatim: "Exposure"),
                                         valueText: "\(Int(ruler))", nudge: 1, onSet: { ruler = $0 }, onDrag: { ruler = $0 },
                                         onEnd: {}, onStep: { ruler += $0 == .increment ? 1 : -1 })
                    }
                    state("readout") {
                        SenkoAdjustDialReadout(text: "\u{2212}100", color: SenkoColor.ember)
                            .frame(width: 44, height: 44).overlay(Circle().strokeBorder(SenkoColor.ember, lineWidth: SenkoBorder.strong))
                    }
                }
            }
        case .SenkoSheetScaffold:
            section("SenkoSheetScaffold", "SenkoSheetScaffold", caption: "Opens a sheet; Reveal the last line shows reveal:. The fitted sheet shows fitsContent and footerFollowsKeyboard: false.") {
                Button { showScaffold = true } label: { label("Open sheet", "rectangle.bottomhalf.inset.filled") }
                    .buttonStyle(.senko(.secondary, size: .compact))
                Button { showFittedScaffold = true } label: { label("Open fitted sheet", "rectangle.bottomthird.inset.filled") }
                    .buttonStyle(.senko(.secondary, size: .compact))
            }
        case .senkoQuickEditBar:
            section("senkoQuickEditBar", "senkoQuickEditBar", caption: "Opens a quick-edit sheet.") {
                Button { showQuickEdit = true } label: { label("Open quick edit", "pencil") }
                    .buttonStyle(.senko(.secondary, size: .compact))
            }
        case .SenkoDialog:
            section("SenkoDialog", "SenkoDialog", caption: "System: the alert, styled by the app's tint.") {
                Button { showDialog = true } label: { label("Show dialog", "exclamationmark.bubble") }
                    .buttonStyle(.senko(.secondary, size: .compact))
            }
        case .SenkoEmptyState:
            section("SenkoEmptyState", "SenkoEmptyState") {
                SenkoEmptyState(title: key("Nothing here yet"), message: key("Create your first item to see it here."),
                                symbol: "doc") {
                    Button {} label: { label("Create", "plus") }.buttonStyle(.senko(.primary, size: .compact))
                }
                .frame(height: SenkoControl.hitArea * 6 * textScale)
                .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.lg))
                // Wide actions: three full-size actions keep one row past the text column where the page has room.
                SenkoEmptyState(title: key("No projects yet"), message: key("Start one, clone one, or open a folder."),
                                symbol: "folder", wideActions: true) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: SenkoSpace.s8) { emptyStateActions }
                        VStack(alignment: .leading, spacing: SenkoSpace.s8) { emptyStateActions }
                    }
                }
                .frame(height: SenkoControl.hitArea * 7 * textScale)
                .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.lg))
            }
        case .SenkoSectionHeader:
            section("SenkoSectionHeader", "SenkoSectionHeader", caption: "A section's name, View all at the end.") {
                SenkoSectionHeader(title: "On the web") {}
                SenkoSectionHeader(title: "View")
            }
        case .SenkoSectionEmpty:
            section("SenkoSectionEmpty", "SenkoSectionEmpty") {
                SenkoSectionEmpty(key("No results"), systemImage: "magnifyingglass", message: key("Try another word.")) {
                    Button {} label: { label("Clear", "trash") }.buttonStyle(.senko(.secondary, size: .compact))
                }
            }
        case .SenkoSpinner:
            section("SenkoSpinner", "SenkoSpinner") {
                wrapping(spacing: SenkoSpace.s16) {
                    state("regular") { SenkoSpinner() }
                    state("small") { SenkoSpinner(.small) }
                }
            }
        case .SenkoProgressBar:
            section("SenkoProgressBar", "SenkoProgressBar") {
                VStack(spacing: SenkoSpace.s12) {
                    SenkoProgressBar(value: 0.0)
                    SenkoProgressBar(value: 0.4)
                    SenkoProgressBar(value: 1.0)
                    state("indeterminate") { SenkoProgressBar() }
                    state("indeterminate, 2 pt parent") { SenkoProgressBar().frame(height: SenkoSpace.s2) }
                }
            }
        case .SenkoBanner:
            section("SenkoBanner", "SenkoBanner") {
                VStack(spacing: SenkoSpace.s12) {
                    SenkoBanner(text: Text(verbatim: "Imported 3 files"), symbol: "info.circle") {
                        Button {} label: { label("Undo", "arrow.uturn.backward") }.buttonStyle(.senko(.secondary, size: .compact))
                    }
                    SenkoBanner(text: Text(verbatim: "Exporting"), symbol: nil, detail: Text(verbatim: "42%"),
                                progress: .fraction(0.42)) { EmptyView() }
                    SenkoBanner(text: Text(verbatim: "notes.md changed on disk"), symbol: "arrow.clockwise", twoLines: true) {
                        Button {} label: { label("Reload", "arrow.clockwise") }.buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                    }
                    SenkoBanner(text: Text(verbatim: "Sync paused"), message: Text(verbatim: "Turn on iCloud to keep chats in step"),
                                symbol: "exclamationmark.triangle.fill", lines: .wrap, severity: .warning) {
                        Button {} label: { label("Later", "clock") }.buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                        Button {} label: { label("Turn on", "icloud") }.buttonStyle(.senko(.primary, size: .compact, fullWidth: false))
                    }
                    // One line, two long labelled actions: beside the text they would leave it a sliver, so they
                    // move under it (and stack at the largest sizes).
                    SenkoBanner(text: Text(verbatim: "Voice-over · 42 s"), symbol: "mic.fill") {
                        Button {} label: { label("Stop and save", "record.circle") }.buttonStyle(.senko(.primary, size: .compact, fullWidth: false))
                        Button {} label: { label("Discard", "trash") }.buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                    }
                }
            }
        case .SenkoPassingNote:
            section("SenkoPassingNote", "SenkoPassingNote", caption: "Fires a note: over the window, or in place.") {
                VStack(alignment: .leading, spacing: SenkoSpace.s12) {
                    Button { SenkoPassingNote.show("Saved to Files", systemImage: "checkmark.circle") } label: {
                        label("Show note", "bell")
                    }.buttonStyle(.senko(.secondary, size: .compact))
                    state("in place (above this button)") {
                        VStack(spacing: SenkoSpace.s0) {
                            SenkoInPlacePassingNote(text: $inPlaceNote, systemImage: "doc.on.clipboard",
                                                    identifier: "style-in-place-note", restartKey: inPlaceNotes)
                            Button {
                                inPlaceNotes += 1
                                inPlaceNote = "Pasted as one line"
                            } label: { label("Show in place", "text.append") }
                            .buttonStyle(.senko(.secondary, size: .compact))
                        }
                    }
                }
            }
        case .SenkoBadge:
            section("SenkoBadge", "SenkoBadge") {
                wrapping(spacing: SenkoSpace.s8) {
                    SenkoBadge(key("Success"), tone: .success)
                    SenkoBadge(key("Warning"), tone: .warning)
                    SenkoBadge(key("Ember"), tone: .ember)
                    SenkoBadge(key("Error"), tone: .error)
                    SenkoBadge(key("Neutral"), tone: .neutral)
                    SenkoBadge(count: 3)
                    SenkoBadge(count: 12)
                }
                state("with a glyph (a direction)") {
                    HStack(spacing: SenkoSpace.s8) {
                        SenkoBadge(key("2 to push"), tone: .neutral, systemImage: "arrow.up")
                        SenkoBadge(key("1 to pull"), tone: .neutral, systemImage: "arrow.down")
                    }
                }
                state("monospaced digits (a measured time)") {
                    VStack(alignment: .leading, spacing: SenkoSpace.s4) {
                        SenkoBadge("1:11", tone: .ember, monospacedDigits: true)
                        SenkoBadge("8:88", tone: .ember, monospacedDigits: true)
                    }
                }
            }
        case .senkoCard:
            section("senkoCard", "senkoCard") {
                VStack(spacing: SenkoSpace.s12) {
                    Text(verbatim: "Card").senkoType(.body).foregroundStyle(SenkoColor.ink).padding(SenkoSpace.s16)
                        .frame(maxWidth: .infinity, alignment: .leading).senkoCard()
                    Text(verbatim: "Large card").senkoType(.body).foregroundStyle(SenkoColor.ink).padding(SenkoSpace.s16)
                        .frame(maxWidth: .infinity, alignment: .leading).senkoCard(large: true)
                    Text(verbatim: "Borderless card").senkoType(.body).foregroundStyle(SenkoColor.ink).padding(SenkoSpace.s16)
                        .frame(maxWidth: .infinity, alignment: .leading).senkoCard(large: true, border: false)
                    Text(verbatim: "Accent card (waits on you)").senkoType(.body).foregroundStyle(SenkoColor.ink).padding(SenkoSpace.s16)
                        .frame(maxWidth: .infinity, alignment: .leading).senkoCard(accent: true)
                }
            }
        case .SenkoMark:
            section("SenkoMark", "SenkoMark") {
                HStack(spacing: SenkoSpace.s16) {
                    SenkoMark.image(size: .control).foregroundStyle(SenkoColor.ember)
                    SenkoMark.image(size: .display).foregroundStyle(SenkoColor.ember)
                    SenkoMark.image(size: .hero).foregroundStyle(SenkoColor.ember)
                }
            }
        case .SenkoEditorTitle:
            section("SenkoEditorTitle", "SenkoEditorTitle", caption: "An editor's title over its save state; a tap renames, or opens the Document menu.") {
                VStack(alignment: .leading, spacing: SenkoSpace.s8) {
                    SenkoEditorTitle(app: .sheets, title: "Trip budget", state: "Saved") {}
                    SenkoEditorTitle(app: .docs, title: "Launch brief", state: "Saved") {}
                    SenkoEditorTitle(app: .slides, title: "Launch brief", state: "Not saved", stateIsError: true) {}
                    SenkoEditorTitle(app: .photos, title: "Beach", state: "Saved") {}
                    SenkoEditorTitle(app: .videos, title: "Summer trip", state: "Saved") {}
                    SenkoEditorTitle(app: .code, title: "Notes", state: "Saved") {}
                    state("centered navigation title") { SenkoNavigationTitle(title: Text("Files")) }
                    state("local preview") { SenkoPreviewTitle(local: "Launch list") }
                    state("web preview") { SenkoPreviewTitle(host: "studio.example") }
                    SenkoEditorTitle(title: "Trip budget", state: "Not saved", stateIsError: true) {}
                    shellState(.titleBar)
                    shellState(.titleLine)
                }
            }
        case .SenkoActionTile:
            section("SenkoActionTile", "SenkoActionTile", caption: "The Document menu's row of actions.") {
                shellState(.actionTile)
            }
        case .SenkoToolDock:
            section("SenkoToolDock", "SenkoToolDock", caption: "An editor's tool groups and one action (hold for its menu), at the bottom edge; then the Office app shell.") {
                shellState(.toolDock)
                shellState(.shellPhone)
                shellState(.shellFolded)
                shellState(.shellWide)
            }
        case .SenkoToolStrip:
            section("SenkoToolStrip", "SenkoToolStrip", caption: "A studio editor's tools or modes: a strip that scrolls by whole tiles, a column or a rail; one action last (hold for its menu).") {
                studioState(.stripFits)
                studioState(.stripScrolls)
                studioState(.stripAction)
                HStack(alignment: .top, spacing: SenkoSpace.s32) {
                    studioState(.stripColumn)
                    studioState(.stripRail)
                }
            }
        case .SenkoStageBar:
            section("SenkoStageBar", "SenkoStageBar", caption: "The frame of a studio editor's row; the hairline is on the edge the app names. Then the Studio app shell.") {
                studioState(.stageBar)
                studioState(.statusLine)
                ForEach(StudioState.allCases.filter { $0.shellForm != nil }) { studioState($0) }
            }
        case .SenkoAskPill:
            section("SenkoAskPill", "SenkoAskPill", caption: "Ask Senko at the end of an editor's tab row.") {
                wrapping {
                    SenkoAskPill {}
                    SenkoAskPill(working: true) {}
                    SenkoAskPill(on: true) {}
                }
            }
        case .SenkoPanelHeader:
            section("SenkoPanelHeader", "SenkoPanelHeader", caption: "Tabs beside the actions while they fit, else under them. Then the Studio panel's, for a command: a long title costs Cancel its word, then Apply its own.") {
                SenkoPanelHeader {
                    Picker(selection: $panelTab) {
                        Text(verbatim: "Text").tag(0); Text(verbatim: "Paragraph").tag(1); Text(verbatim: "Insert").tag(2)
                    } label: { Text(verbatim: "Tab") }
                    .pickerStyle(.segmented)
                } actions: {
                    SenkoIconButton("arrow.uturn.backward", label: key("Undo"), tone: .ember) {}
                    SenkoIconButton("arrow.uturn.forward", label: key("Redo"), tone: .ember) {}.disabled(true)
                    SenkoCloseButton {}
                }
                studioState(.panelCommand)
                studioState(.panelList)
            }
        case .SenkoFindBar:
            section("SenkoFindBar", "SenkoFindBar") {
                SenkoFindBar(query: $findQuery, placeholder: "Find", count: "2 of 5", focus: $findFocused,
                             ids: .init(field: "style-find-field", count: "style-find-count",
                                        previous: "style-find-previous", next: "style-find-next"),
                             onSubmit: {}, onPrevious: {}, onNext: {}) {
                    Button {} label: { label("Done", "checkmark") }
                        .buttonStyle(.senko(.secondary, size: .compact)).fixedSize()
                } below: { EmptyView() }
            }
        case .SenkoToolRow:
            section("SenkoToolRow", "SenkoToolRow", caption: "A format sheet's full-width tool; disabled, it goes secondary. Below: the .senkoTool button style (a panel's text action; a destructive role draws its label in error).") {
                VStack(spacing: SenkoSpace.s8) {
                    SenkoToolRow("Merge Cells", symbol: "rectangle.compress.vertical") {}
                    SenkoToolRow("Unmerge Cells", symbol: "rectangle.expand.vertical") {}.disabled(true)
                    Button {} label: { label("Add point", "plus.circle") }.buttonStyle(.senkoTool)
                    Button(role: .destructive) {} label: { label("Remove point", "minus.circle") }.buttonStyle(.senkoTool)
                }
            }
        case .SenkoSettingsRow:
            section("SenkoSettingsRow", "SenkoSettingsRow",
                    caption: "Its tone keeps a row's meaning; disabled dims it; at the accessibility sizes the glyph sits above.") {
                VStack(alignment: .leading, spacing: SenkoSpace.s4) {
                    SenkoSettingsRowLabel(title: "Integrations", symbol: "puzzlepiece.extension")
                    SenkoSettingsRowLabel(title: "Run now", symbol: "play", color: SenkoColor.ember)
                    SenkoSettingsRowLabel(title: "Run now", symbol: "play", color: SenkoColor.ember).disabled(true)
                    SenkoSettingsRowLabel(title: "Delete automation", symbol: "trash", color: SenkoColor.error)
                }
            }
        case .SideRail:
            section("SideRail", "SideRail", caption: "On the Duo's outer display, a screen's close and top icons sit in the rail, drawn as this circle.") {
                Image(systemName: "xmark").sideRailCircle()
                Button {} label: { Image(systemName: "checkmark") }.disabled(true).sideRailCircle()
                    .accessibilityLabel("Save")
            }
        }
    }
}

/// One state of the Studio app shell's Style components.
struct StyleGalleryStudioState: View {
    let state: StyleGalleryView.StudioState
    @State private var selected = "Crop"

    private static let tools: [(name: String, symbol: String)] = [
        ("Move", "arrow.up.and.down.and.arrow.left.and.right"), ("Crop", "crop"), ("Adjust", "slider.horizontal.3"),
        ("Effects", "camera.filters"), ("Text", "textformat"), ("Brush", "paintbrush"), ("Shapes", "square.on.circle"),
        ("Select", "lasso"), ("Retouch", "bandage"), ("Layers", "square.3.layers.3d"), ("More", "ellipsis"),
    ]

    var body: some View {
        switch state {
        case .stripFits: strip(4)
        case .stripScrolls: strip(Self.tools.count)
        case .stripAction:
            strip(3, action: ShellAction(id: "style-strip-run", title: key("Run"), symbol: "play", action: {},
                                         menu: [ShellMenuRow(id: "style-strip-rerun", title: key("Run again"), symbol: "arrow.clockwise") {}]))
        case .stripColumn: strip(4, axis: .column).frame(height: SenkoControl.hitArea * 5)
        case .stripRail: strip(4, axis: .rail).frame(height: SenkoControl.hitArea * 5)
        case .stageBar:
            named(SenkoStageBar {
                SenkoIconButton("plus", label: key("Add")) {}
                Spacer(minLength: SenkoSpace.s8)
                Text(verbatim: "100%").senkoType(.footnote).monospacedDigit().foregroundStyle(SenkoColor.ink)
                    .padding(.trailing, SenkoSpace.s12)
            })
        case .statusLine:
            named(SenkoStageBar(.status) {
                Text(verbatim: "src/main.swift").padding(.leading, SenkoSpace.s12)
                Spacer(minLength: SenkoSpace.s8)
                Text(verbatim: "Ln 12, Col 4").monospacedDigit().padding(.trailing, SenkoSpace.s12)
            }.senkoType(.caption).foregroundStyle(SenkoColor.secondary))
        case .panelCommand:
            named(VStack(spacing: SenkoSpace.s8) {
                ForEach(["Invert", "Hue and saturation", "Brightness and contrast"], id: \.self) { title in
                    StudioPanelHeader(panel: StudioPanel(id: state.rawValue, title: key(title), kind: .command(canApply: true, apply: {}),
                                                         room: .replacesWorkspace, close: {})) {
                        Text(key(title)).senkoType(.headline).foregroundStyle(SenkoColor.ink)
                    }
                }
            })
        case .panelList:
            // A form or a list scrolls itself under the header; a page of the tool has Back.
            StudioToolPanel(panel: StudioPanel(id: state.rawValue, title: key("Tools"), room: .replacesWorkspace, contentScrolls: true, back: {}, close: {}),
                            height: SenkoControl.hitArea * 6) {
                EmptyView()
            } content: {
                List(Self.tools, id: \.name) { tool in Label(key(tool.name), systemImage: tool.symbol).listRowBackground(SenkoColor.surface) }
                    .senkoSettingsPage()
            }
        default: EmptyView()
        }
    }

    /// The first `count` tools: one selected (a tap moves it), one the Senko mark, one unavailable.
    private func strip(_ count: Int, axis: SenkoToolStrip.Axis = .strip, action: ShellAction? = nil) -> some View {
        SenkoToolStrip(items: Self.tools.prefix(count).map { tool in
            .init(id: "\(state.rawValue)-\(tool.name.lowercased())", title: key(tool.name), symbol: tool.symbol,
                  senkoMark: tool.name == "Adjust", selected: tool.name == selected, enabled: tool.name != "Effects") { selected = tool.name }
        }, axis: axis, action: action, label: key("Tools"), id: state.rawValue)
    }

    /// A bar has no identifier of its own.
    private func named<Bar: View>(_ bar: Bar) -> some View {
        bar.accessibilityElement(children: .contain).accessibilityIdentifier(state.rawValue)
    }

    private func key(_ text: String) -> LocalizedStringKey { LocalizedStringKey(text) }
}

/// The Studio app shell in one of its states, with placeholder slots, over the whole window: its rail is the window's.
struct StyleGalleryStudioShell: View {
    let state: StyleGalleryView.StudioState
    let close: () -> Void
    @State private var selected: String?

    private static let tools: [(name: String, symbol: String)] = [
        ("Move", "arrow.up.and.down.and.arrow.left.and.right"), ("Crop", "crop"), ("Adjust", "slider.horizontal.3"),
        ("Text", "textformat"), ("Brush", "paintbrush"), ("Shapes", "square.on.circle"), ("Select", "lasso"), ("Layers", "square.3.layers.3d"),
    ]
    private static let modes: [(name: String, symbol: String)] = [
        ("Files", "folder"), ("Code", "chevron.left.forwardslash.chevron.right"), ("Git", "arrow.triangle.branch"), ("Run", "play"),
    ]

    init(state: StyleGalleryView.StudioState, close: @escaping () -> Void) {
        self.state = state
        self.close = close
        _selected = State(initialValue: state.hasModes ? "Code" : "Adjust")
    }

    var body: some View {
        StudioShell(document: ShellDocument(app: state.hasModes ? .code : .photos, name: state.hasModes ? "Notes" : "Beach",
                                            detail: state.hasModes ? "main" : nil, state: "Saved"),
                    commands: ShellCommands(close: close, undo: {}, redo: {}, canUndo: true, canRedo: false, ask: {}),
                    menu: ShellMenu(rename: { _ in }, delete: {}),
                    ids: ShellIDs(close: id("close"), title: id("title"), undo: id("undo"), redo: id("redo"), ask: id("ask"),
                                  action: id("action"), menu: id("menu"), keyboard: id("keyboard")),
                    form: state.shellForm ?? .compact, tools: items, toolsLabel: key(state.hasModes ? "Modes" : "Tools"), toolsID: id("tools"),
                    panel: panel, stageBarEdge: state.hasModes ? .top : .bottom, sideRailOverride: state.isFolded) {
            EmptyView()
        } stage: {
            slot(state.hasModes ? "Editor" : "Canvas")
        } stageBar: {
            SenkoStageBar(line: state.hasModes ? .bottom : .top) { slot(state.hasModes ? "File tabs" : "Stage bar") }
        } workspace: {
            if state.hasModes, state.shellForm == .wide { slot("Workspace").frame(height: SenkoControl.hitArea * 3) }
        } contextBar: {
            if state.hasModes { SenkoStageBar(.status) { slot("Status line") } }
        } panelAccessory: {
            EmptyView()
        } panelBody: {
            options
        } columnFoot: {
            if !state.hasModes { Image(systemName: "circle.lefthalf.filled").senkoIcon(SenkoIconSize.control).padding(SenkoSpace.s16) }
        } leadingPane: {
            EmptyView()
        } inspector: {
            if state.hasModes { slot("Ask Senko") } else { options }
        }
    }

    private var items: [SenkoToolStrip.Item] {
        (state.hasModes ? Self.modes : Self.tools).map { item in
            .init(id: id(item.name.lowercased()), title: key(item.name), symbol: item.symbol, selected: item.name == selected) {
                selected = item.name == selected && !state.hasModes ? nil : item.name
            }
        }
    }

    private var panel: StudioPanel? {
        guard !state.hasModes, let selected else { return nil }
        return StudioPanel(id: id("panel"), title: key(selected), room: .fromStage(limit: SenkoControl.hitArea * 6)) { self.selected = nil }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s16) {
            ForEach(["Exposure", "Contrast", "Warmth", "Saturation"], id: \.self) { name in
                Text(verbatim: name).senkoType(.body).foregroundStyle(SenkoColor.ink)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(SenkoSpace.s16)
    }

    private func slot(_ name: String) -> some View {
        Text(verbatim: name).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func id(_ name: String) -> String { "style-studio-" + name }
    private func key(_ text: String) -> LocalizedStringKey { LocalizedStringKey(text) }
}

/// The Office app shell in one of its layouts, with placeholder slots, over the whole window: its rail is the window's.
struct StyleGalleryShell: View {
    let state: StyleGalleryView.ShellState
    let close: () -> Void
    @State private var group: String?

    var body: some View {
        OfficeShell(document: ShellDocument(app: .sheets, name: "Trip budget", state: "Saved"),
                    commands: ShellCommands(close: close, undo: {}, redo: {}, canUndo: true, canRedo: false, ask: {}),
                    menu: menu,
                    groups: [OfficeToolGroup(id: "format", title: "Format", symbol: "textformat"),
                             OfficeToolGroup(id: "cells", title: "Cells", symbol: "tablecells"),
                             OfficeToolGroup(id: "data", title: "Data", symbol: "line.3.horizontal.decrease"),
                             OfficeToolGroup(id: "insert", title: "Insert", symbol: "plus")],
                    action: ShellAction(id: "function", title: "Function", symbol: "function", action: {},
                                        menu: [ShellMenuRow(id: "sum", title: "Sum", symbol: "sum") {}]),
                    selectedGroup: $group, isEditingText: false, sideRailOverride: state == .shellFolded) {
            slot("Top strip").frame(height: OfficeShellMetrics.strip)
        } canvas: {
            slot("Canvas").background(SenkoColor.surface)
        } bottomStrip: {
            slot("Bottom strip").frame(height: OfficeShellMetrics.strip)
        } ribbon: {
            HStack(spacing: SenkoSpace.s8) {
                slot("Ribbon")
                SenkoAskPill {}.accessibilityIdentifier("office.ask")
            }
            .padding(.horizontal, SenkoSpace.s16).padding(.vertical, SenkoSpace.s8)
            .fixedSize(horizontal: false, vertical: true)
        } panel: { group in
            slot(group)
        }
        // The layout this state shows, whatever the window is.
        .environment(\.windowSize, state == .shellWide ? CGSize(width: OfficeLayout.wideMinWidth, height: OfficeLayout.wideMinHeight)
            : .zero)
        .environment(\.horizontalSizeClass, state == .shellWide ? .regular : .compact)
    }

    private var menu: ShellMenu {
        var menu = ShellMenu(rename: { _ in }, share: {}, delete: {})
        menu.print = {}
        menu.copy = {}
        menu.find = {}
        menu.info = { [(label: "Sheets", value: "3")] }
        return menu
    }

    private func slot(_ name: String) -> some View {
        Text(verbatim: name).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: Micro animation samples

/// Holds the look of a primary action, so the press pattern shows on its own.
private struct PressSample: View {
    var body: some View {
        Button {} label: { Label { Text(verbatim: "Press and hold") } icon: { Image(systemName: "hand.tap") } }
            .buttonStyle(Style())
    }

    private struct Style: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.onEmber)
                .padding(.horizontal, SenkoControl.Action.paddingHorizontal)
                .padding(.vertical, SenkoControl.Action.paddingVertical)
                .frame(minHeight: SenkoControl.Action.height)
                .background(SenkoColor.ember, in: RoundedRectangle(cornerRadius: SenkoRadius.xl))
                .senkoPress(configuration.isPressed)
        }
    }
}

private struct GlyphSwapSample: View {
    let style: SenkoGlyphSwapStyle
    let off: (title: String, symbol: String)
    let on: (title: String, symbol: String)
    @State private var isOn = false

    var body: some View {
        Button { isOn.toggle() } label: {
            Label { Text(verbatim: isOn ? on.title : off.title) } icon: {
                SenkoGlyphSwap(isOn: isOn, style: style) {
                    Image(systemName: off.symbol).senkoIcon(SenkoIconSize.control)
                } on: {
                    Image(systemName: on.symbol).senkoIcon(SenkoIconSize.control)
                }
            }
        }
        .buttonStyle(.senko(.secondary, size: .compact))
    }
}

private struct DrawnCheckSample: View {
    @State private var choice = 0

    var body: some View {
        VStack(spacing: SenkoSpace.s0) {
            ForEach(Array(["Warm", "Cool", "Neutral"].enumerated()), id: \.offset) { index, title in
                Button { choice = index } label: {
                    HStack(spacing: SenkoSpace.s12) {
                        Text(verbatim: title).senkoType(.body).foregroundStyle(SenkoColor.ink)
                        Spacer(minLength: SenkoSpace.s0)
                        SenkoDrawnCheck(isOn: choice == index)
                    }
                    .frame(minHeight: SenkoControl.hitArea)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(choice == index ? .isSelected : [])
            }
        }
    }
}

/// Copy buttons that answer a tap with a check.
private struct ConfirmSample: View {
    var showsActionButton = true
    var showsIconButton = true
    @State private var copies = 0
    @State private var iconCopies = 0

    var body: some View {
        HStack(spacing: SenkoSpace.s12) {
            if showsActionButton {
                Button { copies += 1 } label: {
                    Label { Text(verbatim: "Copy") } icon: { Image(systemName: "doc.on.doc") }
                }
                .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                .senkoConfirms("Copied", count: copies) // l10n-ok: debug gallery sample
            }
            if showsIconButton {
                SenkoIconButton("doc.on.doc", spoken: Text(verbatim: "Copy")) { iconCopies += 1 }
                    .senkoConfirms("Copied", count: iconCopies) // l10n-ok: debug gallery sample
            }
        }
    }
}

private struct RollingCountSample: View {
    @State private var count = 9

    var body: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s8) {
            SenkoRollingCount(count).senkoType(.headline).foregroundStyle(SenkoColor.onError)
                .padding(.horizontal, SenkoSpace.s12).padding(.vertical, SenkoSpace.s4)
                .background(SenkoColor.error, in: Capsule())
            ViewThatFits(in: .horizontal) {
                HStack(spacing: SenkoSpace.s12) { buttons }
                VStack(alignment: .leading, spacing: SenkoSpace.s0) { buttons }
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        Button { count = max(count - 1, 0) } label: { Label { Text(verbatim: "Fewer") } icon: { Image(systemName: "minus") } }
            .buttonStyle(.senko(.secondary, size: .compact))
        Button { count += 1 } label: { Label { Text(verbatim: "More") } icon: { Image(systemName: "plus") } }
            .buttonStyle(.senko(.secondary, size: .compact))
    }
}

private struct RevealSample: View {
    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s0) {
            Button { isOpen.toggle() } label: {
                HStack(spacing: SenkoSpace.s8) {
                    SenkoDisclosureChevron(isOpen: isOpen)
                    SenkoDisclosureChevron(isOpen: isOpen, size: SenkoIconSize.small)
                    Text(verbatim: "Steps").senkoType(.body).foregroundStyle(SenkoColor.ink)
                    Spacer(minLength: SenkoSpace.s0)
                }
                .frame(minHeight: SenkoControl.hitArea)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(Text(verbatim: isOpen ? "Expanded" : "Collapsed"))
            SenkoReveal(isOpen: isOpen) {
                ForEach(["Read the notes", "Draft the page", "Check the links"], id: \.self) { step in
                    Text(verbatim: step).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, SenkoSpace.s8)
                }
            }
            Text(verbatim: "The row below moves with it.").senkoType(.body).foregroundStyle(SenkoColor.ink)
                .padding(.vertical, SenkoSpace.s8)
        }
    }
}

private struct RowMotionSample: View {
    @Environment(\.senkoReduceMotion) private var reduceMotion
    private static let all = ["Trip planner", "Reading list", "Recipes"]
    @State private var rows = Self.all

    var body: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s0) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: SenkoSpace.s12) {
                    Text(verbatim: row).senkoType(.body).foregroundStyle(SenkoColor.ink)
                    Spacer(minLength: SenkoSpace.s0)
                    SenkoIconButton("trash", label: LocalizedStringKey("Delete \(row)" as String), tone: .error) {
                        withSenkoRowChange(reduceMotion: reduceMotion) { rows.removeAll { $0 == row } }
                    }
                }
                .senkoRowTransition()
            }
            Button { withSenkoRowChange(reduceMotion: reduceMotion) { rows = Self.all } } label: {
                Label { Text(verbatim: "Put back") } icon: { Image(systemName: "arrow.uturn.backward") }
            }
            .buttonStyle(.senko(.secondary, size: .compact))
        }
    }
}

private struct EntranceSample: View {
    @State private var entrance = SenkoEntrance()

    var body: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s8) {
            HStack(spacing: SenkoSpace.s8) {
                ForEach(0..<4, id: \.self) { order in
                    Image(systemName: ["doc.text", "tablecells", "photo", "film"][order])
                        .senkoIcon(SenkoIconSize.large).foregroundStyle(SenkoColor.ink)
                        .frame(width: SenkoControl.hitArea + SenkoSpace.s16, height: SenkoControl.hitArea + SenkoSpace.s16)
                        .senkoCard()
                        .senkoEntrance(order: order, in: entrance)
                }
            }
            // New tiles for a new entrance: each keeps its own arrival.
            .id(ObjectIdentifier(entrance))
            .accessibilityHidden(true)
            Button { entrance = SenkoEntrance() } label: {
                Label { Text(verbatim: "Replay") } icon: { Image(systemName: "arrow.clockwise") }
            }
            .buttonStyle(.senko(.secondary, size: .compact))
        }
    }
}

/// A handle that rests at either end of its track, resists past them and springs to the stop its release heads for.
private struct SettleSample: View {
    @Environment(\.senkoReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var position: CGFloat = 0
    /// Where the handle was when the drag began.
    @State private var start: CGFloat?

    private let travel = SenkoControl.hitArea * 3

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(SenkoColor.raised).frame(width: travel + SenkoControl.hitArea, height: SenkoControl.Slider.drawnTrack)
            Image(systemName: "arrow.left.and.right").senkoIcon(SenkoIconSize.control).foregroundStyle(SenkoColor.onEmber)
                .frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea)
                .background(SenkoColor.ember, in: Circle())
                .offset(x: position)
                .gesture(drag)
                .accessibilityLabel(Text(verbatim: "Handle"))
                .accessibilityIdentifier("style-settle-handle")
        }
        // Room for the drag past either end.
        .padding(.horizontal, SenkoSpace.s24)
    }

    private var drag: some Gesture {
        DragGesture(coordinateSpace: .global)
            .onChanged { value in
                let from = start ?? position
                start = from
                position = SenkoSettle.resisted(from + readingDelta(value.translation.width, in: layoutDirection), in: 0...travel)
            }
            .onEnded { value in
                start = nil
                let velocity = readingDelta(value.velocity.width, in: layoutDirection)
                let target = SenkoSettle.target(position: position, velocity: velocity, stops: [0, travel])
                withAnimation(SenkoSettle.animation(velocity: velocity, distance: target - position, reduceMotion: reduceMotion)) {
                    position = target
                }
            }
    }
}
#endif
