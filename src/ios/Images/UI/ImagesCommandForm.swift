import SwiftUI

/// A command's settings as the tool panel's content, or the wide inspector's: rows only, because the panel (or the
/// inspector) scrolls them and has their title, Cancel and Apply. Parameter controls come from the pinned engine's
/// registry, so availability and command dispatch have the same source as the editor and agent tool. What is typed is in
/// `settings`, which outlives this view.
struct ImagesCommandForm: View {
    let model: ImagesEditorModel
    @Bindable var settings: ImagesCommandSettings
    @FocusState private var focused: String?
    @Environment(\.dynamicTypeSize) private var typeSize
    private let labels = ImagesCommandLabels.shared
    private var command: ImagesRegisteredCommand { settings.command }
    private static let messageID = "images.panel.message"

    var body: some View {
        ScrollViewReader { scroll in
            VStack(alignment: .leading, spacing: SenkoSpace.s12) {
                rows
                // Apply is in the header, whatever is scrolled: what it refused, or can't do any more, comes into view
                // once it is laid out, and again when it is refused again.
                messages.id(Self.messageID)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if $0 > 0 { scroll.scrollTo(Self.messageID) } }
            }
            // Apply ends the typing: without the keyboard the message has the panel's whole room.
            .onChange(of: settings.refusals) { focused = nil; reveal(Self.messageID, scroll) }
            // The keyboard makes the panel shorter: the field being typed in comes above it.
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                if let focused { reveal(focused, scroll) }
            }
            .onChange(of: focused) { _, field in
                settings.typing = field != nil
                if let field { reveal(field, scroll) }
            }
            .onDisappear { settings.typing = false }
        }
    }

    @ViewBuilder private var rows: some View {
        if command.enabled {
            toggle(isOn: $settings.preview) { Label("Preview", systemImage: "eye") }
                .accessibilityIdentifier("images.panel.preview")
        }
        if let tone = settings.tone {
            ImagesToneControls(kind: tone, mode: model.snapshot.document?.mode ?? "RGB", parameters: $settings.toneParameters,
                               channel: $settings.toneChannel, selectedPoint: $settings.tonePoint)
        }
        let fields = settings.tone == nil ? ImagesParameter.fields(command.params) : []
        let controls = fields.map { ($0, ImagesParameter.control(for: $0, command: command.id, labels: labels)) }
        let plain = controls.filter { $0.1 != .advanced }, advanced = controls.filter { $0.1 == .advanced }
        ForEach(plain, id: \.0.id) { field, control in row(field, control).id(field.id) }
        if plain.contains(where: { [.number, .text].contains($0.1) }) {
            note(Text("Leave a field empty to use its default."))
        }
        if !advanced.isEmpty {
            DisclosureGroup(isExpanded: $settings.showsAdvanced) {
                VStack(alignment: .leading, spacing: SenkoSpace.s12) {
                    ForEach(advanced, id: \.0.id) { field, control in row(field, control).id(field.id) }
                }.padding(.top, SenkoSpace.s8)
            } label: {
                Label("Advanced", systemImage: "slider.horizontal.3").senkoType(.body).foregroundStyle(SenkoColor.ink)
                    .frame(minHeight: SenkoControl.hitArea)
            }.tint(SenkoColor.secondary).accessibilityIdentifier("images.panel.advanced")
        }
    }

    private var messages: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s12) {
            if let message = settings.validation ?? model.error {
                Text(message).senkoType(.headline, plain: true).foregroundStyle(SenkoColor.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if settings.isStale { note(Text("This image changed while these settings were open. Reopen the tool to use the latest image.")) }
            if let reason = command.disabledReason { note(Text(reason)) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// After the change that asked for it is laid out.
    private func reveal(_ id: String, _ scroll: ScrollViewProxy) {
        Task { @MainActor in
            await Task.yield()
            scroll.scrollTo(id)
        }
    }

    private func note(_ text: Text) -> some View {
        text.senkoType(.footnote).foregroundStyle(SenkoColor.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func toggle<Name: View>(isOn: Binding<Bool>, @ViewBuilder label: () -> Name) -> some View {
        Toggle(isOn: isOn) { label().senkoType(.body).foregroundStyle(SenkoColor.ink) }
            .tint(SenkoColor.ember).frame(minHeight: SenkoControl.hitArea)
    }

    /// A curated label is looked up in the string catalog; a generated one is shown as the engine spells it.
    private func labelText(_ field: ImagesParameter) -> Text {
        let text = labels.label(command: command.id, param: field.id)
        return labels.hasLabel(command: command.id, param: field.id) ? Text(LocalizedStringKey(ImagesCommandLabels.catalogKey(text))) : Text(verbatim: text)
    }

    @ViewBuilder private func row(_ field: ImagesParameter, _ control: ImagesParameterControl) -> some View {
        switch control {
        case .slider(let range, let step, let unit):
            // Seeded at the engine default; a value is only sent once the slider moves.
            SenkoSliderRow(LocalizedStringKey(ImagesCommandLabels.catalogKey(labels.label(command: command.id, param: field.id))),
                           value: Binding(get: { ImagesParameter.sliderStart(stored: settings.values[field.id], field: field, range: range) },
                                          set: { settings.values[field.id] = ImagesParameter.sliderText($0) }),
                           in: range, step: step, format: { ImagesParameter.sliderValueText($0, unit: unit) })
                .withTextRole(.body)
                .accessibilityIdentifier("images.panel.param.\(field.id)")
        case .toggle:
            toggle(isOn: Binding(get: { settings.values[field.id].map { $0 == "true" } ?? field.defaultBool },
                                 set: { settings.values[field.id] = $0 ? "true" : "false" })) { labelText(field) }
                .accessibilityIdentifier("images.panel.param.\(field.id)")
        case .choice(let options):
            ImagesPickerRow(selection: binding(field.id)) {
                Text("Default").tag("")
                ForEach(options, id: \.self) { Text(verbatim: $0).tag($0) }
            } label: { Label { labelText(field) } icon: { Image(systemName: "list.bullet") } }
        case .advanced:
            VStack(alignment: .leading, spacing: SenkoSpace.s6) {
                labelText(field).senkoType(.body)
                well(field) { input(field, axis: .vertical).monospaced().padding(.vertical, SenkoSpace.s10) }
            }
        case .number, .text:
            // The name leading and the value trailing, as Settings does; an empty value keeps the default.
            let line = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: SenkoSpace.s6))
                : AnyLayout(HStackLayout(spacing: SenkoSpace.s12))
            line {
                labelText(field).senkoType(.body).frame(maxWidth: .infinity, alignment: .leading)
                well(field) {
                    HStack(spacing: SenkoSpace.s4) {
                        input(field)
                            .keyboardType(field.numeric ? .numbersAndPunctuation : .default)
                            .multilineTextAlignment(.trailing).monospacedDigit()
                        if let unit = field.unit ?? labels.unit(command: command.id, param: field.id) { Text(unit).foregroundStyle(SenkoColor.secondary) }
                    }
                }.frame(maxWidth: .infinity)
            }
        }
    }

    private func well<Field: View>(_ field: ImagesParameter, @ViewBuilder _ content: () -> Field) -> some View {
        SenkoField("\(labels.label(command: command.id, param: field.id))", focused: focused == field.id, showsLabel: false, fieldSpeaks: true, field: content)
    }

    private func input(_ field: ImagesParameter, axis: Axis = .horizontal) -> some View {
        TextField(labels.label(command: command.id, param: field.id), text: binding(field.id), prompt: Text(field.placeholder), axis: axis)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .focused($focused, equals: field.id)
            .accessibilityIdentifier("images.panel.param.\(field.id)")
    }

    private func binding(_ key: String) -> Binding<String> { Binding(get: { settings.values[key] ?? "" }, set: { settings.values[key] = $0 }) }
}

/// A labelled system menu picker for a panel, which isn't a `Form`: the label leading and the choice trailing, or the
/// choice under the label where they don't fit on one line.
struct ImagesPickerRow<Value: Hashable, Options: View, Name: View>: View {
    @Binding var selection: Value
    var id: String?
    @ViewBuilder let options: Options
    @ViewBuilder let label: Name

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: SenkoSpace.s0) {
                name.fixedSize()
                Spacer(minLength: SenkoSpace.s8)
                picker.fixedSize()
            }
            VStack(alignment: .leading, spacing: SenkoSpace.s0) { name; picker }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: SenkoControl.hitArea)
    }

    /// The picker speaks it.
    private var name: some View { label.senkoType(.body).foregroundStyle(SenkoColor.ink).accessibilityHidden(true) }

    private var picker: some View {
        Picker(selection: $selection) { options } label: { label }
            .pickerStyle(.menu).labelsHidden().tint(SenkoColor.ember)
            .accessibilityIdentifier(id ?? "")
    }
}

