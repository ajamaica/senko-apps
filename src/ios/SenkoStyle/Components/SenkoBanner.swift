import SwiftUI

/// A banner's progress: a fraction (0–1), or running with no measure yet.
enum SenkoBannerProgress: Equatable {
    case fraction(Double)
    case running
}

/// What a banner's glyph says to VoiceOver: nil keeps it decorative; a warning or an error names its severity with the
/// app's existing "Warning" / "Error" strings.
enum SenkoBannerSeverity {
    case warning, error
    var spokenName: String { self == .warning ? AppLocalized("Warning") : AppLocalized("Error") }
}

/// How a banner's text takes lines: one line (it truncates), up to two, or as many as it needs.
/// `.all`: every line of the text (an error read in full next to its dismiss); `.wrap`: every line, the actions beside
/// the text only while the text keeps half the banner. Whatever the form, actions that would leave the text less than
/// its share move under it in one row, and stack when that row does not fit (`SenkoBannerRules.arrangement`). At the
/// accessibility text sizes every form shows the whole text, and labelled actions always go under it.
enum SenkoBannerLines {
    case one, two, all, wrap
}

/// What sits at the banner's trailing edge after its text: an icon button (✕, a chevron) whose 48 pt target brings
/// its own inset, so the banner keeps only a small trailing padding; or a labelled control (a filled or outlined action),
/// which gets the same inset as the leading side. With no actions the text is at the edge and gets that inset too.
/// The banner reads it from its last action (wider than tall: labelled); a caller passes it only to override that.
enum SenkoBannerActionEdge {
    case icon, control
}

/// Where a banner's actions sit: beside the text, in one row under it, or stacked under it.
enum SenkoBannerArrangement: Equatable {
    case beside, under, stacked
}

/// The banner's width rules (Android twin: EditorBannerRules).
enum SenkoBannerRules {
    /// Under this card width the 64-point bar goes (the detail's percentage already says how far), so the text keeps its room.
    static let progressMinWidth: CGFloat = 260
    static func showsProgress(width: CGFloat) -> Bool { width >= progressMinWidth }
    /// `.wrap`: the text column beside the actions keeps at least half the banner's content width; narrower, the
    /// actions move under the text.
    static func wrapBesideTextWidth(contentWidth: CGFloat) -> CGFloat { max(contentWidth, 0) / 2 }
    /// The other forms: the text beside the actions keeps at least a third of the content width (a few words, not an
    /// ellipsis); narrower, the actions move under the text.
    static func besideTextWidth(contentWidth: CGFloat) -> CGFloat { max(contentWidth, 0) / 3 }
    /// The banner's one type role, drawn in its emphasis (medium) form for the text, title, detail and action labels
    /// and its regular form for a message: `body`, 15, as Android's `labelLarge`.
    static let textType: SenkoType = .body
    /// The gap between the glyph, the text, the bar and the actions.
    static let gap: CGFloat = SenkoSpace.s10
    /// The gap between two actions.
    static let actionGap: CGFloat = SenkoSpace.s4
    /// The gap between the text and the action row under it.
    static let rowGap: CGFloat = SenkoSpace.s6

    /// Where the actions go in a content width (the banner less its insets): beside the text while the text keeps its
    /// share (half for `.wrap`, a third otherwise), else in one row under it, else stacked. `barWidth` is 0 with no bar.
    /// `besideAllowed` false (labelled actions at the accessibility text sizes) puts them under the text at any width.
    static func arrangement(lines: SenkoBannerLines, contentWidth: CGFloat, glyphWidth: CGFloat, barWidth: CGFloat,
                            actionsWidth: CGFloat, hasActions: Bool, besideAllowed: Bool = true) -> SenkoBannerArrangement {
        guard hasActions else { return .beside }
        let share = lines == .wrap ? wrapBesideTextWidth(contentWidth: contentWidth) : besideTextWidth(contentWidth: contentWidth)
        let bar = barWidth > 0 ? barWidth + gap : 0
        // glyph · text · (spacer) · bar · actions, as the stack it replaces: three gaps around the text and spacer.
        if besideAllowed, glyphWidth + gap + share + gap * 2 + bar + actionsWidth <= contentWidth + 0.5 { return .beside }
        if gap + bar + actionsWidth <= contentWidth + 0.5 { return .under }
        return .stacked
    }

