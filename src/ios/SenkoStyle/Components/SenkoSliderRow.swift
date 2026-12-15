import SwiftUI

#if DEBUG
/// The slider control's own touch frame, for tests.
struct SenkoSliderTouchKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}
#endif

/// A labelled slider: the name leading, its formatted value trailing (both `footnote`, or `body` with `textRole: .body`
/// where a panel's rows were body size), then the track in a full 48 pt touch height.
struct SenkoSliderRow: View {
    let title: Text
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double?
    let format: (Double) -> String
    let onEditingChanged: (Bool) -> Void
    /// What VoiceOver calls the slider when the shown name is too short on its own ("Size" → "Brush size").
    let spokenTitle: Text?
    /// The name's and value's role: `footnote`, or `body` for the editors' panels.
    var textRole: SenkoType = .footnote
    /// `headline`'s plain (regular) form for the name and value (`withTextRole(.headline, plain: true)`).
    var textPlain = false
    /// False: the bare form, the track alone where a bar has no room for the name row (Photos' wide zoom, a layer's
    /// opacity beside Blend); VoiceOver still hears the name and value. Android's `showsLabel = false`.
    var showsLabel = true
    /// A field in place of the value text, where the person types an exact number (Videos' forms); VoiceOver still
    /// hears `format(value)` on the slider. Android's `valueField`. See `withValueField(text:focused:id:onSubmit:)`.
    private var valueField: ValueField?
    private struct ValueField {
        let text: Binding<String>
        let focused: FocusState<Bool>.Binding?
        let id: String?
        let onSubmit: () -> Void
    }
    /// The value field's metrics: at least a 44 wide, 32 tall tap target inside the row's name line, so a short value
    /// ("0") is still easy to tap.
    enum Metrics {
        static let valueFieldMinWidth: CGFloat = 44
        static let valueFieldMinHeight: CGFloat = 32
    }
    /// The fill runs from this value to the thumb, not from the track's start (a value either side of a centre: Videos'
    /// pan); the track then runs left to right in every language. Android's `fillFrom`.
    private var fillFrom: Double?
    /// The accessibility identifier of the slider itself (the element VoiceOver and UI tests adjust), where the row holds
    /// another element too (a value field). Android's `sliderTag`.
    private var sliderID: String?
    /// The centred form's resting value (see `init(_:value:in:origin:adjustStep:format:)`); nil: the system slider.
    private var origin: Double?
    private var adjustStep = 1.0
    @Environment(\.isEnabled) private var enabled

    init(_ title: LocalizedStringKey, value: Binding<Double>, in range: ClosedRange<Double>, step: Double? = nil,
         format: @escaping (Double) -> String, onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
        self.title = Text(title); _value = value; self.range = range; self.step = step
        self.format = format; self.onEditingChanged = onEditingChanged; spokenTitle = nil
    }

    /// The same row with a name that is already localized or is the data's own (a Home accessory's characteristic),
    /// shown as written.
    init(verbatim title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double? = nil,
         format: @escaping (Double) -> String, onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
        self.title = Text(verbatim: title); _value = value; self.range = range; self.step = step
        self.format = format; self.onEditingChanged = onEditingChanged; spokenTitle = nil
    }

    /// The same row, read by VoiceOver as `spokenAs`.
    init(_ title: LocalizedStringKey, spokenAs: LocalizedStringKey, value: Binding<Double>, in range: ClosedRange<Double>,
         step: Double? = nil, format: @escaping (Double) -> String, onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
        self.title = Text(title); _value = value; self.range = range; self.step = step
        self.format = format; self.onEditingChanged = onEditingChanged; spokenTitle = Text(spokenAs)
    }

    /// The centred form, for a value either side of `origin` (Photos' straighten, −45…45°): a 4 `line` track, a 2 × 14
    /// `secondary` tick at `origin`, an ember fill from `origin` to the value and a 24 `paper` knob ringed in ember. A
    /// touch sets the value where it lands and a drag follows the finger; the track runs left to right in every
    /// language (the value's sign is physical). VoiceOver adjusts by `adjustStep`.
    init(_ title: LocalizedStringKey, value: Binding<Double>, in range: ClosedRange<Double>, origin: Double,
         adjustStep: Double, format: @escaping (Double) -> String) {
        self.init(title, value: value, in: range, format: format)
        self.origin = origin; self.adjustStep = adjustStep
    }

