import SwiftUI

/// Move's context bar for the selected layer: its kind and name (and the target, when Position & size picked its mask, an
/// alpha channel or the Quick Mask), one ⋯ menu of actions — Position & size…, Flip Horizontal/Vertical, Rotate 90°, and
/// Edit Contents for Smart Objects — and the pending transform's ✕ (Esc) and ✓ (Return). A locked layer says so and
/// offers no transforms. Compact layouts show it as one row above the tool strip; wide layouts put the same row at the
/// top of the panel. Position & size is presented by the editor (`model.positioning`), so a layout switch keeps it open. Android twin: ImagesMoveBar.kt.
struct ImagesMoveBar: View {
    @Bindable var model: ImagesEditorModel
    let compact: Bool
    @Environment(\.displayScale) private var displayScale

    private var layer: ImagesDocument.Layer? { model.snapshot.document?.active }

    var body: some View {
        Group {
            if compact {
                row
                    .padding(.leading, 16).padding(.trailing, 8)
                    .frame(minHeight: 56)
                    .background(SenkoColor.surface)
                    .overlay(alignment: .top) { SenkoColor.line.frame(height: 1 / displayScale) }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    row
                    hint(model.pending != nil ? "Drag the handles, then apply or cancel the transform."
                         : "Tap a layer to select it. Drag to move; drag a corner to scale or the knob to rotate.")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("images.move.bar")
        .disabled(model.busy)
    }

    private var row: some View {
        HStack(spacing: 8) {
            title
            Spacer(minLength: 4)
            ask
            actions
            if model.pending != nil {
                cancel
                commit
            }
        }
    }

    // MARK: Pieces

    @ViewBuilder private var title: some View {
        if let layer {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: Self.symbol(kind: layer.kind)).senkoIcon(SenkoIconSize.inline).foregroundStyle(SenkoColor.ember)
                        .accessibilityHidden(true)
                    Text(titleText(layer)).senkoType(.body, emphasis: true).lineLimit(1).truncationMode(.middle)
                }
                if model.moveLocked {
                    Label("\(layer.name) is locked", systemImage: "lock").senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                        .accessibilityIdentifier("images.move.locked")
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("images.move.layer")
        } else {
            hint("Tap a layer to select it.").lineLimit(2)
        }
    }

    /// "Layer 2", or "Layer 2 · Mask" while Position & size targets something other than the layer's pixels.
    private func titleText(_ layer: ImagesDocument.Layer) -> String {
        guard let target = model.transformTarget, target.kind != "pixels" else { return layer.name }
        let part = switch target.kind {
        case "mask": String(localized: "Mask")
        case "quickMask": String(localized: "Quick Mask")
        default: target.label
        }
        return String(localized: "\(layer.name) · \(part)")
    }

    /// Ask Senko about this layer, with the selection on the panel's chip when there is one (P4 Task 5).
    private var ask: some View {
        Button { model.openAsk(withSelection: true) } label: {
            SenkoMark.image(size: .large).foregroundStyle(SenkoColor.ember)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel(AppLocalized("Ask Senko"))
        .accessibilityIdentifier("images.move.ask")
    }

    private var actions: some View {
        Menu {
            Button { model.positioning = true } label: { Label("Position & size…", systemImage: "slider.horizontal.below.rectangle") }
                .accessibilityIdentifier("images.move.position")
                .disabled(!model.canTransform)
            Button { Task { await model.transformLayer(.flipHorizontal) } } label: { Label("Flip Horizontal", systemImage: "flip.horizontal") }
                .accessibilityIdentifier("images.move.flipH")
                .disabled(!model.canTransform)
            Button { Task { await model.transformLayer(.flipVertical) } } label: { Label("Flip Vertical", systemImage: "arrow.up.and.down.square") }
                .accessibilityIdentifier("images.move.flipV")
                .disabled(!model.canTransform)
            Button { Task { await model.transformLayer(.rotate90) } } label: { Label("Rotate 90°", systemImage: "rectangle.portrait.rotate") }
                .accessibilityIdentifier("images.move.rotate90")
                .disabled(!model.canTransform)
            if let layer, layer.kind == "Smart Object" {
                Button { Task { await model.run("layer.smartObjects.editContents", ["layer": .number(Double(layer.id))]) } } label: {
                    Label("Edit contents", systemImage: "rectangle.on.rectangle")
                }
                .accessibilityIdentifier("images.move.contents")
            }
        } label: {
            Image(systemName: "ellipsis.circle").senkoIcon(SenkoIconSize.large).foregroundStyle(SenkoColor.ember)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .disabled(layer == nil)
        .accessibilityLabel("Layer actions")
        .accessibilityIdentifier("images.move.actions")
    }

    private var commit: some View {
        Button { Task { await model.commitPending() } } label: {
            Image(systemName: "checkmark").senkoIcon(SenkoIconSize.control, weight: .semibold).foregroundStyle(SenkoColor.onEmber)
                .frame(width: 44, height: 44).background(SenkoColor.ember, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
        .accessibilityLabel("Apply Transform")
        .accessibilityIdentifier("images.move.commit")
    }

    private var cancel: some View {
        Button { model.cancelPending() } label: {
            Image(systemName: "xmark").senkoIcon(SenkoIconSize.control, weight: .semibold).foregroundStyle(SenkoColor.ink)
                .frame(width: 44, height: 44).background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .accessibilityLabel("Cancel Transform")
        .accessibilityIdentifier("images.move.cancel")
    }

    private func hint(_ text: LocalizedStringKey) -> some View {
        Text(text).senkoType(.footnote).foregroundStyle(SenkoColor.secondary).fixedSize(horizontal: false, vertical: true)
    }

    /// The selected layer's kind as a glyph (a label, not a button).
    static func symbol(kind: String) -> String {
        switch kind {
        case "Pixel": "photo"
        case "Type": "textformat"
        case "Shape": "square.on.circle"
        case "Smart Object": "square.stack.3d.up"
        case "Group": "folder"
        case "Adjustment": "slider.horizontal.3"
        case "Fill": "drop.fill"
        default: "square"
        }
    }
}

/// Position & size: the Move target's box in pixels (X, Y, width, height with an aspect lock) and its angle, applied
/// exactly as one step. The target picker (the layer, its mask, an alpha channel, the Quick Mask) lives here.
struct ImagesMovePositionSheet: View {
    @Bindable var model: ImagesEditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var x = ""
    @State private var y = ""
    @State private var width = ""
    @State private var height = ""
    @State private var angle = ""
    @State private var locked = true
    @State private var aspect = 1.0
    /// The target picked here; it reaches the model only on Apply (Cancel leaves Move's target as it was).
    @State private var targetKey = ""
    /// The version and whether a transform was open when the sheet appeared (the fields came from that box).
    @State private var openedVersion: ImagesVersion?
    @State private var openedPending = false

    private var target: ImagesTransformTarget? {
        let targets = model.snapshot.document?.transformTargets ?? []
        return targets.first { $0.key == targetKey } ?? model.transformTarget
    }

    var body: some View {
        NavigationStack {
            Form {
                if let targets = model.snapshot.document?.transformTargets, targets.count > 1 {
                    Section {
                        Picker(selection: Binding(get: { target?.key ?? "" }, set: { targetKey = $0; fill() })) {
                            ForEach(targets) { target in Text(target.label).tag(target.key) }
                        } label: { Label("Target", systemImage: "scope") }
                        .accessibilityIdentifier("images.move.position.target")
                    }
                }
                Section {
                    field("X", text: $x, id: "images.move.position.x")
                    field("Y", text: $y, id: "images.move.position.y")
                    field("Width", text: Binding(get: { width }, set: { setWidth($0) }), id: "images.move.position.width")
                    field("Height", text: Binding(get: { height }, set: { setHeight($0) }), id: "images.move.position.height")
                    Toggle(isOn: $locked) { Label("Keep proportions", systemImage: locked ? "lock" : "lock.open") }
                        .accessibilityIdentifier("images.move.position.lock")
                    HStack {
                        Text("Angle (°)")
                        Spacer()
                        TextField("Angle (°)", text: $angle).keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing).monospacedDigit()
                            .frame(minHeight: 44).accessibilityIdentifier("images.move.position.angle")
                    }
                } footer: {
                    if values == nil { Text("Enter a width and height of at least 1 pixel.").senkoType(.footnote).foregroundStyle(SenkoColor.error) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(SenkoColor.paper.ignoresSafeArea())
            .navigationTitle("Position & size")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Label("Cancel", systemImage: "xmark") }.frame(minHeight: 44)
                        .accessibilityIdentifier("images.move.position.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: apply) { Label("Apply", systemImage: "checkmark") }
                        .fontWeight(.semibold).frame(minHeight: 44).disabled(values == nil || model.busy || target == nil)
                        .accessibilityIdentifier("images.move.position.apply")
                }
            }
        }
        // Full height: at the medium detent the fields below Keep proportions (Angle) were cut off on iPhone and Duo.
        .presentationDetents([.large])
        .tint(SenkoColor.ember)
        .onAppear {
            openedVersion = model.snapshot.version; openedPending = model.pending != nil
            targetKey = model.transformTarget?.key ?? ""; fill()
        }
    }

    private func field(_ title: LocalizedStringKey, text: Binding<String>, id: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(title, text: text).keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing).monospacedDigit()
                .frame(minHeight: 44).accessibilityIdentifier(id)
            Text("px").foregroundStyle(SenkoColor.secondary)
        }
    }

    private func fill() {
        guard let target else { return }
        let box = model.moveBox(target)
        x = Self.text(box.rect.minX); y = Self.text(box.rect.minY)
        width = Self.text(box.rect.width); height = Self.text(box.rect.height)
        angle = Self.text(box.angle)
        aspect = Double(box.rect.width / max(box.rect.height, 1e-9))
    }
    private func setWidth(_ text: String) {
        width = text
        if locked, let w = Self.number(text), aspect > 0 { height = Self.text(w / aspect) }
    }
    private func setHeight(_ text: String) {
        height = text
        if locked, let h = Self.number(text) { width = Self.text(h * aspect) }
    }
    private var values: (CGRect, Double)? {
        guard let x = Self.number(x), let y = Self.number(y), let w = Self.number(width), let h = Self.number(height),
              let a = Self.number(angle), w >= 1, h >= 1 else { return nil }
        return (CGRect(x: x, y: y, width: w, height: h), a)
    }
    private func apply() {
        guard let (rect, angle) = values, let target, let opened = openedVersion, !model.busy else { return }
        // Refused as stale (and the sheet still closes) when the image or the open transform changed since it appeared.
        let pendingOpen = openedPending
        Task { await model.applyPosition(rect, angle: angle, target: target, opened: opened, pendingOpen: pendingOpen) }
        dismiss()
    }

    /// Whole pixels as integers, fractions to one decimal (the locale's separator is accepted back).
    static func text(_ value: CGFloat) -> String { text(Double(value)) }
    static func text(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
    }
    static func number(_ text: String) -> Double? {
        let value = Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
        return value.flatMap { $0.isFinite ? $0 : nil }
    }
}
