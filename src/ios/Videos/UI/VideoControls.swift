import SwiftUI
import UIKit

// The Videos forms' control language (spec §4.5), built on the editors' kit (EditorKit/EditorControls.swift): slider rows
// for continuous values, Office swatches with Custom… and the eyedropper for colors, toggles, one menu style, and
// timecode fields with frame steppers for exact frames. Test ids: `videos.form.<command>.<param>`.

/// Values as the slider rows show them: the number in the person's locale, then its unit.
enum VideoValueFormat {
    /// Decimals follow the step: whole steps show whole numbers, 0.5 and 0.1 one decimal, finer steps two.
    static func decimals(step: Double?) -> Int {
        guard let step, step > 0 else { return 1 }
        if step >= 1 { return 0 }
        if step >= 0.1 { return 1 }
        return 2
    }

    /// `-6.5 dB`, `5.0 s`, `72 px`, `50%`, `90°`, `2×`.
    static func text(_ value: Double, step: Double?, unit: String?) -> String {
        let number = value.formatted(.number.precision(.fractionLength(decimals(step: step))).grouping(.never))
        guard let unit, !unit.isEmpty else { return number }
        return ["%", "°", "×"].contains(unit) ? number + unit : number + "\u{00A0}" + unit
    }

    /// The value on the step's grid, inside the range.
    static func snapped(_ value: Double, range: ClosedRange<Double>, step: Double?) -> Double {
        var next = min(range.upperBound, max(range.lowerBound, value))
        if let step, step > 0 { next = min(range.upperBound, max(range.lowerBound, (next / step).rounded() * step)) }
        return next
    }

    /// The number at the start of typed text (`-12.5`, `−3`, `250 %`, `1,5` in a comma locale); nil when there is none.
    static func number(_ raw: String) -> Double? {
        var text = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "−", with: "-")
        if let separator = Locale.current.decimalSeparator, separator != "." { text = text.replacingOccurrences(of: separator, with: ".") }
        guard let match = text.range(of: #"^[+-]?([0-9]+(\.[0-9]*)?|\.[0-9]+)"#, options: .regularExpression) else { return nil }
        return Double(text[match]).flatMap { $0.isFinite ? $0 : nil }
    }

    /// Pan: `Center`, `30 L`, `30 R`.
    static func pan(_ value: Double) -> String {
        let amount = Int(abs(value).rounded())
        if amount == 0 { return AppLocalized("Center (point)") }
        return value < 0 ? AppLocalized("\(amount) L") : AppLocalized("\(amount) R")
    }
}

/// Colors as the engine stores them: `#RRGGBB` (color clips, titles) or `[r, g, b, a]` in 0…1 (effect parameters).
enum VideoColor {
    /// Senko's ember: the one default for new color clips and titles (the adapter's `EMBER` too).
    static let defaultHex = "#AA421D"

    static func color(hex: String) -> Color {
        let digits = hex.trimmingCharacters(in: .whitespaces).drop { $0 == "#" }
        guard digits.count == 6 || digits.count == 8, let bits = UInt64(digits, radix: 16) else { return color(hex: defaultHex) }
        let rgb = digits.count == 8 ? bits >> 8 : bits
        // style: exception (Document and canvas content: a colour clip's or title's own colour, from the project)
        return Color(.sRGB, red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }

    static func hex(_ color: Color) -> String {
        let c = components(color)
        return String(format: "#%02X%02X%02X", Int((c[0] * 255).rounded()), Int((c[1] * 255).rounded()), Int((c[2] * 255).rounded()))
    }

    /// Whether `color` is one of the Office swatches (EditorSwatchRow.standard).
    static func isStandard(_ color: Color) -> Bool { EditorSwatchRow.standard.map(hex).contains(hex(color)) }

    static func color(rgba: [VideoJSON]) -> Color {
        guard rgba.count >= 3 else { return .white }
        // style: exception (Document and canvas content: an effect parameter's colour value, from the engine)
        return Color(.sRGB, red: rgba[0].double, green: rgba[1].double, blue: rgba[2].double, opacity: rgba.count > 3 ? rgba[3].double : 1)
    }

    static func rgba(_ color: Color) -> VideoJSON { .array(components(color).map { .number(($0 * 10_000).rounded() / 10_000) }) }

    /// sRGB red, green, blue and alpha in 0…1.
    static func components(_ color: Color) -> [Double] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b, a].map { min(1, max(0, Double($0))) }
    }
}

/// Exact frames as timecode: `HH:MM:SS:FF` (the rate's nominal frames per second), a leading sign for signed values.
enum VideoTimecode {
    static func text(frames: Int64, fps: Int64, signed: Bool = false) -> String {
        let rate = max(1, fps), total = abs(frames)
        let seconds = total / rate
        let body = String(format: "%02lld:%02lld:%02lld:%02lld", seconds / 3_600, seconds / 60 % 60, seconds % 60, total % rate)
        if frames < 0 { return "−" + body }
        return signed ? "+" + body : body
    }