    /// The top padding: the leading inset over a text whose actions sit under it (so the card frames text and action
    /// row alike), 6 over text that takes several lines beside them, none over one line beside them (the row's 44–48
    /// pt height is the card's).
    static func topInset(_ arrangement: SenkoBannerArrangement, multiline: Bool, leadingInset: CGFloat) -> CGFloat {
        if arrangement != .beside { return leadingInset }
        return multiline ? SenkoSpace.s6 : SenkoSpace.s0
    }

    /// The bottom padding: under an action row whose last action is labelled it matches the sides, so a capsule that
    /// fills its target at the largest sizes never touches the card's bottom edge; under an icon button's row, or under
    /// several lines beside the actions, 6; under one line beside them, none.
    static func bottomInset(_ arrangement: SenkoBannerArrangement, multiline: Bool, leadingInset: CGFloat,
                            edge: SenkoBannerActionEdge) -> CGFloat {
        if arrangement != .beside, edge == .control { return leadingInset }
        return multiline || arrangement != .beside ? SenkoSpace.s6 : SenkoSpace.s0
    }
}

/// A one-line notice above the editor's canvas: its glyph in ember (the Senko mark when `symbol` is nil), the text, its
/// `detail` (a percentage: tabular, never truncated; only the text truncates), all in `body` emphasis as Android's
/// `labelLarge`, a `progress` bar while the banner is at least `SenkoBannerRules.progressMinWidth` wide, and trailing
/// actions, on a light ember card. The actions move under the text when beside it they would leave the text too little
/// room (see `SenkoBannerRules.arrangement`), and at the accessibility sizes whenever one is labelled: the banner
/// decides from the width it is offered, in one layout pass.
struct SenkoBanner<Actions: View>: View {
    let text: Text
    let symbol: String?
    let actions: Actions
    /// Inside a card that already is the surface (the editor's floating notice): no tint and no outer margin of its own,
    /// so the card and the banner read as one.
    let floating: Bool
    let detail: Text?
    /// A second sentence under the text, which then reads as a title: the title in `body` emphasis ink, the message in
    /// `body` secondary on its own line (the interruption notice).
    let message: Text?
    let progress: SenkoBannerProgress?
    /// How the text takes lines (`.two`: an error or a notice that is a sentence, the actions on its trailing side).
    let lines: SenkoBannerLines
    /// The glyph's spoken severity, or nil for a decorative glyph.
    let severity: SenkoBannerSeverity?
    /// What the actions end with (see `SenkoBannerActionEdge`); nil: read from the last action.
    let actionEdge: SenkoBannerActionEdge?
    /// The accessibility identifier of the text element (the text, its message and detail, read as one), for a caller
    /// whose tests read the notice's words (Slides' More Tools failure); nil sets none.
    let textID: String?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 0

    init(text: Text, message: Text? = nil, symbol: String?, floating: Bool = false, detail: Text? = nil,
         progress: SenkoBannerProgress? = nil, twoLines: Bool = false, lines: SenkoBannerLines? = nil,
         severity: SenkoBannerSeverity? = nil, actionEdge: SenkoBannerActionEdge? = nil, textIdentifier: String? = nil,
         @ViewBuilder actions: () -> Actions) {
        self.text = text; self.message = message; self.symbol = symbol; self.floating = floating; self.detail = detail
        self.progress = progress
        self.lines = lines ?? (twoLines ? .two : .one)
        self.severity = severity
        self.actionEdge = actionEdge
        self.textID = textIdentifier
        self.actions = actions()
    }

    /// The whole text at the accessibility sizes, whatever the form.
    private var fullText: Bool { lines == .wrap || lines == .all || typeSize.isAccessibilitySize }
    private var multiline: Bool { lines != .one || typeSize.isAccessibilitySize }