struct ImagesParameter: Identifiable {
    let id: String
    let descriptor: String
    var label: String { Self.generatedLabel(id) }
    var boolean: Bool { descriptor.hasPrefix("bool") }
    var numeric: Bool { descriptor.hasPrefix("px") || descriptor.hasPrefix("pt") || descriptor.hasPrefix("deg") || descriptor.hasPrefix("id") || descriptor.hasPrefix("int") || descriptor.hasPrefix("number") || descriptor.first?.isNumber == true || descriptor.hasPrefix("-") }
    var structured: Bool { descriptor.hasPrefix("json") || descriptor.hasPrefix("object") || descriptor.hasPrefix("{") || descriptor.hasPrefix("[") }
    var options: [String] {
        guard descriptor.first == "\"", let end = descriptor.dropFirst().firstIndex(of:"\"") else { return [] }
        let values = descriptor[descriptor.index(after:descriptor.startIndex)..<end].split(separator:"|").map(String.init)
        return values.count > 1 && !values.contains(where:{ $0.contains("…") }) ? values : []
    }
    var placeholder: String { numeric ? "Default" : descriptor.hasPrefix("[") ? "Values separated by commas, or an array" : structured ? "Array or object" : "Default" }
    /// The unit the engine measures this value in, shown beside the field.
    var unit: String? {
        if descriptor.hasPrefix("px") { return "px" }
        if descriptor.hasPrefix("pt") { return "pt" }
        if descriptor.hasPrefix("deg") { return "°" }
        if descriptor.hasPrefix("%") || descriptor.hasPrefix("percent") { return "%" }
        return nil
    }
    static func fields(_ spec: String) -> [Self] {
        let chars = Array(spec)
        var depth = 0, index = 0, fields: [Self] = []
        while index < chars.count {
            let char = chars[index]
            if char == "{" { depth += 1 }
            if char == "}" { depth -= 1 }
            if char == "\"" {
                var end = index + 1
                while end < chars.count && chars[end] != "\"" { if chars[end] == "\\" { end += 1 }; end += 1 }
                if depth == 1 && end + 1 < chars.count && chars[end+1] == ":" {
                    let key = String(chars[(index+1)..<end])
                    var stop = end + 2, nested = 0, quoted = false
                    while stop < chars.count {
                        let c = chars[stop]
                        if c == "\"" { quoted.toggle() }
                        if !quoted {
                            if c == "[" || c == "{" { nested += 1 }
                            if c == "]" || c == "}" { if nested == 0 { break }; nested -= 1 }
                            if c == "," && nested == 0 { break }
                        }
                        stop += 1
                    }
                    fields.append(.init(id:key, descriptor:String(chars[(end+2)..<stop]).trimmingCharacters(in:.whitespaces)))
                    index = stop - 1
                } else { index = end }
            }
            index += 1
        }
        return fields
    }
    static func parameters(fields: [Self], values: [String:String]) throws -> [String:ImagesJSON] {
        var result: [String:ImagesJSON] = [:]
        for field in fields {
            guard let value = values[field.id]?.trimmingCharacters(in:.whitespacesAndNewlines), !value.isEmpty else { continue }
            if field.boolean {
                guard ["true","false"].contains(value) else { throw Validation(message:"Choose On or Off for \(field.label).") }
                result[field.id] = .bool(value == "true")
            }
            else if field.numeric {
                guard let number = Double(value), number.isFinite else { throw Validation(message:"Enter a number for \(field.label).") }
                result[field.id] = .number(number)
            } else if field.structured {
                if field.descriptor.hasPrefix("["), !value.hasPrefix("[") {
                    result[field.id] = .array(try value.split(separator:",",omittingEmptySubsequences:false).map {
                    guard let number = Double($0.trimmingCharacters(in:.whitespaces)), number.isFinite else { throw Validation(message:"Use comma-separated numbers for \(field.label).") }
                    return .number(number)
                    })
                } else {
                    guard let parsed = try? JSONDecoder().decode(ImagesJSON.self,from:Data(value.utf8)) else { throw Validation(message:"Check the array or object for \(field.label).") }
                    if field.descriptor.hasPrefix("[") {
                        guard case .array = parsed else { throw Validation(message:"Enter an array for \(field.label).") }
                    } else if field.descriptor.hasPrefix("{") || field.descriptor.hasPrefix("object") {
                        guard case .object = parsed else { throw Validation(message:"Enter an object for \(field.label).") }
                    }
                    result[field.id] = parsed
                }
            } else { result[field.id] = .string(value) }
        }
        return result
    }
    private struct Validation: LocalizedError { let message: String; var errorDescription: String? { message } }
}

/// The Text tool's field. `typing` follows its focus. On a phone the keyboard covers the panel's colour, size and Apply,
/// so the keyboard's own bar carries `apply` (nil: not now), which also puts the keyboard away.
struct ImagesTextInput: View {
    @Binding var text: String
    @Binding var typing: Bool
    var apply: (() -> Void)? = nil
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Your text", text: $text, axis: .vertical).lineLimit(2...5).padding(.vertical, SenkoSpace.s10)
            .focused($focused)
            .onChange(of: focused) { typing = focused }
            .onDisappear { typing = false }
            .accessibilityIdentifier("images.text.input")
            .toolbar {
                if focused {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button { focused = false; apply?() } label: { Label("Apply", systemImage: "checkmark").labelStyle(.titleAndIcon) }
                            .disabled(apply == nil || text.isEmpty)
                            .accessibilityIdentifier("images.text.keyboardApply")
                    }
                }
            }
    }
}