    /// `HH:MM:SS:FF`, `MM:SS:FF`, `SS:FF` or a plain frame count, with an optional sign; nil when it isn't one.
    static func frames(_ raw: String, fps: Int64) -> Int64? {
        var text = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "−", with: "-")
        var sign: Int64 = 1
        if text.hasPrefix("-") { sign = -1; text.removeFirst() } else if text.hasPrefix("+") { text.removeFirst() }
        let parts = text.split(separator: ":", omittingEmptySubsequences: false).map { Int64($0) }
        guard !parts.isEmpty, parts.count <= 4, parts.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
        let values = parts.compactMap { $0 }
        if values.count == 1 { return sign * values[0] }
        let rate = max(1, fps)
        var weights: [Int64] = [1, rate, rate * 60, rate * 3_600]
        weights = Array(weights.prefix(values.count).reversed())
        var total: Int64 = 0
        for (value, weight) in zip(values, weights) {
            let (product, overflow) = value.multipliedReportingOverflow(by: weight)
            guard !overflow else { return nil }
            let (sum, more) = total.addingReportingOverflow(product)
            guard !more else { return nil }
            total = sum
        }
        return sign * total
    }
}

/// One choice of a `VideoMenuRow`.
struct VideoMenuOption: Identifiable {
    let value: String
    let text: Text
    var id: String { value }
    init(_ value: String, _ label: LocalizedStringKey) { self.value = value; text = Text(label) }
    init(_ value: String, verbatim: String) { self.value = value; text = Text(verbatim: verbatim) }
}

/// The one menu style: the label leading, the current choice in ember with a chevron trailing; the menu checks the choice.
/// When the label and the choice don't fit side by side (German "Verfolgung" · "Position, Skalierung und Drehung"), the
/// choice moves under the label on up to two lines, never cut in the middle.
// style: exception (System alerts, menus and lists: a system Menu holding an inline Picker; its label row is on tokens)
struct VideoMenuRow: View {
    let title: LocalizedStringKey
    let options: [VideoMenuOption]
    @Binding var selection: String
    let id: String
    /// The glyph before the label, so the row never reads as bare text. Pass the one that fits the setting.
    var symbol = "slider.horizontal.3"

    private var name: some View {
        // Not a Label: at its own size in a list row, a Label gives its title no width.
        HStack(spacing: SenkoSpace.s8) {
            Image(systemName: symbol).foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
            Text(title)
        }
        .senkoType(.body).foregroundStyle(SenkoColor.ink)
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: SenkoSpace.s8) {
                name.lineLimit(1).fixedSize()
                Spacer(minLength: SenkoSpace.s8)
                menu(lines: 1).fixedSize()
            }
            VStack(alignment: .leading, spacing: 0) {
                name.padding(.top, SenkoSpace.s6)
                menu(lines: 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // The menu is a full touch target by itself: with a list's own insets too, two rows fill a folded panel.
        .listRowInsets(.vertical, SenkoSpace.s4)
    }

    private var chosen: Text { options.first { $0.value == selection }?.text ?? Text(verbatim: selection) }

    private func menu(lines: Int) -> some View {
        Menu {
            Picker(selection: $selection) {
                ForEach(options) { option in option.text.tag(option.value) }
            } label: { Text(title) }
                .pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: SenkoSpace.s4) {
                chosen.lineLimit(lines).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.up.chevron.down").senkoIcon(SenkoIconSize.small, weight: .semibold).accessibilityHidden(true)
            }
            .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ember)
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(Text(title))
        .accessibilityValue(chosen)
        .accessibilityIdentifier(id)
    }
}

/// A toggle row with the ember track.
struct VideoToggleRow: View {
    let title: LocalizedStringKey
    @Binding var isOn: Bool
    let id: String
    var body: some View {
        Toggle(isOn: $isOn) { Text(title).senkoType(.body) }
            .tint(SenkoColor.ember).frame(minHeight: 44).listRowInsets(.vertical, SenkoSpace.s4).accessibilityIdentifier(id)
    }
}

/// Text typed in a field and not yet committed, and what the field showed when it took the keys. It is in the form's drafts,
/// so the field in another host (a layout change moves the form) shows it and carries on.
struct VideoTyping: Equatable {
    let text: String
    let shown: String
}