    var body: some View {
        SenkoBannerLayout(lines: lines, leadingInset: floating ? SenkoSpace.s14 : SenkoSpace.s12, actionEdge: actionEdge,
                          multiline: multiline, accessibilitySize: typeSize.isAccessibilitySize) {
            glyph.layoutValue(key: SenkoBannerPartKey.self, value: .glyph)
            textBlock.layoutValue(key: SenkoBannerPartKey.self, value: .text)
            bar.layoutValue(key: SenkoBannerPartKey.self, value: .bar)
            // Each action is its own subview, so the layout can set them in a row or a column.
            Group { actions }.senkoType(SenkoBannerRules.textType, emphasis: true)
        }
        .frame(minHeight: floating ? 44 : nil)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background { if !floating { RoundedRectangle(cornerRadius: SenkoRadius.md).fill(SenkoColor.ember.opacity(SenkoOpacity.bannerTint)) } }
        .padding(.horizontal, floating ? SenkoSpace.s0 : SenkoSpace.s16).padding(.bottom, floating ? SenkoSpace.s0 : SenkoSpace.s8)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var glyph: some View {
        let image = Group {
            if let symbol { Image(systemName: symbol) } else { SenkoMark.image(size: .control) }
        }.foregroundStyle(SenkoColor.ember)
        if let severity {
            image.accessibilityLabel(Text(verbatim: severity.spokenName)).accessibilityAddTraits(.isImage)
        } else {
            image.accessibilityHidden(true)
        }
    }

    private var lineLimit: Int? { fullText ? nil : (lines == .two ? 2 : 1) }

    private var textBlock: some View {
        HStack(spacing: SenkoSpace.s6) {
            // The text gives way first; the detail keeps its ideal width. Wrapped text never truncates.
            if let message {
                VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                    // The title takes the message's size, set apart by weight and ink (Android's one `labelLarge`).
                    text.senkoType(SenkoBannerRules.textType, emphasis: true)
                        .foregroundStyle(SenkoColor.ink).lineLimit(lineLimit)
                        .fixedSize(horizontal: false, vertical: multiline)
                    message.senkoType(SenkoBannerRules.textType).foregroundStyle(SenkoColor.secondary).lineLimit(lineLimit)
                        .fixedSize(horizontal: false, vertical: multiline)
                }
                .layoutPriority(1)
            } else {
                text.senkoType(SenkoBannerRules.textType, emphasis: true).lineLimit(lineLimit)
                    .fixedSize(horizontal: false, vertical: multiline)
                    .layoutPriority(1)
            }
            if let detail { detail.senkoType(SenkoBannerRules.textType, emphasis: true).monospacedDigit().lineLimit(1).fixedSize() }
        }
        // One element for VoiceOver ("Working, 42 %"; a title and its message: "title, message"), as before.
        .accessibilityElement(children: .combine)
        .modifier(SenkoBannerTextID(id: textID))
    }

    @ViewBuilder private var bar: some View {
        if let progress, SenkoBannerRules.showsProgress(width: width) {
            Group {
                switch progress {
                case .fraction(let value): ProgressView(value: min(max(value, 0), 1))
                case .running: ProgressView()
                }
            }
            .frame(width: 64).tint(SenkoColor.ember)
        }
    }
}

/// The part a banner subview plays in `SenkoBannerLayout`; anything unmarked is an action.
private enum SenkoBannerPart { case glyph, text, bar, action }

private struct SenkoBannerPartKey: LayoutValueKey {
    static let defaultValue = SenkoBannerPart.action
}

/// The banner's layout: it reads the offered width and sets the actions beside the text, in one row under it, or
/// stacked under it (`SenkoBannerRules.arrangement`), with the insets of that arrangement.
private struct SenkoBannerLayout: Layout {
    let lines: SenkoBannerLines
    let leadingInset: CGFloat
    /// The caller's edge, or nil to read it from the last action.
    let actionEdge: SenkoBannerActionEdge?
    let multiline: Bool
    /// At the accessibility text sizes labelled actions never sit beside the text (the text keeps the width).
    let accessibilitySize: Bool

    private struct Parts {
        var glyph: LayoutSubview?, text: LayoutSubview?, bar: LayoutSubview?
        var actions: [LayoutSubview] = []
        init(_ subviews: Subviews) {
            for view in subviews {
                switch view[SenkoBannerPartKey.self] {
                case .glyph: glyph = view
                case .text: text = view
                case .bar: bar = view
                case .action: actions.append(view)
                }
            }
        }
        var glyphSize: CGSize { glyph?.sizeThatFits(.unspecified) ?? .zero }
        var barSize: CGSize { bar?.sizeThatFits(.unspecified) ?? .zero }
        /// The bar is shown (the banner is wide enough for it).
        var hasBar: Bool { barSize.width > 0 }
        var actionSizes: [CGSize] { actions.map { $0.sizeThatFits(.unspecified) } }
        /// An action wider than it is tall carries a label; an icon button's target is square.
        static func isLabelled(_ size: CGSize) -> Bool { size.width > size.height + 0.5 }
        var hasLabelledAction: Bool { actionSizes.contains(where: Parts.isLabelled) }
        var actionsRowWidth: CGFloat {
            let sizes = actionSizes
            return sizes.reduce(0) { $0 + $1.width } + SenkoBannerRules.actionGap * CGFloat(max(sizes.count - 1, 0))
        }
    }