    /// The bare form (`showsLabel` false).
    func hidingLabel() -> SenkoSliderRow {
        var row = self
        row.showsLabel = false
        return row
    }

    /// The same row with a typed-value field in place of the value text (`valueField`): `text` in the row's text role
    /// with tabular figures, trailing, at least `Metrics.valueFieldMinWidth` × `valueFieldMinHeight`, `ink` while
    /// focused and `secondary` otherwise, on the numbers keyboard with no autocorrection. `focused` binds its focus;
    /// `id` is the field's accessibility identifier; `onSubmit` runs on Return. VoiceOver hears the row's name and
    /// "Type an exact value".
    func withValueField(text: Binding<String>, focused: FocusState<Bool>.Binding? = nil, id: String? = nil,
                        onSubmit: @escaping () -> Void = {}) -> SenkoSliderRow {
        var row = self
        row.valueField = ValueField(text: text, focused: focused, id: id, onSubmit: onSubmit)
        return row
    }

    @ViewBuilder private func typedValue(_ field: ValueField) -> some View {
        let isFocused = field.focused?.wrappedValue ?? false
        let base = TextField(text: field.text) { spokenTitle ?? title }
            .senkoType(textRole, plain: textPlain).monospacedDigit()
            .multilineTextAlignment(.trailing).fixedSize()
            .frame(minWidth: Metrics.valueFieldMinWidth, minHeight: Metrics.valueFieldMinHeight, alignment: .trailing)
            .foregroundStyle(isFocused ? SenkoColor.ink : SenkoColor.secondary)
            .keyboardType(.numbersAndPunctuation).autocorrectionDisabled().textInputAutocapitalization(.never)
            .onSubmit(field.onSubmit)
            .accessibilityLabel(spokenTitle ?? title).accessibilityHint(Text("Type an exact value"))
            .modifier(SenkoOptionalIdentifier(id: field.id))
        if let focused = field.focused { base.focused(focused) } else { base }
    }

    /// The same row with its fill from `origin` to the thumb (`fillFrom`); nil keeps the usual fill.
    func fillingFrom(_ origin: Double?) -> SenkoSliderRow {
        var row = self
        row.fillFrom = origin
        return row
    }

    /// The same row with `id` on the slider itself (`sliderID`).
    func sliderIdentifier(_ id: String) -> SenkoSliderRow {
        var row = self
        row.sliderID = id
        return row
    }

    /// The same row with its name and value in `role` (`body` for the editors' panels); `plain` is `headline`'s
    /// regular form (Photos' Levels and Curves, which were 17 regular).
    func withTextRole(_ role: SenkoType, plain: Bool = false) -> SenkoSliderRow {
        var row = self
        row.textRole = role
        row.textPlain = plain
        return row
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s0) {
            if showsLabel {
                HStack {
                    title.senkoType(textRole, plain: textPlain).foregroundStyle(SenkoColor.ink)
                    Spacer(minLength: SenkoSpace.s8)
                    if let valueField {
                        typedValue(valueField)
                    } else {
                        Text(format(value)).senkoType(textRole, plain: textPlain).monospacedDigit().foregroundStyle(SenkoColor.secondary)
                    }
                }
            }
            if let origin {
                SenkoCentredTrack(value: $value, range: range, origin: origin)
                    .frame(height: SenkoControl.Slider.touchHeight)
                    .sliderTouchAnchor()
            } else {
                Group {
                    if let step { Slider(value: $value, in: range, step: step, onEditingChanged: onEditingChanged) }
                    else { Slider(value: $value, in: range, onEditingChanged: onEditingChanged) }
                }
                // `fillFrom`: the system fill is cleared and the track under it fills from that value to the thumb.
                .tint(fillFrom == nil ? SenkoColor.ember : .clear)
                .background {
                    if let fillFrom {
                        SenkoFillFromTrack(value: min(range.upperBound, max(range.lowerBound, value)), origin: fillFrom, range: range)
                    }
                }
                .modifier(SenkoLeftToRight(on: fillFrom != nil))
                .frame(minHeight: SenkoControl.Slider.touchHeight)
                .sliderTouchAnchor()
                .accessibilityLabel(spokenTitle ?? title).accessibilityValue(format(value))
                .modifier(SenkoOptionalIdentifier(id: sliderID))
            }
        }
        .opacity(enabled ? 1 : SenkoOpacity.disabled)
        .modifier(SenkoCentredAccessibility(on: origin != nil, title: spokenTitle ?? title, value: format(value)) { up in
            value = min(range.upperBound, max(range.lowerBound, value + (up ? adjustStep : -adjustStep)))
        })
    }
}