/// A slider row over a number: label · ember track · value and unit, as EditorSliderRow draws it, snapped to the step.
/// The value is also a field: tap it to type an exact number, kept within `limit` (the hard range; the slider's own range
/// when nil). The track covers `range`, widened to include a value outside it (a 250 % scale, a 720° rotation), and holds
/// still while it is dragged. Leaving the field with the text it showed, or with the same value, writes nothing.
/// `origin`: a bipolar value (pan) fills from there rather than from the track's start. Drawn by `SenkoSliderRow` (body
/// text, `withValueField` for the typed value, `fillingFrom` for the bipolar fill).
// style: exception (Style composition: one SenkoSliderRow with its typed-value field; draws nothing of its own)
struct VideoSliderControl: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double?
    var unit: String?
    var format: ((Double) -> String)?
    var limit: ClosedRange<Double>?
    var origin: Double?
    let id: String
    /// Set: the value is written here once per change, on release (a drag), on a typed value, or a moment after a change
    /// with no drag (VoiceOver's adjust), never while the thumb moves.
    var onCommit: ((Double) -> Void)?
    /// A drag starts (true) or ends (false; after its release's `onCommit`).
    var onDrag: ((Bool) -> Void)? = nil
    @State private var gate = VideoReleaseGate()
    @State private var pendingCommit: Task<Void, Never>?
    @State private var typing = ""
    /// What the field showed when it took focus: leaving it with that text writes nothing (Android's `shownAtFocus`).
    @State private var shownAtFocus = ""
    /// The track while a drag runs, so it never changes under the finger.
    @State private var frozen: ClosedRange<Double>?
    @FocusState private var focused: Bool
    @Environment(\.videoFormDrafts) private var drafts
    @Environment(\.videoFormDraftSession) private var session
    @Environment(\.videoFormOwner) private var owner
    @Environment(\.videoFormFieldLeft) private var wasLeft
    /// The field is taking the keyboard back after a layout change: its restored text is kept, not reset.
    @State private var restoring = false
    private var typingKey: String { VideoFormDrafts.typingKey(session, id, owner: owner) }
    @State private var fieldID = UUID()

    private var model: VideoSliderModel { VideoSliderModel(range: range, step: step, limit: limit) }
    private func shown(_ number: Double) -> String { format?(number) ?? VideoValueFormat.text(number, step: step, unit: unit) }

    var body: some View {
        let track = frozen ?? model.track(value)
        let row = SenkoSliderRow(title, value: slider(track), in: track, step: step, format: shown, onEditingChanged: dragging)
        // A bipolar track is a physical axis (the mixer's pan: left speaker on the left), so it doesn't mirror;
        // one-sided tracks mirror as the system slider does.
        row.withTextRole(.body).fillingFrom(origin).sliderIdentifier(id)
            .withValueField(text: $typing, focused: $focused, id: id + ".value", onSubmit: commit)
        .onAppear {
            if let draft = drafts?.typing(typingKey, as: VideoTyping.self) {
                typing = draft.text; shownAtFocus = draft.shown; restoring = true
                Task { @MainActor in
                    // The keyboard comes back here unless another field already took it.
                    try? await Task.sleep(for: .milliseconds(150)); if !(drafts?.anyFocused ?? false) { focused = true }
                    // The keyboard went elsewhere: the text stays shown, and the field follows the value again.
                    try? await Task.sleep(for: .milliseconds(300)); if !focused { restoring = false }
                }
            } else { typing = shown(value) }
        }
        .onChange(of: value) { _, next in if !focused && !restoring { typing = shown(next) } }
        // Only text that differs from what the field showed is a draft (the same text writes nothing on commit either).
        .onChange(of: typing) { _, text in if focused { keep(text) } }
        .onChange(of: typingKey) { old, _ in
            drafts?.setFocused(old, fieldID, false)
            typing = shown(value); shownAtFocus = typing; focused = false; restoring = false
        }
        .onChange(of: drafts?.wanted) { _, wanted in if wanted?.key == typingKey { focused = true } }
        .onDisappear { drafts?.setFocused(typingKey, fieldID, false) }
        .onChange(of: focused) { _, now in
            drafts?.setFocused(typingKey, fieldID, now)
            if now, restoring || drafts?.typing(typingKey, as: VideoTyping.self) != nil { restoring = false; return }
            if now { typing = VideoValueFormat.text(value, step: step, unit: nil); shownAtFocus = typing } else { left() }
        }
        .id(VideoFormDrafts.typingKey(session, id))
    }

    private func dragging(_ editing: Bool) {
        frozen = editing ? (frozen ?? model.track(value)) : nil
        if editing { onDrag?(true) }
        defer { if !editing { onDrag?(false) } }
        guard let onCommit else { return }
        if editing { pendingCommit?.cancel(); gate.began(value) } else if let next = gate.ended(value) { onCommit(next) }
    }

    /// A change with no drag around it: written once the changes stop (a drag starting cancels it).
    private func commitLater() {
        guard let onCommit else { return }
        pendingCommit?.cancel()
        pendingCommit = Task { @MainActor in
            try? await Task.sleep(for: .seconds(VideosModel.titleDebounce))
            guard !Task.isCancelled, !gate.dragging else { return }
            onCommit(value)
        }
    }

    private func slider(_ track: ClosedRange<Double>) -> Binding<Double> {
        let step = step
        return Binding(get: { min(track.upperBound, max(track.lowerBound, value)) },
                       set: { next in
                           let snapped = VideoValueFormat.snapped(next, range: track, step: step)
                           if snapped != value { value = snapped; if gate.changed() { commitLater() } }
                       })
    }

    /// The keyboard went. What was typed is committed once this update is done (the layout has its new mode), unless it goes on
    /// (`fieldWasLeft`).
    private func left() {
        guard let drafts, drafts.typing(typingKey, as: VideoTyping.self) != nil else { return commit() }
        // An alert may be gone again by the time this is looked at.
        guard wasLeft() else { return }
        let key = typingKey
        Task { @MainActor in
            await Task.yield(); await Task.yield()
            if !focused, wasLeft(), key == typingKey, drafts.typing(key, as: VideoTyping.self) != nil { commit() }
        }
    }

    /// A typed number lands within the hard range; the text it showed, anything not a number or the same value writes
    /// nothing. Neither does text that isn't in the drafts any more: it was ended there, for what it was typed for.
    private func commit() {
        let pending = drafts.map { $0.typing(typingKey, as: VideoTyping.self) != nil } ?? true
        drafts?.setTyping(typingKey, nil as VideoTyping?)
        if pending { _ = write(typing, shown: shownAtFocus, over: value) }
        typing = shown(value)
    }

    /// The text goes into the form's drafts with the way to commit it, for a form that closes, or applies, without this field.
    private func keep(_ text: String) {
        guard text != shownAtFocus else { drafts?.setTyping(typingKey, nil as VideoTyping?); return }
        let shown = shownAtFocus, current = value
        drafts?.setTyping(typingKey, VideoTyping(text: text, shown: shown)) { write(text, shown: shown, over: current) }
    }

    /// False: the text isn't a number.
    private func write(_ text: String, shown: String, over current: Double) -> Bool {
        guard VideoValueFormat.number(text) != nil else { return false }
        if let next = model.commit(typed: text, shown: shown, current: current) { value = next; onCommit?(next) }
        return true
    }
}

