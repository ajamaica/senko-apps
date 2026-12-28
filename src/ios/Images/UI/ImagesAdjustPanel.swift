import SwiftUI
import UIKit

// Adjust's first page (spec §4): the dials, the looks and "All adjustments", over the session in
// ImagesEditorModel+Adjust.swift. Wide: one labelled row per dial, the looks as four tiles, then "All adjustments"; Reset
// and Apply in the section header. Phone and landscape: one of two pages at a time, never both stacked (the canvas keeps
// the screen): Dials (a scrolling row of round dials ending in "All adjustments", one large ruler for the active dial; the
// default) or Looks (the looks row ending in "All effects"), switched by the header's Looks toggle, both as tall as the
// Dials page. Tabletop: the looks row above the dials when the flat half has room, else behind the Looks toggle. Reset
// and Done in the panel header.
// Android twin: ImagesAdjustPanel.kt (the same ids, sizes, order and rules).

/// A dial drag in progress (ruling 6): it remembers the session's values as it last left them. When they change from
/// outside meanwhile (an exit committed them, an outside write dropped them), the drag is over: it never applies the
/// finger's position again on top of the committed adjustment, and the slider follows the model.
struct ImagesAdjustDrag: Equatable {
    let dial: ImagesAdjustDial
    private(set) var expected: ImagesAdjustValues
    private(set) var ended = false
    private(set) var last: Double?

    init(dial: ImagesAdjustDial, values: ImagesAdjustValues) {
        self.dial = dial
        expected = values
    }

    /// The finger moved to `value`: applied (not final) unless the drag is over. False once it is.
    @MainActor mutating func move(to value: Double, in model: ImagesEditorModel) -> Bool {
        guard admits(model.adjust.values) else { return false }
        model.setAdjust(dial, to: value, final: false)
        expected = model.adjust.values
        last = value
        return true
    }

    /// The finger lifted: the last value lands as final (a full render). False when the drag was over already.
    @MainActor mutating func release(in model: ImagesEditorModel) -> Bool {
        guard admits(model.adjust.values) else { return false }
        if let last { model.setAdjust(dial, to: last, final: true) }
        expected = model.adjust.values
        return true
    }

    private mutating func admits(_ values: ImagesAdjustValues) -> Bool {
        if !ended, values != expected { ended = true }
        return !ended
    }
}

struct ImagesAdjustPanel: View {
    let model: ImagesEditorModel
    let wide: Bool
    /// A tabletop's flat half (rather than a phone's pages).
    var tabletop = false
    /// The tabletop panel's room for its content: the looks row moves behind the header's Looks button when it and the
    /// dials do not both fit (`phoneLooksInline`).
    var available: CGFloat = .infinity
    let allEffects: () -> Void

    @State private var drag: ImagesAdjustDrag?
    @Environment(\.dynamicTypeSize) private var typeSize

    // MARK: Rules (Android twin: the same values)

    /// The dial ring and its cell (Global Constraints) and the look tile; the phone's ruler is `SenkoAdjustRuler.rulerHeight`.
    static let ring: CGFloat = 44
    static let cell: CGFloat = 56
    static let tile: CGFloat = 64
    /// Gaps between the phone panel's rows, and the dial row's padding above and below (the board: 10 above, 4 below).
    static let rowGap: CGFloat = 6
    static let dialPadding: CGFloat = 8
    static let dialPaddingBottom: CGFloat = 2

    /// The value as the ring and the row show it (and VoiceOver speaks it): a sign except at zero ("0"), U+2212 for
    /// minus; Exposure to one decimal ("+0.4"), the others whole; Sharpen (one-sided, 0 to 200) unsigned.
    static func valueText(_ dial: ImagesAdjustDial, _ value: Double, locale: Locale = .current) -> String {
        let decimals = dial == .exposure ? 1 : 0
        let scale = dial == .exposure ? 10.0 : 1.0
        let rounded = (value * scale).rounded() / scale
        guard rounded != 0 else { return "0" }
        let digits = abs(rounded).formatted(.number.precision(.fractionLength(decimals)).grouping(.never).locale(locale))
        guard dial.twoSided else { return digits }
        return (rounded > 0 ? "+" : "\u{2212}") + digits
    }

    /// What one VoiceOver swipe or arrow key moves: the dial's step, but never less than the shown precision (Exposure's
    /// 0.05 step would speak "+0.1" twice).
    static func nudge(_ dial: ImagesAdjustDial) -> Double { dial == .exposure ? 0.1 : dial.step }