    /// What the actions end with: the caller's edge, else labelled when the last action is wider than tall.
    private func edge(_ parts: Parts) -> SenkoBannerActionEdge {
        if let actionEdge { return actionEdge }
        guard let last = parts.actionSizes.last else { return .control }
        return Parts.isLabelled(last) ? .control : .icon
    }

    /// The trailing padding: small only when an icon button's own target sits at the edge (beside the text, or ending
    /// the row under it); text or a labelled action at the edge gets the leading inset.
    private func trailingInset(_ parts: Parts, _ arrangement: SenkoBannerArrangement) -> CGFloat {
        !parts.actions.isEmpty && edge(parts) == .icon && arrangement != .stacked ? SenkoSpace.s4 : leadingInset
    }

    private func topInset(_ parts: Parts, _ arrangement: SenkoBannerArrangement) -> CGFloat {
        SenkoBannerRules.topInset(parts.actions.isEmpty ? .beside : arrangement, multiline: multiline, leadingInset: leadingInset)
    }

    private func bottomInset(_ parts: Parts, _ arrangement: SenkoBannerArrangement) -> CGFloat {
        SenkoBannerRules.bottomInset(parts.actions.isEmpty ? .beside : arrangement, multiline: multiline,
                                     leadingInset: leadingInset, edge: edge(parts))
    }

    private func arrangement(_ parts: Parts, width: CGFloat?) -> SenkoBannerArrangement {
        guard let width, !parts.actions.isEmpty else { return .beside }
        let content = width - leadingInset - trailingInset(parts, .beside)
        return SenkoBannerRules.arrangement(lines: lines, contentWidth: content, glyphWidth: parts.glyphSize.width,
                                            barWidth: parts.hasBar ? parts.barSize.width : 0,
                                            actionsWidth: parts.actionsRowWidth, hasActions: true,
                                            besideAllowed: !(accessibilitySize && parts.hasLabelledAction))
    }