/// A Clip list slider: label, track and the value (typed exactly in its field), seeded from the project and written
/// once when the drag ends (`VideoSliderControl.onCommit`), to the clip the drag started on (a selection that changes
/// mid-drag never takes the write). It is off while the editor would refuse the write (`VideosModel.editsRefused`), and
/// shows the project's value again once each piece of work settles (`workSettled`), so a refused or failed write never
/// leaves the thumb where it was dragged. An edit from elsewhere (Undo, a form) moves it, except mid-drag.
// style: exception (Style composition: composes SenkoSliderRow through VideoSliderControl (this file), the Videos slider row wrapper; draws no control look of its own)
struct VideoClipValueSlider: View {
    let model: VideosModel
    let title: LocalizedStringKey
    let current: Double
    /// The selected clip's id.
    let clip: VideoJSON
    let range: ClosedRange<Double>
    let limit: ClosedRange<Double>
    let step: Double
    let unit: String
    let id: String
    /// Writes a value to a clip (its id).
    let commit: (Double, VideoJSON) -> Void
    @State private var value = 0.0
    /// The clip the current drag started on; nil between drags.
    @State private var dragClip: VideoJSON?

    var body: some View {
        VideoSliderControl(title: title, value: $value, range: range, step: step, unit: unit, limit: limit, id: id,
                           onCommit: { commit($0, dragClip ?? clip) },
                           onDrag: { editing in
                               if editing { dragClip = clip; return }
                               // The selection moved during the drag: show the clip now selected (the write went to the other).
                               if dragClip != clip { value = current }
                               dragClip = nil
                           })
            .environment(\.videoFormOwner, "\(clip.int)")
            .disabled(model.editsRefused)
            .onChange(of: current, initial: true) { _, next in if dragClip == nil { value = next } }
            .onChange(of: model.workSettled) { if dragClip == nil { value = current } }
    }
}

/// When a slider writes its value (`VideoSliderControl.onCommit`): changes during a drag are held, and the release writes
/// the last one if the drag moved it; a change with no drag around it is written (after a pause, by the slider).
struct VideoReleaseGate: Equatable {
    private var start: Double?
    var dragging: Bool { start != nil }
    mutating func began(_ value: Double) { if start == nil { start = value } }
    /// A change: true when it came with no drag (the caller writes it later).
    func changed() -> Bool { start == nil }
    /// The drag ended at `value`: the value to write, nil when it ends where it began.
    mutating func ended(_ value: Double) -> Double? {
        defer { start = nil }
        guard let start, start != value else { return nil }
        return value
    }
}

/// The slider's rules, pure so they are unit-tested. Twin of Android `VideoSliderModel`.
struct VideoSliderModel {
    let range: ClosedRange<Double>
    let step: Double?
    var limit: ClosedRange<Double>?

    var bounds: ClosedRange<Double> { limit ?? range }
    /// The track: the range, widened to the current value.
    func track(_ value: Double) -> ClosedRange<Double> {
        let current = min(bounds.upperBound, max(bounds.lowerBound, value))
        return min(range.lowerBound, current)...max(range.upperBound, current)
    }
    /// The value `typed` commits, or nil for no write (the text it showed, not a number, or the same value).
    func commit(typed: String, shown: String, current: Double) -> Double? {
        if typed.trimmingCharacters(in: .whitespaces) == shown.trimmingCharacters(in: .whitespaces) { return nil }
        guard let number = VideoValueFormat.number(typed) else { return nil }
        let next = VideoValueFormat.snapped(number, range: bounds, step: step)
        return next == current ? nil : next
    }
    /// A bipolar fill's ends as fractions of the track (0…1): from the origin to the value, whichever is first.
    static func fill(value: Double, origin: Double, track: ClosedRange<Double>) -> ClosedRange<Double> {
        let span = max(track.upperBound - track.lowerBound, .ulpOfOne)
        func at(_ x: Double) -> Double { min(1, max(0, (x - track.lowerBound) / span)) }
        let a = at(origin), b = at(value)
        return min(a, b)...max(a, b)
    }
}

/// What a bipolar (pan) track draws, as fractions of its width: the whole line inactive, and the active part from the
/// origin to the value, so both sides of the centre show whatever the value.
enum VideoBipolarTrack {
    static func segments(value: Double, origin: Double, track: ClosedRange<Double>) -> (inactive: ClosedRange<Double>, active: ClosedRange<Double>) {
        (0...1, VideoSliderModel.fill(value: value, origin: origin, track: track))
    }
}