    /// The dial's name (the command tables' labels; Sharpen uses its Effects title).
    static func label(_ dial: ImagesAdjustDial) -> String {
        let labels = ImagesCommandLabels.shared
        switch dial {
        case .exposure: return labels.label(command: "image.adjustments.exposure", param: "exposure")
        case .brightness: return labels.label(command: "image.adjustments.brightnessContrast", param: "brightness")
        case .contrast: return labels.label(command: "image.adjustments.brightnessContrast", param: "contrast")
        case .saturation: return labels.label(command: "image.adjustments.hueSaturation", param: "saturation")
        case .vibrance: return labels.label(command: "image.adjustments.vibrance", param: "vibrance")
        case .sharpen: return "Sharpen"
        }
    }

    static func lookName(_ look: ImagesAdjustLook) -> LocalizedStringKey {
        switch look {
        case .none: "None"
        case .warm: "Warm"
        case .cool: "Cool"
        case .mono: "Mono"
        }
    }

    /// The share of the ring's arc a value fills: toward its own end of the range (negative values the other way).
    static func share(_ dial: ImagesAdjustDial, _ value: Double) -> Double {
        let end = value >= 0 ? dial.range.upperBound : -dial.range.lowerBound
        return end > 0 ? min(1, abs(value) / end) : 0
    }

    /// Whether the looks row sits above the dials: never on a phone (it has a Looks page of its own); on a tabletop when
    /// it fits above the dials and the ruler in `available` (a caption line `labelLine` tall under each ring and tile),
    /// else it waits behind the Looks toggle.
    static func phoneLooksInline(tabletop: Bool, available: CGFloat, labelLine: CGFloat) -> Bool {
        guard tabletop else { return false }
        let controls = dialPadding + dialPaddingBottom + ring + 4 + labelLine + rowGap + SenkoAdjustRuler.rulerHeight
        let looks = tile + 4 + labelLine + rowGap
        return controls + looks <= available
    }

    /// A `micro` line (the dial and tile labels) at `typeSize`, uncapped: the labels themselves stop at `typeCap`, but the rule above reads the
    /// person's own size, so the accessibility sizes always give the flat half the looks row's room.
    @MainActor static func labelLine(_ typeSize: DynamicTypeSize) -> CGFloat {
        SenkoType.micro.uiFont(sizeCategory: UIContentSizeCategory(typeSize)).lineHeight.rounded(.up)
    }

    // MARK: Body

    var body: some View {
        Group {
            if model.adjustBlocked != nil {
                // Ruling 5: the reason and the way to the full list, no dead dials.
                VStack(alignment: .leading, spacing: 12) {
                    Label { Text("Select a photo or pixel layer to adjust it.") } icon: {
                        Image(systemName: "info.circle").senkoIcon(SenkoIconSize.inline)
                    }
                        .senkoType(.footnote).foregroundStyle(SenkoColor.secondary).fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine).accessibilityIdentifier("images.adjust.ineligible")
                    allAdjustmentsRow
                }
            } else if wide {
                wideBody
            } else {
                compactBody
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: tileTrigger, initial: true) { requestTiles() }
        // A fold or turn swaps the panel mid-drag: the last value lands as the drag's end.
        .onDisappear { endDrag() }
    }

    // MARK: Wide