/// The centred form's track: the fill runs from `origin` to the value, the tick marks `origin`.
private struct SenkoCentredTrack: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let origin: Double

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width, span = max(range.upperBound - range.lowerBound, .ulpOfOne)
            let at = { (v: Double) in CGFloat((min(range.upperBound, max(range.lowerBound, v)) - range.lowerBound) / span) * width }
            let x = at(value), mid = at(origin)
            ZStack(alignment: .leading) {
                Capsule().fill(SenkoColor.line).frame(height: 4)
                Capsule().fill(SenkoColor.ember).frame(width: abs(x - mid), height: 4).offset(x: min(x, mid))
                Rectangle().fill(SenkoColor.secondary).frame(width: 2, height: 14).offset(x: mid - 1)
                Circle().fill(SenkoColor.paper).overlay(Circle().strokeBorder(SenkoColor.ember, lineWidth: SenkoBorder.strong))
                    .frame(width: 24, height: 24).offset(x: x - 12)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let fraction = min(1, max(0, drag.location.x / max(width, 1)))
                value = range.lowerBound + Double(fraction) * span
            })
        }
        // A physical value (an angle on the image): its low end on the left in every language.
        .keepsLeftToRight()
    }
}

/// The `fillFrom` track under a cleared system slider: the whole line in `line`, ember from the origin to the value. The
/// thumb travels between half a thumb in from each end, as the system slider's does.
private struct SenkoFillFromTrack: View {
    let value: Double
    let origin: Double
    let range: ClosedRange<Double>
    /// Half the system thumb: where its centre stops at each end of the track.
    private static let thumbInset: CGFloat = 14

    var body: some View {
        GeometryReader { proxy in
            let usable = max(0, proxy.size.width - 2 * Self.thumbInset)
            let span = max(range.upperBound - range.lowerBound, .ulpOfOne)
            let at = { (v: Double) in min(1, max(0, (v - range.lowerBound) / span)) }
            let low = min(at(origin), at(value)), high = max(at(origin), at(value))
            let track = SenkoControl.Slider.drawnTrack
            ZStack(alignment: .leading) {
                Capsule().fill(SenkoColor.line).frame(height: track)
                Capsule().fill(SenkoColor.ember)
                    .frame(width: max(track, usable * (high - low)), height: track)
                    .offset(x: Self.thumbInset + usable * low - (high == low ? track / 2 : 0))
            }
            .frame(maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }
}

/// A physical axis (the mixer's pan: the left speaker on the left) does not mirror.
private struct SenkoLeftToRight: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.keepsLeftToRight() } else { content }
    }
}

private struct SenkoOptionalIdentifier: ViewModifier {
    let id: String?
    func body(content: Content) -> some View {
        if let id { content.accessibilityIdentifier(id) } else { content }
    }
}

/// The centred form is one adjustable element (the system slider speaks for itself in the other forms).
private struct SenkoCentredAccessibility: ViewModifier {
    let on: Bool
    let title: Text
    let value: String
    let adjust: (Bool) -> Void

    func body(content: Content) -> some View {
        if on {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title)
                .accessibilityValue(value)
                .accessibilityAdjustableAction { adjust($0 == .increment) }
        } else {
            content
        }
    }
}

private extension View {
    /// Reports the slider's touch frame to tests; nothing in a release build.
    @ViewBuilder func sliderTouchAnchor() -> some View {
        #if DEBUG
        anchorPreference(key: SenkoSliderTouchKey.self, value: .bounds) { $0 }
        #else
        self
        #endif
    }
}