/// A color: the label and the current color, then the Office swatches, the eyedropper (it arms the monitor: the next tap
/// on the paused preview picks the color there) and Custom… (the system picker). No hex field.
struct VideoColorRow: View {
    let title: LocalizedStringKey
    @Binding var color: Color
    let model: VideosModel
    let id: String
    @Environment(\.videoFormDrafts) private var drafts
    @Environment(\.videoFormHost) private var host
    @State private var rowID = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s2) {
            HStack(spacing: SenkoSpace.s8) {
                Text(title).senkoType(.body)
                Spacer(minLength: SenkoSpace.s8)
                // The ring marks a swatch; a custom color (Custom…, the eyedropper) shows here.
                if !VideoColor.isStandard(color) {
                    RoundedRectangle(cornerRadius: SenkoRadius.sm).fill(color)
                        .overlay { RoundedRectangle(cornerRadius: SenkoRadius.sm).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular) }
                        .frame(width: 28, height: 20).accessibilityHidden(true)
                }
            }
            EditorSwatchRow(color: $color, swatches: EditorSwatchRow.standard, allowsOpacity: false, sampling: sampling,
                            eyedropperID: id + ".eyedropper")
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier(id)
        .onAppear {
            drafts?.setShown("colorRow." + id, rowID, true)
            // Armed in the other host (a layout change moved the form): picks go to this row from now on.
            if model.samplingID == id { arm() }
        }
        .onDisappear {
            drafts?.setShown("colorRow." + id, rowID, false)
            guard model.samplingID == id else { return }
            // A row gone from the host the editor shows ends its eyedropper. One whose host is no longer shown (moved by a
            // layout change, hidden by another tab) keeps it, and a closing form ends it itself (VideosModel.formChanged).
            let host = host, drafts = drafts
            Task { @MainActor in
                await Task.yield(); await Task.yield()
                if model.samplingID == id, model.formHostIsLive(host), !(drafts?.isShown("colorRow." + id) ?? false) { model.endSampling() }
            }
        }
    }

    private func arm() {
        let target = $color
        model.beginSampling(id) { picked in target.wrappedValue = Color(picked) }
    }
    private var sampling: Binding<Bool> {
        let id = id, model = model, arm = arm
        return Binding(get: { model.samplingID == id }, set: { on in if on { arm() } else { model.endSampling() } })
    }
}

/// An exact frame or time: the label, then a timecode field between a frame back and a frame forward, and (given the
/// playhead) Use playhead. Typing accepts `HH:MM:SS:FF`, shorter timecode or a frame count.
struct VideoTimecodeField: View {
    let title: LocalizedStringKey
    @Binding var frames: Int64
    let range: ClosedRange<Int64>
    let fps: Int64
    var signed = false
    var playhead: Int64?
    let id: String
    @State private var text = ""
    /// What the field showed when it took focus: leaving it with that text writes nothing.
    @State private var shownAtFocus = ""
    @FocusState private var focused: Bool
    @Environment(\.videoFormDrafts) private var drafts
    @Environment(\.videoFormDraftSession) private var session
    @Environment(\.videoFormOwner) private var owner
    @Environment(\.videoFormFieldLeft) private var wasLeft
    /// The field is taking the keyboard back after a layout change: its restored text is kept, not reset.
    @State private var restoring = false
    private var typingKey: String { VideoFormDrafts.typingKey(session, id, owner: owner) }
    @State private var fieldID = UUID()
    private var shown: String { VideoTimecode.text(frames: frames, fps: fps, signed: signed) }