    private var wideBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(ImagesAdjustDial.allCases, id: \.self) { dial in wideRow(dial) }
            HStack(spacing: 4) {
                sectionLabel("Looks")
                Spacer(minLength: 8)
                Button(action: allEffects) {
                    Label("All effects", systemImage: "camera.filters")
                }
                .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false, emberLabel: true))
                .dynamicTypeSize(...ImagesAdjustHeaderActions.typeCap)
                .accessibilityIdentifier("images.adjust.allEffects")
            }
            .padding(.top, 8)
            HStack(spacing: 4) {
                ForEach(ImagesAdjustLook.allCases, id: \.self) { look in lookTile(look) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 8)
            allAdjustmentsRow
        }
    }

    @ViewBuilder private func wideRow(_ dial: ImagesAdjustDial) -> some View {
        let value = model.adjust.values[dial]
        let name = Text(LocalizedStringKey(Self.label(dial)))
        let readout = Text(Self.valueText(dial, value)).senkoType(.caption).monospacedDigit().lineLimit(1)
            .padding(.horizontal, SenkoSpace.s6).frame(minWidth: 46, minHeight: 24)
            .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
            .accessibilityHidden(true)
        let slider = sliderView(dial, ruler: false)
        if typeSize >= .xxxLarge {
            VStack(alignment: .leading, spacing: 0) {
                HStack { name.senkoType(.body).foregroundStyle(SenkoColor.secondary); Spacer(minLength: SenkoSpace.s8); readout }
                    .accessibilityHidden(true)
                slider
            }
        } else {
            HStack(spacing: 8) {
                name.senkoType(.body).foregroundStyle(SenkoColor.secondary).lineLimit(1).senkoFit(.moderate)
                    .frame(width: 84, alignment: .leading).accessibilityHidden(true)
                slider
                readout
            }
        }
    }

    // MARK: Phone, landscape, tabletop

    @ViewBuilder private var compactBody: some View {
        if tabletop {
            let inline = Self.phoneLooksInline(tabletop: true, available: available, labelLine: Self.labelLine(typeSize))
            VStack(alignment: .leading, spacing: Self.rowGap) {
                if inline || model.adjustLooksOpen { looksRow }
                dialsPage
            }
        } else {
            // One page at a time. Both are laid out, the hidden one kept out of sight, touch and VoiceOver, so the
            // panel is the Dials page's height on either page and the canvas never jumps.
            let looks = model.adjustLooksOpen
            ZStack(alignment: .topLeading) {
                dialsPage.opacity(looks ? 0 : 1).allowsHitTesting(!looks).accessibilityHidden(looks)
                looksRow.opacity(looks ? 1 : 0).allowsHitTesting(looks).accessibilityHidden(!looks)
            }
        }
    }

    private var looksRow: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(ImagesAdjustLook.allCases, id: \.self) { look in lookTile(look) }
                allEffectsTile
            }
            .padding(.horizontal, 2).padding(.vertical, 3)
        }
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("images.adjust.looks.row")
    }

    private var dialsPage: some View {
        VStack(alignment: .leading, spacing: Self.rowGap) {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(ImagesAdjustDial.allCases, id: \.self) { dial in dialCell(dial) }
                    allAdjustmentsCell
                }
                .padding(.top, Self.dialPadding).padding(.bottom, Self.dialPaddingBottom)
            }
            .scrollIndicatorsFlash(onAppear: true)
            .accessibilityIdentifier("images.adjust.dials")
            sliderView(model.adjust.active, ruler: true)
        }
    }

    private func dialCell(_ dial: ImagesAdjustDial) -> some View {
        let value = model.adjust.values[dial]
        let active = model.adjust.active == dial, set = value != 0
        let tint = active ? SenkoColor.ember : SenkoColor.ember.opacity(0.6)
        let share = Self.share(dial, value)
        return Button { model.setActiveAdjust(dial) } label: {
            VStack(spacing: 4) {
                ZStack {
                    Circle().fill(active ? SenkoColor.ember.opacity(SenkoOpacity.toneFill) : Color.clear)
                    Circle().strokeBorder(active ? SenkoColor.ember : set ? tint : SenkoColor.line, lineWidth: SenkoBorder.strong)
                    // The value's share of its side of the range, clockwise from the top (negative: anticlockwise).
                    if set {
                        Circle().inset(by: 1).trim(from: 0, to: share)
                            .stroke(tint, style: StrokeStyle(lineWidth: SenkoBorder.strong, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .scaleEffect(x: value < 0 ? -1 : 1)
                    }
                    SenkoAdjustDialReadout(text: Self.valueText(dial, value), color: active ? SenkoColor.ember : SenkoColor.ink)
                }
                .frame(width: Self.ring, height: Self.ring)
                Text(LocalizedStringKey(Self.label(dial)))
                    .senkoType(.micro).foregroundStyle(active ? SenkoColor.ember : SenkoColor.secondary)
                    .lineLimit(1).fixedSize().dynamicTypeSize(...ImagesAdjustHeaderActions.typeCap)
            }
            .frame(minWidth: Self.cell).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(LocalizedStringKey(Self.label(dial))))
        .accessibilityValue(Self.valueText(dial, value))
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
        .accessibilityAdjustableAction { step(dial, $0) }
        .accessibilityIdentifier("images.adjust.dial.\(dial.rawValue)")
    }

    /// "All adjustments" closing the dial row (ruling 4): the same destination as the wide row.
    private var allAdjustmentsCell: some View {
        Button { model.adjustListOpen = true } label: {
            VStack(spacing: 4) {
                Image(systemName: "slider.horizontal.3").senkoIcon(SenkoIconSize.control, weight: .medium)
                    .foregroundStyle(SenkoColor.ember)
                    .frame(width: Self.ring, height: Self.ring)
                    .background(SenkoColor.raised, in: Circle())
                Text("All adjustments").senkoType(.micro).foregroundStyle(SenkoColor.secondary)
                    .dynamicTypeSize(...ImagesAdjustHeaderActions.typeCap)
                    .lineLimit(1).fixedSize()
            }
            .frame(minWidth: Self.cell).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("images.adjust.all")
    }

    /// "All effects" closing the phone's looks row (the wide header's button).
    private var allEffectsTile: some View {
        Button(action: allEffects) {
            VStack(spacing: 4) {
                Image(systemName: "camera.filters").senkoIcon(SenkoIconSize.large).foregroundStyle(SenkoColor.ember)
                    .frame(width: Self.tile, height: Self.tile)
                    .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
                Text("All effects").senkoType(.micro).foregroundStyle(SenkoColor.secondary).lineLimit(1).fixedSize()
                    .dynamicTypeSize(...ImagesAdjustHeaderActions.typeCap)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("images.adjust.allEffects")
    }

    // MARK: Shared pieces

    private func sliderView(_ dial: ImagesAdjustDial, ruler: Bool) -> some View {
        // VoiceOver and UI tests meet a system slider: the value text spoken, one nudge per swipe, each change final
        // (a full render).
        SenkoAdjustRuler(value: model.adjust.values[dial], range: dial.range, origin: dial.twoSided ? 0 : nil,
                         form: ruler ? .ruler : .slim, label: Text(LocalizedStringKey(Self.label(dial))),
                         valueText: Self.valueText(dial, model.adjust.values[dial]), nudge: Self.nudge(dial),
                         onSet: { model.setAdjust(dial, to: $0, final: true) },
                         onDrag: { moveDrag(dial, to: $0) }, onEnd: { endDrag() }, onStep: { step(dial, $0) })
            .accessibilityIdentifier(ruler ? "images.adjust.slider" : "images.adjust.dial.\(dial.rawValue)")
    }

    private func lookTile(_ look: ImagesAdjustLook) -> some View {
        let chosen = model.adjust.values.look == look
        let layer = model.snapshot.document?.activeLayer
        let image = layer.flatMap { model.adjustTiles.tile(look, layer: $0) ?? model.thumbnails.thumbnail(for: $0) }
        return Button { model.setAdjustLook(look) } label: {
            VStack(spacing: 4) {
                ZStack {
                    SenkoColor.raised
                    if let image { Image(decorative: image, scale: 3).resizable().scaledToFill() }
                }
                .frame(width: Self.tile, height: Self.tile)
                .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.sm))
                .overlay {
                    RoundedRectangle(cornerRadius: SenkoRadius.sm).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.hairline)
                }
                .padding(3)
                .overlay {
                    if chosen { RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.ember, lineWidth: SenkoBorder.strong) }
                }
                Text(Self.lookName(look)).senkoType(.micro, emphasis: chosen)
                    .foregroundStyle(chosen ? SenkoColor.ember : SenkoColor.secondary).lineLimit(1).fixedSize()
                    .dynamicTypeSize(...ImagesAdjustHeaderActions.typeCap)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(Self.lookName(look)))
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("images.adjust.look.\(look.rawValue)")
    }

    /// "All adjustments": today's list and forms (Invert first), on the panel's own second page.
    private var allAdjustmentsRow: some View {
        Button { model.adjustListOpen = true } label: {
            ImagesListRow(symbol: "slider.horizontal.3", title: Text("All adjustments"))
        }
        .buttonStyle(.plain).hoverEffect(.highlight)
        .accessibilityIdentifier("images.adjust.all")
    }

    private func sectionLabel(_ title: LocalizedStringKey) -> some View {
        Text(title).senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.secondary).accessibilityAddTraits(.isHeader)
    }

    // MARK: Actions

    /// VoiceOver's increment / decrement and the arrow keys: one nudge, final.
    private func step(_ dial: ImagesAdjustDial, _ direction: AccessibilityAdjustmentDirection) {
        let value = model.adjust.values[dial]
        switch direction {
        case .increment: model.setAdjust(dial, to: value + Self.nudge(dial), final: true)
        case .decrement: model.setAdjust(dial, to: value - Self.nudge(dial), final: true)
        @unknown default: break
        }
    }

    private func moveDrag(_ dial: ImagesAdjustDial, to value: Double) {
        if drag == nil {
            drag = ImagesAdjustDrag(dial: dial, values: model.adjust.values)
            if dial != model.adjust.active, !wide { model.setActiveAdjust(dial) }
            // A dial drag holds the autosave and the tiles with a hold of its own (a save mid-drag would disable the
            // panel; its end never releases a canvas gesture's hold).
            model.adjustDragBegan()
        }
        guard var current = drag, current.dial == dial else { return }
        _ = current.move(to: value, in: model)
        drag = current
    }

    private func endDrag() {
        guard var current = drag else { return }
        _ = current.release(in: model)
        drag = nil
        model.adjustDragEnded()
    }

    // MARK: Tiles

    private struct TileTrigger: Equatable {
        /// Another canvas drops the tiles (`adjustTiles.reset()`), even when the layer id and revision repeat.
        let canvas: UInt64?
        let layer: UInt64?
        let revision: UInt64
        let gesture: Int
        let eligible: Bool
    }

    /// The tiles ask again on another canvas, when the layer or the committed revision changes and when a gesture or
    /// dial drag starts or ends (`gestureTick`); pending dial values never ask (a tile shows the look on the committed
    /// layer).
    private var tileTrigger: TileTrigger {
        TileTrigger(canvas: model.snapshot.document?.canvasId, layer: model.snapshot.document?.activeLayer,
                    revision: model.snapshot.version.revision, gesture: model.gestureTick, eligible: model.adjustEligible)
    }

    private func requestTiles() { model.requestAdjustTiles() }
}