    /// Every subview's frame (origin from the content's top leading) and the content size, for one arrangement.
    private func frames(_ parts: Parts, width: CGFloat?, arrangement: SenkoBannerArrangement)
        -> (frames: [(LayoutSubview, CGRect)], size: CGSize) {
        let gap = SenkoBannerRules.gap
        let glyph = parts.glyphSize, bar = parts.barSize
        let barRoom = parts.hasBar ? bar.width + gap : 0
        let actionSizes = parts.actionSizes, actionsWidth = parts.actionsRowWidth
        let inset = (leading: leadingInset, trailing: trailingInset(parts, arrangement))
        var result: [(LayoutSubview, CGRect)] = []

        switch arrangement {
        case .beside:
            // glyph · text · (spacer) · bar · actions, centred on one row.
            let fixed = glyph.width + gap * 3 + barRoom + actionsWidth
            let textProposal = width.map { max($0 - inset.leading - inset.trailing - fixed, 0) }
            let textSize = parts.text?.sizeThatFits(ProposedViewSize(width: textProposal, height: nil)) ?? .zero
            let rowHeight = max(glyph.height, textSize.height, parts.hasBar ? bar.height : 0,
                                actionSizes.map(\.height).max() ?? 0)
            let total = width ?? (inset.leading + fixed + textSize.width + inset.trailing)
            let top = topInset(parts, arrangement)
            func centred(_ size: CGSize, x: CGFloat) -> CGRect {
                CGRect(origin: CGPoint(x: x, y: top + (rowHeight - size.height) / 2), size: size)
            }
            if let g = parts.glyph { result.append((g, centred(glyph, x: inset.leading))) }
            if let t = parts.text { result.append((t, centred(textSize, x: inset.leading + glyph.width + gap))) }
            var x = total - inset.trailing - actionsWidth
            if parts.hasBar, let b = parts.bar { result.append((b, centred(bar, x: x - gap - bar.width))) }
            for (view, size) in zip(parts.actions, actionSizes) {
                result.append((view, centred(size, x: x))); x += size.width + SenkoBannerRules.actionGap
            }
            return (result, CGSize(width: total, height: top + rowHeight + bottomInset(parts, arrangement)))

        case .under, .stacked:
            let total = width ?? 0
            let content = max(total - inset.leading - inset.trailing, 0)
            // Line one: glyph and text on the text's first baseline; the text wraps in the banner's width.
            let textSize = parts.text?.sizeThatFits(ProposedViewSize(width: max(content - glyph.width - gap, 0), height: nil)) ?? .zero
            let textBase = parts.text.map { $0.dimensions(in: ProposedViewSize(textSize))[VerticalAlignment.firstTextBaseline] } ?? 0
            let glyphBase = parts.glyph.map { $0.dimensions(in: ProposedViewSize(glyph))[VerticalAlignment.firstTextBaseline] } ?? 0
            let base = max(textBase, glyphBase)
            let lineHeight = base + max(textSize.height - textBase, glyph.height - glyphBase)
            let top = topInset(parts, arrangement)
            if let g = parts.glyph { result.append((g, CGRect(origin: CGPoint(x: inset.leading, y: top + base - glyphBase), size: glyph))) }
            if let t = parts.text {
                result.append((t, CGRect(origin: CGPoint(x: inset.leading + glyph.width + gap, y: top + base - textBase), size: textSize)))
            }
            // Line two: the bar and the actions, trailing; a row, or a trailing column whose labels may wrap.
            let rowTop = top + lineHeight + SenkoBannerRules.rowGap
            let right = total - inset.trailing
            let sizes: [CGSize]
            let rowHeight: CGFloat
            if arrangement == .under {
                sizes = actionSizes
                rowHeight = max(sizes.map(\.height).max() ?? 0, parts.hasBar ? bar.height : 0)
                var x = right - actionsWidth
                if parts.hasBar, let b = parts.bar { result.append((b, CGRect(x: x - gap - bar.width, y: rowTop + (rowHeight - bar.height) / 2, width: bar.width, height: bar.height))) }
                for (view, size) in zip(parts.actions, sizes) {
                    result.append((view, CGRect(origin: CGPoint(x: x, y: rowTop + (rowHeight - size.height) / 2), size: size)))
                    x += size.width + SenkoBannerRules.actionGap
                }
            } else {
                // The column takes the content width less the bar beside it, so a label wraps between words.
                let room = max(content - barRoom, 0)
                sizes = parts.actions.map { $0.sizeThatFits(ProposedViewSize(width: room, height: nil)) }
                rowHeight = max(sizes.reduce(0) { $0 + $1.height } + SenkoBannerRules.actionGap * CGFloat(max(sizes.count - 1, 0)),
                                parts.hasBar ? bar.height : 0)
                let column = sizes.map(\.width).max() ?? 0
                if parts.hasBar, let b = parts.bar { result.append((b, CGRect(x: right - column - gap - bar.width, y: rowTop + (rowHeight - bar.height) / 2, width: bar.width, height: bar.height))) }
                var y = rowTop
                for (view, size) in zip(parts.actions, sizes) {
                    result.append((view, CGRect(origin: CGPoint(x: right - size.width, y: y), size: size)))
                    y += size.height + SenkoBannerRules.actionGap
                }
            }
            return (result, CGSize(width: total, height: rowTop + rowHeight + bottomInset(parts, arrangement)))
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let parts = Parts(subviews)
        return frames(parts, width: proposal.width, arrangement: arrangement(parts, width: proposal.width)).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let parts = Parts(subviews)
        // Decided as `sizeThatFits` decided: no width offered (a scroll view, `fixedSize`) is the ideal, beside form.
        let width: CGFloat? = proposal.width == nil ? nil : bounds.width
        let laid = frames(parts, width: width, arrangement: arrangement(parts, width: width))
        // Centred vertically when the banner is taller than its content (the floating card's minimum height).
        let dy = max(bounds.height - laid.size.height, 0) / 2
        for (view, frame) in laid.frames {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + dy + frame.minY), anchor: .topLeading,
                       proposal: ProposedViewSize(frame.size))
        }
    }
}

/// The banner text element's identifier, when the caller gives one.
private struct SenkoBannerTextID: ViewModifier {
    let id: String?

    func body(content: Content) -> some View {
        if let id { content.accessibilityIdentifier(id) } else { content }
    }
}