    var body: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s6) {
            Text(title).senkoType(.body)
            HStack(spacing: SenkoSpace.s8) {
                step(-1, symbol: "minus", label: "Previous frame", suffix: "previous")
                SenkoField(title, focused: focused, showsLabel: false) {
                    TextField(title, text: $text)
                        .senkoType(.headline, plain: true).monospacedDigit().multilineTextAlignment(.center)
                        .keyboardType(.numbersAndPunctuation).keepsLeftToRight().autocorrectionDisabled().textInputAutocapitalization(.never)
                        .focused($focused).onSubmit(commit)
                        .accessibilityLabel(Text(title)).accessibilityValue(Text(verbatim: VideoTimecode.text(frames: frames, fps: fps, signed: signed)))
                        .accessibilityIdentifier(id)
                }
                step(1, symbol: "plus", label: "Next frame", suffix: "next")
            }
            if let playhead {
                Button { set(playhead) } label: {
                    Label("Use playhead", systemImage: "arrow.down.to.line").senkoType(.body, emphasis: true)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                // An explicit style would keep a disabled button ember: dim it to the secondary ink instead.
                .foregroundStyle(!range.contains(playhead) || playhead == frames ? SenkoColor.secondary.opacity(0.6) : SenkoColor.ember)
                .disabled(!range.contains(playhead) || playhead == frames).accessibilityIdentifier(id + ".playhead")
            }
        }
        .onAppear {
            guard let draft = drafts?.typing(typingKey, as: VideoTyping.self) else { text = shown; return }
            text = draft.text; shownAtFocus = draft.shown; restoring = true
            Task { @MainActor in
                // As VideoSliderControl's field: the keyboard comes back here unless another field already took it.
                try? await Task.sleep(for: .milliseconds(150)); if !(drafts?.anyFocused ?? false) { focused = true }
                try? await Task.sleep(for: .milliseconds(300)); if !focused { restoring = false }
            }
        }
        .onChange(of: frames) { _, _ in
            text = shown
            if focused { shownAtFocus = shown }
        }
        .onChange(of: text) { _, text in
            guard focused else { return }
            drafts?.setTyping(typingKey, text == shownAtFocus ? nil : VideoTyping(text: text, shown: shownAtFocus)) { write(text) }
        }
        .onChange(of: drafts?.wanted) { _, wanted in if wanted?.key == typingKey { focused = true } }
        .onDisappear { drafts?.setFocused(typingKey, fieldID, false) }
        .onChange(of: focused) { _, now in
            drafts?.setFocused(typingKey, fieldID, now)
            if now, restoring || drafts?.typing(typingKey, as: VideoTyping.self) != nil { restoring = false; return }
            if now { shownAtFocus = text } else { left() }
        }
        .id(typingKey)
        .id(VideoFormDrafts.typingKey(session, id))
    }

    private func step(_ delta: Int64, symbol: String, label: LocalizedStringKey, suffix: String) -> some View {
        Button { set(frames + delta) } label: {
            Image(systemName: symbol).senkoIcon(SenkoIconSize.control, weight: .semibold).foregroundStyle(SenkoColor.ink)
                .frame(width: 44, height: 44)
                .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                .contentShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
        }
        .buttonStyle(.plain).disabled(!range.contains(frames + delta))
        .accessibilityLabel(Text(label)).help(Text(label)).accessibilityIdentifier("\(id).\(suffix)")
    }

    private func set(_ next: Int64) { frames = min(range.upperBound, max(range.lowerBound, next)) }

    /// The keyboard went. As VideoSliderControl's field.
    private func left() {
        guard let drafts, drafts.typing(typingKey, as: VideoTyping.self) != nil else { return commit() }
        // An alert may be gone again by the time this is looked at.
        guard wasLeft() else { return }
        let key = typingKey
        Task { @MainActor in
            await Task.yield(); await Task.yield()
            if !focused, wasLeft(), key == typingKey, drafts.typing(key, as: VideoTyping.self) != nil { commit() }
        }
    }

    /// A typed value lands in range; text that isn't timecode goes back to the current value. As VideoSliderControl's field.
    private func commit() {
        let pending = drafts.map { $0.typing(typingKey, as: VideoTyping.self) != nil } ?? true
        drafts?.setTyping(typingKey, nil as VideoTyping?)
        if pending { _ = write(text) }
        text = shown; shownAtFocus = shown
    }

    /// False: the text isn't timecode.
    private func write(_ text: String) -> Bool {
        guard let parsed = VideoTimecode.frames(text, fps: fps) else { return false }
        set(parsed)
        return true
    }
}

/// A short text value (a title's text, a mask's name, a new video's name) in the Style field.
struct VideoTextRow: View {
    let title: LocalizedStringKey
    @Binding var text: String
    let id: String
    @FocusState private var focused: Bool
    var body: some View {
        SenkoField(title, focused: focused) {
            TextField(title, text: $text).senkoType(.headline, plain: true).focused($focused).accessibilityIdentifier(id)
        }
    }
}

/// A validation note: the warning glyph and text in the error tint.
struct VideoValidationNote: View {
    let text: LocalizedStringKey
    var body: some View {
        Label { Text(text) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
            .senkoType(.caption).foregroundStyle(SenkoColor.error)
    }
}

// MARK: - Effect parameters

/// How an effect parameter is edited, from the engine's `paramInfo` (type, min, max, unit, options).
enum VideoEffectControl: Equatable {
    /// `range`: the slider's (FilmCraft's soft range); `limit`: what a typed value may reach (the hard range).
    case slider(range: ClosedRange<Double>, step: Double, unit: String?, limit: ClosedRange<Double>)
    case toggle
    case menu([String])
    case swatch
    /// X and Y sliders bounded by the source (a crosshair on the preview while Effect controls is open).
    case point
    /// X and Y offsets in −1…1 (a color wheel).
    case wheel
    /// Curve control points: X and Y in 0…1 per point.
    case curve
    case text
    /// A mask path: edited on the mask (Mask controls) or in All editing commands.
    case path

    static func control(_ info: VideoJSON) -> VideoEffectControl {
        switch info["type"].text {
        case "float":
            let low = info["min"] == .null ? 0 : info["min"].double
            let high = info["max"] == .null ? max(low + 1, 100) : info["max"].double
            let limit = low...max(low + 0.001, high)
            // The slider runs over the soft range when the engine sends one (Scale 0…100 of 0…10 000).
            let softLow = info["softMin"] == .null ? limit.lowerBound : min(max(info["softMin"].double, limit.lowerBound), limit.upperBound)
            let softHigh = info["softMax"] == .null ? limit.upperBound : min(max(info["softMax"].double, softLow), limit.upperBound)
            let range = softLow...max(softLow + 0.001, softHigh)
            let increment = info["decimals"] == .null ? Self.step(range) : pow(10, -Double(min(4, info["decimals"].int)))
            let unit = info["unit"].text
            return .slider(range: range, step: increment, unit: unit.isEmpty ? nil : unit, limit: limit)
        case "angle": return .slider(range: -180...180, step: 1, unit: "°", limit: -36_000...36_000)
        case "bool": return .toggle
        case "choice": return .menu(info["options"].array.map(\.text))
        case "color": return .swatch
        case "point": return .point
        case "wheel": return .wheel
        case "curve": return .curve
        case "path": return .path
        default: return .text
        }
    }