/// Reset, and Done (phone) or Apply (wide), in the Adjust panel's header; on a phone, the Looks toggle first (Dials ↔
/// Looks page; on a tabletop only when the looks row does not fit above the dials). Reset and Done are disabled while
/// nothing is pending; all are hidden on a layer the dials can't adjust.
struct ImagesAdjustHeaderActions: View {
    let model: ImagesEditorModel
    let wide: Bool
    var tabletop = false
    /// The tabletop panel's room for its content (as `ImagesAdjustPanel.available`).
    var available: CGFloat = .infinity

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if model.adjustEligible {
            // One row; on a narrow phone at a large text size, two rows, then one button per line (labels never cut).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 2) { looks; reset; done }
                VStack(alignment: .trailing, spacing: 0) { HStack(spacing: 2) { looks; reset }; done }
                VStack(alignment: .trailing, spacing: 0) { looks; reset; done }
            }
            .accessibilityShowsLargeContentViewer()
            // The header's buttons stop growing at xxLarge; the large content viewer shows them bigger on a long press.
            .dynamicTypeSize(...Self.typeCap)
        }
    }

    /// Where the header's buttons and the dial and tile labels stop growing (the rows scroll, the rings stay 44 pt).
    static let typeCap = DynamicTypeSize.xxLarge

    private var idle: Bool { !model.adjust.isPending || model.busy }

    @ViewBuilder private var looks: some View {
        if !wide, !model.adjustListOpen,
           !ImagesAdjustPanel.phoneLooksInline(tabletop: tabletop, available: available,
                                               labelLine: ImagesAdjustPanel.labelLine(typeSize)) {
            let open = model.adjustLooksOpen
            Button { model.adjustLooksOpen.toggle() } label: {
                Label("Looks", systemImage: "camera.filters")
            }
            // Open, the ember tint it had (`toneFilled`); closed, outlined with an ember label.
            .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false, dense: true, emberLabel: true, toneFilled: open))
            .accessibilityAddTraits(open ? [.isToggle, .isSelected] : .isToggle)
            .accessibilityValue(Text(open ? "On" : "Off"))
            .accessibilityIdentifier("images.adjust.looks")
        }
    }

    /// In the tool panel its icon alone, so the title, the buttons and Close share one line on a phone.
    private var reset: some View {
        Button { model.resetAdjust() } label: {
            if wide {
                Label("Reset", systemImage: "arrow.uturn.backward")
            } else {
                Image(systemName: "arrow.uturn.backward").accessibilityLabel("Reset")
            }
        }
        .buttonStyle(.senko(.secondary, size: wide ? .regular : .compact, fullWidth: false, dense: true, emberLabel: true))
        .disabled(idle)
        .accessibilityIdentifier("images.adjust.reset")
    }

    private var done: some View {
        Button { Task { await model.commitAdjust() } } label: {
            Label(wide ? "Apply" : "Done", systemImage: "checkmark")
        }
        .buttonStyle(.senko(.primary, size: wide ? .regular : .compact, fullWidth: false, dense: true))
        .disabled(idle)
        .accessibilityIdentifier("images.adjust.done")
    }
}