    /// A step that gives the track about a thousand stops or fewer: 0.01 up to a span of 2, 0.1 up to 20, else 1.
    static func step(_ range: ClosedRange<Double>) -> Double {
        let span = range.upperBound - range.lowerBound
        return span <= 2 ? 0.01 : span <= 20 ? 0.1 : 1
    }
}

/// "Exact values": the numbers the preview edits directly (mask geometry, effect points), in a disclosure that starts
/// collapsed and stays as the person left it for the rest of the session.
struct VideoExactValues<Content: View>: View {
    let model: VideosModel
    @ViewBuilder let content: () -> Content

    var body: some View {
        Section {
            DisclosureGroup(isExpanded: Binding(get: { model.exactValuesExpanded }, set: { model.exactValuesExpanded = $0 })) {
                content()
            } label: {
                // On the label: on the group, the identifier would replace the sliders' own.
                Label("Exact values", systemImage: "number").foregroundStyle(SenkoColor.ink)
                    .accessibilityIdentifier("videos.form.exactValues")
            }
        }
    }
}

/// One effect parameter's control. Choice values are option indices in the engine; the menu shows the option names.
struct VideoEffectParamRow: View {
    let info: VideoJSON
    @Binding var value: VideoJSON
    /// The sequence frame (Motion's Position is in sequence pixels).
    let frame: CGSize
    /// The clip's source size (every other point parameter is in source pixels); nil when unknown.
    var source: CGSize?
    let model: VideosModel
    let id: String
    /// The effect's id: Motion's Position is the one point in sequence pixels.
    var effect = ""

    private var title: LocalizedStringKey { LocalizedStringKey(videoEffectKey(videoTitle(info["label"].text), .label)) }

    var body: some View {
        switch VideoEffectControl.control(info) {
        case .slider(let range, let step, let unit, let limit):
            VideoSliderControl(title: title, value: number, range: range, step: step, unit: unit, limit: limit, id: id)
        case .toggle:
            VideoToggleRow(title: title, isOn: Binding(get: { value.flag }, set: { value = .bool($0) }), id: id)
        case .menu(let options):
            VideoMenuRow(title: title, options: options.enumerated().map { VideoMenuOption(String($0.offset), verbatim: videoEffectText($0.element, .option)) },
                         selection: Binding(get: { String(value.int) }, set: { value = .integer(Int64($0) ?? 0) }), id: id)
        case .swatch:
            VideoColorRow(title: title, color: Binding(get: { VideoColor.color(rgba: value.array) }, set: { value = VideoColor.rgba($0) }),
                          model: model, id: id)
        case .point:
            // FilmCraft authors effect points in full-resolution clip (source) pixels; only Motion's Position is in
            // sequence pixels. An automatic (null) coordinate shows the centre; FilmCraft resolves the real automatic
            // point (a corner pin's corners) when the effect is applied, so stored values are rarely null. An offset
            // (Move's Offset From, Turbulence) runs either way from zero.
            let space = effect == "motion" && info["id"].text == "position" ? frame : (source ?? frame)
            if VideosModel.isOffsetPoint(info) {
                axes(ranges: [-max(1, space.width)...max(1, space.width), -max(1, space.height)...max(1, space.height)], auto: [0, 0], step: 1, unit: "px")
            } else {
                axes(ranges: [0...max(1, space.width), 0...max(1, space.height)], auto: [space.width / 2, space.height / 2], step: 1, unit: "px")
            }
        case .wheel:
            axes(ranges: [-1...1, -1...1], auto: [0, 0], step: 0.01, unit: nil)
        case .curve:
            VideoCurvePoints(title: title, value: $value, id: id)
        case .text:
            VideoTextRow(title: title, text: Binding(get: { value.text }, set: { value = .string($0) }), id: id)
        case .path:
            LabeledContent { Text("Edit in Mask controls").foregroundStyle(SenkoColor.secondary) } label: { Text(title) }
                .senkoType(.body)
        }
    }

    private var number: Binding<Double> { Binding(get: { value.double }, set: { value = .number($0) }) }

    /// X and Y: one slider each. A coordinate the engine left automatic (null) shows `auto` until it is moved.
    @ViewBuilder private func axes(ranges: [ClosedRange<Double>], auto: [Double], step: Double, unit: String?) -> some View {
        ForEach(0..<2, id: \.self) { axis in
            VideoSliderControl(title: axis == 0 ? "\(videoEffectText(info["label"].text, .label)) X" : "\(videoEffectText(info["label"].text, .label)) Y", value: Binding(get: {
                let point = value.array
                return point.indices.contains(axis) && point[axis] != .null ? point[axis].double : auto[axis]
            }, set: { next in
                var point = value.array.isEmpty ? [VideoJSON.number(auto[0]), .number(auto[1])] : value.array
                while point.count < 2 { point.append(.number(auto[point.count])) }
                for index in 0..<2 where point[index] == .null { point[index] = .number(auto[index]) }
                point[axis] = .number(next); value = .array(point)
            }), range: ranges[axis], step: step, unit: unit, id: "\(id).\(axis == 0 ? "x" : "y")")
        }
    }
}

/// A curve's control points, flat: X and Y sliders per point, Remove point under each, Add point at the end.
struct VideoCurvePoints: View {
    let title: LocalizedStringKey
    @Binding var value: VideoJSON
    let id: String

    var body: some View {
        Text(title).senkoType(.body, emphasis: true)
        let points = value.array
        ForEach(points.indices, id: \.self) { index in
            ForEach(0..<2, id: \.self) { axis in
                VideoSliderControl(title: axis == 0 ? "Point \(index + 1) input" : "Point \(index + 1) output", value: Binding(get: {
                    let point = value.array.indices.contains(index) ? value.array[index].array : []
                    return point.indices.contains(axis) ? point[axis].double : 0
                }, set: { next in
                    var all = value.array; guard all.indices.contains(index) else { return }
                    var point = all[index].array; while point.count < 2 { point.append(.number(0)) }
                    point[axis] = .number(next); all[index] = .array(point); value = .array(all)
                }), range: 0...1, step: 0.01, id: "\(id).\(index).\(axis == 0 ? "x" : "y")")
            }
            Button(role: .destructive) {
                var all = value.array; guard all.indices.contains(index) else { return }; all.remove(at: index); value = .array(all)
            } label: { Label("Remove point", systemImage: "minus.circle") }
                .buttonStyle(.senkoTool)
        }
        Button {
            value = .array(points + [.array([.number(0.5), .number(0.5)])])
        } label: { Label("Add point", systemImage: "plus.circle") }
            .buttonStyle(.senkoTool).accessibilityIdentifier(id + ".add")
    }
}

// MARK: - Form scaffold

/// A Videos form's rows. Its title, Cancel and Apply are the header's (`VideosModel.formHeader`): the form reports what it
/// can apply, and whether it holds a change, to its drafts.
struct VideoFormScaffold<Content: View>: View {
    @Environment(\.videoFormDrafts) private var drafts
    @Environment(\.videoFormDraftSession) private var session
    var canApply = false
    var changed = false
    /// Nil: a tool whose controls write at once.
    var apply: (() -> Void)?
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollViewReader { rows in
            Form { content().listRowBackground(SenkoColor.surface) }
                .videoSheetPage()
                // A field whose text isn't a value, wherever the form was scrolled to.
                .onChange(of: drafts?.wanted) { _, wanted in if let wanted { rows.scrollTo(wanted.row) } }
        }
            .onChange(of: VideoFormState(canApply: canApply, changed: changed), initial: true) { _, state in
                drafts?.report(session, state, apply: apply)
            }
    }
}

extension View {
    /// Every Videos form and list shares the Senko grouped page, and keeps the field being typed in where it is seen.
    /// Its cards line up with the header's title, beside the side rail and in the narrow inspector too.
    func videoSheetPage() -> some View {
        // Half of the margin is padding: a list touching the side rail runs under it and drops that side's margin.
        // The other half stays the list's own: with none, it draws its cards square and without their insets.
        senkoSettingsPage().contentMargins(.horizontal, SenkoSpace.s8, for: .scrollContent).contentMargins(.top, SenkoSpace.s8, for: .scrollContent)
            .background(VideoTypedRowReveal())
            .padding(.horizontal, SenkoSpace.s8).background(SenkoColor.paper)
    }
}

/// Scrolls the row being typed in into view when its list gets shorter (the keyboard) or another field takes the keys: the
/// panel makes room for the keyboard as a layout does, which a list doesn't answer by itself.
private struct VideoTypedRowReveal: UIViewRepresentable {
    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ view: Probe, context: Context) {}

    final class Probe: UIView {
        private var size = CGSize.zero

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            for name in [UITextField.textDidBeginEditingNotification, UIResponder.keyboardDidShowNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(revealSoon), name: name, object: nil)
            }
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") } // l10n-ok: never shown

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.size != size else { return }
            size = bounds.size
            revealSoon()
        }

        /// Once the list has its new size.
        @objc private func revealSoon() {
            DispatchQueue.main.async { [weak self] in self?.reveal() }
        }

        private func reveal() {
            guard let window, let field = SlidesFirstResponder.current as? UIView, field.window === window,
                  let list = field.above(UIScrollView.self), list.convert(list.bounds, to: window).intersects(convert(bounds, to: window)) else { return }
            let room = list.bounds.inset(by: list.adjustedContentInset)
            let row = field.above(UICollectionViewCell.self) ?? field
            let whole = row.convert(row.bounds, to: list), text = field.convert(field.bounds, to: list)
            // A row taller than the room shows its field.
            let margin = min(SenkoSpace.s4, max(0, (room.height - text.height) / 2))
            let target = whole.height <= room.height ? whole : text.insetBy(dx: 0, dy: -margin)
            guard !room.contains(target) else { return }
            list.scrollRectToVisible(target, animated: false)
        }
    }
}

private extension UIView {
    func above<Kind: UIView>(_ kind: Kind.Type) -> Kind? {
        var view = superview
        while let next = view {
            if let found = next as? Kind { return found }
            view = next.superview
        }
        return nil
    }
}
